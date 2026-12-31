"""The octopus of the outro, in motion: a mantle on springs, and six arms of 17 beads in water, whose muscles pull towards a shape.
Everything is computed 240 times a second, so that each image can be drawn over the time its shutter is open."""
import numpy as np
SQ, R0, FPS, SUB = .555, 181., 60, 4
DUR = 15.0; T = int(DUR*FPS)*SUB; H = 1/(FPS*SUB); INNER = 6; N = 17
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

# ---- keys: (time, key), and the five that write a line
WRITE=[(3.02,0),(3.60,3),(4.16,1),(4.74,2),(5.32,0)]
MORE=[(3.30,2),(3.44,1),(3.86,1),(4.00,2),(4.44,3),(4.58,0),(5.04,3),(5.18,1),(5.62,2),(5.74,1),(5.86,3),(5.98,0),(6.30,1),(6.30,2)]
HITS=sorted(WRITE+MORE); HOLD=.085
KEYS_IN,KEYS_OUT=2.58,6.62
def pressed(t,k):
    v=0
    for a,q in HITS:
        if q==k and a-.05<t<a+1.2:
            d=t-a
            v=max(v, smooth((d+.03)/.045)) if d<HOLD else v+np.exp(-(d-HOLD)*13)*np.cos((d-HOLD)*24)
    return v
def keyon(t,k):
    o=[0,1,2,3][k]; d=t-KEYS_IN-.07*o
    v=0 if d<0 else 1-np.exp(-d*8.5)*np.cos(d*17)
    e=t-KEYS_OUT-.05*(3-o)
    return float(max(v*(1-ease(e/.28)),0))

# ---- where the body goes: position of the head on screen, scale
def path(t):
    top=np.array([960.,88.]); s0=.168
    if t<1.12:
        bob=2.2*np.sin(2*np.pi*.8*t)*smooth(t/.4)
        lift=-9*bump(t,.86,1.06,1.07,1.25)
        return top+[0,bob+lift], s0*(1-np.exp(-t*9)*np.cos(t*15)) if t>0 else 0.
    # Falls off its place, sinks along a curve, and one stroke of all its arms brings it up to its place.
    A,B,C,D=top+[0,-6],np.array([985,520.]),np.array([800,905.]),np.array([600,760.])
    if t<2.02:
        x=(t-1.12)/.90; u=.72*x*x+.28*x**1.2 if x<1 else 1; u=u*(1-.10*x*x*x)/(1-.10)
        p=(1-u)**3*A+3*u*(1-u)**2*B+3*u*u*(1-u)*C+u**3*D
        return p, s0+(.80-s0)*u**2.1
    return None
def home(t):
    """Where it rests from then on."""
    p=HOME.copy(); s=1.
    p[1]+= 5*np.sin(2*np.pi*.33*t)*(1-bump(t,2.6,2.9,6.4,6.8)*.6)
    p[1]-= 10*bump(t,2.7,3.0,6.4,6.8)            # a little higher over the keys
    p[1]+= 54*bump(t,JUMP-.42,JUMP-.06,JUMP-.03,JUMP+.05)
    p[1]-= 150*smooth((t-JUMP+.02)/.42)*(1-ease((t-JUMP-.50)/2.0))
    p[0]+= 14*np.sin(2*np.pi*.42*(t-JUMP))*bump(t,JUMP+.3,JUMP+.8,JUMP+1.7,JUMP+2.6)
    p[0]+= 9*bump(t,6.9,7.5,8.6,9.2)
    return p,s
