"""The octopus of the outro, in motion: a mantle on springs, and six arms of 17 beads in water, whose muscles pull towards a shape.
Everything is computed 240 times a second, so that each image can be drawn over the time its shutter is open."""
import numpy as np
SQ, R0, FPS, SUB = .555, 181., 60, 4
DUR = 36.0; T = int(DUR*FPS)*SUB; H = 1/(FPS*SUB); INNER = 6; N = 17
W, HH = 1920, 1080
HOME = np.array([451., 455.])
def ease(x): x=np.clip(x,0,1); return x*x*x*(x*(6*x-15)+10)
def smooth(x): x=np.clip(x,0,1); return x*x*(3-2*x)
def bump(t,a,b,c,d): return smooth((t-a)/(b-a))*(1-smooth((t-c)/(d-c)))
def track(t, keys):
    """keys: (time it starts to change, how long it takes, value)"""
    v=np.array(keys[0][2],float)
    for a,d,x in keys[1:]:
        v=v+(np.array(x,float)-v)*(ease((t-a)/d) if d else float(t>=a))
    return v

REST=np.array([[25,-6,175,1.72,20,1.52],[80,20,157,1.62,4,1.52],[136,20,154,1.40,-6,1.52]],float)
GATHER=np.array([[28,2,120,1.35,10,1.3],[78,12,150,1.35,4,1.2],[130,12,150,1.2,-6,1.2]],float)      # rolled up, before a stroke
STREAM=np.array([[24,-6,12,1.95,4,1.5],[70,-2,22,2.0,4,1.5],[130,0,24,1.8,-4,1.5]],float)          # all together behind it
OPEN=np.array([[30,48,62,1.85,30,1.5],[84,86,48,2.02,0,1.25],[128,66,60,1.8,-6,1.4]],float)          # like a parachute
RAISED=np.array([[30,40,95,1.72,34,1.4],[84,104,40,1.95,0,1.1],[132,62,84,1.6,-6,1.5]],float)
HANG=np.array([[26,30,120,1.65,18,1.5],[82,60,110,1.75,4,1.3],[134,56,90,1.5,-6,1.5]],float)
FALL=np.array([[30,70,72,1.7,14,1.0],[80,100,52,1.85,0,1.0],[132,84,60,1.6,-6,1.0]],float)            # left behind above it
WAVEA=np.array([84,113,32,1.86,0,1.0])
CLICKS=[]

JUMP=1e9
def cubic(t,keys):
    v=np.array(keys[0][2],float)
    for a,d,x in keys[1:]: v=v+(np.array(x,float)-v)*ease((t-a)/d)
    return v
# The arrow on the screen: (starts, takes, place); it swings a little on its way, as `PointerPath` does.
AIM=np.array([1335.,590.]); SAVE=np.array([1335.,466.]); D2=np.array([1200.,568.]); NEXT=np.array([1284.,478.])
PTR=[(0,0,AIM),(1.4,.5,(1560,850)),(2.35,.6,AIM),(4.6,.01,(1600,850)),(14.05,.5,D2),(15.9,.01,(1640,470)),(17.75,.45,NEXT),(19.0,.01,(1600,850)),(25.95,.55,SAVE)]
def pointer(t):
    v=np.array(PTR[0][2],float)
    for a,d,x in PTR[1:]:
        if t<=a: break
        u=float(ease((t-a)/max(d,1e-3))); x=np.array(x,float); w=x-v; n=np.array([w[1],-w[0]]); v=v+w*u+n*.13*np.sin(np.pi*u)
    return v
