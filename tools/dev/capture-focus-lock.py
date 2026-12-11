#!/usr/bin/env python3
"""Read-only #404 diagnostics. Never launches, focuses, or closes the viewer."""
import argparse
import concurrent.futures
import ctypes as C
import datetime as DT
import json
import os
from pathlib import Path
import re
import selectors
import signal
import stat
import struct
import subprocess
import sys
import threading
import time
import uuid

PROC = Path('/proc')
MAX_COMMAND = 256 * 1024
COLLECTOR_CONNECTION = {}
SAFE_ENV = frozenset('PATH HOME DISPLAY WAYLAND_DISPLAY XDG_SESSION_TYPE '
    'XDG_CURRENT_DESKTOP XDG_RUNTIME_DIR GSETTINGS_BACKEND GSETTINGS_SCHEMA_DIR '
    'GSTheme GNUSTEP_CONFIG_FILE GNUSTEP_USER_CONFIG_FILE GNUSTEP_USER_DEFAULTS_DIR '
    'GNUSTEP_PATHLIST GNUSTEP_PATHPREFIX_LIST GNUSTEP_SYSTEM_ROOT GNUSTEP_LOCAL_ROOT '
    'GNUSTEP_NETWORK_ROOT GNUSTEP_SYSTEM_LIBRARY GNUSTEP_SYSTEM_LIBRARIES '
    'GNUSTEP_SYSTEM_TOOLS GNUSTEP_LOCAL_LIBRARY GNUSTEP_LOCAL_LIBRARIES '
    'GNUSTEP_LOCAL_TOOLS GNUSTEP_NETWORK_LIBRARY GNUSTEP_NETWORK_LIBRARIES '
    'GNUSTEP_NETWORK_TOOLS LD_LIBRARY_PATH FONTCONFIG_FILE FONTCONFIG_PATH '
    'GDK_BACKEND QT_QPA_PLATFORM TMPDIR TEMP'.split())
SECRET_KEY = re.compile(r'(?i)(token|secret|pass(?:word|phrase)?|credential|auth|cookie|'
                        r'api[_-]?key|private[_-]?key|aimgr|keyring)')
ASSIGNMENT = re.compile(r'''(?ix)(\b[\w.-]*(?:token|secret|password|passwd|passphrase|
    credential|api[_-]?key|private[_-]?key|authorization|cookie)[\w.-]*["']?\s*[=:]\s*)
    ("[^"\n]*"|'[^'\n]*'|[^\s,;&]+)''')


def redact(text):
    text = re.sub(r'-----BEGIN [^-\n]*PRIVATE KEY-----.*?(?:-----END [^-\n]*PRIVATE KEY-----|$)',
                  '<redacted private key>', text, flags=re.S)
    text = re.sub(r'(?i)\bBearer\s+\S+', 'Bearer <redacted>', text)
    text = ASSIGNMENT.sub(lambda m: m[1] + (m[2][0]+'<redacted>'+m[2][0]
                          if m[2][0] in '\"\'' else '<redacted>'), text)
    text = re.sub(r'(?i)(https?://)[^/\s:@]+:[^/\s@]+@', r'\1<redacted>@', text)
    text = re.sub(r'\b(?:gh[pousr]_[A-Za-z0-9_]{12,}|github_pat_[A-Za-z0-9_]+|'
                  r'(?:AKIA|ASIA)[A-Z0-9]{16}|sk-[A-Za-z0-9_-]{16,}|xox[baprs]-[A-Za-z0-9-]+|glpat-[A-Za-z0-9_-]+|eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)',
                  '<redacted>', text)
    return text


def redact_argv(args):
    result, hide_next = [], False
    for arg in args:
        if hide_next:
            result.append('<redacted>')
            hide_next = False
        elif arg.startswith('-') and SECRET_KEY.search(arg.split('=', 1)[0]):
            if '=' in arg:
                result.append(arg.split('=', 1)[0] + '=<redacted>')
            else:
                result.append(arg)
                hide_next = True
        else:
            result.append(redact(arg))
    return result


def redact_environment(data):
    result = {}
    for item in data.split(b'\0'):
        if b'=' not in item:
            continue
        key, value = item.split(b'=', 1)
        key = key.decode('utf-8', 'replace')
        # Unknown values are suppressed too, not just names matching a heuristic.
        result[key] = (redact(value.decode('utf-8', 'replace'))
                       if key in SAFE_ENV and not SECRET_KEY.search(key)
                       else '<redacted>')
    return result