JUMP=9.42
# ---- poses: around, start, turn, length, twist, power  (right side; front, side, back)
REST=np.array([[25,-6,175,1.72,20,1.52],[80,20,157,1.62,4,1.52],[136,20,154,1.40,-6,1.52]],float)
GATHER=np.array([[28,2,120,1.35,10,1.3],[78,12,150,1.35,4,1.2],[130,12,150,1.2,-6,1.2]],float)      # rolled up, before a stroke
STREAM=np.array([[24,-6,12,1.95,4,1.5],[70,-2,22,2.0,4,1.5],[130,0,24,1.8,-4,1.5]],float)          # all together behind it
OPEN=np.array([[30,48,62,1.85,30,1.5],[84,86,48,2.02,0,1.25],[128,66,60,1.8,-6,1.4]],float)          # like a parachute
RAISED=np.array([[30,40,95,1.72,34,1.4],[84,104,40,1.95,0,1.1],[132,62,84,1.6,-6,1.5]],float)
HANG=np.array([[26,30,120,1.65,18,1.5],[82,60,110,1.75,4,1.3],[134,56,90,1.5,-6,1.5]],float)
FALL=np.array([[30,70,72,1.7,14,1.0],[80,100,52,1.85,0,1.0],[132,84,60,1.6,-6,1.0]],float)            # left behind above it
WAVEA=np.array([84,113,32,1.86,0,1.0])
def poses(t):
    k=[(0,0,REST),(.80,.24,GATHER),(1.10,.26,FALL),(1.80,.20,GATHER),(1.99,.10,STREAM),(2.30,.34,HANG),(2.62,.45,REST),
       (JUMP-.46,.36,GATHER),(JUMP-.05,.12,STREAM),(JUMP+.22,.30,OPEN),(JUMP+.62,.4,RAISED),(JUMP+1.75,.75,HANG),(JUMP+2.45,.8,REST)]
    base=track(t,k); out=np.array([base,base])
    # Then one arm says hello.
    w=track(t,[(0,0,0),(12.42,.42,1),(14.02,.6,0)])
    out[0,1]+=(WAVEA-out[0,1])*w
    out[0,1,1:3]+=w*np.array([9*np.sin(2*np.pi*1.55*(t-12.5)),46*np.sin(2*np.pi*1.55*(t-12.5)-1.1)])
    # Never the same on both sides.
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
KEYR=1.48; KEYC=np.array([HOME[0],HOME[1]-6+.45*R0])   # the middle of the circle of keys, on screen
ARMS={0:(1,1),1:(1,0),2:(0,0),3:(0,1)}   # key -> side, arm (front, side)
def tipgoal(t,key,P,s):
    """Where the tip that types on this key wants to be, and how firmly."""
    a=np.radians(-51+34*key)
    mine=[h for h,k in HITS if k==key]
    nxt=min([h for h in mine if h>t-HOLD],default=99); prv=max([h for h in mine if h<=t-HOLD],default=-9)
    up=.92+.05*np.sin(2*np.pi*(.55*t+.27*key)); d=nxt-t
    # Winds up, and falls faster and faster.
    outer=key in (0,3); r=up+.30*outer; top=1.56 if outer else .62
    wind=smooth((.34-d)/.22); r+=(top-r)*wind
    if outer: a+=np.sign(a)*(.34+.32*wind)*(1-smooth((.10-d)/.085) if d<.10 else 1)
    if d<.10: r=top+(1.33-top)*np.clip((.10-d)/.10,0,1)**1.9
    c=t-prv-HOLD; back=1-np.exp(-c*13)*(1+c*13)      # 0 when it leaves its key, 1 once it is back up
    if d<=0: r=1.37
    else: r=1.37+(r-1.37)*back
    a0=np.radians(-51+34*key); a=a0+(a-a0)*(back if d>0 else 1)
    # Seen from the body, which moves above keys that do not.
    q=(KEYC-P)*[1,-1]/(s*R0)+r*np.array([np.sin(a),-np.cos(a)])
    fan=.10*np.sin(2*np.pi*(.47*t+.31*key))*smooth((d-.15)/.25)*back
    return place(q[0]+fan,q[1],1.0+.15*smooth((d-.05)/.15)*back), 1.0
