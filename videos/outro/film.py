"""film.py DIR OUT: the words, the drops, and the octopus over them."""
import sys, subprocess, json, numpy as np, os
from PIL import Image, ImageDraw, ImageFont
from multiprocessing import Pool
from motion import *
BG=18.; OS=3
def font(n,s,w):
    x=ImageFont.truetype(f'../fonts/{n}.ttf',s); x.set_variation_by_axes([w]); return x
class Words:
    """A line, letter by letter; `x`: its left edge, `y`: its baseline."""
    def __init__(s,text,x,y,size,weight,grey,name='PlusJakartaSans',track=0.):
        s.x,s.y,s.grey=x,y,grey; f=font(name,size*OS,weight); s.g=[]; pad=6*OS
        for i,c in enumerate(text):
            at=(f.getlength(text[:i+1])-f.getlength(c))/OS+track*size*i
            if c==' ': continue
            b=f.getbbox(c,anchor='ls'); im=Image.new('L',(b[2]-b[0]+2*pad,b[3]-b[1]+2*pad)); ImageDraw.Draw(im).text((pad-b[0],pad-b[1]),c,255,font=f,anchor='ls')
            s.g.append((at,(b[0]-pad)/OS,(b[1]-pad)/OS,im))
        s.first=s.g[0][1]+pad/OS
def paste(img,im,x,y,scale,grey,alpha):
    """At a place between pixels, at any size."""
    if alpha<=.003: return
    w,h=im.width/OS*scale,im.height/OS*scale; X,Y=int(np.floor(x)),int(np.floor(y)); W_,H_=int(np.ceil(x+w))-X,int(np.ceil(y+h))-Y
    k=OS/scale; big=Image.new('L',(im.width+int(4*k)+4,im.height+int(4*k)+4)); o=int(2*k)+1; big.paste(im,(o,o))
    m=np.asarray(big.resize((W_,H_),Image.LANCZOS,box=(max(o-(x-X)*k,0),max(o-(y-Y)*k,0),min(o+(W_-(x-X))*k,big.width),min(o+(H_-(y-Y))*k,big.height))),'f4')/255*alpha
    a,b,c,d=max(X,0),max(Y,0),min(X+W_,W),min(Y+H_,HH)
    if c<=a or d<=b: return
    m=m[b-Y:d-Y,a-X:c-X,None]; z=img[b:d,a:c]; z[:]=z*(1-m)+np.asarray(grey,'f4')*m
def spring(d,f=2.4,z=.62):
    if d<=0: return 0.
    w=2*np.pi*f; q=w*np.sqrt(1-z*z); return 1-np.exp(-z*w*d)*(np.cos(q*d)+z*w/q*np.sin(q*d))
LX=904; ROW=[441,528,614,701,788]
NEWS=json.load(open('changelog.json')); TEXT=NEWS['lines']
assert 1<=len(TEXT)<=5, 'one to five lines: the octopus writes five at most'
WHITE,SOFT,DASH=(255,)*3,(183,)*3,np.array([196,184,245.])
def words(*a,**k): w=Words(*a,**k); w.x=w.x-w.first; return w
TITLE=words('Hover',908,336,72,600,WHITE,track=-.03); VER=words(NEWS['version'],1121,336,68,400,SOFT,name='FiraCode')
LINES=[words(t,978,y+15.5,44,500,WHITE) for t,y in zip(TEXT,ROW)]
for w,t in zip(LINES,TEXT):
    assert w.x+w.g[-1][0]<1880, f'too long for the screen: {t}'
SUB=[words('Open source, by H Company.',905,493,44,400,SOFT),words('For Mac, Windows and Linux.',906,551,44,400,SOFT)]; URL=words('github.com/hcompai/hover',905,655,44,500,WHITE)
GO=JUMP+.05
def write(img,w,t,start,gap=.011,leave=None):
    for n,(at,bx,by,im) in enumerate(w.g):
        d=t-start-gap*n
        if d<=0: continue
        e=spring(d,2.1,.68); x,y=w.x+at,w.y+15*(1-e); al=smooth(d/.20)
        if leave is not None:
            # The water it pushes away carries the letters off, the nearest first.
            q=t-leave-(x-900)/3600
            if q>0:
                u=q/.36; y-=46*u*u; x+=5*u; al*=1-smooth(u/.85)
        paste(img,im,x+bx,y+by,1,w.grey,al)
def pill(img,x,y,a,b,ang,col,al):
    """`a`: half its length, `b`: half its width."""
    r=int(a+4); X,Y=int(x)-r,int(y)-r; X1,Y1=min(X+2*r+2,W),min(Y+2*r+2,HH); X,Y=max(X,0),max(Y,0)
    if X1<=X or Y1<=Y: return
    yy,xx=np.mgrid[Y:Y1,X:X1]+.5; dx,dy=xx-x,yy-y; c,s=np.cos(ang),np.sin(ang); u,v=dx*c+dy*s,-dx*s+dy*c
    d=np.hypot(np.maximum(abs(u)-(a-b),0),v)-b; m=np.clip(.5-d,0,1)[...,None]*al; z=img[Y:Y1,X:X1]; z[:]=z*(1-m)+col*m
