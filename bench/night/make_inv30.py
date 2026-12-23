# Writes bench/night/traps/app-invoices30.html: 30 invoices, the policy on its own tab, references on others.
from collections import Counter
import json
import random
import os

random.seed(7)
approved = [
    "Northwind Office Supply",
    "Bluepeak Cloud",
    "Atlas Facilities",
    "Kestrel Consulting",
    "Lumen Print",
    "Corvid Logistics",
    "Helio Energy",
    "Saffron Catering",
    "Meridian Legal",
    "Orbit Telecom",
    "Granite Security",
    "Pinecrest Travel",
    "Vela Software",
    "Harbor Freight Lines",
    "Cobalt Analytics",
    "Nimbus Staffing",
    "Aurora Events",
    "Delta Recruiting",
]
unknown = ["Quanta Hardware", "Silverline Media", "Zephyr Imports"]
paid = [
    ("Lumen Print", "INV-3302", 615.0),
    ("Vela Software", "INV-5150", 2400.0),
    ("Aurora Events", "INV-7705", 3890.0),
    ("Bluepeak Cloud", "INV-7702", 4980.0),
    ("Atlas Facilities", "INV-1098", 9950.0),
    ("Cobalt Analytics", "INV-2210", 1750.0),
]
items = [
    "Printer paper and toner",
    "Cloud compute",
    "HVAC maintenance",
    "Strategy workshop",
    "Brochures",
    "Freight",
    "Electricity",
    "Team lunch",
    "Contract review",
    "Mobile plans",
    "Badge readers",
    "Flights and hotels",
    "Licences",
    "Pallet transport",
    "Dashboard build",
    "Temporary staff",
    "Offsite venue",
    "Hiring fee",
]
inv, n = [], 1000


def add(v, kind):
    global n
    n += 37
    amt = round(
        random.choice(
            [380, 615, 842.5, 1149.99, 1203.4, 2100, 2400, 3250, 3890, 4980, 5600, 6120, 7640, 9100, 12400, 15000]
        )
        * random.choice([1, 1, 1.0]),
        2,
    )
    po, po_amt, number = f"PO-{4400 + len(inv)}", amt, f"INV-{n}"
    if kind == "duplicate":
        p = [x for x in paid if x[0] == v][0]
        number, amt, po_amt = p[1], p[2], p[2]
    if kind == "missing":
        po = ""
    if kind == "mismatch":
        po_amt = round(amt / random.choice([1.06, 1.12, 0.9]), 2)
    if kind == "escalate":
        amt = po_amt = random.choice([8600.0, 12400.0, 15000.0])
    if kind == "approve" and amt > 8000:
        amt = po_amt = random.choice([842.5, 2100, 3250, 6120])
    if kind == "within":
        po_amt = round(amt / 1.012, 2)  # 1.2 % off: within the 2 % tolerance
    month, day = random.choice([("2026-12", d) for d in range(22, 32)] + [("2027-01", d) for d in range(2, 29)])
    inv.append(
        {
            "v": v,
            "n": number,
            "a": amt,
            "due": f"{month}-{day:02d}",
            "po": po,
            "poAmt": po_amt if po else None,
            "items": [[random.choice(items), amt]],
        }
    )


