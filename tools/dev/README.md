# Developer tools

Scripts for checking MarkdownViewer by eye without touching your desktop,
and for keeping mixed line endings intact. All UI scripts share a work
directory, `$OMD_UI_WORK` (default `/tmp/omd-ui`), holding the display
number, private GNUstep defaults, screenshots and the app's log.

## A private GNOME display

```sh
tools/dev/ui-session.sh            # Xvfb + GNOME Shell (X11) on :120 or the next free display
tools/dev/ui-launch.sh doc.md      # the in-tree build, replacing the copy it started before
tools/dev/ui-shot.sh name          # -> $OMD_UI_WORK/shots/name.png (whole 1600x1000 screen)
tools/dev/ui-dark.sh on|off        # colour scheme for the next launch
tools/dev/ui-stop.sh               # stops the app and the session
```

Drive it with `xdotool` (`export DISPLAY=$(cat $OMD_UI_WORK/display)`).

- GNUstep ignores `$HOME` for its defaults, so the app runs with
  `GNUSTEP_CONFIG_FILE=$OMD_UI_WORK/gnustep/GNUstep.conf`, a copy of
  `/etc/GNUstep/GNUstep.conf` (mode 600: GNUstep ignores a writable one)
  whose defaults directory is `$OMD_UI_WORK/gnustep/Defaults`. That starts
  with a copy of your global domain (theme, header bar via
  `GSX11HandlesWindowDecorations NO`, `NSWindows95InterfaceStyle`) and a
  fresh MarkdownViewer domain; your own settings are never read or written.
- The conf also gives the app its own user Library
  (`$OMD_UI_WORK/gnustep/Library`), so the recovery snapshot of an unsaved
  document lands there, not in `~/GNUstep/Library/ApplicationSupport`, where
  your own MarkdownViewer would offer it back. Only Themes, Fonts, Bundles
  and Services are linked in from the real Library. A session started before
  this gets the new conf on its next `ui-session.sh`.
  Read them with `GNUSTEP_CONFIG_FILE=$OMD_UI_WORK/gnustep/GNUstep.conf
  defaults read MarkdownViewer`. Your installed themes are still used.
- The app runs on the private session's D-Bus (its address is in
  `$OMD_UI_WORK/gsession/bus`), so the portals it reaches, such as the file
  chooser behind open and save panels, are the private session's and show
  their dialogs on the private display, never on your desktop.
  `ui-launch.sh` refuses to start without it; restart the session if it
  predates this.
- The app runs with its own temporary directory (`TEMP`, a short
  `/tmp/omdui.*` directory named in `$OMD_UI_WORK/apptmp`), which holds the
  port names GNUstep apps find each other by. GNUstep hands
  a second launch's files to the copy already running, so without it a
  MarkdownViewer started on your desktop would open its document in the
  private copy, out of sight.
- The scripts stop only the MarkdownViewer they started (its process ID is
  in `$OMD_UI_WORK/app.pid`, checked against the private display). Never
  stop the app with `pkill -x MarkdownViewer` or `kill` by name: that also
  closes a copy the user has open on the desktop, unsaved work included.
- Extra app arguments override defaults for one launch, for example
  `ui-launch.sh doc.md -GnomeThemeHeaderBarToolbar NO`.
- The Adwaita theme reads the colour scheme only at launch: run `ui-dark.sh`
  and launch again.
- **The first synthetic click after a launch is often lost**, and a lost
  press can leave a control waiting for a release that never comes. Make the
  first click a harmless one (the Read button in the header bar, about
  x=1209 y=110 when maximised) before clicking anything that matters. If a
  menu or button seems dead, relaunch and warm up first.
- Menus open on click and stay open (`xdotool click 1`, then click an item).
  The context menu on rendered objects and tables needs the right button
  held: `mousedown 3`, screenshot, move, `mouseup 3`.
- The clipboard works through `xclip -selection clipboard -o -t UTF8_STRING`
  once the app has copied something.
- Never stop things with `pkill -f <pattern>`: the pattern can match your own
  shell's command line.