def identity(pid):
    p = PROC / str(pid)
    info = p.joinpath('stat').read_text().rsplit(')', 1)[1].split()
    if info[0] == 'Z':
        raise ValueError('process exited')
    return (p.stat().st_uid, info[19], os.readlink(p / 'exe'))


def is_viewer_executable(path):
    return Path(path.removesuffix(' (deleted)')).name in ('MarkdownViewer', 'MarkdownViewer.bin')


class Log:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.bytes = 0
        self.capped = False
        fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
        self.file = os.fdopen(fd, 'w', encoding='utf-8')

    def write(self, section, text):
        safe = redact(str(text))
        with self.lock:
            if self.bytes > 10 * 1024 * 1024:
                if not self.capped:
                    self.file.write('\n[capture output capped at 10 MiB; further data omitted]\n')
                    self.file.flush()
                    self.capped = True
                return
            message = '\n[{} {}]\n{}\n'.format(
                DT.datetime.now(DT.timezone.utc).isoformat(), section, safe)
            self.bytes += len(message.encode('utf-8'))
            self.file.write(message)
            self.file.flush()

    def close(self):
        self.file.close()


def desktop_connection(environ=None):
    """Resolve an agent's desktop connection using file metadata, not cookie contents."""
    source = os.environ if environ is None else environ
    runtime = source.get('XDG_RUNTIME_DIR') or '/run/user/{}'.format(os.getuid())
    values = {'DISPLAY': source.get('DISPLAY') or ':0', 'XDG_RUNTIME_DIR': runtime}
    auth = source.get('XAUTHORITY')
    if not auth:
        candidates = []
        try:
            directory = Path(runtime)
            if directory.stat().st_uid == os.getuid():
                for path in directory.glob('.mutter-Xwaylandauth.*'):
                    st = path.lstat()
                    if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid():
                        candidates.append((st.st_mtime_ns, str(path)))
        except OSError:
            pass
        auth = max(candidates)[1] if candidates else '/dev/null'
    values['XAUTHORITY'] = auth
    note = dict(values, display_source='environment' if source.get('DISPLAY') else 'fallback :0',
                auth_source='environment' if source.get('XAUTHORITY') else
                ('newest owned Mutter auth file' if auth != '/dev/null' else 'not found; connection may fail'))
    return values, note


def tool_environment():
    env = {'PATH': os.environ.get('PATH', '/usr/bin:/bin'), 'LANG': 'C.UTF-8',
           'LC_ALL': 'C.UTF-8', 'PYTHONDONTWRITEBYTECODE': '1',
           'PYTHONNOUSERSITE': '1', 'DEBUGINFOD_URLS': ''}
    for key in ('DISPLAY', 'XAUTHORITY', 'XDG_RUNTIME_DIR'):
        if key in os.environ:
            env[key] = os.environ[key]
    env.update(COLLECTOR_CONNECTION)
    return env


def stop_collector(p):
    """Signals only the Popen child we created, never a window-reported PID."""
    if p.poll() is None:
        p.send_signal(signal.SIGINT)
        try:
            p.wait(timeout=1)
        except subprocess.TimeoutExpired:
            p.terminate()
            p.wait(timeout=2)


def command(args, seconds=2):
    """Bounded output in memory; raw collector data is never staged on disk."""
    try:
        p = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, env=tool_environment(),
                             start_new_session=True)
    except OSError as ex:
        return '[unavailable: {}]'.format(ex)
    chunks, count, timed_out = [], 0, False
    sel = selectors.DefaultSelector()
    sel.register(p.stdout, selectors.EVENT_READ)
    deadline = time.monotonic() + seconds
    try:
        while sel.get_map() and time.monotonic() < deadline and count < MAX_COMMAND:
            for key, _ in sel.select(min(.1, max(0, deadline - time.monotonic()))):
                data = os.read(key.fd, min(8192, MAX_COMMAND - count))
                if not data:
                    sel.unregister(key.fileobj)
                else:
                    chunks.append(data)
                    count += len(data)
        timed_out = time.monotonic() >= deadline
        if not timed_out:
            try:
                p.wait(timeout=.05)
            except subprocess.TimeoutExpired:
                pass
    finally:
        sel.close()
        try:
            stop_collector(p)
        finally:
            p.stdout.close()
    text = b''.join(chunks).decode('utf-8', 'replace')
    if count >= MAX_COMMAND:
        text += '\n[output capped]'
    if timed_out:
        text += '\n[collector interrupted at deadline]'
    return text + '\n[collector exit {}]'.format(p.returncode)


