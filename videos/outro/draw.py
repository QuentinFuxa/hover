import sys, numpy as np, moderngl, shader
from motion import *
M=dict(np.load('motion.npz')); ctx=prog=vao=None; tg={}
PC,PS=np.cos(PITCH),np.sin(PITCH)
def gl():
    global ctx,prog,vao
    if ctx is None:
        ctx=moderngl.create_standalone_context(**({'backend':'egl'} if __import__('sys').platform.startswith('linux') else {}))
        prog=ctx.program(vertex_shader="#version 330\nin vec2 p; void main(){gl_Position=vec4(p,0,1);}",
            fragment_shader=shader.SRC.replace('u = ((gl_FragCoord.xy + vec2(rnd(), rnd()) - .5) / res * 2. - 1.) * 2.3704 * zoom + middle','u = (gl_FragCoord.xy + vec2(rnd(), rnd()) - .5) * zoom + corner').replace('uniform vec2 middle;','uniform vec2 middle, corner;'))
        vao=ctx.simple_vertex_array(prog,ctx.buffer(np.array([-1,-1,3,-1,-1,3],'f4').tobytes()),'p')
def put(n,v):
    if n in prog: prog[n]=v
def viewm(roll,yaw):
    cy,sy,cr,sr=np.cos(yaw),np.sin(yaw),np.cos(roll),np.sin(roll)
    Y=np.array([[cy,0,sy],[0,1,0],[-sy,0,cy]]); X=np.array([[1,0,0],[0,PC,-PS],[0,PS,PC]]); Z=np.array([[cr,-sr,0],[sr,cr,0],[0,0,1]])
    return Z@X@Y
def lin(c): c=np.array([int(c[i:i+2],16) for i in (0,2,4)])/255; return tuple(np.where(c>.04045,((c+.055)/1.055)**2.4,c/12.92))
den=None
def denoise(c):
    """The grain of few rays, taken out by Open Image Denoise, the denoiser of Blender."""
    import pyoidn
    return np.asarray(pyoidn.denoise(np.ascontiguousarray(c,'f4'),hdr=True))
def state(i):
    i=min(max(i,0),T-1); a=int(i); b=min(a+1,T-1); w=i-a
    return {k:M[k][a]*(1-w)+M[k][b]*w for k in ('P','s','roll','yaw','head','flat','curves','keys','press')}