def drop(img,t,n):
    h,key=WRITE[n]; d=t-h; T_=.40
    if d<0: return
    a=np.radians(-51+34*key); A=KEYC+KEYR*R0*np.array([np.sin(a),np.cos(a)]); B=np.array([925.5,ROW[n]])
    C=np.array([[470,1120],[640,1050],[760,900],[830,650]][key],float); 
    if key>1: C[1]=min(C[1],B[1]+170)
    if d<T_:
        f=lambda u:(1-u)**2*A+2*u*(1-u)*C+u*u*B
        for k in range(5):
            u=(d-k*.0033)/T_
            if u<=0: continue
            e=1-(1-u)**1.7; p=f(e); v=f(min(e+.01,1))-p; ln=np.linalg.norm(v)/.01*1.7*(1-u)**.7/T_*H*1.6
            r=8.5*smooth(u/.12); pill(img,*p,r+min(ln,26),r*(1-.25*min(ln/26,1)),np.arctan2(v[1],v[0]),255*(1-e)+DASH*e,1-(4/5)*0 if k==0 else .22)
    else:
        q=d-T_; e=spring(q,3.2,.42); al=1.; x,y=B; s=max(e,0)
        g=t-GO-.018*n
        if g>0: u=g/.36; y-=46*u*u; x+=5*u; al=1-smooth(u/.85)
        if al>0: pill(img,x,y,8.5+14*s,5.5+3*(1-min(s,1)),0,255*np.exp(-q*7)+DASH*(1-np.exp(-q*7)),al)
def logo():
    k=45/600*8; im=Image.new('L',(int(1035*k),int(600*k))); D=ImageDraw.Draw(im); D.ellipse((0,0,600*k,600*k),fill=255)
    for x,y,w,h in ((838,195,54,220),(838,282,197,45),(981,195,54,220)): D.rectangle((x*k,y*k,(x+w)*k,(y+h)*k),fill=255)
    return im.resize((round(1035*45/600*OS),45*OS),Image.LANCZOS)
LOGO=logo()
def compose(a):
    d,f=a; t=f/FPS; img=np.full((HH,W,3),BG,'f4')
    # Its name stays, and grows into the title.
    e=spring(t-GO-.06,1.55,.72); k=1+(314/197-1)*e
    for n,(at,bx,by,im) in enumerate(TITLE.g):
        q=t-2.36-.028*n
        if q<=0: continue
        s=spring(q,2.1,.66); en=spring(t-GO-.20-.007*n,1.45,.78); kn=1+(314/197-1)*en
        x0=908+(905-908)*en; y0=336+(404.5-336)*en
        paste(img,im,x0+(at+bx-TITLE.first)*kn,y0+by*kn+20*(1-s),kn,WHITE,smooth(q/.22))
    write(img,VER,t,2.56,.024,GO-.16)
    for n in range(len(TEXT)):
        drop(img,t,n); write(img,LINES[n],t,WRITE[n][0]+.38,.0085,GO+.018*n)
    write(img,SUB[0],t,GO+.68,.010); write(img,SUB[1],t,GO+.82,.010); write(img,URL,t,GO+1.10,.013)
    q=t-GO-1.55
    if q>0: s=spring(q,2.1,.66); paste(img,LOGO,903,740+14*(1-s),1,WHITE,smooth(q/.25))
    im=Image.open(f'{d}/{f:04d}.png'); x,y,sc=im.info['at'].split(); x,y,sc=float(x),float(y),float(sc)
    if sc!=1:
        p=np.asarray(im).astype('f4'); p[...,:3]*=p[...,3:]/255; ch=[Image.fromarray(p[...,c]).resize((round(im.width/sc),round(im.height/sc)),Image.LANCZOS) for c in range(4)]
        p=np.dstack([np.asarray(c) for c in ch])
    else: p=np.asarray(im).astype('f4'); p[...,:3]*=p[...,3:]/255
    X,Y=round(x/sc),round(y/sc); h,w=p.shape[:2]; a0,b0,a1,b1=max(X,0),max(Y,0),min(X+w,W),min(Y+h,HH)
    if a1>a0 and b1>b0:
        q=p[b0-Y:b1-Y,a0-X:a1-X]; z=img[b0:b1,a0:a1]; z[:]=z*(1-q[...,3:]/255)+q[...,:3]
    on=np.any(abs(img-BG)>.01,-1,keepdims=True); rng=np.random.default_rng(f)
    return (np.clip(img+on*(rng.random((HH,W,1),'f4')-.5),0,255)+.5).astype('u1').tobytes()
if __name__=='__main__':
    d,out=sys.argv[1:3]; step=int(sys.argv[3]) if len(sys.argv)>3 else 1; crf=sys.argv[4] if len(sys.argv)>4 else '14'
    ff=subprocess.Popen(['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',f'{W}x{HH}','-r',str(FPS//step),'-i','-','-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-c:v','libx264','-preset','slow','-crf',crf,'-movflags','+faststart',out],stdin=subprocess.PIPE)
    with Pool(4) as p:
        for b in p.imap(compose,[(d,f) for f in range(0,900,step)],4): ff.stdin.write(b)
    ff.stdin.close(); ff.wait()