# How much an arm holds it.
HOLD=[(0,0,0.)]
BODY=[(0,0,(345,768)),(4.4,.7,(200,1420)),(5.6,.5,(2300,900)),(7.95,.95,(1440,560)),(10.55,.7,(2350,700)),(12.0,1.,(1500,1500)),(17.5,1.2,(1072,744)),(22.3,1.,(700,1500)),(30.75,1.0,(451,455))]
SIZE=[(0,0,.95),(5.6,.5,1.25),(12.0,.6,.27),(22.8,.6,1.)]
HOPS=[]
FLINCH=[3.12]
LOOK=[(-3,'p'),(1.4,'p'),(2.4,'p'),(3.6,'c'),(4.1,'p'),(5.6,'c'),(8.7,(700,480)),(9.1,(700,590)),(9.5,(700,700)),(9.9,(700,810)),(10.3,'c'),(17.5,'c'),(21.0,(1400,760)),(21.5,'c'),(30.7,'c'),(31.5,(1200,400)),(32.2,'c'),(33.9,(1200,640)),(34.7,'c')]
WAVE=[(32.6,34.3)]
HAPPY=[(32.55,34.2)]
WIDE=[(0,1.3),(3.05,4.3)]
BLINK=[2.0,4.35,8.3,10.4,21.4,31.3,35.0]
def poses(t):
    base=REST.copy(); k=[(0,0,REST)]
    for h in HOPS: k+=[(h-.20,.16,GATHER),(h-.03,.10,STREAM),(h+.14,.22,OPEN),(h+.42,.4,REST)]
    for f in (4.4,7.95,10.55,30.75): k+=[(f-.05,.16,GATHER),(f+.12,.12,STREAM),(f+.42,.3,HANG),(f+.75,.45,REST)]
    k.sort(key=lambda x:x[0]); base=track(t,k); out=np.array([base,base])
    # It holds itself up: the arm in front, on the left, spreads out while the other works.
    w=float(track(t,HOLD)); out[1,1]+=(np.array([84,66,96,1.7,0,1.3])-out[1,1])*w*.6
    for a,b in WAVE:
        w=float(ease((t-a)/.42)*(1-ease((t-b)/.6))); out[0,1]+=(WAVEA-out[0,1])*w
        out[0,1,1:3]+=w*np.array([9*np.sin(2*np.pi*1.55*(t-a)),46*np.sin(2*np.pi*1.55*(t-a)-1.1)])
    out[1,:,1]+=3; out[1,:,2]-=6
    return out
U=np.linspace(0,1,N)
def shape(p,t,phase,amp):
    around,start,turn,long,twist,power=p
    um=(U[1:]+U[:-1])/2
    # A wave that runs from the root to the tip, larger and larger.
    run=amp*um**1.1*(17*np.sin(2*np.pi*(.42*t-.62*um-phase))+7*np.sin(2*np.pi*(.97*t-1.1*um-2.3*phase)))
    h=np.radians(start+turn*um**power*1.02+run)
    step=long/(N-1)
    r=np.r_[.34,.34+np.cumsum(np.sin(h))*step]; y=np.r_[-.635,-.635-np.cumsum(np.cos(h))*step]
    a=np.radians(around+twist*U**1.5+amp*7*U*np.sin(2*np.pi*(.31*t-.5*U-1.7*phase)))
    return np.c_[r*np.sin(a),y,r*np.cos(a)]
PITCH=np.radians(14); FAR=9.
def place(x,y,z):
    p=np.array([x,y,z],float)
    for _ in range(12):
        far=FAR/(FAR-np.sin(PITCH)*p[1]-np.cos(PITCH)*z*SQ)
        p[0]=x/far; p[1]=(y/far+np.sin(PITCH)*z*SQ)/np.cos(PITCH)
    return p
def reach(root,tip,side,long,t,key):
    """An elbow outwards, an arm that keeps its length."""
    out=np.array([1.0*side,-.10,.25]) if True else 0
    line=tip-root; L=np.linalg.norm(line); slack=max(long-L,0.05)
    out=out-line*np.dot(out,line)/L**2; out/=np.linalg.norm(out)
    b=.62*np.sqrt(slack*max(L,.3))
    c1=root+line*.22+out*b*1.15; c2=root+line*.72+out*b*.95
    u=U[:,None]
    return (1-u)**3*root+3*u*(1-u)**2*c1+3*u*u*(1-u)*c2+u**3*tip


def face(t,P,ptr):
    v=np.zeros(2)
    for a,x in LOOK:
        if t<a: break
        q=ptr if isinstance(x,str) and x=='p' else None if isinstance(x,str) else np.array(x,float)
        g=np.array([0,.03]) if q is None else np.array([.37*np.tanh((q[0]-P[0])/260),-.27*np.tanh((q[1]-P[1])/260)])
        v=v+(g-v)*ease((t-a)/.13)
    return v
def lid(t):
    v=1.
    for b in BLINK:
        d=t-b
        if -.07<d<.15: v=min(v,1-smooth((d+.07)/.07) if d<0 else smooth((d-.02)/.13))
    for a,b in WIDE: v*=1+.14*bump(t,a-.08 if a else -2,a+.05 if a else -1,b,b+.25)
    hap=0
    for a,b in HAPPY:
        if a-.07<t<b+.09: hap=float(a<=t<=b); v=min(v,smooth(abs(t-a)/.07) if t<(a+b)/2 else smooth(abs(t-b)/.08))
    return v,hap