def octo(fr,passes,scale=1.,shutter=.5,clean=True):
    """Image `fr`: colours times opacity, opacity, and where its corner goes (screen pixels times `scale`)."""
    gl(); st=[state(fr*SUB+(n+.5)/passes*SUB*shutter) for n in range(passes)]
    st=[q for q in st if q['s']>.02]
    if not st: return None
    lo,hi=np.full(2,1e9),np.full(2,-1e9)
    for q in st[::max(1,len(st)//3)]:
        un=q['s']*R0; Vm=viewm(q['roll'],q['yaw']); p=(q['curves'].reshape(-1,3)*[1,1,SQ])@Vm.T; f=FAR/(FAR-p[:,2])
        xy=p[:,:2]*f[:,None]; mn,mx=np.minimum(xy.min(0)-.36,[-1.3,-1.2]),np.maximum(xy.max(0)+.36,[1.3,1.35])
        a=q['P']+[mn[0]*un,-mx[1]*un]; b=q['P']+[mx[0]*un,-mn[1]*un]
        if q['keys'].max()>.02: a=np.minimum(a,KEYC+[-310,0]); b=np.maximum(b,KEYC+[310,310])
        lo,hi=np.minimum(lo,a),np.maximum(hi,b)
    lo=np.floor(lo*scale/8)*8; hi=np.ceil(hi*scale/8)*8; w,h=(hi-lo).astype(int)
    if (w,h) not in tg:
        if len(tg)>12: [x.release() for x in tg.values()]; tg.clear()
        tg[(w,h)]=ctx.framebuffer([ctx.texture((int(w),int(h)),4,dtype='f4')])
    F=tg[(w,h)]; F.use(); F.clear(); ctx.enable(moderngl.BLEND); ctx.blend_func=moderngl.ONE,moderngl.ONE
    put('eyesOn',0.); put('cut',1.); put('skyA',lin('FBF9FF')); put('skyB',lin('D9CFFB')); put('middle',(0.,0.))
    for n,q in enumerate(st):
        un=q['s']*R0*scale; Vm=viewm(q['roll'],q['yaw'])
        put('zoom',1/un); c=lo-q['P']*scale; put('corner',(float(c[0]/un),float(-(c[1]+h)/un)))
        prog['view'].write(Vm.T.astype('f4').tobytes())
        cur=q['curves'].copy(); prog['arm'].write(cur.reshape(-1,3).astype('f4').tobytes())
        flat=cur.reshape(6,9,3); mid=(flat.max(1)+flat.min(1))/2; rad=np.linalg.norm(flat-mid[:,None],axis=-1).max(1)+.30
        prog['ball6'].write(np.c_[mid,rad].astype('f4').tobytes())
        put('headAt',(float(q['head'][0]),float(q['head'][1]),0.)); f=float(q['flat']); put('flat_',(1+.5*f,1-f,1+.5*f))
        k=(KEYC-q['P'])*[1,-1]/(q['s']*R0); put('keyMid',tuple(map(float,k))); put('keysOn',tuple(map(float,q['keys']))); put('key',tuple(map(float,q['press'])))
        put('pass_',n+1); vao.render(); ctx.finish()
    a=np.frombuffer(F.read(components=4,dtype='f4'),'f4').reshape(h,w,4)[::-1]/len(st)
    al=np.clip(a[...,3:],0,1); c=np.maximum(a[...,:3],0)
    from scipy.ndimage import gaussian_filter
    # What surrounds it takes its colours before the grain goes: no line along the edge.
    fill=[gaussian_filter(np.dstack([c,al]),(q,q,0)) for q in (1.5,5,14)]; full=np.zeros_like(c); need=np.ones_like(al)
    for z,m in [(np.dstack([c,al]),.5)]+[(f_,.03) for f_ in fill]:
        ok=(z[...,3:]>m)&(need>0); full=np.where(ok,z[...,:3]/np.maximum(z[...,3:],1e-4),full); need=np.where(ok,0,need)
    c=denoise(full) if clean else full
    if clean: al=np.clip(np.asarray(__import__('pyoidn').denoise(np.ascontiguousarray(np.repeat(al,3,2),'f4')))[...,:1],0,1)*(al>0)
    c=np.maximum(c,0); c=np.where(c>.8,.8+.2*(1-np.exp(-(c-.8)/.2)),c)
    c=np.clip(np.where(c>.0031308,1.055*c**(1/2.4)-.055,12.92*c),0,1)
    out=np.dstack([c*al,al]).astype('f4')
    sub=st if fr/FPS<2.7 or JUMP-.1<fr/FPS<JUMP+.6 else st[len(st)//2:len(st)//2+1]
    e=np.zeros((h,w,4),'f4')
    for q in sub: e+=eyes(q,fr/FPS,lo,w,h,scale)/len(sub)
    # A drop of light in the gel around them would be lost: they lie on the skin.
    out=out*(1-e[...,3:])+e
    return out,lo.astype(int)
# ---- the eyes: (time, takes, (left-right, up-down)); lids; happy
LOOKS=[(0,0,(0,.02)),(.34,.10,(-.22,-.14)),(.80,.14,(-.12,-.24)),(1.14,.16,(-.05,-.28)),(1.75,.18,(-.16,.16)),(2.32,.16,(.24,.04)),(2.62,.13,(0,-.26))]
seq=HITS
for n,(h,k) in enumerate(seq):
    a=np.radians(-51+34*k)
    LOOKS.append((h-.14,.085,(.30*np.sin(a),-.19-.10*np.cos(a))))
    if h in [w[0] for w in WRITE]: LOOKS.append((h+.12,.085,(.33,.02-.035*[w[0] for w in WRITE].index(h))))
LOOKS+=[(6.52,.12,(.0,-.25)),(6.86,.14,(.36,.14)),(7.35,.12,(.36,.03)),(7.75,.12,(.36,-.07)),(8.15,.12,(.35,-.16)),(8.72,.15,(0,.0)),(9.05,.2,(0,-.12)),(9.40,.12,(0,.22)),(11.35,.25,(.0,-.05)),(11.85,.14,(.34,.02)),(12.35,.16,(0,.03)),(14.0,.14,(.33,-.06)),(14.55,.14,(0,.02))]
LOOKS.sort(key=lambda x:x[0])
BLINKS=[.62,2.30,2.60,4.90,6.50,7.98,8.70,11.83,14.52]
HAPPY=[(9.72,11.55),(12.72,13.92)]
def lids(t):
    v=1.
    for b in BLINKS:
        d=t-b
        if -.07<d<.15: v=min(v,1-smooth((d+.07)/.07) if d<0 else smooth((d-.02)/.13))
    v*=1-.35*bump(t,JUMP-.42,JUMP-.1,JUMP-.05,JUMP+.02)
    v*=1+.10*bump(t,1.12,1.3,1.7,1.9)+.10*bump(t,JUMP,JUMP+.08,JUMP+.2,JUMP+.3)
    return v
def eyes(q,t,lo,w,h,scale):
    un=q['s']*R0*scale; out=np.zeros((h,w,4),'f4')
    g=track(t,LOOKS); lid=lids(t); hap=0.
    for a,b in HAPPY:
        if a-.07<t<b+.09: hap=1 if a<=t<=b else 0; lid=min(lid,smooth(abs(t-a)/.07) if t<(a+b)/2 else smooth(abs(t-b)/.08))
    Vm=viewm(q['roll'],q['yaw']); f=float(q['flat']); fl=np.array([1+.5*f,1-f,(1+.5*f)*SQ])
    c=lo-q['P']*scale
    for side in (-1,1):
        az,el=side*.392+g[0],.10+g[1]*.95
        n=np.array([np.sin(az)*np.cos(el),np.sin(el),np.cos(az)*np.cos(el)])
        ta=np.array([np.cos(az),0,-np.sin(az)]); be=np.array([-np.sin(az)*np.sin(el),np.cos(el),-np.cos(az)*np.sin(el)])
        at=np.r_[q['head'],0]+n*fl*.985; P=Vm@at; k=FAR/(FAR-P[2]); P=P[:2]*k
        A=np.c_[(Vm@(ta*fl))[:2],(Vm@(be*fl))[:2]]*k; A[:,0]/=max(1+.5*f,.8)**.5
        x0,y0=(P*[1,-1])*un-c; r=.36*un+3
        X0,X1,Y0,Y1=int(max(x0-r,0)),int(min(x0+r,w)),int(max(y0-r,0)),int(min(y0+r,h))
        if X1<=X0 or Y1<=Y0: continue
        yy,xx=np.mgrid[Y0:Y1,X0:X1]+.5
        d=np.stack([(xx-x0)/un,-(yy-y0)/un],-1)@np.linalg.inv(A).T
        px=1/un
        if hap:
            # Two arcs, thick, with round ends.
            u=d+[0,.045*lid]; rad=.098; sq=np.array([1,.92*lid+.08]); u=u/sq
            up=u[...,1]>0; dist=np.where(up,abs(np.hypot(u[...,0],u[...,1])-rad),np.hypot(abs(u[...,0])-rad,u[...,1]*.8))-.036
            a=np.clip(.5-dist/px,0,1)[...,None]; col=np.array([9,2,14])/255*a
        else:
            sz=np.array([.139*(1+.10*(1-min(lid,1))),.234*max(lid,.12)]); v=d/sz
            m=np.hypot(v[...,0],v[...,1]); gr=np.hypot(v[...,0]/sz[0],v[...,1]/sz[1]); dist=m*(m-1)/np.maximum(gr,1e-4)
            a=np.clip(.5-dist/px,0,1)[...,None]; col=np.zeros(a.shape[:2]+(3,))+np.array([8,2,12])/255
            low=smooth((-.1-v[...,1])/1.0)*smooth((m-.35)/.6)*.5; col=col+low[...,None]*np.array([.26,.10,.62])
            open_=min(lid,1)
            for (hx_,hy_),hr,hc in (((-.034,.105),(.036,.045),1.),((.040,-.095),(.0165,.022),.55)):
                e_=np.hypot((d[...,0]-hx_)/hr[0],(d[...,1]-hy_*open_)/(hr[1]*max(open_,.15)))
                ha=np.clip(.5-(e_-1)*hr[0]/px,0,1)[...,None]*smooth((open_-.25)/.4); col=col*(1-ha*hc)+ha*hc
            col=np.clip(col,0,1)*a
        z=out[Y0:Y1,X0:X1]; z[...,:3]=z[...,:3]*(1-a)+col; z[...,3:]=z[...,3:]*(1-a)+a
    return out
if __name__=='__main__':
    from PIL import Image; import time
    ts=[float(x) for x in sys.argv[3:]]; ps=int(sys.argv[1]); sc=float(sys.argv[2]); W2,H2=int(W*.46*sc),int(H_*sc) if 0 else int(HH*sc)
    cols=min(6,len(ts)); S=Image.new('RGB',(cols*W2,-(-len(ts)//cols)*H2),(18,18,18))
    for n,t in enumerate(ts):
        a0=time.time(); r=octo(round(t*FPS),ps,sc)
        if r is None: continue
        a,lo=r; 
        im=Image.fromarray((np.clip(np.dstack([a[...,:3]/np.maximum(a[...,3:],1e-4),a[...,3]]),0,1)*255+.5).astype('u1'))
        cell=Image.new('RGB',(W2,H2),(18,18,18)); dx=0 if t>2.1 else int(-.24*W*sc) if t>1.8 else int(-.28*W*sc)
        cell.paste(im,(int(lo[0])+dx,int(lo[1])),im); S.paste(cell,(n%cols*W2,n//cols*H2))
        if len(ts)<4: print(t,a.shape,time.time()-a0)
    S.save('sheet.png')
