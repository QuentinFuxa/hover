"""render.py DIR SCALE PASSES [FROM TO STEP]: the octopus alone, one file per image. Only what changed since the last time is drawn."""
import sys, os, numpy as np, draw, zlib
from PIL import Image
from PIL.PngImagePlugin import PngInfo
RATE, LAST = 1, 900
def pose(f):
    """All that shapes image `f`: at the start, the middle and the end of its shutter."""
    out=[]
    for u in (0,.5,1):
        q=draw.state((f*RATE+u*RATE*.5)*draw.SUB); un=draw.R0
        out+=[q['P']/un,[q['s'],q['roll'],q['yaw'],q['flat']],q['head'],q['curves'].ravel(),q['keys'],q['press'],draw.track(f*RATE/60,draw.LOOKS),[draw.lids(f*RATE/60+u/120),sum(p<f*RATE/60+u/120<z for p,z in draw.HAPPY)]]
    return np.concatenate([np.ravel(x) for x in out]).astype('f4')
def main(d,sc,ps,a=0,b=LAST,st=1,adopt=False):
    os.makedirs(d,exist_ok=True); book=f'{d}/poses.npz'; look=zlib.crc32(draw.shader.SRC.encode())
    old=dict(np.load(book)) if os.path.exists(book) else {}
    if old and int(old['look'])!=look: print('the gel has changed: everything is drawn again'); old={}
    n=len(pose(0)); P=old.get('poses',np.full((LAST,n),np.nan,'f4')); done=0
    if P.shape!=(LAST,n): P=np.full((LAST,n),np.nan,'f4')
    def keep(): np.savez(book+'.tmp.npz',poses=P,look=look); os.replace(book+'.tmp.npz',book)
    todo=[f for f in range(a,b,st) if not os.path.exists(f'{d}/{f:04d}.png') or not np.nanmax(np.abs(P[f]-pose(f)),initial=0)<.004 or np.isnan(P[f]).any()]
    if adopt: todo=[]; P[a:b:st]=[pose(f) for f in range(a,b,st)]
    print(f'{d}: {len(todo)} images to draw, {len(range(a,b,st))-len(todo)} kept',flush=True)
    for f in todo:
        r=draw.octo(f*RATE,ps,sc); p=f'{d}/{f:04d}.png'
        a_,lo=(np.zeros((8,8,4)),(0,0)) if r is None else r
        im=Image.fromarray((np.clip(np.dstack([a_[...,:3]/np.maximum(a_[...,3:],1e-4),a_[...,3]]),0,1)*255+.5).astype('u1'))
        i=PngInfo(); i.add_text('at',f'{int(lo[0])} {int(lo[1])} {sc}'); im.save(p+'.tmp','PNG',pnginfo=i); os.replace(p+'.tmp',p); P[f]=pose(f); done+=1
        if done%20==0: keep(); print(f'{done} of {len(todo)}',flush=True)
    keep()
if __name__=='__main__': main(sys.argv[1],float(sys.argv[2]),int(sys.argv[3]),*[int(x) for x in sys.argv[4:7] if x!='adopt'],adopt='adopt' in sys.argv)