def simulate():
    names='P s roll yaw head flat arms keys press gaze lid hap ptr hold'.split(); out={k:[] for k in names}
    P=np.array(BODY[0][2],float); Vp=np.zeros(2); s=SIZE[0][2]; Vs=0.
    rollx=np.zeros(2); yawx=np.zeros(2); hx=np.zeros((2,2)); fl=np.zeros(2); x=None; v=np.zeros((2,3,N,3)); prevroll=0.; ph=np.array([[.0,.31,.62],[.47,.83,.18]]); acc=np.zeros(2); prevV=np.zeros(2); sag=0.
    pre=int(2/H)                                   # it has been alive for two seconds when the film starts
    for i in range(-pre,T):
        t=i*H; tq=max(t,0.); ptr=pointer(tq)
        g=cubic(tq,BODY); g[1]+=6*np.sin(2*np.pi*.36*t)*s; g[0]+=5*np.sin(2*np.pi*.21*t+1)*s
        for h in HOPS: g[1]+=34*s*bump(t,h-.22,h-.05,h-.04,h+.02)-95*s*smooth((t-h)/.16)*(1-ease((t-h-.16)/.42))
        for h in FLINCH: g+=np.array([-46,14])*bump(t,h,h+.08,h+.7,h+1.3)
        w=2*np.pi*2.3; Vp+=(w*w*(g-P)-2*.78*w*Vp)*H; P=P+Vp*H
        w=2*np.pi*1.9; Vs+=(w*w*(float(track(tq,SIZE))-s)-2*.8*w*Vs)*H; s+=Vs*H
        un=s*R0; vel=Vp/un*[1,-1]; a_=(vel-prevV)/H; prevV=vel.copy(); acc+=(np.clip(a_,-60,60)-acc)*(H/.02)
        hold=float(track(tq,HOLD)); gz=face(tq,P,ptr)
        goalr=np.clip(-vel[0]*.075,-.42,.42)+.045*np.sin(2*np.pi*.27*t)-.07*hold-.10*gz[0]
        for h in FLINCH: goalr+=.17*bump(t,h,h+.08,h+.5,h+1.2)
        for a,b in WAVE: goalr-=.08*bump(t,a-.1,a+.4,b,b+.6)
        w=2*np.pi*1.5; rollx[1]+=(w*w*(goalr-rollx[0])-2*.6*w*rollx[1])*H; rollx[0]+=rollx[1]*H
        goaly=np.clip(vel[0]*.05,-.25,.25)+.55*gz[0]
        w=2*np.pi*1.3; yawx[1]+=(w*w*(goaly-yawx[0])-2*.75*w*yawx[1])*H; yawx[0]+=yawx[1]*H
        ca,sa=np.cos(rollx[0]),np.sin(rollx[0]); down=np.array([[ca,sa],[-sa,ca]])
        want=np.clip(-(down@acc)*[.010,.004],-.16,.12); w=2*np.pi*3.0; hx[1]+=(w*w*(want-hx[0])-2*.32*w*hx[1])*H; hx[0]+=hx[1]*H
        wf=-.024*np.clip(np.linalg.norm(vel)-1.2,0,3)+.018*np.sin(2*np.pi*.36*t+1)
        for h in HOPS: wf+=.15*bump(t,h-.22,h-.06,h-.05,h)
        for f in (4.4,7.95,10.55,30.75): wf+=.12*bump(t,f-.1,f+.06,f+.08,f+.16)
        for h in FLINCH: wf+=.10*bump(t,h,h+.05,h+.12,h+.3)
        for a in CLICKS: wf+=.07*bump(t,a,a+.03,a+.07,a+.14)
        w=2*np.pi*2.7; fl[1]+=(w*w*(np.clip(wf,-.09,.2)-fl[0])-2*.34*w*fl[1])*H; fl[0]+=fl[1]*H
        ps=poses(t); goal=np.zeros((2,3,N,3)); K=np.zeros((2,3,N,1)); amp=1-.25*hold
        for side in range(2):
            for j in range(3):
                g_=shape(ps[side,j],t,ph[side,j],amp)
                if side: g_=g_*[-1,1,1]
                k=(2*np.pi*(4.2-3.0*U**.7))**2
                if hold>0 and side==0 and j==1:
                    # The tip holds the arrow by its tail.
                    q=(ptr+np.array([58,62])-P)*[1,-1]/un; q=np.array([ca*q[0]+sa*q[1],-sa*q[0]+ca*q[1]])
                    tip=place(q[0],q[1],1.05); ang=np.radians(74); root=np.array([.34*np.sin(ang),-.60,.34*np.cos(ang)]); L=np.linalg.norm(tip-root)
                    g2=reach(root,tip,1.,max(1.75,L*1.035),t,0)
                    # The bow goes downwards, like a rope that floats.
                    g2[:,1]-=.10*np.sin(np.pi*U)*L*.5; g2+=(np.array([0,1,0])*.05*np.sin(2*np.pi*(.6*t-.9*U))[:,None])*np.sin(np.pi*U)[:,None]
                    g_=g_*(1-hold)+g2*hold; k2=(2*np.pi*(3.6+11*U**4+3*(1-U)**3))**2; k=k*(1-hold)+k2*hold
                goal[side,j]=g_; K[side,j,:,0]=k
        goal[...,:2]+=hx[0]*np.linspace(.4,0,N)[None,None,:,None]
        if x is None: x=goal.copy()
        vq=np.linalg.norm(vel); vb=np.r_[down@vel,0]*(5*np.tanh(vq/5)/max(vq,1e-6)); omega=(rollx[0]-prevroll)/H; prevroll=rollx[0]
        body=np.linspace(0,1,N)[None,None,:,None]
        h=H/INNER
        seg=np.array([1.])
        for _ in range(INNER):
            rel=v+vb*body
            rel[...,0]+=-omega*x[...,1]*body[...,0]; rel[...,1]+=omega*x[...,0]*body[...,0]
            tan=np.gradient(x,axis=2); tan/=np.linalg.norm(tan,axis=-1,keepdims=True)+1e-9
            al_=(rel*tan).sum(-1,keepdims=True)*tan; ac=rel-al_
            sp_=np.linalg.norm(ac,axis=-1,keepdims=True)
            F=K*(goal-x)-(.62*np.sqrt(K))*v
            # Stiff enough to bend in one long curve.
            lap=np.zeros_like(x); lap[:,:,1:-1]=x[:,:,2:]+x[:,:,:-2]-2*x[:,:,1:-1]
            gl=np.zeros_like(x); gl[:,:,1:-1]=goal[:,:,2:]+goal[:,:,:-2]-2*goal[:,:,1:-1]
            e=lap-gl; e4=np.zeros_like(x); e4[:,:,1:-1]=e[:,:,2:]+e[:,:,:-2]-2*e[:,:,1:-1]
            F-=2600*e4
            v=v+(al_/(1+h*1.1)+ac/(1+h*(3.4+sp_))-rel)+F*h; v=np.clip(v,-40,40); x=x+v*h
            x[:,:,0]=goal[:,:,0]; v[:,:,0]=0
            # Its length comes from the muscles, not from the water.
            want=np.linalg.norm(np.diff(goal,axis=2),axis=-1); L=want.mean(2)
            for n in range(1,N):
                d=x[:,:,n]-x[:,:,n-1]; l=np.linalg.norm(d,axis=-1)
                dx=d*((np.clip(l,.88*L,1.12*L)/(l+1e-9)-1)[...,None]); x[:,:,n]+=dx; v[:,:,n]+=dx/h*.12
            # Never through the mantle.
            c=np.r_[hx[0],0]; d=x[:,:,5:]-c; l=np.linalg.norm(d,axis=-1,keepdims=True); f=np.clip(1.14-l,0,None)
            x[:,:,5:]+=d/l*f*.5
        l_,h_=lid(tq)
        if i>=0:
            for k_,val in dict(P=P,s=s,roll=rollx[0],yaw=yawx[0],head=hx[0],flat=fl[0],arms=x,keys=np.zeros(4),press=np.zeros(4),gaze=gz,lid=l_,hap=h_,ptr=ptr,hold=hold).items(): out[k_].append(np.array(val,float).copy())
    out={k:np.array(a) for k,a in out.items()}
    # 17 beads -> four curves that follow on
    rows=np.zeros((N,6)); q=np.eye(6); ends=[q[0],(q[1]+q[2])/2,(q[2]+q[3])/2,(q[3]+q[4])/2,q[5]]
    for n,u in enumerate(U*4):
        j=min(int(u),3); f=u-j; rows[n]=(1-f)**2*ends[j]+2*f*(1-f)*q[j+1]+f*f*ends[j+1]
    w=np.ones((N,1)); w[[0,-1]]=6; pin=np.linalg.pinv(rows*w)
    c=np.einsum('qn,tsjnk->tsjqk',pin,out['arms']*w)
    c9=np.stack([c[...,0,:],c[...,1,:],(c[...,1,:]+c[...,2,:])/2,c[...,2,:],(c[...,2,:]+c[...,3,:])/2,c[...,3,:],(c[...,3,:]+c[...,4,:])/2,c[...,4,:],c[...,5,:]],-2)
    out['curves']=c9
    np.savez('motion.npz',**out); return out
if __name__=='__main__': simulate()
