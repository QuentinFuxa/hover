"""The arrow of Hover, cut in the gel of the octopus: the same light, the same skin, no cloud."""
import numpy as np, moderngl, re, sys
sys.argv=['x']
from PIL import Image
import shader, draw
from draw import viewm, lin, denoise, PC, PS
from scipy.ndimage import gaussian_filter
S=shader.SRC
def make(name, body, colour, skin):
    s=S.replace('float skin = 2.1 * (1. - smoothstep(.0135, .045, m));','float skin = %s * (1. - smoothstep(.0135, %s, m));'%skin)
    a=s.index('float map(vec3 p) {'); b=s.index('vec3 normal(vec3 p)'); s=s[:a]+body+s[b:]
    s=re.sub(r'INK = ink\(q\);','INK = .5;',s)
    a=s.index('vec3 sigma(vec3 p) {'); b=s.index('vec3 glow(vec3 p)'); s=s[:a]+colour+s[s.index('vec3 sky(vec3 d)'):]
    return s
ARROW='''
float seg(vec2 p, vec2 a, vec2 b) { vec2 q = p - a, e = b - a; return length(q - e * clamp(dot(q, e) / dot(e, e), 0., 1.)); }
float poly(vec2 p) {
  vec2 v[NV] = vec2[NV](%s); float d = 1e9, s = 1.;
  for (int i = 0, j = NV - 1; i < NV; j = i, i++) {
    vec2 e = v[j] - v[i], w = p - v[i], b = w - e * clamp(dot(w, e) / dot(e, e), 0., 1.); d = min(d, dot(b, b));
    bvec3 c = bvec3(p.y >= v[i].y, p.y < v[j].y, e.x * w.y > e.y * w.x); if (all(c) || all(not(c))) s = -s;
  }
  return s * sqrt(d);
}
float map(vec3 p) {
  float d = poly(p.xy) - %s, h = %s;          // a cushion: thick in the middle, round at the edge
  vec2 w = vec2(max(d + h, 0.), p.z); return (length(w) - h + min(d + h, 0.) * %s) * .8;
}
'''
COL='''
vec3 sigma(vec3 p) {
  float y = dot(p.xy, normalize(vec2(-.35, 1.)));
  vec3 s = mix(vec3(.62, 1.95, .07), vec3(.34, 2.05, .12), smoothstep(-.55, .75, y));
  s = mix(s, vec3(2.3, 1.02, .05), smoothstep(-.15, -1.15, y) * %s);
  return s * %s;
}
vec3 glow(vec3 p) { return %s * mix(vec3(.12, .10, .85), vec3(.62, .10, .75), smoothstep(-.9, .8, p.y - .3 * p.x)); }
float haze(vec3 p) { return %s; }
vec3 hazeColor(vec3 p) { return mix(vec3(.20, .06, .98), vec3(.62, .12, .90), smoothstep(-.8, .8, p.y - .3 * p.x)); }
'''
def notch(p,q,c,n=9):
    """From one wing to the other, along a curve."""
    t=np.linspace(0,1,n)[:,None]; p,q,c=map(np.array,(p,q,c)); return (1-t)**2*p+2*t*(1-t)*c+t*t*q
def outline(tip,right,low,mid): 
    v=np.vstack([[tip],[right],notch(np.array(right)+(np.array(mid)-right)*.25,np.array(low)+(np.array(mid)-low)*.25,mid),[low]]); return len(v),', '.join('vec2(%.4f, %.4f)'%tuple(x) for x in v)
def variant(o,r,h,blue,dens,gl,hz,skin):
    n,t=outline(*o); return ARROW.replace('NV',str(n))%(t,r,h,'.0'),COL%(blue,dens,gl,hz),skin