def window_number(text):
    found = re.search(r'0x[0-9a-fA-F]+|(?m:^\d+$)', text)
    return int(found[0], 0) if found and found[0].startswith('0x') else (
        int(found[0]) if found else None)


def focused_window():
    return window_number(command(['xdotool', 'getwindowfocus', '-f']))


def window_classes(props):
    found = re.search(r'WM_CLASS\(STRING\)\s*=\s*(.*)', props)
    return re.findall(r'"([^"]*)"', found[1]) if found else []


def capture_target():
    focused = focused_window()
    active = window_number(command(['xprop', '-root', '_NET_ACTIVE_WINDOW']))
    candidates = list(dict.fromkeys(w for w in (active, focused) if w and w > 1))
    classes = {w: window_classes(command(['xprop', '-id', hex(w), 'WM_CLASS'])) for w in candidates}
    target = next((w for w in candidates if 'MarkdownViewer' in classes[w]),
                  candidates[0] if candidates else None)
    return target, dict(input_focus=focused, active_window=active, target=target,
        wm_class=classes.get(target, []), target_is_viewer='MarkdownViewer' in classes.get(target, []))


def discover_viewers(deadline=None):
    """X window -> WM_CLASS -> _NET_WM_PID -> UID/executable/start identity."""
    listing = command(['xprop', '-root', '_NET_CLIENT_LIST', '_NET_CLIENT_LIST_STACKING'])
    windows = set(re.findall(r'0x[0-9a-fA-F]+', listing))
    if not windows:
        windows = set(re.findall(r'0x[0-9a-fA-F]+', command(['xwininfo', '-root', '-tree'])))
    if '[output capped]' in listing:
        raise ValueError('window list truncated; viewer discovery incomplete')
    result = {}
    for win in sorted(windows):
        if deadline is not None and time.monotonic() >= deadline:
            raise TimeoutError('window discovery exceeded the capture deadline; discovery incomplete')
        props = command(['xprop', '-id', win, 'WM_CLASS', '_NET_WM_PID'], 1)
        match = re.search(r'_NET_WM_PID\(CARDINAL\)\s*=\s*(\d+)', props)
        if not match or 'MarkdownViewer' not in window_classes(props):
            continue
        pid = int(match[1])
        try:
            ident = identity(pid)
            if ident[0] != os.getuid() or not is_viewer_executable(ident[2]):
                continue
            result.setdefault(pid, {'identity': ident, 'windows': []})['windows'].append(win)
        except (OSError, ValueError):
            continue
    return result


def snapshot(pid, record, log):
    try:
        expected = record['identity']
        if identity(pid) != expected:
            raise ValueError('identity changed before capture')
        p = PROC / str(pid)
        cmdline = p.joinpath('cmdline').read_bytes()[:65536].split(b'\0')
        args = [x.decode('utf-8', 'replace') for x in cmdline if x]
        env = redact_environment(p.joinpath('environ').read_bytes()[:1024*1024])
        if identity(pid) != expected:
            raise ValueError('identity changed while reading process metadata')
        log.write('viewer {}'.format(pid), json.dumps({
            'windows': record['windows'], 'uid': expected[0], 'start': expected[1],
            'exe': expected[2], 'cmdline': redact_argv(args), 'environment': env}, indent=2))
        if identity(pid) != expected:
            raise ValueError('identity changed before debugger attach')
        # Batch backtrace only. No inferior calls, breakpoints, continue, writes,
        # auto-loaded scripts, user gdbinit, network symbol lookup or history.
        trace = command(['gdb', '-q', '-nx', '-nh', '-batch',
            '-iex', 'set auto-load off', '-iex', 'set debuginfod enabled off',
            '-iex', 'set index-cache enabled off', '-iex', 'set history save off',
            '-ex', 'set confirm off', '-ex', 'set pagination off', '-ex', 'set print elements 64',
            '-ex', 'set backtrace limit 64', '-ex', 'attach {}'.format(pid),
            '-ex', 'thread apply all bt', '-ex', 'detach'], 5)
        if any(word in trace.lower() for word in ('operation not permitted', 'permission denied', 'ptrace_scope')):
            log.write('GDB ATTACH REFUSED', 'Backtrace unavailable for viewer {}: ptrace policy/permissions denied attach; no escalation or policy change attempted.'.format(pid))
        log.write('viewer {} all-thread backtrace'.format(pid), trace)
    except (OSError, ValueError, subprocess.SubprocessError) as ex:
        log.write('viewer {} unavailable'.format(pid), ex)


