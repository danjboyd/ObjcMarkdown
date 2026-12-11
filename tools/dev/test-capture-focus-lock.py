"""No desktop, real process environment, journal or debugger access in these tests."""
import importlib.util
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('capture', Path(__file__).with_name('capture-focus-lock.py'))
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)


class CaptureTests(unittest.TestCase):
    def test_environment_is_conservative(self):
        data = b'DISPLAY=:99\0GNUSTEP_CONFIG_FILE=/private/config\0SECRET=hidden\0AIMGR_CLIENT_TOKEN=hidden\0CUSTOM=hidden\0XDG_ACTIVATION_TOKEN=hidden\0'
        result = c.redact_environment(data)
        self.assertEqual(result['DISPLAY'], ':99')
        self.assertEqual(result['GNUSTEP_CONFIG_FILE'], '/private/config')
        self.assertNotIn('hidden', json.dumps(result))
        self.assertEqual(result['CUSTOM'], '<redacted>')

    def test_agent_connection_discovers_newest_owned_regular_auth(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            old = root/'.mutter-Xwaylandauth.old'; old.write_text('cookie-not-to-be-read')
            new = root/'.mutter-Xwaylandauth.new'; new.write_text('cookie-not-to-be-read')
            os.utime(old,ns=(1,1));os.utime(new,ns=(2,2))
            (root/'.mutter-Xwaylandauth.link').symlink_to(new)
            with patch.object(c.Path, 'read_text', side_effect=AssertionError('cookie content read')):
                values, note = c.desktop_connection({'XDG_RUNTIME_DIR':str(root)})
            self.assertEqual(values['DISPLAY'], ':0')
            self.assertEqual(values['XAUTHORITY'], str(new))
            self.assertNotIn('cookie-not-to-be-read', json.dumps(note))

    def test_explicit_connection_is_preserved(self):
        values, note = c.desktop_connection({'DISPLAY':':7','XAUTHORITY':'/fixture/auth'})
        self.assertEqual(values['DISPLAY'], ':7')
        self.assertEqual(values['XAUTHORITY'], '/fixture/auth')
        self.assertEqual(note['auth_source'], 'environment')

    def test_missing_auth_does_not_guess_another_users_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp);(root/'.mutter-Xwaylandauth.other').write_text('not-read')
            with patch.object(c.os, 'getuid', return_value=os.getuid()+1):
                values, _ = c.desktop_connection({'XDG_RUNTIME_DIR':str(root)})
            self.assertEqual(values['XAUTHORITY'], '/dev/null')

    def test_target_prefers_viewer_from_active_and_input_focus(self):
        def tool(args, seconds=2):
            if '-root' in args:return '_NET_ACTIVE_WINDOW(WINDOW): window id # 0x100'
            return 'WM_CLASS(STRING) = "{}", "{}"'.format(
                *(['MarkdownViewer']*2 if args[2]=='0x100' else ['Terminal']*2))
        with patch.object(c, 'command', side_effect=tool), patch.object(c, 'focused_window', return_value=0x200):
            target, note = c.capture_target()
        self.assertEqual(target,0x100)
        self.assertTrue(note['target_is_viewer'])
        self.assertEqual(note['input_focus'],0x200)

    def test_nonviewer_focus_warns_and_still_saves_capture(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp); tools=root/'bin';tools.mkdir();fake=tools/'fake.py'
            fake.write_text(FAKE_TOOLS);fake.chmod(0o700)
            for name in ['stdbuf','xprop','xev']:(tools/name).symlink_to(fake)
            target=dict(input_focus=256,active_window=256,target=256,wm_class=['Terminal'],target_is_viewer=False)
            env={'PATH':str(tools)+':/usr/bin:/bin','DISPLAY':':fixture'}
            with patch.object(c.Path, 'home', return_value=root), \
                 patch.object(c, 'desktop_connection', return_value=(env,{'source':'fixture'})), \
                 patch.object(c, 'capture_target', return_value=(256,target)), \
                 patch.object(c, 'discover_viewers', return_value={}), \
                 patch.object(c, 'command', return_value='fixture'), \
                 patch.object(c, 'tool_environment', return_value=env):
                path = c.capture(.2)
            text=path.read_text()
            self.assertIn('WARNING: TARGET IS NOT MARKDOWNVIEWER', text)
            self.assertIn('Continuing capture', text)
            self.assertIn('[',text)
            self.assertIn('complete',text)

    def test_commandline_redaction(self):
        args = ['viewer', '--password', 'hidden1', '--api-key=hidden2',
                'https://user:hidden3@example.invalid/a?token=hidden4',
                'Bearer hidden5', 'ghp_abcdefghijklmnopqrstuv']
        output = json.dumps(c.redact_argv(args))
        for secret in ['hidden1', 'hidden2', 'hidden3', 'hidden4', 'hidden5', 'ghp_abcdefghijklmnopqrstuv']:
            self.assertNotIn(secret, output)

    def test_private_key_and_assignments(self):
        text = 'token="hidden words" API_KEY=hidden\n-----BEGIN PRIVATE KEY-----\nhiddenkey\n-----END PRIVATE KEY-----'
        self.assertNotIn('hidden', c.redact(text))
        self.assertNotIn('hiddenkey', c.redact('-----BEGIN PRIVATE KEY-----\nhiddenkey'))

    def test_bearer_header_redacts_token_after_scheme(self):
        self.assertNotIn('hiddenbearer', c.redact('Authorization: Bearer hiddenbearer'))

    def test_bounded_capture_with_only_fake_tools_and_fake_processes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            tools = root/'bin'; tools.mkdir()
            fake = tools/'fake.py'
            fake.write_text(FAKE_TOOLS)
            for name in ['xprop','xdotool','xev','gdb','journalctl','stdbuf']:
                p = tools/name
                p.symlink_to(fake)
            fake.chmod(0o700)
            proc = root/'proc'; proc.mkdir()
            for pid in (111,222):
                p = proc/str(pid); p.mkdir()
                fields = ['S'] + ['0']*21; fields[19] = str(pid)+'start'
                (p/'stat').write_text(str(pid)+' (MarkdownViewer) '+' '.join(fields))
                (p/'exe').symlink_to('/fixture/MarkdownViewer.bin')
                (p/'cmdline').write_bytes(b'MarkdownViewer.bin\0--token\0fixture-secret\0file.md\0')
                (p/'environ').write_bytes(b'DISPLAY=:fixture\0PASSWORD=fixture-secret\0UNKNOWN=fixture-secret\0')
            with patch.object(c, 'PROC', proc), patch.object(c.Path, 'home', return_value=root), \
                 patch.dict(os.environ, {'PATH':str(tools)+':/usr/bin:/bin', 'DISPLAY':':fixture', 'XAUTHORITY':str(root/'unused-auth')}):
                path = c.capture(1)
            text = path.read_text()
            self.assertNotIn('fixture-secret', text)
            for section in ['initial focus','target window properties','active-window spy',
                            'target-window xev','ClientMessages','viewer 111','viewer 222',
                            'all-thread backtrace','user journal','complete']:
                self.assertIn(section, text)
            self.assertEqual(len(list(path.parent.iterdir())), 1)
            self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_client_message_filter_and_byte_order(self):
        native = '<' if sys.byteorder == 'little' else '>'
        other = '>' if native == '<' else '<'
        for endian, swapped in [(native, False), (other, True)]:
            data = struct.pack(endian+'BBHII5I', 33|128, 32, 1, 99, 7, 8, 9, 10, 11, 12)
            event = c.decode_client_message(data, 99, swapped)
            self.assertEqual(event['data32'], [8,9,10,11,12])
            self.assertIsNone(c.decode_client_message(data, 100, swapped))
        self.assertIsNone(c.decode_client_message(b'x', 99))

    def test_window_pid_discovery_ignores_name_in_title_and_wrong_exe(self):
        def tool(args, seconds=2):
            if args[1] == '-root':
                return '_NET_CLIENT_LIST(WINDOW): window id # 0x10, 0x20, 0x30'
            win = args[2]
            return {'0x10':'WM_CLASS(STRING) = "MarkdownViewer", "MarkdownViewer"\n_NET_WM_PID(CARDINAL) = 42',
                    '0x20':'WM_CLASS(STRING) = "terminal", "Terminal"\n_NET_WM_PID(CARDINAL) = 43',
                    '0x30':'WM_CLASS(STRING) = "MarkdownViewer", "MarkdownViewer"\n_NET_WM_PID(CARDINAL) = 44'}[win]
        def ident(pid):
            return (os.getuid(), '123', '/package/MarkdownViewer.bin' if pid==42 else '/usr/bin/other')
        with patch.object(c, 'command', side_effect=tool), patch.object(c, 'identity', side_effect=ident):
            self.assertEqual(set(c.discover_viewers()), {42})

    def test_reused_pid_never_reaches_debugger(self):
        with patch.object(c, 'identity', return_value=(os.getuid(),'changed','/pkg/MarkdownViewer.bin')), \
             patch.object(c, 'command') as tool:
            class Sink:
                def write(self, *args): pass
            c.snapshot(42, {'identity':(os.getuid(),'old','/pkg/MarkdownViewer.bin'), 'windows':['0x10']}, Sink())
            tool.assert_not_called()

    def test_ptrace_denial_is_plain_and_never_changes_policy(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); p=root/'42';p.mkdir()
            (p/'cmdline').write_bytes(b'MarkdownViewer.bin\0')
            (p/'environ').write_bytes(b'DISPLAY=:fixture\0')
            lines=[]
            class Sink:
                def write(self,*args):lines.append(' '.join(map(str,args)))
            ident=(os.getuid(),'start','/fixture/MarkdownViewer.bin')
            with patch.object(c,'PROC',root),patch.object(c,'identity',return_value=ident), \
                 patch.object(c,'command',return_value='ptrace: Operation not permitted.') as tool:
                c.snapshot(42,{'identity':ident,'windows':['0x100']},Sink())
            self.assertIn('GDB ATTACH REFUSED',' '.join(lines))
            self.assertIn('no escalation or policy change',' '.join(lines))
            self.assertEqual(tool.call_count,1)
            self.assertEqual(tool.call_args[0][0][0],'gdb')

    def test_all_tool_output_is_redacted_before_disk_and_file_private(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)/'capture.log'
            log = c.Log(p)
            log.write('test', 'password=hidden')
            log.close()
            self.assertNotIn('hidden', p.read_text())
            self.assertEqual(p.stat().st_mode & 0o777, 0o600)

    def test_log_does_not_follow_symlink(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp);(p/'target').write_text('unchanged');(p/'capture').symlink_to(p/'target')
            with self.assertRaises(FileExistsError): c.Log(p/'capture')
            self.assertEqual((p/'target').read_text(), 'unchanged')

    def test_collector_timeout_interrupts_only_its_child(self):
        text = c.command([sys.executable, '-c',
            'import signal,time,sys; signal.signal(signal.SIGINT, lambda *_:sys.exit(0)); '
            'print("ready",flush=True); time.sleep(20)'], .15)
        self.assertIn('ready', text)
        self.assertIn('interrupted at deadline', text)
        self.assertIn('collector exit 0', text)

    def test_real_desktop_not_needed_for_help(self):
        import subprocess
        q = subprocess.run(['bash', str(Path(__file__).with_name('capture-focus-lock.sh')), '--help'],
                           capture_output=True, text=True, timeout=3,
                           env={'PATH':'/usr/bin:/bin'})
        self.assertEqual(q.returncode, 0)
        self.assertIn('--duration', q.stdout)


