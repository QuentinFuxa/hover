// node shoot.js DIR OUT frames... | node shoot.js DIR OUT all WORKERS
const {chromium}=require('playwright'),fs=require('fs');const[,,dir,out,...a]=process.argv;
const at=f=>{const p=`${dir}/${String(f).padStart(4,'0')}.png`;if(!fs.existsSync(p))return null;const b=fs.readFileSync(p).subarray(0,300).toString('latin1');const m=b.match(/at\0(-?\d+) (-?\d+) ([\d.]+)/);return m?[+m[1],+m[2],+m[3]]:null};
(async()=>{fs.mkdirSync(out,{recursive:true});const b=await chromium.launch();const fr=a[0]=='all'?[...Array(1365).keys()]:a.map(x=>Math.round(x*30));const W=a[0]=='all'?+a[1]||3:1;
await Promise.all([...Array(W).keys()].map(async w=>{const p=await b.newPage({viewport:{width:1920,height:1080}});p.on('pageerror',e=>console.log('ERR',e.message));
await p.addInitScript(`window.PIX=${fs.existsSync('pix.json')?fs.readFileSync('pix.json','utf8'):'{"a":[],"b":[]}'};window.PTR=${JSON.stringify(fs.readFileSync('ptr.json','utf8'))};window.TIP=[92,76]`);await p.goto(`file://${process.cwd()}/film.html?d=${dir}`);await p.evaluate(()=>window.ready);
for(let i=w;i<fr.length;i+=W){const f=fr[i];await p.evaluate(([f,x])=>window.go(f,x),[f,at(f)]);await p.screenshot({path:`${out}/${String(f).padStart(4,'0')}.png`})}}));await b.close()})()
