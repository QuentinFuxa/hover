import sys,subprocess,os,shutil; ts=sys.argv[1:]; sys.argv=['x']; import draw
from PIL import Image; from PIL.PngImagePlugin import PngInfo; import numpy as np
for d in('o1','s1'): shutil.rmtree(d,1); os.makedirs(d)
vis=lambda t: t<5.1 or 8<t<11.1 or 20.25<t<22.2 or t>30.7
for t in ts:
    f=round(float(t)*30)
    if not vis(f/30): continue
    a,lo=draw.octo(2*f,2,.45,shutter=1.); i=PngInfo(); i.add_text('at',f'{int(lo[0])} {int(lo[1])} 0.45')
    Image.fromarray((np.clip(np.dstack([a[...,:3]/np.maximum(a[...,3:],1e-4),a[...,3]]),0,1)*255+.5).astype('u1')).save(f'o1/{f:04d}.png',pnginfo=i)
subprocess.run(['node','shoot.js','o1','s1',*ts],env={**os.environ,'NODE_PATH':subprocess.check_output(['npm','root','-g'],text=True).strip()}); subprocess.run([sys.executable,'tile.py','s1','4','760'])