# The RECORD observer is a separate, bounded collector process. Only type 33
# events for the original focused window are printed; unrelated events are not
# retained. Struct layouts follow X11/extensions/record.h.
class Range8(C.Structure):
    _fields_ = [('first', C.c_ubyte), ('last', C.c_ubyte)]


class Range16(C.Structure):
    _fields_ = [('first', C.c_ushort), ('last', C.c_ushort)]


class ExtRange(C.Structure):
    _fields_ = [('major', Range8), ('minor', Range16)]


class RecordRange(C.Structure):
    _fields_ = [('requests', Range8), ('replies', Range8), ('ext_requests', ExtRange),
                ('ext_replies', ExtRange), ('delivered', Range8), ('device', Range8),
                ('errors', Range8), ('started', C.c_int), ('died', C.c_int)]


class RecordData(C.Structure):
    _fields_ = [('id_base', C.c_ulong), ('server_time', C.c_ulong),
                ('sequence', C.c_ulong), ('category', C.c_int), ('swapped', C.c_int),
                ('data', C.POINTER(C.c_ubyte)), ('length', C.c_ulong)]


def decode_client_message(data, target, swapped=False):
    if len(data) < 32 or data[0] & 127 != 33:
        return None
    endian = '<' if (sys.byteorder == 'little') != bool(swapped) else '>'
    win, atom = struct.unpack_from(endian + 'II', data, 4)
    if win != target:
        return None
    return {'window': hex(win), 'message_atom': atom, 'format': data[1],
            'data32': list(struct.unpack_from(endian + '5I', data, 12))}


def record_messages(target):
    x = C.CDLL('libX11.so.6')
    xt = C.CDLL('libXtst.so.6')
    x.XOpenDisplay.argtypes = [C.c_char_p]; x.XOpenDisplay.restype = C.c_void_p
    x.XCloseDisplay.argtypes = [C.c_void_p]
    x.XFlush.argtypes = [C.c_void_p]
    x.XSync.argtypes = [C.c_void_p, C.c_int]
    x.XFree.argtypes = [C.c_void_p]
    x.XConnectionNumber.argtypes = [C.c_void_p]; x.XConnectionNumber.restype = C.c_int
    x.XGetAtomName.argtypes = [C.c_void_p, C.c_ulong]; x.XGetAtomName.restype = C.c_void_p
    xt.XRecordQueryVersion.argtypes = [C.c_void_p, C.POINTER(C.c_int), C.POINTER(C.c_int)]
    xt.XRecordAllocRange.restype = C.POINTER(RecordRange)
    xt.XRecordCreateContext.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_ulong), C.c_int,
                                      C.POINTER(C.POINTER(RecordRange)), C.c_int]
    xt.XRecordCreateContext.restype = C.c_ulong
    callback_type = C.CFUNCTYPE(None, C.c_void_p, C.POINTER(RecordData))
    xt.XRecordEnableContextAsync.argtypes = [C.c_void_p, C.c_ulong, callback_type, C.c_void_p]
    xt.XRecordProcessReplies.argtypes = [C.c_void_p]
    xt.XRecordFreeData.argtypes = [C.POINTER(RecordData)]
    xt.XRecordDisableContext.argtypes = [C.c_void_p, C.c_ulong]
    xt.XRecordFreeContext.argtypes = [C.c_void_p, C.c_ulong]
    control = x.XOpenDisplay(None)
    data_display = None
    context = 0
    if not control:
        raise RuntimeError('cannot connect to DISPLAY')

    def atom_name(atom):
        ptr = x.XGetAtomName(control, atom)
        if not ptr:
            return str(atom)
        try:
            return C.string_at(ptr).decode('utf-8', 'replace')
        finally:
            x.XFree(ptr)

    @callback_type
    def received(_, pointer):
        try:
            value = pointer.contents
            if value.category == 0:
                raw = C.string_at(value.data, min(value.length * 4, 65536))
                for offset in range(0, len(raw)-31, 32):
                    event = decode_client_message(raw[offset:offset+32], target, value.swapped)
                    if event:
                        event['message_type'] = atom_name(event['message_atom'])
                        if event['message_type'] == 'WM_PROTOCOLS':
                            event['protocol'] = atom_name(event['data32'][0])
                        print(json.dumps(event), flush=True)
        finally:
            xt.XRecordFreeData(pointer)

    try:
        major, minor = C.c_int(), C.c_int()
        if not xt.XRecordQueryVersion(control, C.byref(major), C.byref(minor)):
            raise RuntimeError('RECORD extension unavailable; owner-directed ClientMessages cannot be observed')
        ranges = xt.XRecordAllocRange()
        ranges.contents.delivered = Range8(33, 33)
        clients = (C.c_ulong * 1)(3)  # XRecordAllClients
        try:
            context = xt.XRecordCreateContext(control, 0, clients, 1, C.byref(ranges), 1)
        finally:
            x.XFree(ranges)
        if not context:
            raise RuntimeError('cannot create passive RECORD context')
        x.XSync(control, 0)
        data_display = x.XOpenDisplay(None)
        if not data_display or not xt.XRecordEnableContextAsync(data_display, context, received, None):
            raise RuntimeError('cannot start passive RECORD observer')
        print('Passive RECORD ClientMessage observer ready', flush=True)
        while True:
            ready, _, _ = __import__('select').select([x.XConnectionNumber(data_display)], [], [], .25)
            if ready:
                xt.XRecordProcessReplies(data_display)
    finally:
        if context:
            xt.XRecordDisableContext(control, context)
            xt.XRecordFreeContext(control, context)
            x.XFlush(control)
        if data_display:
            x.XCloseDisplay(data_display)
        x.XCloseDisplay(control)