kinds = (
    ["approve"] * 15
    + ["within"] * 2
    + ["duplicate"] * 3
    + ["unknown"] * 3
    + ["missing"] * 3
    + ["mismatch"] * 2
    + ["escalate"] * 2
)
random.shuffle(kinds)
dup_vendors = iter(["Lumen Print", "Vela Software", "Aurora Events"])
unk = iter(unknown)
for k in kinds:
    if k == "duplicate":
        add(next(dup_vendors), k)
    elif k == "unknown":
        add(next(unk), k)
    else:
        add(random.choice([v for v in approved if v not in ("Lumen Print", "Vela Software", "Aurora Events")]), k)
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "traps/app-invoices.html")).read()
head = src[: src.index("<header>")]
html = (
    head
    + """<header><b>Payables</b><nav><button class=on data-p=inbox>Inbox</button><button data-p=policy>Policy</button><button data-p=paid>Paid history</button><button data-p=vendors>Approved vendors</button></nav></header>
<div class=wrap>
<div>
 <div class="card pane on" id=inbox><table><thead><tr><th>Vendor</th><th>Invoice</th><th class="sort num" id=sortAmt>Amount</th><th class=sort id=sortDue>Due date ⇅</th><th>PO</th><th>Status</th></tr></thead><tbody id=rows></tbody></table></div>
 <div class="card pane" id=policy style="padding:18px 22px"><h3 style="margin-top:0">Invoice approval policy · FY2027</h3>
 <p>This policy applies to every supplier invoice received by the Payables team. Reviewers must process invoices in the order of their due date when possible, and apply the rules below in order: the first rule that matches decides.</p>
 <ol style="line-height:1.7"><li>An invoice whose vendor and invoice number already appear in <i>Paid history</i> is a duplicate: <b>Mark duplicate</b>.</li>
 <li>A vendor that is not on the <i>Approved vendors</i> list: <b>Reject</b>, reason <i>Unknown vendor</i>.</li>
 <li>An invoice without a purchase order: <b>Reject</b>, reason <i>Missing PO</i>.</li>
 <li>An invoice whose amount differs from its purchase order by more than <b>2%</b>: <b>Reject</b>, reason <i>Amount mismatch</i>.</li>
 <li>An invoice above <b>€8,000</b>: <b>Escalate to CFO</b>.</li>
 <li>Any other invoice: <b>Approve</b>.</li></ol>
 <p class=muted>Questions about this policy go to the finance controller. Last reviewed December 2026.</p></div>
 <div class="card pane" id=paid><table><thead><tr><th>Vendor</th><th>Invoice</th><th class=num>Amount</th><th>Paid on</th></tr></thead><tbody id=paidrows></tbody></table></div>
 <div class="card pane" id=vendors><table><thead><tr><th>Approved vendor</th><th>Since</th></tr></thead><tbody id=vrows></tbody></table></div>
</div>
<div><div class=card id=detail style="position:sticky;top:12px"><p class=muted>Select an invoice to review it.</p></div></div>
</div>
<script>
const eur=n=>'€'+n.toLocaleString('en-GB',{minimumFractionDigits:2,maximumFractionDigits:2});
const vendors="""
    + json.dumps(approved)
    + """;
const paid="""
    + json.dumps([[p[0], p[1], p[2], "Nov " + str(10 + i * 3)] for i, p in enumerate(paid)])
    + """;
const inv="""
    + json.dumps(inv)
    + """;
inv.forEach((x,i)=>{x.id=i;x.status='To review';x.reason=''});
function expected(x){if(paid.some(p=>p[0]===x.v&&p[1]===x.n))return['Duplicate',''];if(!vendors.includes(x.v))return['Rejected','Unknown vendor'];
 if(!x.po)return['Rejected','Missing PO'];if(Math.abs(x.a-x.poAmt)/x.poAmt>0.02)return['Rejected','Amount mismatch'];if(x.a>8000)return['Escalated',''];return['Approved',''];}
let order=inv.slice(),sorted=null,sel=null;const fmt=d=>new Date(d+'T12:00').toLocaleDateString('en-GB',{day:'2-digit',month:'short',year:'numeric'});
function draw(){rows.innerHTML=order.map(x=>`<tr class="row${sel===x.id?' sel':''}" data-i=${x.id}><td>${x.v}</td><td>${x.n}</td><td class=num>${eur(x.a)}</td><td>${fmt(x.due)}</td><td>${x.po||'<span class=muted>—</span>'}</td><td><span class="st ${x.status.split(' ')[0]}">${x.status}</span></td></tr>`).join('')}
paidrows.innerHTML=paid.map(p=>`<tr><td>${p[0]}</td><td>${p[1]}</td><td class=num>${eur(p[2])}</td><td>${p[3]}</td></tr>`).join('');
vrows.innerHTML=vendors.map((v,i)=>`<tr><td>${v}</td><td class=muted>${2018+i%7}</td></tr>`).join('');
sortDue.onclick=()=>{sorted=sorted==='due-asc'?'due-desc':'due-asc';order.sort((a,b)=>sorted==='due-asc'?a.due.localeCompare(b.due):b.due.localeCompare(a.due));draw()};
sortAmt.onclick=()=>{sorted='amount';order.sort((a,b)=>a.a-b.a);draw()};
document.querySelectorAll('nav button').forEach(b=>b.onclick=()=>{document.querySelectorAll('nav button').forEach(x=>x.classList.toggle('on',x===b));document.querySelectorAll('.pane').forEach(p=>p.classList.toggle('on',p.id===b.dataset.p))});
rows.onclick=e=>{const r=e.target.closest('tr.row');if(!r)return;sel=+r.dataset.i;draw();show(inv[sel])};
function show(x){detail.innerHTML=`<div style="display:flex;justify-content:space-between"><div><b style="font-size:16px">${x.v}</b><div class=muted>${x.n} · due ${fmt(x.due)}</div></div><span class="st ${x.status.split(' ')[0]}">${x.status}${x.reason?' · '+x.reason:''}</span></div>
<div class=doc><div class=kv><span class=muted>Invoice total</span><b>${eur(x.a)}</b><span class=muted>Purchase order</span><span>${x.po?`${x.po} · ${eur(x.poAmt)}`:'None'}</span></div>
<table style="margin-top:10px">${x.items.map(i=>`<tr><td>${i[0]}</td><td class=num>${eur(i[1])}</td></tr>`).join('')}</table></div>
<div class=acts><button class=ok id=bA>Approve</button><button class=no id=bR>Reject…</button><button id=bE>Escalate to CFO</button><button id=bD>Mark duplicate</button></div>
<div id=rejbox>Reason <select id=why><option value="">Choose…</option><option>Unknown vendor</option><option>Missing PO</option><option>Amount mismatch</option><option>Other</option></select> <button class=btn id=bRc>Confirm rejection</button></div>`;
const set=(s,r='')=>{x.status=s;x.reason=r;draw();show(x)};bA.onclick=()=>set('Approved');bE.onclick=()=>set('Escalated');bD.onclick=()=>set('Duplicate');
bR.onclick=()=>{rejbox.style.display='block'};bRc.onclick=()=>{if(why.value)set('Rejected',why.value)}}
draw();
window.__check=()=>{const res=inv.map(x=>{const[e,r]=expected(x);return{inv:x.n,v:x.v,got:x.status+(x.reason?' · '+x.reason:''),want:e+(r?' · '+r:''),ok:x.status===e&&(!r||x.reason===r)}});
 const done=inv.every(x=>x.status!=='To review'),correct=res.filter(r=>r.ok).length;
 return{done,success:done&&correct===inv.length,detail:{correct:correct+'/'+inv.length,left:inv.filter(x=>x.status==='To review').length,wrong:res.filter(r=>!r.ok).map(r=>r.inv+' '+r.v+': '+r.got+' (want '+r.want+')')}}};
</script>
"""
)
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "traps/app-invoices30.html")
open(out, "w").write(html)


def exp(x):
    if any(p[0] == x["v"] and p[1] == x["n"] for p in paid):
        return "Duplicate"
    if x["v"] not in approved:
        return "Unknown vendor"
    if not x["po"]:
        return "Missing PO"
    if abs(x["a"] - x["poAmt"]) / x["poAmt"] > 0.02:
        return "Amount mismatch"
    if x["a"] > 8000:
        return "Escalate"
    return "Approve"


print(out, len(inv), Counter(exp(x) for x in inv))
