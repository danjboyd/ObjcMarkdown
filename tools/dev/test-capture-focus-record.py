"""Optional real RECORD test: private authenticated Xvfb, no desktop/viewer access."""
import ctypes as C
import importlib.util
import json
import os
from pathlib import Path
import secrets
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

spec = importlib.util.spec_from_file_location('capture', Path(__file__).with_name('capture-focus-lock.py'))
c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)


class MessageData(C.Union):
    _fields_ = [('longs', C.c_long*5), ('bytes', C.c_char*20)]


class Message(C.Structure):
    _fields_ = [('type',C.c_int), ('serial',C.c_ulong), ('send',C.c_int),
                ('display',C.c_void_p), ('window',C.c_ulong), ('atom',C.c_ulong),
                ('format',C.c_int), ('data',MessageData)]


class Event(C.Union):
    _fields_ = [('message', Message), ('pad', C.c_long*24)]


@unittest.skipUnless(shutil.which('Xvfb') and shutil.which('xauth'), 'needs Xvfb/xauth')
class RecordIntegration(unittest.TestCase):
    def test_owner_directed_message_is_observed(self):
        with tempfile.TemporaryDirectory(prefix='omd-record-test-') as tmp:
            root = Path(tmp); auth = root/'auth'
            env = {'PATH':'/usr/bin:/bin','LANG':'C.UTF-8','XAUTHORITY':str(auth)}
            cookie = secrets.token_hex(16)
            q = subprocess.run(['xauth','-f',str(auth),'add',':0','MIT-MAGIC-COOKIE-1',cookie],
                               env=env,capture_output=True,timeout=3)
            self.assertEqual(q.returncode,0)
            rd, wr = os.pipe()
            server = subprocess.Popen(['Xvfb','-displayfd',str(wr),'-screen','0','320x200x24',
                '-nolisten','tcp','-auth',str(auth)],env=env,pass_fds=(wr,),
                stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            os.close(wr)
            observer = None; display = None
            try:
                self.assertTrue(select.select([rd],[],[],5)[0], 'private server readiness timed out')
                number = os.read(rd,64).decode().strip(); self.assertTrue(number.isdigit())
                env['DISPLAY'] = ':'+number
                q=subprocess.run(['xauth','-f',str(auth),'add',env['DISPLAY'],'MIT-MAGIC-COOKIE-1',cookie],env=env,capture_output=True,timeout=3)
                self.assertEqual(q.returncode,0)
                # This connection is only to the newly created private server.
                x = C.CDLL('libX11.so.6')
                x.XOpenDisplay.argtypes=[C.c_char_p];x.XOpenDisplay.restype=C.c_void_p
                x.XDefaultRootWindow.argtypes=[C.c_void_p];x.XDefaultRootWindow.restype=C.c_ulong
                x.XCreateSimpleWindow.argtypes=[C.c_void_p,C.c_ulong,C.c_int,C.c_int,C.c_uint,C.c_uint,C.c_uint,C.c_ulong,C.c_ulong]
                x.XCreateSimpleWindow.restype=C.c_ulong
                x.XInternAtom.argtypes=[C.c_void_p,C.c_char_p,C.c_int];x.XInternAtom.restype=C.c_ulong
                x.XSendEvent.argtypes=[C.c_void_p,C.c_ulong,C.c_int,C.c_long,C.POINTER(Event)]
                x.XSync.argtypes=[C.c_void_p,C.c_int];x.XCloseDisplay.argtypes=[C.c_void_p]
                # Supply only this fixture's fresh auth file, never a desktop cookie.
                old_auth=os.environ.get('XAUTHORITY');os.environ['XAUTHORITY']=str(auth)
                try:display=x.XOpenDisplay(env['DISPLAY'].encode())
                finally:
                    if old_auth is None:os.environ.pop('XAUTHORITY',None)
                    else:os.environ['XAUTHORITY']=old_auth
                self.assertTrue(display)
                win=x.XCreateSimpleWindow(display,x.XDefaultRootWindow(display),0,0,20,20,0,0,0)
                x.XSync(display,0)
                observer=subprocess.Popen([sys.executable,'-I','-B',str(Path(__file__).with_name('capture-focus-lock.py')),
                    '--record-window',str(win)],env=env,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,text=True)
                self.assertTrue(select.select([observer.stdout],[],[],5)[0], 'RECORD readiness timed out')
                ready=observer.stdout.readline();self.assertIn('observer ready',ready)
                event=Event();m=event.message;m.type=33;m.display=display;m.window=win
                m.atom=x.XInternAtom(display,b'WM_PROTOCOLS',0);m.format=32
                m.data.longs[0]=x.XInternAtom(display,b'WM_TAKE_FOCUS',0);m.data.longs[1]=123
                self.assertTrue(x.XSendEvent(display,win,0,0,C.byref(event)));x.XSync(display,0)
                self.assertTrue(select.select([observer.stdout],[],[],5)[0], 'owner-directed event not observed')
                observed=json.loads(observer.stdout.readline())
                self.assertEqual(observed['protocol'],'WM_TAKE_FOCUS')
                self.assertEqual(observed['window'],hex(win))
            finally:
                os.close(rd)
                if observer:
                    c.stop_collector(observer)
                    observer.stdout.close()
                if display:x.XCloseDisplay(display)
                # Only the fixture-created server, never a process-name lookup.
                server.terminate();server.wait(timeout=3)


if __name__=='__main__':unittest.main()
