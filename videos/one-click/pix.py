"""What Hover would measure on this very mock: FrameDiff.change, radius 70 of 1000, a 48 x 48 thumbnail in grey."""
import subprocess,os,json,numpy as np
from PIL import Image
env={**os.environ,'NODE_PATH':subprocess.check_output(['npm','root','-g'],text=True).strip()}
js='''const{chromium}=require('playwright'),fs=require('fs');(async()=>{const b=await chromium.launch(),p=await b.newPage({viewport:{width:1920,height:1080}});await p.addInitScript(`window.PIX={a:Array(2304).fill(0),b:Array(2304).fill(0)};window.PTR=${JSON.stringify(fs.readFileSync('ptr.json','utf8'))};window.TIP=[92,76]`);await p.goto('file://'+process.cwd()+'/film.html?d=x');await p.evaluate(()=>window.ready);for(const[n,f]of[['pa',360],['pb',690]]){await p.evaluate(f=>window.go(f,null),f);await p.evaluate(()=>{for(const i of ['fx','cur','over'])document.getElementById(i).style.display='none'});await p.screenshot({path:n+'.png',clip:{x:60,y:60,width:860,height:600}})}await b.close()})()'''
subprocess.run(['node','-e',js],env=env,check=True)
t=[]
for n in('pa','pb'):
    g=Image.open(n+'.png').convert('L'); x,y=277,643; w,h=g.size
    t.append(np.asarray(g.crop((round((x-70)/1000*w),round((y-70)/1000*h),round((x+70)/1000*w),round((y+70)/1000*h))).resize((48,48),Image.BICUBIC,reducing_gap=3)).astype(int))
print('mean difference',np.abs(t[0]-t[1]).mean()); json.dump({'a':t[0].ravel().tolist(),'b':t[1].ravel().tolist()},open('pix.json','w'))