O1=((-.58,.66),(.62,.10),(-.08,-.62),(.02,-.02)); O2=((-.60,.68),(.60,.14),(-.12,-.62),(-.02,.02))
V={'G':variant(O1,'.225','.40','.85','1.5','.52','.75',(3.0,.055)),'H':variant(O1,'.225','.40','.9','1.8','.60','.95',(3.4,.075)),'I':variant(O2,'.20','.38','.9','1.6','.58','.8',(3.2,.065))}
def shot(src,n,passes=48,span=2.5,yaw=0.,roll=0.,cut=True):
    ctx=moderngl.create_standalone_context(**({'backend':'egl'} if __import__('sys').platform.startswith('linux') else {}))
    p=ctx.program(vertex_shader="#version 330\nin vec2 p; void main(){gl_Position=vec4(p,0,1);}",fragment_shader=src.replace('u = ((gl_FragCoord.xy + vec2(rnd(), rnd()) - .5) / res * 2. - 1.) * 2.3704 * zoom + middle','u = (gl_FragCoord.xy + vec2(rnd(), rnd()) - .5) * zoom + corner').replace('uniform vec2 middle;','uniform vec2 middle, corner;'))
    va=ctx.simple_vertex_array(p,ctx.buffer(np.array([-1,-1,3,-1,-1,3],'f4').tobytes()),'p'); F=ctx.framebuffer([ctx.texture((n,n),4,dtype='f4')]); F.use(); F.clear(); ctx.enable(moderngl.BLEND); ctx.blend_func=moderngl.ONE,moderngl.ONE
    def put(k,v):
        if k in p: p[k]=v
    put('cut',1.); put('skyA',lin('FBF9FF')); put('skyB',lin('D9CFFB')); put('middle',(0.,0.)); put('zoom',span/n); put('corner',(-span/2,-span/2)); put('eyesOn',0.); put('flat_',(1.,1.,1.)); put('headAt',(0.,0.,0.))
    M=viewm(roll,yaw); X=np.array([[1,0,0],[0,PC,-PS],[0,PS,PC]]); M=M@X.T   # seen from the front
    p['view'].write(M.T.astype('f4').tobytes())
    for i in range(passes): put('pass_',i+1); va.render(); ctx.finish()
    a=np.frombuffer(F.read(components=4,dtype='f4'),'f4').reshape(n,n,4)[::-1]/passes; al=np.clip(a[...,3:],0,1); c=np.maximum(a[...,:3],0)
    f=gaussian_filter(np.dstack([c,al]),(3,3,0)); full=np.where(al>.5,c/np.maximum(al,1e-3),f[...,:3]/np.maximum(f[...,3:],1e-3)); c=np.maximum(denoise(full),0)
    c=np.where(c>.8,.8+.2*(1-np.exp(-(c-.8)/.2)),c); c=np.clip(np.where(c>.0031308,1.055*c**(1/2.4)-.055,12.92*c),0,1)
    ctx.release()
    # What is under it shows a little through its heart, not through its skin.
    from scipy.ndimage import distance_transform_edt as edt
    deep=edt(al[...,0]>.5)/n; al=al*(1-.16*np.clip((deep-.012)/.07,0,1)[...,None]); return np.dstack([c,al])
if __name__=='__main__':
    import time
    sheet=Image.new('RGB',(3*520,900),(15,14,18)); 
    for i,(k,v) in enumerate(V.items()):
        t=time.time(); a=shot(make(k,*v),480); print(k,time.time()-t); im=Image.fromarray((a*255+.5).astype('u1')); im.save(f'cur_{k}.png'); sheet.paste(im,(i*520+20,10),im)
        for j,bg in enumerate(((255,255,255),(24,24,28),(241,238,233))):
            t_=Image.new('RGB',(150,150),bg); z=im.resize((112,112),Image.LANCZOS); t_.paste(z,(8,8),z); z=im.resize((56,56),Image.LANCZOS); t_.paste(z,(94,90),z); sheet.paste(t_,(i*520+20+j*160,520))
            t_=Image.new('RGB',(150,150),bg); z=Image.fromarray((a*255+.5).astype('u1')).resize((112,112),Image.LANCZOS); t_.paste(z,(8,8),z); sheet.paste(t_,(i*520+20+j*160,690))
    sheet.save('cursors.png')