def reach(root,tip,side,long,t,key):
    """An elbow outwards, an arm that keeps its length."""
    out=np.array([1.0*side,-.10,.25]) if True else 0
    line=tip-root; L=np.linalg.norm(line); slack=max(long-L,0.05)
    out=out-line*np.dot(out,line)/L**2; out/=np.linalg.norm(out)
    b=.62*np.sqrt(slack*max(L,.3))
    c1=root+line*.22+out*b*1.15; c2=root+line*.72+out*b*.95
    u=U[:,None]
    return (1-u)**3*root+3*u*(1-u)**2*c1+3*u*u*(1-u)*c2+u**3*tip

def simulate():
    out={k:[] for k in 'P s roll yaw head flat arms keys press'.split()}
    P,s=np.array([960.,88.]),0.01; Vp=np.zeros(2); free=False
    rollx=np.zeros(2); yawx=np.zeros(2); hx=np.zeros((2,2)); fl=np.zeros(2); sp=np.zeros(2)
    x=None; v=np.zeros((2,3,N,3)); prevP=P.copy(); prevV=np.zeros(2); prevroll=0.; ph=np.array([[.0,.31,.62],[.47,.83,.18]])
    acc=np.zeros(2)
    for i in range(T):
        t=i*H
        q=path(t)
        if q is not None: P,s=q[0],max(q[1],.004); Vp=(P-prevP)/H; ss=np.array([s,0.])
        else:
            if not free: free=True; ss=np.array([s,(.80-.168)*2.1*1.3]); Vp=Vp*.35+np.array([-120.,-900.])
            g,gs=home(t)
            f=1.15 if t<3.0 else 1.9 if t<JUMP-.6 else 2.6
            z=.62 if t<3. else .8
            w=2*np.pi*f; A=w*w*(g-P)-2*z*w*Vp; Vp=Vp+A*H; P=P+Vp*H
            w=2*np.pi*1.25; ss[1]+=(w*w*(gs-ss[0])-2*.75*w*ss[1])*H; ss[0]+=ss[1]*H; s=ss[0]
        prevP=P.copy(); un=s*R0
        vel=Vp/un*[1,-1]                               # heads per second, y up
        a_=(vel-prevV)/H; prevV=vel.copy(); acc+=(np.clip(a_,-60,60)-acc)*(H/.02)
        # It leans into its way, and turns its face to what matters.
        goalr=np.clip(-vel[0]*.085,-.5,.5)*(1 if t<2.6 else .5)
        goalr+=.05*np.sin(2*np.pi*.27*t)*(t>2.8)*(1-.5*bump(t,2.8,3,6.3,6.6))+.12*np.sin(2*np.pi*.42*(t-JUMP)+.8)*bump(t,JUMP+.3,JUMP+.8,JUMP+1.7,JUMP+2.6)
        goalr+=-.085*bump(t,6.9,7.4,8.6,9.0)-.08*bump(t,12.3,12.8,14.1,14.7)
        for h,k in HITS:                                # each hit shoves it a little to that side
            if h<t<h+.09: goalr+=(.17 if k>1 else -.17)*-1
        w=2*np.pi*1.5; rollx[1]+=(w*w*(goalr-rollx[0])-2*.55*w*rollx[1])*H; rollx[0]+=rollx[1]*H
        goaly=np.clip(vel[0]*.07,-.3,.3)+.26*bump(t,6.75,7.3,8.7,9.1)+.2*bump(t,13.2,13.7,20,21)+.07*np.sin(2*np.pi*.23*t)
        w=2*np.pi*1.2; yawx[1]+=(w*w*(goaly-yawx[0])-2*.7*w*yawx[1])*H; yawx[0]+=yawx[1]*H
        # The mantle comes after the arms: a ball of gel on a spring.
        ca,sa=np.cos(rollx[0]),np.sin(rollx[0]); down=np.array([[ca,sa],[-sa,ca]])
        al=down@acc
        want=np.clip(-al*[.010,.004],-.16,.12)
        w=2*np.pi*3.0; hx[1]+=(w*w*(want-hx[0])-2*.30*w*hx[1])*H; hx[0]+=hx[1]*H
        wf=-.026*np.clip(np.linalg.norm(vel)-1.0,0,3)*(t<9 or vel[1]>0)
        wf+=.15*bump(t,.86,1.05,1.07,1.2)+.17*bump(t,1.78,1.98,2.0,2.06)+.17*bump(t,JUMP-.42,JUMP-.08,JUMP-.04,JUMP+.03)-.04*bump(t,JUMP,JUMP+.08,JUMP+.16,JUMP+.4)
        wf+=.018*np.sin(2*np.pi*.33*t+1)+.03*bump(t,JUMP+.5,JUMP+.9,JUMP+1.5,JUMP+2.2)
        for h,k in HITS:
            if h<t<h+.07: wf+=.13
        w=2*np.pi*2.7; fl[1]+=(w*w*(np.clip(wf,-.09,.2)-fl[0])-2*.34*w*fl[1])*H; fl[0]+=fl[1]*H
        # The arms.
        amp=1-.55*bump(t,2.7,3.0,6.4,6.7)
        if t<2.6: amp=.8
        amp*=1+.45*bump(t,JUMP+.3,JUMP+.7,JUMP+1.8,JUMP+2.5)
        ps=poses(t); goal=np.zeros((2,3,N,3)); K=np.zeros((2,3,N,1))
        typ=ease((t-2.40)/.35)*(1-ease((t-6.50)/.35))
        for side in range(2):
            for j in range(3):
                g=shape(ps[side,j],t,ph[side,j],amp)
                if side: g=g*[-1,1,1]
                k=(2*np.pi*(4.2-3.0*U**.7))**2
                if j==2 and typ>0: k=k*(1+typ)
                if typ>0 and j<2:
                    key=[[2,3],[1,0]][side][j]
                    tip,_=tipgoal(t,key,P,s); m=1 if side==0 else -1
                    ang=np.radians(78 if j else 34); root=np.array([m*.34*np.sin(ang),-.60,.34*np.cos(ang)])
                    g2=reach(root,tip,m*(1 if j else .75),1.40 if j else 1.30,t,key)
                    g=g*(1-typ)+g2*typ
                    k2=(2*np.pi*(4.4+9*U**4+3*(1-U)**3))**2
                    k=k*(1-typ)+k2*typ
                goal[side,j]=g; K[side,j,:,0]=k
        goal[...,:2]+=hx[0]*np.linspace(.4,0,N)[None,None,:,None]
        if x is None: x=goal.copy()
        # The water: it holds an arm back, more across than along.
        vq=np.linalg.norm(vel); vb=np.r_[down@vel,0]*(5*np.tanh(vq/5)/max(vq,1e-6)); omega=(rollx[0]-prevroll)/H; prevroll=rollx[0]
        h=H/INNER; body=np.linspace(0,1,N)[None,None,:,None]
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
        assert np.isfinite(x).all(), t
        for k_,val in dict(P=P,s=s,roll=rollx[0],yaw=yawx[0],head=hx[0],flat=fl[0],arms=x,keys=[keyon(t,k) for k in range(4)],press=[pressed(t,k) for k in range(4)]).items():
            out[k_].append(np.array(val,float).copy())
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
if __name__=='__main__':
    import time; a=time.time(); o=simulate(); print(time.time()-a)
    for t in (0,.5,1.5,2,2.2,2.4,2.7,3,5,9,9.4,9.6,10,11,12,13,14.9):
        i=int(t/H); print(t,o['P'][i].round(),o['s'][i].round(2),'roll',o['roll'][i].round(2),'flat',o['flat'][i].round(3),'head',o['head'][i].round(3))