FAKE_TOOLS = r'''#!/usr/bin/python3
import os,sys,time,signal
name=os.path.basename(sys.argv[0]);a=sys.argv[1:]
signal.signal(signal.SIGINT,lambda *_:sys.exit(0))
if name=='stdbuf':
 a=a[1:]
 if '--record-window' in a:
  print('fixture passive ClientMessage WM_TAKE_FOCUS',flush=True);time.sleep(10)
 else:os.execvp(a[0],a)
elif name=='xprop':
 if '-spy' in a:print('_NET_ACTIVE_WINDOW(WINDOW): window id # 0x100',flush=True);time.sleep(10)
 elif '_NET_CLIENT_LIST' in a:print('_NET_CLIENT_LIST(WINDOW): window id # 0x100, 0x200')
 elif '-root' in a:print('_NET_ACTIVE_WINDOW(WINDOW): window id # 0x100')
 else:
  pid=111 if a[a.index('-id')+1]=='0x100' else 222
  print('WM_CLASS(STRING) = "MarkdownViewer", "MarkdownViewer"')
  print('_NET_WM_PID(CARDINAL) = '+str(pid))
elif name=='xdotool':print('256')
elif name=='xev':print('FocusOut PropertyNotify ClientMessage',flush=True);time.sleep(10)
elif name=='gdb':print('all threads bt PASSWORD=fixture-secret')
elif name=='journalctl':print('journal Authorization: Bearer fixture-secret')
'''


if __name__ == '__main__':
    unittest.main()