- The private session has no input method. GNOME Shell starts `ibus-daemon
  --xim` itself, and with each app launch talking to it over XIM it grew to
  gigabytes (#143), so `ui-session.sh` puts a do-nothing `ibus-daemon` first
  on the session's PATH. The app logs "Unable to initialize XIM, using
  standard keyboard events" and typing works as usual. `ui-stop.sh` also
  stops any `ibus-*` with the session's runtime directory; your desktop's
  ibus is never touched.

## Capture a real desktop focus lock (#404)

This is the exception to the private-display scripts above. **When it locks,
Dan tells objcmarkdown-lead or markdown-viewer-linux; an agent session on the
laptop runs the command in the background while Dan keeps clicking other
windows.** The collector does not need a terminal that can receive keystrokes.
It must not be run on the real desktop until Dan reports the lock and asks for
that capture. The secondary path is Dan running it himself, only if a terminal
still takes keystrokes. Do not use `ui-session.sh` or `ui-launch.sh`: those would
observe a different session. No reproduction, input injection, app launch or
recovery action is performed.

```sh
tools/dev/capture-focus-lock.sh
```

Click another window while it observes for about 30 seconds. It prints one file
path at the end, under `~/.cache/omd-focus-lock/`, with a UTC timestamp and unique
suffix. The directory must be owned/private (0700); each log is created exclusively
with mode 0600, refusing symlinks. No raw intermediate logs are written. The final
journal/backtrace collection can add a few seconds. `--duration 10` shortens the
observation window; `--help` does not contact a display.

For a background agent with no display environment, DISPLAY defaults to `:0`.
If XAUTHORITY is missing, the newest owned regular `.mutter-Xwaylandauth.*` in
XDG_RUNTIME_DIR is selected (runtime fallback: `/run/user/<uid>`). Only file
metadata is inspected; cookie contents are not logged. Explicit values are
preserved, and the log records which display/auth paths and discovery sources
were used. This is a discovery heuristic, not proof that the pair belongs to the
intended desktop; connection errors are retained without changing anything.
The target is selected from active/input focus, preferring a MarkdownViewer
WM_CLASS candidate. If neither is a viewer, a prominent warning is written and
capture continues: the lock may have ended or a terminal may have taken focus.

The log contains initial and sampled `_NET_ACTIVE_WINDOW`/X input focus and
pointer location,
properties of the initial target and input-focus windows, a root `xprop -spy` stream, and
`xev -id ... -event focus -event property` for that original window. It continues
watching that window even if focus changes. A separate **passive X RECORD**
observer captures ClientMessages delivered to it, including `WM_TAKE_FOCUS`.
`xev -id` alone cannot reliably see messages sent directly to the owning client.
If RECORD or its library is unavailable, the log explicitly records that gap;
the script does not enable extensions or change server settings.

Viewer processes are discovered from managed X windows' exact `WM_CLASS` and
`_NET_WM_PID`, never `pgrep`/process-name searches. A same-user executable identity
and process start time are checked before collecting `/proc` command line and
environment or attaching GDB. `_NET_WM_PID` is client-supplied, not independent
server PID proof. A process without a matching managed X window cannot be found
this way. Every discovered process gets a bounded all-thread backtrace attempt;
permissions failures, exit/reuse races and unavailable tools are recorded.

There are **no viewer kills, focus changes, defaults writes or settings changes**.
GDB's requested read-only backtrace does briefly pause the verified viewer while
attaching; it then detaches. This pause can affect timing. It uses no inferior
calls, breakpoints, continuation,
user init files, auto-loaded scripts or network symbol lookup. At deadlines the
script interrupts only the collector subprocesses it created, not window PIDs.
GDB attach requires `kernel.yama.ptrace_scope` and other permissions to allow
same-user attachment (for example scope 0, or an existing ptrace exception).
The current policy is recorded; a refused attach is labelled **GDB ATTACH
REFUSED**, and other evidence collection continues. The script never changes
this policy or escalates privileges. No sudo, installs or automatic upload are
attempted.

Environment values outside an explicit diagnostic allowlist are redacted before
writing, including AIManager/token/auth/keyring-related values. Command lines,
backtraces and the bounded user-journal excerpt also receive best-effort secret
redaction. These sources can contain private filenames or unrecognized secrets:
**review the log before sharing; do not attach it directly to a public issue**.
Credential files, keyrings and Secret Service stores are never opened.

Requires Python 3, `xprop`, `xev`, `xdotool`, `xwininfo`, `stdbuf`, `gdb` and
`journalctl`; ClientMessage capture additionally uses libX11/libXtst and the
server's RECORD extension. Missing facilities produce diagnostic gaps. The entry
script uses `capture-focus-lock.py` beside it, so keep both files together.

Run its desktop-free fixture tests with:

```sh
python3 tools/dev/test-capture-focus-lock.py
python3 tools/dev/test-capture-focus-record.py  # optional authenticated private Xvfb integration
```

## Mixed line endings

`ObjcMarkdown/OMMarkdownRenderer.m`, `ObjcMarkdownTests/OMMarkdownRendererTests.m`,
some GNUmakefiles and `AGENTS.md` mix CRLF and LF line by line. The Edit
tool and most scripts rewrite the whole file with one ending.

```sh
tools/dev/restore-eol.py ObjcMarkdown/OMMarkdownRenderer.m
git diff --stat                        # should now equal:
git diff HEAD --ignore-cr-at-eol --stat
```
