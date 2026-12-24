#!/usr/bin/env python3
"""Keeps server.py running. If a fresh update does not start, puts the previous version back."""
import os, shutil, subprocess, sys, time, urllib.request
DIR = os.path.dirname(os.path.abspath(__file__))
MARK, BACK = os.path.join(DIR, 'update-pending'), os.path.join(DIR, 'previous')
PORT = os.environ.get('PCREMOTE_PORT', '8770')

def healthy(p):
    for _ in range(40):
        time.sleep(0.5)
        if p.poll() is not None: return False
        try:
            if urllib.request.urlopen(f'http://127.0.0.1:{PORT}/', timeout=2).status == 200: return True
        except OSError: pass
    return False

while True:
    p = subprocess.Popen([sys.executable, os.path.join(DIR, 'server.py')])
    if os.path.exists(MARK):
        if not healthy(p):
            p.kill(); p.wait()
            for f in os.listdir(BACK): shutil.copy2(os.path.join(BACK, f), DIR)
            os.replace(MARK, os.path.join(DIR, 'update-failed'))
            print('Update did not start, so the previous version is back.', flush=True)
            continue
        os.remove(MARK)
    p.wait()
    time.sleep(2)
