"""Water, glass and small wood: everything is made here, nothing is sampled."""
import numpy as np, wave
R=48000; L=45.5; n=int(R*L); t=np.arange(n)/R; out=np.zeros((n,2)); rng=np.random.default_rng(3)
def put(at,x,g=1.,pan=0.):
    i=int(at*R); x=x[:max(0,n-i)]; out[i:i+len(x),0]+=x*g*np.sqrt((1-pan)/2)*1.41; out[i:i+len(x),1]+=x*g*np.sqrt((1+pan)/2)*1.41
def T(d): return np.arange(int(d*R))/R
def low(x,f):
    X=np.fft.rfft(x); q=np.fft.rfftfreq(len(x),1/R); return np.fft.irfft(X/(1+(q/f)**4),len(x))
def high(x,f):
    X=np.fft.rfft(x); q=np.fft.rfftfreq(len(x),1/R); return np.fft.irfft(X*(q/f)**4/(1+(q/f)**4),len(x))
def bubble(f=420,up=1.9,d=.16): s=T(d); return np.sin(2*np.pi*np.cumsum(f*(1+(up-1)*s/d))/R)*np.exp(-s*22)*np.minimum(s/.004,1)
def glass(f,d=1.1): s=T(d); return sum(a*np.sin(2*np.pi*f*k*s)*np.exp(-s*b) for k,a,b in ((1,1,5),(2.01,.35,8),(3.98,.16,14)))*np.minimum(s/.003,1)
def tick(): s=T(.05); return high(rng.normal(size=len(s)),2500)*np.exp(-s*160)*.5+np.sin(2*np.pi*1900*s)*np.exp(-s*130)*.4
def press(): s=T(.22); return np.sin(2*np.pi*(150*np.exp(-s*26)+72)*s)*np.exp(-s*20)+.35*np.pad(tick(),(0,len(s)-int(.05*R)))
def swish(d=.55,f=900): s=T(d); return low(high(rng.normal(size=len(s)),f*.5),f*2)*np.sin(np.pi*s/d)**2
def no(): s=T(.42); return (np.sin(2*np.pi*196*s)+.6*np.sin(2*np.pi*208*s))*np.exp(-s*9)*np.minimum(s/.004,1)
# A bed: four slow chords, far away, under a filter that breathes.
CH=[(0,(110,164.8,220,277.2)),(8.0,(92.5,138.6,207.7,277.2)),(18.8,(82.4,123.5,164.8,246.9)),(25.4,(73.4,146.8,185,277.2)),(33.3,(82.4,123.5,196,246.9)),(39.0,(110,164.8,246.9,329.6))]
for i,(a,c) in enumerate(CH):
    b=CH[i+1][0] if i+1<len(CH) else L; d=b-a+1.4; s=T(d); env=np.minimum(s/1.2,1)*np.minimum((d-s)/1.4,1)
    for j,f in enumerate(c):
        x=sum(np.sin(2*np.pi*f*(1+q)*s+j+q*900)/3 for q in (-.0022,0,.0026))+.18*np.sin(4*np.pi*f*s); put(a,x*env*(.75+.25*np.sin(2*np.pi*.11*s+j)),.028,(j-1.5)*.3)
# A pulse, soft, that holds the cut together.
for k in np.arange(3.6,39,.6): put(k,np.sin(2*np.pi*(55+50*np.exp(-T(.25)*40))*T(.25))*np.exp(-T(.25)*16),.09)
for k in np.arange(25.5,30.9,.3): put(k,tick(),.05,.3*(-1)**int(k*10))
for a in (1.4,2.5,40.6): put(a,swish(.7,650),.08)
for a,m in ((4.8,4),(31.5,4)):                          # words that are heard
    for i in range(m): put(a+.45*i*(1 if a<10 else .75),bubble((300,340,320,280)[i],1.2,.12),.09,-.2)
for a in (8.1,25.45,28.45,33.4): put(a,swish(.5,1500),.09,.4)          # it leaves
for a in (9.3,34.2): put(a,glass(784,.8),.06,.3)                        # it comes back
for a in np.arange(10.6,11.9,.085): put(a,tick(),.045,.3)
for a in np.arange(25.6,26.3,.05): put(a,tick(),.04,.3)
for a in (13.7,14.9,16.3,26.9,27.05,27.2): put(a,tick(),.17,.2)
put(21.0,swish(.3,1300),.12,-.3); put(21.25,no(),.14,.2); put(21.75,no(),.10,.2); put(22.9,press(),.16)
for i in range(14): put(28.6+i/14,tick(),.05,.3)
put(29.75,glass(622,.8),.07,.3); put(30.6,bubble(300,1.6,.22),.14,-.1); put(27.85,tick(),.14,.2)
put(36.8,tick(),.14,.2); put(37.35,press(),.36,-.2)
for i,f in enumerate((587,880)): put(37.5+.09*i,glass(f,1.4),.06)
put(39.0,glass(440,2),.06,.2); put(41.5,glass(554,2),.05,.3)
# The room.
d=T(1.6); ir=low(rng.normal(size=(len(d)))*np.exp(-d*4.2),3200); ir/=np.sqrt((ir**2).sum())
N=n+len(ir); wet=np.stack([np.fft.irfft(np.fft.rfft(out[:,c],N)*np.fft.rfft(np.roll(ir,c*331),N),N)[:n] for c in (0,1)],1)
y=out+.22*wet; y*=np.minimum(1,(L-t)/1.6)[:,None]*np.minimum(t/.03,1)[:,None]; y=np.tanh(y*1.6/np.abs(y).max())*.8
w=wave.open('sound.wav','wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(R); w.writeframes((y*32767).astype('<i2').tobytes()); print('ok',np.sqrt((y**2).mean()))