def capture(duration=30):
    global COLLECTOR_CONNECTION
    connection, connection_note = desktop_connection()
    root = Path.home() / '.cache' / 'omd-focus-lock'
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    st = root.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
        raise ValueError('capture directory must be a private owned directory (mode 0700), not a symlink')
    stamp = DT.datetime.now(DT.timezone.utc).strftime('%Y%m%dT%H%M%S.%fZ')
    log = Log(root / ('focus-lock-{}-{}.log'.format(stamp, uuid.uuid4().hex[:6])))
    previous_connection = COLLECTOR_CONNECTION
    COLLECTOR_CONNECTION = connection
    started = DT.datetime.now(DT.timezone.utc)
    deadline = time.monotonic() + duration
    observers = []
    sel = selectors.DefaultSelector()
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=4)
    futures = []
    pending_lines = {}
    partial = False
    try:
        log.write('capture', 'Read-only observations; GDB briefly pauses each verified viewer to attach/detach.\n'
                  'No viewer termination, input injection, settings/defaults changes, or credential-store reads.\n'
                  'Redaction is best effort outside the conservative environment allowlist; review before sharing.')
        log.write('desktop connection (paths only; cookie contents never logged)', json.dumps(connection_note, indent=2))
        try:
            policy = (PROC/'sys/kernel/yama/ptrace_scope').read_text().strip()
        except OSError:
            policy = 'unavailable'
        log.write('kernel.yama.ptrace_scope', policy + '; policy is observed, never changed.')
        focus, target_note = capture_target()
        log.write('initial focus / capture target', json.dumps(target_note, indent=2))
        if not target_note['target_is_viewer']:
            log.write('*** WARNING: TARGET IS NOT MARKDOWNVIEWER ***',
                      'The lock may not be active, or a terminal took focus. Continuing capture and viewer discovery.')
        if target_note['active_window'] != target_note['input_focus']:
            log.write('focus disagreement', 'Active window and input focus differ; a viewer candidate is preferred.')
        if focus and focus > 1:
            log.write('initial target window properties', command(['xprop', '-id', hex(focus)]))
        input_focus = target_note['input_focus']
        if input_focus and input_focus > 1 and input_focus != focus:
            log.write('initial input-focus window properties', command(['xprop', '-id', hex(input_focus)]))
        specs = [('active-window spy', ['xprop', '-root', '-spy', '_NET_ACTIVE_WINDOW'])]
        if focus and focus > 1:
            specs += [('target-window xev', ['xev', '-id', hex(focus), '-event', 'focus', '-event', 'property']),
                      ('target-window ClientMessages', [sys.executable, '-I', '-B',
                          str(Path(__file__).resolve()), '--record-window', str(focus)])]
        else:
            log.write('observation gap', 'No ordinary focused X window; xev/ClientMessage observers not started.')
        for label, args in specs:
            try:
                p = subprocess.Popen(['stdbuf', '-oL', *args], stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=tool_environment(),
                    start_new_session=True)
                observers.append(p)
                sel.register(p.stdout, selectors.EVENT_READ, label)
            except OSError as ex:
                log.write(label, '[unavailable: {}]'.format(ex))
        viewers = discover_viewers(deadline)
        log.write('viewer discovery', json.dumps(viewers, indent=2) + '\n'
                  '_NET_WM_PID is client-supplied; UID, executable and start identity are checked.\n'
                  'No process-name search; processes without a matching managed X window are not discovered.')
        for pid, record in viewers.items():
            futures.append(pool.submit(snapshot, pid, record, log))
        next_sample = 0
        print('Capturing for about {} seconds. Click another window now.'.format(duration), file=sys.stderr)
        while time.monotonic() < deadline:
            if time.monotonic() >= next_sample:
                log.write('focus sample', command(['xprop', '-root', '_NET_ACTIVE_WINDOW'], .5) +
                          '\nX input focus: ' + command(['xdotool', 'getwindowfocus', '-f'], .5) +
                          '\nPointer (observation only): ' + command(['xdotool', 'getmouselocation', '--shell'], .5))
                next_sample = time.monotonic() + 1
            for key, _ in sel.select(.1):
                chunk = os.read(key.fd, 8192)
                if chunk:
                    buffered = pending_lines.get(key.data, b'') + chunk
                    lines = buffered.split(b'\n')
                    pending_lines[key.data] = lines.pop()
                    if lines:
                        log.write(key.data, b'\n'.join(lines).decode('utf-8', 'replace'))
                    if len(pending_lines[key.data]) > MAX_COMMAND:
                        pending_lines[key.data] = b'[oversized observer line omitted]'
                else:
                    sel.unregister(key.fileobj)
        log.write('final focused window', str(focused_window()))
    except KeyboardInterrupt:
        partial = True
        log.write('capture interrupted', 'Partial evidence retained.')
    except Exception as ex:
        partial = True
        log.write('capture incomplete', '{}: {}'.format(type(ex).__name__, ex))
    finally:
        for p in observers:
            try:
                stop_collector(p)
            except subprocess.SubprocessError as ex:
                log.write('collector cleanup error', ex)
            if p.stdout:
                p.stdout.close()
        sel.close()
        for label, tail in pending_lines.items():
            if tail:
                log.write(label, tail.decode('utf-8', 'replace'))
        pool.shutdown(wait=True, cancel_futures=True)
        for f in futures:
            try:
                f.result()
            except concurrent.futures.CancelledError:
                log.write('backtrace gap', 'Queued backtrace cancelled at deadline.')
            except Exception as ex:
                log.write('backtrace gap', ex)
        ended = DT.datetime.now(DT.timezone.utc)
        excerpt = command(['journalctl', '--user', '--no-pager', '--output=short-iso',
            '--since', (started-DT.timedelta(seconds=60)).strftime('%Y-%m-%d %H:%M:%S UTC'),
            '--until', ended.strftime('%Y-%m-%d %H:%M:%S UTC'),
            '--lines=300'], 3)
        log.write('user journal (bounded excerpt)', excerpt)
        log.write('partial capture ended' if partial else 'complete',
                  'No application-close, input-injection or defaults/settings-change command was issued.')
        log.close()
        COLLECTOR_CONNECTION = previous_connection
    return log.path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--duration', type=float, default=30, help='observation seconds (1-60; default 30)')
    parser.add_argument('--record-window', type=int, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.record_window is not None:
        try:
            record_messages(args.record_window)
        except KeyboardInterrupt:
            pass
        except (OSError, RuntimeError) as ex:
            print('[ClientMessage capture unavailable: {}]'.format(ex), flush=True)
        return
    if not 1 <= args.duration <= 60:
        parser.error('--duration must be between 1 and 60')
    try:
        path = capture(args.duration)
    except (ValueError, OSError, TimeoutError, subprocess.SubprocessError) as ex:
        parser.exit(1, '{}\n'.format(ex))
    print(path)


if __name__ == '__main__':
    main()
