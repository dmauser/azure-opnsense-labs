"""Drive a Chrome window at 2x device scale and save lossless PNG screenshots.

Usage: python capture.py <work-folder> [--headless]      (needs: pip install playwright, and Chrome)

Runs cmd1.py, cmd2.py, ... from the work folder in order and writes what each prints to outN.txt.
Commands see ctx (the Playwright browser context), raw (folder for images) and time.
Create a file named "stop" in the work folder to close the window.
Keep the work folder outside the repo: its profile/ holds sign-ins. Delete it when you finish.
"""
import sys,time,os,io,traceback,contextlib
from playwright.sync_api import sync_playwright
d=sys.argv[1]; os.makedirs(d+'/raw',exist_ok=True); headless='--headless' in sys.argv
with sync_playwright() as p:
    ctx=p.chromium.launch_persistent_context(d+'/profile',channel='chrome',headless=headless,
        viewport={'width':1400,'height':860},device_scale_factor=2)
    env={'ctx':ctx,'raw':d+'/raw','time':time}
    n=1
    while not os.path.exists(d+'/stop'):
        f=f'{d}/cmd{n}.py'
        if os.path.exists(f):
            time.sleep(.1); b=io.StringIO()
            with contextlib.redirect_stdout(b):
                try: exec(open(f,encoding='utf8').read(),env)
                except Exception: traceback.print_exc(file=b)
            open(f'{d}/out{n}.tmp','w',encoding='utf8').write(b.getvalue()); os.replace(f'{d}/out{n}.tmp',f'{d}/out{n}.txt'); n+=1
        else:
            try: (ctx.pages or [ctx.new_page()])[0].wait_for_timeout(300)
            except Exception: time.sleep(.3)
    ctx.close()
