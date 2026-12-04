"""ASKODOX Command Center console (premium SaaS shell).

One self-contained page at /admin/console. It holds no secrets and no data:
everything comes from the existing, permission-checked /admin/cc APIs with
the owner key or a staff token (kept in sessionStorage for the tab only).
Resource pages are generated from /admin/cc/platform/schema, so every
platform resource gets the same controls: add, edit, view, delete, lifecycle
actions, duplicate, archive/restore, search, filter, sort, export and audit
history. The older /admin page stays available.
"""
import json

from fastapi import APIRouter
from fastapi.responses import HTMLResponse

from app.api.routes.admin_console_nav import NAV, SEARCH_WORDS

router = APIRouter(tags=["admin-console"])

PAGE = r'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ASKODOX Console</title><link rel="icon" href="data:image/svg+xml,%3Csvg xmlns=%22http://www.w3.org/2000/svg%22 viewBox=%220 0 108 108%22%3E%3Crect width=%22108%22 height=%22108%22 rx=%2224%22 fill=%22%23120A24%22/%3E%3Cpath fill=%22%239B6BFF%22 d=%22M57.5,26.5 L66,26.5 L86,54 L66,81.5 L57.5,81.5 Z%22/%3E%3Cpath fill=%22none%22 stroke=%22%23fff%22 stroke-width=%225%22 d=%22M52,27 C40,22 22,32 21,46 C16,54 20,70 28,73 C32,80 44,84 52,80 Z%22/%3E%3C/svg%3E">
<style>
:root{--bg:#f4f6fb;--panel:#fff;--ink:#101828;--muted:#667085;--line:#e4e7ec;--brand:#5b3df5;--brand2:#7a5af8;
--side:#0f1629;--side2:#1a2340;--ok:#067647;--okbg:#dcfae6;--warn:#b54708;--warnbg:#fef0c7;--bad:#b42318;--badbg:#fee4e2;
--info:#175cd3;--infobg:#d1e9ff;--grey:#475467;--greybg:#f2f4f7;font-family:Inter,system-ui,-apple-system,Segoe UI,Roboto,sans-serif;color:var(--ink)}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#0b1020;--panel:#121a2e;--ink:#e6e9f2;--muted:#98a2b3;--line:#253050;
--greybg:#1d2742;--okbg:#0b3b24;--warnbg:#4a2a06;--badbg:#4a1210;--infobg:#0b2a55}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink)}
.app{display:grid;grid-template-columns:248px 1fr;min-height:100vh}
aside{background:var(--side);color:#cfd6e6;padding:18px 12px;position:sticky;top:0;height:100vh;overflow:auto}
.logo{display:flex;align-items:center;gap:10px;padding:4px 10px 18px;color:#fff;font-weight:800;font-size:17px;letter-spacing:.2px}
.logo i{width:30px;height:30px;border-radius:9px;background:linear-gradient(135deg,var(--brand),#22c1ee);display:inline-block}
.grp{font-size:11px;text-transform:uppercase;letter-spacing:.8px;color:#7d89a8;padding:14px 10px 6px}
aside a{display:flex;align-items:center;justify-content:space-between;padding:8px 10px;border-radius:8px;color:#cfd6e6;text-decoration:none;font-size:14px;cursor:pointer}
aside a:hover{background:var(--side2);color:#fff}aside a.on{background:var(--brand);color:#fff}
aside a .n{font-size:11px;background:#ffffff22;border-radius:99px;padding:1px 7px}
main{min-width:0}
.top{display:flex;align-items:center;gap:12px;padding:12px 22px;background:var(--panel);border-bottom:1px solid var(--line);position:sticky;top:0;z-index:5}
.top .search{flex:1;position:relative}.top input.q{width:100%;max-width:520px;padding:9px 12px 9px 34px;border-radius:10px;border:1px solid var(--line);background:var(--bg);color:var(--ink)}
.top .search:before{content:"⌕";position:absolute;left:12px;top:6px;color:var(--muted);font-size:17px}
.hits{position:absolute;top:42px;left:0;width:520px;max-width:100%;background:var(--panel);border:1px solid var(--line);border-radius:12px;box-shadow:0 12px 40px #0002;display:none;max-height:60vh;overflow:auto}
.hits div{padding:9px 12px;border-bottom:1px solid var(--line);cursor:pointer;font-size:13px}.hits div:hover{background:var(--greybg)}
.who{font-size:13px;color:var(--muted);white-space:nowrap}
.page{padding:22px;max-width:1320px}
h1{font-size:22px;margin:0 0 4px}.sub{color:var(--muted);font-size:13px;margin-bottom:18px}
.kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px;margin-bottom:16px}
.kpi,.card{background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:14px 16px;box-shadow:0 1px 2px #1018280d}
.kpi .l{font-size:12px;color:var(--muted)}.kpi .v{font-size:24px;font-weight:800;margin-top:6px}.kpi .s{font-size:12px;color:var(--muted);margin-top:2px}
.cols{display:grid;grid-template-columns:repeat(auto-fit,minmax(360px,1fr));gap:14px}
.card h3{margin:0 0 10px;font-size:14px}
.badge{display:inline-flex;align-items:center;gap:5px;font-size:11.5px;font-weight:700;padding:3px 9px;border-radius:99px;background:var(--greybg);color:var(--grey);white-space:nowrap}
.badge:before{content:"";width:6px;height:6px;border-radius:99px;background:currentColor}
.b-ok{background:var(--okbg);color:var(--ok)}.b-warn{background:var(--warnbg);color:var(--warn)}.b-bad{background:var(--badbg);color:var(--bad)}.b-info{background:var(--infobg);color:var(--info)}
.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:12px}
input,select,textarea{font:inherit;border:1px solid var(--line);border-radius:9px;padding:8px 10px;background:var(--panel);color:var(--ink)}
textarea{width:100%;min-height:80px}
button{font:inherit;font-weight:600;border:1px solid var(--line);background:var(--panel);color:var(--ink);border-radius:9px;padding:8px 12px;cursor:pointer}
button.p{background:var(--brand);border-color:var(--brand);color:#fff}button.d{color:var(--bad)}button:disabled{opacity:.5;cursor:default}
table{width:100%;border-collapse:collapse;font-size:13px}th{font-size:11.5px;text-transform:uppercase;letter-spacing:.4px;color:var(--muted);text-align:left;padding:9px 10px;border-bottom:1px solid var(--line);cursor:pointer;white-space:nowrap}
td{padding:10px;border-bottom:1px solid var(--line);vertical-align:top}tr.r:hover td{background:var(--greybg);cursor:pointer}
.tbl{background:var(--panel);border:1px solid var(--line);border-radius:14px;overflow:auto}
.empty{padding:28px;text-align:center;color:var(--muted)}
.drawer{position:fixed;top:0;right:0;width:min(560px,100%);height:100vh;background:var(--panel);border-left:1px solid var(--line);box-shadow:-20px 0 60px #0003;z-index:20;display:none;flex-direction:column}
.drawer.show{display:flex}.dh{padding:16px 18px;border-bottom:1px solid var(--line);display:flex;justify-content:space-between;align-items:center;gap:8px}
.db{padding:16px 18px;overflow:auto;flex:1}.df{padding:12px 18px;border-top:1px solid var(--line);display:flex;flex-wrap:wrap;gap:8px}
.f{display:flex;flex-direction:column;gap:5px;margin-bottom:12px;font-size:12.5px;color:var(--muted)}.f input,.f select,.f textarea{color:var(--ink);font-size:14px}
.qa{border:1px dashed var(--brand);margin-bottom:12px}.fs{align-self:flex-start;font-size:10.5px;font-weight:700;padding:1px 7px;border-radius:99px;background:var(--greybg);color:var(--grey)}.fs-FETCHED{background:var(--okbg);color:var(--ok)}.fs-REVIEW{background:var(--warnbg);color:var(--warn)}.fs-MISSING{background:var(--badbg);color:var(--bad)}.fs-TEMPLATE,.fs-PREVIOUS,.fs-DEFAULT{background:var(--infobg);color:var(--info)}.b-grey{background:var(--greybg);color:var(--grey)}details.pd{border:1px solid var(--line);border-radius:10px;padding:8px 12px;margin-bottom:10px}details.pd summary{cursor:pointer;margin-bottom:6px}
.f .req{color:var(--bad)}.err{color:var(--bad);font-size:13px;margin:6px 0}.okm{color:var(--ok);font-size:13px}
.funnel .row{display:grid;grid-template-columns:150px 1fr 60px;gap:8px;align-items:center;font-size:12.5px;margin:5px 0}
.funnel .track{background:var(--greybg);border-radius:6px;height:12px;overflow:hidden}.funnel .fill{height:12px;background:linear-gradient(90deg,var(--brand),var(--brand2));border-radius:6px}
.login{max-width:420px;margin:12vh auto;background:var(--panel);border:1px solid var(--line);border-radius:16px;padding:24px}
.login h2{margin:0 0 6px}.login input{width:100%;margin:8px 0}
.hist{font-size:12.5px;border-left:2px solid var(--line);padding-left:12px}.hist div{margin-bottom:10px}
.mono{font-family:ui-monospace,Menlo,monospace;font-size:12px}.muted{color:var(--muted)}.right{margin-left:auto}
.menu{display:none}
.logo svg{flex:none}
aside a small{color:#8f9ab8;font-size:12.5px}aside a.on small{color:#e9e4ff}aside a.sec{font-weight:600;margin-top:2px}aside a.sec.open{background:var(--side2)}
.sub-nav{margin:2px 0 8px 10px;border-left:1px solid #2a3558;padding-left:6px}.sub-nav .grp{padding:10px 8px 4px;font-size:10.5px}.sub-nav a{font-size:13px;padding:6px 8px}
.crumbs{display:flex;flex-wrap:wrap;align-items:center;gap:6px;font-size:12.5px;color:var(--muted);margin-bottom:10px}.crumbs a{cursor:pointer;color:var(--brand)}.crumbs .gbtn{margin-left:auto;font-size:12px;padding:5px 10px;background:var(--infobg);color:var(--info);border-color:transparent}
.guide{display:grid;grid-template-columns:1fr 1fr;gap:10px 18px;background:var(--panel);border:1px solid var(--line);border-left:4px solid var(--brand);border-radius:12px;padding:12px 14px;margin-bottom:16px;font-size:13px}.guide .muted{grid-column:1/-1;font-size:12px}
.errx{border-left:4px solid var(--bad);font-size:13px}
.stiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:14px;margin-bottom:24px}
.stile{display:flex;flex-direction:column;gap:8px;background:var(--panel);border:1px solid var(--line);border-top:4px solid var(--c);border-radius:16px;padding:16px;cursor:pointer;transition:transform .12s,box-shadow .12s}
.stile:hover,.tile:hover{transform:translateY(-2px);box-shadow:0 10px 28px #10182818}.stile .si{font-size:28px}.stile .st b{font-size:16px}.stile .sm{margin-top:auto;font-size:12px;color:var(--muted)}
.tw{font-size:12.5px;margin-top:4px;line-height:1.35}
.sechead{display:flex;gap:14px;align-items:flex-start;margin-bottom:8px}.sechead .si{font-size:34px;background:color-mix(in srgb,var(--c) 14%,transparent);border-radius:14px;padding:8px 10px;line-height:1}
.cath{font-size:13px;text-transform:uppercase;letter-spacing:.6px;color:var(--muted);margin:22px 0 10px}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:12px}
.tile{background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:13px 14px;cursor:pointer;transition:transform .12s,box-shadow .12s}.tile .tt{display:flex;justify-content:space-between;gap:6px;align-items:flex-start}
.todo{display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:12px;margin-bottom:8px}.tcard{border-left:4px solid var(--warn);font-size:13px}.tcard.lvl-red{border-left-color:var(--bad)}.okcard{border-left:4px solid var(--ok)}
@media(max-width:700px){.stiles{grid-template-columns:1fr 1fr;gap:10px}.stile{padding:12px}.stile .si{font-size:22px}.stile .tw{display:none}.tiles{grid-template-columns:1fr}.guide{grid-template-columns:1fr}.top .search{min-width:0}}
@media(max-width:900px){#env,.who{display:none}.hits{width:92vw}.app{grid-template-columns:1fr}aside{position:fixed;left:-260px;width:248px;z-index:30;transition:left .2s}aside.open{left:0}.menu{display:inline-block}.page{padding:14px}}
</style></head><body>
<div id="login" class="login" style="display:none">
  <h2>ASKODOX Console</h2><div class="muted">Owner admin key లేదా మీ staff token తో sign in చేయండి.</div>
  <input id="cred" type="password" placeholder="Admin key or staff token (stf_...)" autocomplete="off">
  <button class="p" onclick="signIn()">Sign in చేయండి</button> <span id="lerr" class="err"></span>
  <div id="otpbox" style="display:none;margin-top:12px"><div class="muted" id="otpmsg"></div>
    <input id="otp" inputmode="numeric" maxlength="6" placeholder="6-digit code" autocomplete="one-time-code">
    <button class="p" onclick="otpVerify()">Code సరిచూడండి</button> <button onclick="otpStart()">Code మళ్ళీ పంపండి</button></div>
</div>
<div id="app" class="app" style="display:none">
  <aside id="side"></aside>
  <main>
    <div class="top">
      <button class="menu" onclick="document.querySelector('#side').classList.toggle('open')">☰</button>
      <div class="search"><input class="q" id="q" placeholder="Pages, records వెతకండి…" oninput="globalSearch(this.value)"><div class="hits" id="hits"></div></div>
      <span id="env"></span><span class="who" id="who"></span><button onclick="signOut()">Sign out</button>
    </div>
    <div class="page"><div id="crumbs"></div><div id="page"></div></div>
  </main>
</div>
<div class="drawer" id="drawer"><div class="dh"><b id="dt"></b><button onclick="closeDrawer()">✕</button></div><div class="db" id="db"></div><div class="df" id="df"></div></div>
<script>
let CRED=sessionStorage.getItem("askodox_console")||"", ME=null, SCHEMA=null, VIEW="home", STATE={};
const esc=x=>String(x??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const hdr=()=>CRED.startsWith("stf_")?{"X-ASKODOX-Staff-Token":CRED}:CRED.startsWith("sts.")?{"X-ASKODOX-Staff-Session":CRED}:{"X-ASKODOX-Admin-Key":CRED};
let OWNERKEY="";
async function call(path,method="GET",body){const r=await fetch(path.startsWith("/")?path:"/admin/cc/"+path,{method,headers:{...hdr(),...(body!==undefined?{"Content-Type":"application/json"}:{})},body:body===undefined?undefined:JSON.stringify(body)});
  const t=await r.text();let d;try{d=t?JSON.parse(t):{}}catch(e){d=t}if(!r.ok){const er=new Error(typeof d==="object"&&d.detail?(typeof d.detail==="string"?d.detail:JSON.stringify(d.detail)):(t||r.status));er.status=r.status;throw er}return d}
const can=p=>ME&&ME.permissions.includes(p);
function badge(s){s=String(s??"");const u=s.toUpperCase();let c="";
  if(["IN_STOCK","AFFILIATE","ACTIVE","LIVE","APPROVED","PAID","CONFIRMED","SETTLED","REDEEMED","RESOLVED","MET","OK","SENT","ENABLED","VERIFIED","ON_TRACK","GREEN","EXECUTED","ON","TEST_MODE_VERIFIED","TEST_VERIFIED","TEST_PAID"].includes(u))c="b-ok";
  else if(["PENDING_REVIEW","PENDING","TEST","SCHEDULED","EXPECTED","DUE_SOON","IN_PROGRESS","CREATED","CLAIMED","LOCKED","PARTIALLY_REFUNDED","WAITING_FOR_USER","DRAFT","OPEN","ORANGE","PENDING_APPROVAL","PROPOSED","APPROVAL","POSSIBLE","DEGRADED","CONFIGURED","CONFIGURED_NOT_VERIFIED"].includes(u))c="b-warn";
  else if(["OUT_OF_STOCK","DISABLED","ERROR","FAILED","REJECTED","DISPUTED","OVERDUE","BREACHED","REVERSED","BLOCKED","URGENT","CRITICAL","RED","ALERTED","OWNER ONLY","PRIVACY_PAUSED","CHECK_FAILED","QUOTA_EXHAUSTED"].includes(u))c="b-bad";
  else if(["UNKNOWN","ORGANIC","COMMISSION UNKNOWN","NEEDS_CONFIGURATION","AVAILABLE","HIGH","INFO"].includes(u))c="b-info";
  return '<span class="badge '+c+'">'+esc(s.replace(/_/g," "))+'</span>'}
const money=v=>{if(v==null)return "—";const n=Number(v);return "₹"+n.toLocaleString("en-IN",Number.isInteger(n)?{}:{minimumFractionDigits:2,maximumFractionDigits:2})};
const when=v=>v?new Date(v).toLocaleString():"—";

/* ------------------------------------------------------------ navigation -- */
/* ONE map (admin_console_nav.py): main heading -> category -> page, each page once. */
const NAV=__NAV_JSON__;const SEARCH_WORDS=__SEARCH_WORDS_JSON__;
const ITEMS={};NAV.forEach(s=>s.cats.forEach(c=>c.items.forEach(i=>{ITEMS[i.id]={i,s,c}})));
const resOf=n=>(SCHEMA&&SCHEMA.resources||[]).find(x=>x.name===n);
function itemOk(i){if(i.res){const r=resOf(i.res);return !!r&&can(r.permission+":view")}return can(i.perm)}
const visItems=c=>c.items.filter(itemOk);
const visCats=s=>s.cats.filter(c=>visItems(c).length);
const visSecs=()=>NAV.filter(s=>visCats(s).length);
const pend=id=>(STATE.pending||{})[id]||0;
const secPend=s=>s.cats.reduce((a,c)=>a+visItems(c).reduce((b,i)=>b+pend(i.id),0),0);
const secOf=v=>v.startsWith("sec:")?NAV.find(s=>s.id===v.slice(4)):(ITEMS[v]||{}).s;
const labelOf=v=>(ITEMS[v]||{}).i?ITEMS[v].i.label:"";
const LOGO='<svg viewBox="0 0 108 108" width="30" height="30" aria-hidden="true"><defs><linearGradient id="lgb" x1="22" y1="24" x2="54" y2="84" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#A98BFF"/></linearGradient><linearGradient id="lga" x1="58" y1="26" x2="88" y2="82" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#D4BCFF"/><stop offset=".45" stop-color="#9B6BFF"/><stop offset="1" stop-color="#5B2EE6"/></linearGradient></defs><rect width="108" height="108" rx="24" fill="#120A24"/><g fill="none" stroke="url(#lgb)" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"><path d="M52,26.5 C48.5,23.5 42.5,23 39,26.5 C33.5,24.5 27.5,28 27,33.5 C21.5,35 19,40.5 21,45.5 C17,49.5 17,56.5 21,60 C18.5,65.5 21.5,71.5 27.5,72.5 C29,78.5 35,82 41,80 C44.5,82.5 49.5,82.5 52,80 L52,26.5"/><path stroke-width="3" d="M52,42 L38,42 L33,37 M52,57 L36,57 L31,52 M52,34 L44,34 M52,65 L45,65 L40,70"/></g><path fill="url(#lga)" fill-rule="evenodd" d="M57.5,26.5 L66,26.5 Q69,26.5 70.8,29 L86,51 Q88,54 86,57 L70.8,79 Q69,81.5 66,81.5 L57.5,81.5 Z M64,36.5 L64,71.5 L76.5,54 Z"/></svg>';
function renderNav(){const cur=secOf(VIEW);
  document.querySelector("#side").innerHTML='<div class="logo">'+LOGO+'<span>ASKO<b style="color:#b794ff">DOX</b></span></div>'+
   '<a class="'+(VIEW==="home"?"on":"")+'" onclick="go(\'home\')"><span>🏠 Home</span></a>'+
   visSecs().map(s=>{const open=cur&&cur.id===s.id,n=secPend(s);
     return '<a class="sec'+(VIEW==="sec:"+s.id?" on":"")+(open?" open":"")+'" onclick="go(\'sec:'+s.id+'\')"><span>'+s.icon+' '+esc(s.label)+'</span>'+(n?'<span class="n">'+n+'</span>':'')+'</a>'+
      (open?'<div class="sub-nav">'+visCats(s).map(c=>'<div class="grp">'+esc(c.label)+'</div>'+visItems(c).map(i=>'<a class="'+(VIEW===i.id?"on":"")+'" onclick="go(\''+i.id+'\')"><span>'+esc(i.label)+'</span>'+(pend(i.id)?'<span class="n">'+pend(i.id)+'</span>':'')+'</a>').join("")).join("")+'</div>':'')}).join("")+
   '<div class="grp">పాత screens</div><a href="/admin"><span>Classic admin <small>(త్వరలో తీసేస్తాం)</small></span></a>'}
function go(id){VIEW=id;location.hash=id;closeDrawer();document.querySelector("#side").classList.remove("open");renderNav();render()}
let GUIDE_OPEN=true;try{GUIDE_OPEN=localStorage.getItem("askodox_console_guide")!=="0"}catch(e){}
function toggleGuide(){GUIDE_OPEN=!GUIDE_OPEN;try{localStorage.setItem("askodox_console_guide",GUIDE_OPEN?"1":"0")}catch(e){}renderCrumbs()}
function renderCrumbs(){const el=document.querySelector("#crumbs");if(!el)return;if(VIEW==="home"){el.innerHTML="";return}
  const s=secOf(VIEW),x=ITEMS[VIEW];let h='<div class="crumbs"><a onclick="go(\'home\')">🏠 Home</a>';
  if(s)h+=' › <a onclick="go(\'sec:'+s.id+'\')">'+s.icon+' '+esc(s.label)+'</a>';
  if(x)h+=' › <span>'+esc(x.c.label)+'</span>';
  h+=(x?'<button class="gbtn" id="guide_btn" onclick="toggleGuide()">📘 Guide '+(GUIDE_OPEN?"▲":"▼")+'</button>':'')+'</div>';
  if(x&&GUIDE_OPEN){const i=x.i;h+='<div class="guide" id="page_guide"><div><b>ఇది ఏమిటి?</b> '+esc(i.what)+'</div>'+
    '<div><b>ఏం చేయాలి?</b> '+esc(i.do)+'</div>'+
    '<div class="muted">ఏదైనా fail అయితే, కింద red box ఎందుకో, ఏం చేయాలో చెబుతుంది.</div></div>'}
  el.innerHTML=h}
/* Why did this error come / what to do -- from the HTTP answer, ONE mixed Telugu-English text. */
const ERR_T={0:["Server అందలేదు (internet లేదా server down).","Internet చూసి reload చేయండి. ఇంకా వస్తే System › Incidents చూడండి."],
   400:["మీరు ఇచ్చిన ఒక value సరిగ్గా లేదు.","Message చదివి, ఆ field సరిచేసి మళ్ళీ try చేయండి."],
   401:["Sign-in గడువు అయిపోయింది, లేదా Key తప్పు.","Sign out చేసి, మీ key / staff token తో మళ్ళీ sign in చేయండి."],
   403:["మీ role కి ఈ పని చేసే permission లేదు.","People › Staff & Roles లో ఈ permission ఇవ్వమని owner ని అడగండి."],
   404:["ఈ item / feature ఈ server లో లేదు (delete అయింది, లేదా ఇంకా deploy కాలేదు).","List reload చేయండి. పూర్తి page ఇలా చెప్తే, server పాత version లో ఉంది."],
   409:["ఇప్పటి స్థితికి సరిపోలడం లేదు (ఇప్పటికే అయిపోయింది, లేదా వేరెవరో మార్చారు).","Reload చేసి, తాజా స్థితి చూసి మళ్ళీ try చేయండి."],
   422:["అవసరమైన field లేదు, లేదా format తప్పు.","* ఉన్న fields సరైన format లో నింపండి."],
   429:["తక్కువ time లో చాలా ప్రయత్నాలు — server తనను కాపాడుకుంటోంది.","ఒక నిమిషం ఆగి మళ్ళీ try చేయండి."],
   500:["ఈ పని చేస్తుండగా server లో error వచ్చింది.","ఒకసారి మళ్ళీ try చేయండి. మళ్ళీ వస్తే System › Incidents చూడండి — అక్కడ record అవుతుంది."],
   503:["ఒక బయటి service (లేదా ఈ feature) setup కాలేదు, లేదా down లో ఉంది.","System › Integration సిద్ధత open చేసి Check నొక్కండి."]};
function errWhy(e){const st=e&&e.status||0;return ERR_T[st]||ERR_T[st>=500?500:st>=400?400:0]}
function errText(e){const t=errWhy(e);return String(e&&e.message||e)+"\n\nఎందుకు? "+t[0]+"\nఏం చేయాలి? "+t[1]}
function explainError(e){const st=e&&e.status||0,m=String(e&&e.message||""),t=errWhy(e);
  return '<div class="card errx"><b>⚠️ పని పూర్తి కాలేదు</b>'+(m?'<div class="mono muted" style="margin:6px 0">'+esc(m)+(st?' (HTTP '+st+')':'')+'</div>':'')+
   '<div><b>ఎందుకు?</b> '+t[0]+'</div><div style="margin-top:6px"><b>ఏం చేయాలి?</b> '+t[1]+'</div></div>'}
async function render(){const p=document.querySelector("#page");renderCrumbs();p.innerHTML='<div class="muted">Load అవుతోంది…</div>';
  try{if(VIEW==="home")return await home();if(VIEW.startsWith("sec:"))return sectionPage(VIEW.slice(4));
    if(VIEW.startsWith("r:"))return await resourcePage(VIEW.slice(2));const f={commissions,wizard,kycqueue,dashboard,analytics,insights,sponsored,benefits,referrals,radioadmin,plansadmin,billingadmin,payments,ledger,rewards,transactions,support,accounts,integrations,flags,staff,audit,events,readiness,outbox,discovered,approvals,selfheal,revcmd,screenguide,setup,affproducts,affsources,affhub,smartentry,demand,workqueue,assistant,cfgbundle,outcomes,socialdm,workspace,sourcehealth,eadash,resultdiag,mobility,videoreports,apibilling,incidents,aicredits,shopretention,rechargeshops,guidefeedback,automations,phonereports,featurerequests}[VIEW];await (f||home)()}
  catch(e){p.innerHTML=explainError(e)}}
function tile(i){return '<div class="tile" data-id="'+esc(i.id)+'" onclick="go(\''+i.id+'\')"><div class="tt"><b>'+esc(i.label)+'</b>'+(pend(i.id)?'<span class="badge b-warn">'+pend(i.id)+' review కావాలి</span>':'')+'</div><div class="muted tw">'+esc(i.what)+'</div></div>'}
function sectionPage(id){const s=NAV.find(x=>x.id===id);if(!s)return home();
  document.querySelector("#page").innerHTML='<div class="sechead" style="--c:'+s.color+'"><span class="si">'+s.icon+'</span><div><h1>'+esc(s.label)+'</h1><div class="sub">'+esc(s.what)+'</div></div></div>'+
   visCats(s).map(c=>'<h3 class="cath">'+esc(c.label)+'</h3><div class="tiles">'+visItems(c).map(tile).join("")+'</div>').join("")}
async function home(){const pg=document.querySelector("#page");
  const secs=visSecs().map(s=>{const n=secPend(s),cnt=visCats(s).reduce((a,c)=>a+visItems(c).length,0);
    return '<div class="stile" data-sec="'+s.id+'" style="--c:'+s.color+'" onclick="go(\'sec:'+s.id+'\')"><div class="si">'+s.icon+'</div><div class="st"><b>'+esc(s.label)+'</b><div class="muted tw">'+esc(s.what)+'</div></div><div class="sm">'+cnt+' pages'+(n?' · <span class="badge b-warn">'+n+' review కావాలి</span>':'')+'</div></div>'}).join("");
  pg.innerHTML='<h1>Command Center</h1><div class="sub">Namaste '+esc(ME.name||"")+' 👋 కింద ఒక heading ఎంచుకోండి, లేదా ఈరోజు చూడాల్సినవి చదవండి.</div>'+
   '<h3 class="cath">ఈరోజు ఏమి చూడాలి</h3><div id="home_today"><div class="muted">Check చేస్తున్నాం…</div></div>'+
   '<h3 class="cath">అన్నీ ఒకే చోట</h3><div class="stiles">'+secs+'</div>';
  const out=[];const add=(lvl,title,todo,view,btn)=>out.push({lvl,title,todo,view,btn});
  try{if(can("overview:view")){const w=await call("staff/work-queue");(w.items||[]).filter(i=>i.count).slice(0,6).forEach(i=>{const x=i.explain||{};
      const v=String(i.where||"").includes("#")?String(i.where).split("#")[1]:"workqueue";add(i.severity||"orange",(i.icon||"")+" "+(x.what||i.title)+" · "+i.count,x.action||i.what_to_do||"",v,x.button||"Open చేయండి")})}}catch(e){}
  try{if(can("health:view")){const d=await call("incidents?language=te");
      (d.incidents||[]).filter(x=>x.severity!=="green").slice(0,4).forEach(x=>add(x.severity==="red"?"red":"orange","🚨 "+x.problem,x.solution+" (కారణం: "+x.reason+")","incidents","Incidents open చేయండి"))}}catch(e){}
  try{const d=STATE.dash||await call("platform/dashboard");const ig=d.integrations||{};
    if(ig.NEEDS_CONFIGURATION)add("orange","🔌 "+ig.NEEDS_CONFIGURATION+" connection(s) కి setup కావాలి","Key చేర్చే వరకు ఆ features పని చేయవు.","readiness","Integration సిద్ధత open చేయండి");
    (d.alerts||[]).slice(0,3).forEach(a=>add(a.severity==="HIGH"||a.severity==="CRITICAL"?"red":"orange","⚠️ "+a.title,a.suggestion||"","dashboard","Dashboard open చేయండి"))}catch(e){}
  const el=document.querySelector("#home_today");if(!el)return;
  el.innerHTML=out.length?'<div class="todo">'+out.map(t=>'<div class="card tcard lvl-'+esc(t.lvl)+'"><b>'+esc(t.title)+'</b>'+(t.todo?'<div style="margin-top:6px"><b>చేయండి:</b> '+esc(t.todo)+'</div>':'')+'<button style="margin-top:8px" onclick="go(\''+esc(t.view)+'\')">'+esc(t.btn)+' →</button></div>').join("")+'</div>'
   :'<div class="card okcard">✅ ఇప్పుడు అత్యవసరం ఏమీ లేదు.</div>'}

/* ---------------------------------------------------------------- auth -- */
async function signIn(){CRED=document.querySelector("#cred").value.trim()||CRED;try{await boot();sessionStorage.setItem("askodox_console",CRED)}catch(e){if(e.message==="owner_otp_required"){OWNERKEY=CRED;document.querySelector("#login").style.display="block";document.querySelector("#app").style.display="none";return otpStart()}document.querySelector("#lerr").textContent="Sign-in failed: "+e.message;document.querySelector("#login").style.display="block";document.querySelector("#app").style.display="none"}}
let OTPBUSY=false;
async function otpStart(){if(OTPBUSY)return;OTPBUSY=true;const m=document.querySelector("#otpmsg");document.querySelector("#otpbox").style.display="block";document.querySelector("#otp").value="";CRED=OWNERKEY;try{const d=await call("owner-otp/start","POST");m.textContent="మీ ASKODOX app కి ("+(d.sent_to||"")+") కొత్త code పంపాము. "+Math.round((d.valid_seconds||600)/60)+" నిమిషాల్లో ఈ కొత్త code టైప్ చేయండి.";}catch(e){m.textContent="Code పంపలేకపోయాము: "+e.message}finally{OTPBUSY=false}}
const OTPWHY={owner_otp_wrong:"Code తప్పు. Notification లోని కొత్త code మళ్ళీ చూసి టైప్ చేయండి.",owner_otp_expired:"Code గడువు అయిపోయింది. \"Code మళ్ళీ పంపండి\" నొక్కండి.",owner_otp_locked:"5 సార్లు తప్పు అయింది. \"Code మళ్ళీ పంపండి\" నొక్కండి.",owner_otp_none:"Code లేదు. \"Code మళ్ళీ పంపండి\" నొక్కండి."};
async function otpVerify(){if(OTPBUSY)return;const typed=document.querySelector("#otp").value.replace(/\D/g,"");if(typed.length!==6){document.querySelector("#otpmsg").textContent="6 అంకెల code టైప్ చేయండి.";return}OTPBUSY=true;CRED=OWNERKEY;try{const d=await call("owner-otp/verify","POST",{code:typed});CRED=d.session;document.querySelector("#otpbox").style.display="none";await boot();sessionStorage.setItem("askodox_console",CRED)}catch(e){CRED=OWNERKEY;document.querySelector("#otpmsg").textContent=OTPWHY[e.message]||("Code సరిచూడలేకపోయాము: "+e.message)}finally{OTPBUSY=false}}
function signOut(){sessionStorage.removeItem("askodox_console");CRED="";location.reload()}
async function boot(){ME=await call("me");SCHEMA=(await call("platform/schema"));document.querySelector("#login").style.display="none";document.querySelector("#app").style.display="grid";
  document.querySelector("#who").textContent=ME.name+" · "+String(ME.role).replace(/_/g," ");
  try{if(can("integrations:view")){const ig=(await call("platform/integrations")).items.filter(i=>i.group==="payments"&&!i.internal&&i.provider!=="sandbox_gateway");
      const live=ig.filter(i=>i.status==="LIVE").length,test=ig.filter(i=>i.status==="TEST").length;
      document.querySelector("#env").innerHTML=live?badge("Gateways LIVE"):test?badge("Gateways TEST"):'<span title="Only direct payments (COD / cash / direct UPI) work until a gateway is configured">'+badge("NEEDS CONFIGURATION")+'</span>'}
    const d=await call("platform/dashboard");STATE.dash=d;
    STATE.pending={};for(const [res,by] of Object.entries(d.resources))if(by.PENDING_REVIEW)STATE.pending["r:"+res]=by.PENDING_REVIEW}catch(e){}
  VIEW=(location.hash||"#home").slice(1);renderNav();render()}

/* ------------------------------------------------------------ search -- */
let st;function globalSearch(q){clearTimeout(st);const h=document.querySelector("#hits");if(q.trim().length<2){h.style.display="none";return}
  const ql=q.trim().toLowerCase();const words=ql.split(/\s+/).filter(w=>w.length>1);
  const expand=w=>{const g=SEARCH_WORDS.find(g=>g.some(x=>x.startsWith(w)||w.startsWith(x)));return g?[w,...g]:[w]};
  const score=x=>{const t=(x.i.id+" "+x.i.label+" "+x.i.what+" "+x.i.do+" "+x.c.label+" "+x.s.label).toLowerCase();let n=t.includes(ql)?5:0;words.forEach(w=>{if(t.includes(w))n+=2;else if(expand(w).some(e=>t.includes(e)))n+=1});return n};
  const pages=Object.values(ITEMS).filter(x=>itemOk(x.i)).map(x=>[score(x),x]).filter(p=>p[0]>0).sort((a,b)=>b[0]-a[0]).slice(0,10).map(p=>p[1]);
  const ph=pages.map(x=>'<div onclick="document.querySelector(\'#hits\').style.display=\'none\';go(\''+x.i.id+'\')">📄 <b>'+esc(x.i.label)+'</b> <span class="muted">'+x.s.icon+' '+esc(x.s.label)+'</span></div>').join("");if(ph){h.innerHTML=ph;h.style.display="block"}
  st=setTimeout(async()=>{try{const d=await call("platform/search?q="+encodeURIComponent(q));h.innerHTML=ph+(d.items.length?d.items.map(i=>'<div onclick="openHit(\''+i.resource+'\',\''+esc(i.id)+'\')"><b>'+esc(i.name)+'</b> <span class="muted">'+esc(i.resource_label)+'</span> '+badge(i.status)+'</div>').join(""):(ph?'':'<div class="muted">ఏమీ దొరకలేదు</div>'));h.style.display="block"}catch(e){}},220)}
function openHit(res,id){document.querySelector("#hits").style.display="none";if(res==="payments"){go("payments");return}VIEW="r:"+res;renderNav();resourcePage(res).then(()=>openRecord(res,id))}
document.addEventListener("click",e=>{if(!e.target.closest(".search"))document.querySelector("#hits").style.display="none"});

/* --------------------------------------------------------- dashboard -- */
async function dashboard(){const [o,d]=await Promise.all([can("overview:view")?call("overview").catch(()=>({})):{},call("platform/dashboard")]);STATE.dash=d;
  const p=o.participants||{},rev=d.revenue||{},i=d.integrations||{};const k=(l,v,s)=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div><div class="s">'+(s||"")+'</div></div>';
  const fmax=Math.max(1,...d.funnel.map(s=>s.count));
  document.querySelector("#page").innerHTML='<h1>Dashboard</h1><div class="sub">Live state of the platform. Nothing here is estimated or invented.</div><div class="kpis">'+
   k("Buyers",p.buyers??"—")+k("Sellers",p.sellers??"—")+k("Active requests",o.requests?.active??"—")+k("Pending review",d.pending_review,"across all resources")+
   (d.revenue?k("Revenue confirmed",money((rev.by_state||{}).CONFIRMED||0),"paid "+money((rev.by_state||{}).PAID||0)):"")+k("Support open",o.support_open??"—")+
   k("Integrations",(i.LIVE||0)+" live",(i.NEEDS_CONFIGURATION||0)+" need configuration")+k("Alerts",d.alerts.length,"last 7 days")+'</div>'+
   '<div class="cols"><div class="card"><h3>Conversion funnel (30 days)</h3><div class="funnel">'+d.funnel.map(s=>'<div class="row"><span>'+esc(s.step.replace(/_/g," "))+'</span><div class="track"><div class="fill" style="width:'+(s.count/fmax*100)+'%"></div></div><b>'+s.count+'</b></div>').join("")+'</div></div>'+
   '<div class="card"><h3>Alerts & suggestions</h3>'+(d.alerts.length?d.alerts.map(a=>'<div style="margin-bottom:10px">'+badge(a.severity)+' <b>'+esc(a.title)+'</b><div class="muted">'+esc(a.suggestion||"")+'</div></div>').join(""):'<div class="muted">No warnings.</div>')+'</div>'+
   '<div class="card"><h3>Integrations</h3>'+Object.entries(i).map(([s,n])=>'<div style="display:flex;justify-content:space-between;margin:6px 0">'+badge(s)+'<b>'+n+'</b></div>').join("")+'<button onclick="go(\'integrations\')">Manage integrations</button></div>'+
   (d.payments==null?'':'<div class="card"><h3>Payments by state</h3>'+(Object.keys(d.payments||{}).length?Object.entries(d.payments).map(([s,v])=>'<div style="display:flex;justify-content:space-between;margin:6px 0">'+badge(s)+'<b>'+money(v)+'</b></div>').join(""):'<div class="muted">No payments yet.</div>')+'</div>')+'</div>'}

/* ---------------------------------------------- schema-driven resources -- */
const R=n=>SCHEMA.resources.find(r=>r.name===n);
async function resourcePage(name){const res=R(name);const s=STATE[name]||(STATE[name]={q:"",status:"",archived:false,sort:"-updated_at",f:{}});
  const qs=new URLSearchParams({q:s.q,status:s.status,archived:s.archived,sort:s.sort,...Object.fromEntries(Object.entries(s.f).filter(([k,v])=>v).map(([k,v])=>["f_"+k,v]))});
  const d=await call("platform/r/"+name+"?"+qs);const cols=res.fields.filter(f=>f.list_column&&f.name!==res.name_field).slice(0,4);const manage=can(res.permission+":manage");
  const filt=res.fields.filter(f=>f.filter);
  document.querySelector("#page").innerHTML='<h1>'+esc(labelOf("r:"+name)||res.label)+'</h1><div class="sub">'+esc(res.description||"")+(res.flag?' · feature flag <span class="mono">'+esc(res.flag)+'</span>':'')+'</div>'+
   '<div class="bar"><input placeholder="Search…" value="'+esc(s.q)+'" onchange="STATE[\''+name+'\'].q=this.value;resourcePage(\''+name+'\')">'+
   '<select onchange="STATE[\''+name+'\'].status=this.value;resourcePage(\''+name+'\')"><option value="">All statuses</option>'+res.statuses.map(x=>'<option '+(s.status===x?"selected":"")+'>'+x+'</option>').join("")+'</select>'+
   filt.map(f=>f.options.length?'<select onchange="STATE[\''+name+'\'].f.'+f.name+'=this.value;resourcePage(\''+name+'\')"><option value="">'+esc(f.label)+': any</option>'+f.options.map(o=>'<option '+(s.f[f.name]===o?"selected":"")+'>'+esc(o)+'</option>').join("")+'</select>':'<input placeholder="'+esc(f.label)+'" value="'+esc(s.f[f.name]||"")+'" onchange="STATE[\''+name+'\'].f.'+f.name+'=this.value;resourcePage(\''+name+'\')">').join("")+
   '<label class="muted"><input type="checkbox" '+(s.archived?"checked":"")+' onchange="STATE[\''+name+'\'].archived=this.checked;resourcePage(\''+name+'\')"> Archived</label>'+
   '<span class="right"></span>'+(can("analytics:export")?'<button onclick="exportCsv(\''+name+'\')">Export CSV</button>':'')+(manage?'<button class="p" onclick="openForm(\''+name+'\')">+ New</button>':'')+'</div>'+
   '<div class="tbl">'+(d.items.length?'<table><thead><tr>'+['name',...cols.map(c=>c.name),'status','updated_at'].map(c=>'<th onclick="sortBy(\''+name+'\',\''+c+'\')">'+esc(c==="name"?"Name":c==="updated_at"?"Updated":(res.fields.find(f=>f.name===c)||{}).label||c)+(s.sort.replace("-","")===c?(s.sort.startsWith("-")?" ↓":" ↑"):"")+'</th>').join("")+'</tr></thead><tbody>'+
     d.items.map(it=>'<tr class="r" onclick="openRecord(\''+name+'\',\''+esc(it.id)+'\')"><td><b>'+esc(it.name)+'</b><div class="muted mono">'+esc(it.id)+'</div></td>'+cols.map(c=>'<td>'+cell(it.data[c.name],c)+'</td>').join("")+'<td>'+badge(it.status)+(it.archived?' '+badge("archived"):'')+'</td><td class="muted">'+when(it.updated_at)+'</td></tr>').join("")+'</tbody></table>'
     :'<div class="empty">Nothing here yet.'+(manage?' Use <b>+ New</b> to add the first one.':'')+'</div>')+'</div>'}
function cell(v,f){if(v==null||v==="")return '<span class="muted">—</span>';if(Array.isArray(v))return esc(v.join(", "));if(typeof v==="boolean")return v?badge("yes"):'<span class="muted">no</span>';if(f&&f.kind==="url")return '<a href="'+esc(v)+'" target="_blank" rel="noopener">'+esc(String(v).slice(0,40))+'</a>';return esc(typeof v==="object"?JSON.stringify(v):v)}
function sortBy(n,c){const s=STATE[n];s.sort=s.sort===c?"-"+c:c;resourcePage(n)}
async function exportCsv(n){const r=await fetch("/admin/cc/platform/r/"+n+"/export.csv",{headers:hdr()});if(!r.ok){alert(await r.text());return}const a=document.createElement("a");a.href=URL.createObjectURL(await r.blob());a.download="askodox-"+n+".csv";a.click()}
function input(f,v){const id="fld_"+f.name,val=v??"",req=f.required?' <span class="req">*</span>':'';
  let el;if(f.kind==="enum")el='<select id="'+id+'"><option value=""></option>'+f.options.map(o=>'<option '+(val===o?"selected":"")+'>'+esc(o)+'</option>').join("")+'</select>';
  else if(f.kind==="bool")el='<select id="'+id+'"><option value="false">No</option><option value="true" '+(val===true?"selected":"")+'>Yes</option></select>';
  else if(f.kind==="longtext")el='<textarea id="'+id+'">'+esc(val)+'</textarea>';
  else if(f.kind==="json")el='<textarea id="'+id+'" class="mono">'+esc(val&&Object.keys(val).length?JSON.stringify(val,null,1):"")+'</textarea>';
  else if(f.kind==="list")el='<input id="'+id+'" value="'+esc(Array.isArray(val)?val.join(", "):val)+'" placeholder="comma separated">';
  else el='<input id="'+id+'" type="'+(f.kind==="number"||f.kind==="int"?"number":f.kind==="date"?"text":"text")+'" value="'+esc(val)+'" placeholder="'+(f.kind==="date"?"YYYY-MM-DD":f.kind==="url"?"https://…":f.kind==="deeplink"?"app://… or https://…":"")+'">';
  return '<label class="f">'+esc(f.label)+req+el+'</label>'}
function readForm(res,partial){const out={};for(const f of res.fields){const el=document.querySelector("#fld_"+f.name);if(!el)continue;let v=el.value;
  if(f.kind==="list")v=v.split(",").map(x=>x.trim()).filter(Boolean);else if(f.kind==="bool")v=v==="true";else if(f.kind==="json"){try{v=v.trim()?JSON.parse(v):{}}catch(e){throw new Error(f.label+": invalid JSON")}}
  else if((f.kind==="number"||f.kind==="int")&&v!=="")v=Number(v);else if(v==="")v=null;out[f.name]=v}return out}
function openForm(name,rec){const res=R(name);const qt=QA_RES[name]||null;drawer((rec?"Edit ":"New ")+res.label.replace(/s$/,""),(qt&&!rec?qaStrip(qt):"")+res.fields.map(f=>input(f,rec?rec.data[f.name]:undefined)).join("")+'<div id="ferr" class="err"></div>',
  '<button class="p" onclick="saveForm(\''+name+'\','+(rec?'\''+esc(rec.id)+'\','+rec.version:'null,null')+')">Save</button><button onclick="closeDrawer()">Cancel</button>');
  qaSetup(qt,"fld_",{required:res.fields.filter(f=>f.required).map(f=>f.name),recommended:res.fields.filter(f=>!f.required&&(f.list_column||f.filter)).map(f=>f.name)},!rec)}
async function saveForm(name,id,version){const res=R(name);const snap=qaSnap();try{const data=readForm(res);const r=id?await call("platform/r/"+name+"/"+id,"PATCH",{data,version}):await call("platform/r/"+name,"POST",{data});qaKeep(snap);await resourcePage(name);openRecord(name,r.id)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function openRecord(name,id){const res=R(name);const [rec,h]=await Promise.all([call("platform/r/"+name+"/"+id),call("platform/r/"+name+"/"+id+"/history")]);const manage=can(res.permission+":manage");
  const hide={feature:rec.data.featured===true,unfeature:rec.data.featured!==true,verify:rec.data.verified===true,unverify:rec.data.verified!==true,enable:rec.status==="ACTIVE",disable:rec.status==="DISABLED"};
  const acts=res.actions.filter(a=>!rec.archived&&!hide[a.name]&&(!a.from_status.length||a.from_status.includes(rec.status))&&(a.manage?manage:true));
  drawer(rec.name,'<div style="margin-bottom:12px">'+badge(rec.status)+(rec.archived?' '+badge("archived"):'')+' <span class="muted mono">'+esc(rec.id)+' · v'+rec.version+'</span></div>'+
   (rec.data.health?'<div class="card" style="margin-bottom:12px"><b>Link health</b> '+badge(rec.data.health.state)+'<div class="muted">'+when(rec.data.health.checked_at)+'</div>'+rec.data.health.results.map(r=>'<div class="mono">'+esc(r.kind)+' → '+esc(r.status)+'</div>').join("")+'</div>':'')+
   '<table>'+res.fields.map(f=>'<tr><td class="muted" style="width:40%">'+esc(f.label)+'</td><td>'+cell(rec.data[f.name],f)+'</td></tr>').join("")+'</table>'+
   '<h3 style="margin:18px 0 8px;font-size:14px">Audit history</h3><div class="hist">'+h.items.map(x=>'<div><b>'+esc(x.action)+'</b> by '+esc(x.actor)+' <span class="muted">'+when(x.at)+'</span>'+(x.from_status!==x.to_status&&x.to_status?'<div>'+badge(x.from_status||"—")+' → '+badge(x.to_status)+'</div>':'')+'</div>').join("")+'</div><div id="ferr" class="err"></div><div id="aout"></div>',
   (manage?'<button class="p" onclick=\'editRecord("'+name+'","'+esc(rec.id)+'")\'>Edit</button>':'')+acts.map(a=>'<button onclick="doAction(\''+name+'\',\''+esc(rec.id)+'\',\''+a.name+'\','+a.confirm+')">'+esc(a.label)+'</button>').join("")+
   (manage?'<button onclick="doAction(\''+name+'\',\''+esc(rec.id)+'\',\'duplicate\',false)">Duplicate</button><button onclick="doAction(\''+name+'\',\''+esc(rec.id)+'\',\''+(rec.archived?"restore":"archive")+'\',false)">'+(rec.archived?"Restore":"Archive")+'</button><button class="d" onclick="delRecord(\''+name+'\',\''+esc(rec.id)+'\')">Delete</button>':''))}
async function editRecord(n,id){openForm(n,await call("platform/r/"+n+"/"+id))}
async function doAction(n,id,a,conf){if(conf&&!confirm("Confirm: "+a+"?"))return;let params={};if(a==="schedule"){const s=prompt("Start date (YYYY-MM-DD)");if(!s)return;params.start=s}
  if(a==="preview"){const v=prompt("Sample values as JSON",'{"name":"Ravi","order":"A1"}');try{params.values=JSON.parse(v||"{}")}catch(e){}}
  try{const r=await call("platform/r/"+n+"/"+id+"/actions/"+a,"POST",{params,confirm:true});await resourcePage(n);await openRecord(n,r.id||id);if(r.result)document.querySelector("#aout").innerHTML='<div class="card mono">'+esc(JSON.stringify(r.result,null,1))+'</div>'}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function delRecord(n,id){if(!confirm("Delete permanently? Archive keeps history."))return;try{await call("platform/r/"+n+"/"+id+"?confirm=true","DELETE");closeDrawer();resourcePage(n)}catch(e){document.querySelector("#ferr").textContent=e.message}}
function drawer(t,b,f){document.querySelector("#dt").textContent=t;document.querySelector("#db").innerHTML=b;document.querySelector("#df").innerHTML=f||"";document.querySelector("#drawer").classList.add("show")}
function closeDrawer(){document.querySelector("#drawer").classList.remove("show")}

/* ------------------------------------------------------ table helper -- */
function grid(items,cols,onclick){if(!items||!items.length)return '<div class="tbl"><div class="empty">Nothing here yet.</div></div>';
  return '<div class="tbl"><table><thead><tr>'+cols.map(c=>'<th>'+esc(c[1])+'</th>').join("")+'</tr></thead><tbody>'+items.map((it,i)=>'<tr class="'+(onclick?"r":"")+'" '+(onclick?'onclick="'+onclick+'('+i+')"':'')+'>'+cols.map(c=>'<td>'+(c[2]?c[2](it[c[0]],it):cell(it[c[0]]))+'</td>').join("")+'</tr>').join("")+'</tbody></table></div>'}
const head=(t,s,extra)=>'<h1>'+(labelOf(VIEW)?esc(labelOf(VIEW)):t)+'</h1><div class="sub">'+s+'</div>'+(extra?'<div class="bar">'+extra+'</div>':'');

/* ------------------------------------------------------------ sponsored -- */
async function sponsored(){const d=await call("sponsored");STATE.sp=d.campaigns;const m=can("sponsored:manage");
  document.querySelector("#page").innerHTML=head("Sponsored campaigns","Paid placements are labelled and always shown after organic results; untargeted ads are never served.",m?'<button class="p" onclick="spForm()">+ New campaign</button>':'')+
  grid(d.campaigns,[["name","Campaign"],["kind","Kind"],["status","Status",badge],["label","Label"],["stats","Impr.",s=>s.impressions],["stats","Clicks",s=>s.clicks],["stats","CTR",s=>s.ctr==null?"—":s.ctr+"%"],["stats","Leads/Orders",s=>s.leads+" / "+s.orders],["stats","Spend",s=>money(s.spend)],["budget","Budget",money]],"spOpen")}
function spForm(c){const F=[["advertiser_id","Advertiser id"],["name","Name"],["kind","Kind"],["title","Title"],["subtitle","Subtitle"],["destination_url","Destination (https)"],["deep_link","Deep link"],["tracking_url","Tracking URL (https)"],["image_url","Image URL"],["categories","Categories (comma)"],["keywords","Keywords (comma)"],["locations","Locations (comma)"],["radius_km","Radius km"],["language","Language (en/te…)"],["audience","Audience"],["objective","Objective"],["format","Format"],["starts_at","Start"],["ends_at","End"],["budget","Total budget ₹"],["daily_budget","Daily budget ₹"],["cost_per_click","Cost per click ₹"],["cost_per_thousand","Cost per 1000 ₹"],["max_impressions","Max impressions"],["max_clicks","Max clicks"],["priority","Priority"]];
  const isNew=!(c&&c.id);drawer(c?"Edit campaign":"New campaign",(isNew?qaStrip("sponsored"):"")+F.map(([k,l])=>'<label class="f">'+l+'<input id="sp_'+k+'" value="'+esc(c?(Array.isArray(c[k])?c[k].join(", "):c[k]??""):"")+'"></label>').join("")+'<div id="ferr" class="err"></div>',
  '<button class="p" onclick="spSave('+(c&&c.id?c.id:"null")+')">Save</button>');qaSetup("sponsored","sp_",QA_FORMS.sponsored.groups,isNew)}
async function spSave(id){const snap=qaSnap();const body={};document.querySelectorAll("[id^=sp_]").forEach(e=>{const k=e.id.slice(3);let v=e.value.trim();if(["categories","keywords","locations"].includes(k))v=v?v.split(",").map(x=>x.trim()):[];if(v!=="")body[k]=v});
  try{id?await call("sponsored/campaigns/"+id,"PATCH",body):await call("sponsored/campaigns","POST",body);qaKeep(snap);closeDrawer();sponsored()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function spOpen(i){const c=STATE.sp[i],m=can("sponsored:manage");drawer(c.name,'<div>'+badge(c.status)+(c.archived?' '+badge("archived"):'')+'</div><table>'+Object.entries(c).filter(([k])=>k!=="stats").map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><h3>Performance</h3><table>'+Object.entries(c.stats).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+esc(v??"—")+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',
  m?['APPROVED','PAUSED','DISABLED'].map(s=>'<button onclick="spAct('+c.id+',\'status\',\''+s+'\')">'+(s==="APPROVED"?"Approve":s==="PAUSED"?"Pause":"Disable")+'</button>').join("")+'<button onclick=\'spForm(STATE.sp['+i+'])\'>Edit</button><button onclick="spAct('+c.id+',\'duplicate\')">Duplicate</button><button onclick="spAct('+c.id+',\''+(c.archived?"restore":"archive")+'\')">'+(c.archived?"Restore":"Archive")+'</button>':'')}
async function spAct(id,a,s){try{a==="status"?await call("sponsored/campaigns/"+id+"/status","POST",{status:s}):await call("sponsored/campaigns/"+id+"/"+a,"POST");closeDrawer();sponsored()}catch(e){document.querySelector("#ferr").textContent=e.message}}

/* ------------------------------------------------- offers / referrals -- */
async function benefits(){const d=await call("benefits");STATE.bf=d.items;document.querySelector("#page").innerHTML=head("Offers & coupons","Bank / card / UPI and partner offers go live only with a source URL and verification — never invented.",can("growth:manage")?'<span class="right"></span><button onclick="go(\'smartentry\')">Smart Entry</button><button class="p" onclick="bfForm()">+ New offer</button>':"")+
  grid(d.items,[["name","Offer"],["offer_type","Type"],["active","Live",v=>v?badge("ACTIVE"):badge("off")],["eligibility","Customers"],["claims","Claims"],["redemptions","Redeemed"],["coupons_available","Codes left"],["verified_at","Verified",when]],"bfOpen")}
async function bfOpen(i){const c=STATE.bf[i];const r=await call("benefits/"+c.id+"/report");const m=can("growth:manage");
  drawer(c.name,'<h3>Usage</h3><table>'+Object.entries(r.usage).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><h3>Definition</h3><table>'+Object.entries(c).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',
  m?'<button onclick="bfAct('+c.id+',\'active\','+(!c.active)+')">'+(c.active?"Pause":"Activate")+'</button><button onclick="bfAct('+c.id+',\'clone\')">Clone</button><button onclick="bfAct('+c.id+',\''+(c.archived?"restore":"archive")+'\')">'+(c.archived?"Restore":"Archive")+'</button>':'')}
async function bfAct(id,a,v){try{if(a==="active")await call("benefits/"+id,"PATCH",{active:v});else if(a==="clone")await call("benefits/"+id+"/clone","POST");else await call("benefits/"+id+"/archive"+(a==="restore"?"?restore=true":""),"POST");closeDrawer();benefits()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function referrals(){const d=await call("growth/referrals");document.querySelector("#page").innerHTML=head("Referrals","One credit per person, no self or circular referrals, daily invite cap. Bursts are flagged for review.")+
  grid(d.items,[["code","Code"],["referrer_user_id","Referrer"],["category","Category"],["area","Area"],["status","Status",badge],["review","Review",v=>v?badge("REVIEW")+" "+esc(v):""],["created_at","Created",when]])}

async function radioadmin(){const d=await call("radio");const m=can("growth:manage");
  document.querySelector("#page").innerHTML=head("Travel Radio (internal testing)","Customers stay OFF (flag radio.enabled). Only testers listed here can listen, while radio.internal_testing is ON. No pass, no price, no billing. Every change is audited.")+
  '<div class="kpis"><div class="kpi"><div class="l">Customers</div><div class="v">'+badge(d.enabled?"ON":"OFF")+'</div></div><div class="kpi"><div class="l">Internal testing</div><div class="v">'+badge(d.internal_testing?"ON":"OFF")+'</div></div><div class="kpi"><div class="l">Billing</div><div class="v">'+badge(d.billing)+'</div></div><div class="kpi"><div class="l">Minutes (30 d)</div><div class="v">'+esc(String(d.usage.minutes))+'</div></div><div class="kpi"><div class="l">Cost (estimate)</div><div class="v">Rs '+esc(String(d.usage.cost_estimate_inr))+'</div></div></div>'+
  (m?'<h3>Add tester</h3><div class="row"><input id="rtUser" placeholder="phone (98XXXXXXXX) or app-phone-91XXXXXXXXXX" style="min-width:280px"> <input id="rtNote" placeholder="Note (e.g. QA phone)"> <button class="p" onclick="radioAddTester()">Add tester</button></div>':'')+
  '<h3>Testers</h3>'+grid(d.testers,[["user_id","User"],["note","Note"],["added_by","Added by"],["created_at","Added",when]].concat(m?[["user_id","",v=>'<button onclick="radioRemoveTester(\''+esc(v)+'\')">Remove</button>']]:[]))+
  '<h3>Cost model (ESTIMATE)</h3>'+grid(d.cost_model.profiles,[["profile","Listener"],["km_per_day","km / day"],["minutes_per_day","Minutes / day"],["total_inr_per_day","Rs / day"]])}
async function radioAddTester(){const u=document.querySelector("#rtUser").value.trim();if(!u)return;try{await call("radio/testers","POST",{user_id:u,note:document.querySelector("#rtNote").value.trim()})}catch(e){alert("Not added: "+errText(e));return}radioadmin()}
async function radioRemoveTester(u){if(!confirm("Remove tester "+u+"?"))return;await call("radio/testers/"+encodeURIComponent(u),"DELETE");radioadmin()}
async function plansadmin(){const [p,r]=await Promise.all([call("growth/plans"),call("growth/billing-readiness")]);const m=can("growth:manage");STATE.plans=p.items;
  document.querySelector("#page").innerHTML=head("Plans & pricing","Prices, trials and usage limits are configured here. A paid plan goes on sale only after the Owner turns on billing.live_pricing; money is collected only when every readiness check passes.")+
  '<div class="kpis"><div class="kpi"><div class="l">Payment collection</div><div class="v">'+badge(r.collection)+'</div></div></div>'+grid(r.checks,[["id","Check"],["ok","",v=>badge(v?"PASS":"PENDING")],["detail","Detail"]])+
  '<h3>Plans</h3>'+grid(p.items,[["code","Code"],["name","Name"],["audience","Audience"],["price","Rs"],["period_days","Days"],["trial_days","Trial"],["active","",v=>badge(v?"ON SALE":"NOT ON SALE")],["entitlements","Limits",v=>esc(JSON.stringify((v||{}).limits||{}))]].concat(m?[["code","",v=>'<button onclick="planEdit(\''+esc(v)+'\')">Edit</button>']]:[]))+'<div id="planForm"></div>'}
function planEdit(code){const p=STATE.plans.find(x=>x.code===code);if(!p)return;const lim=JSON.stringify((p.entitlements||{}).limits||{});
  document.querySelector("#planForm").innerHTML='<h3>Edit '+esc(code)+'</h3><div class="row">Price Rs <input id="plPrice" type="number" min="0" value="'+esc(String(p.price))+'"> Days <input id="plDays" type="number" min="1" value="'+esc(String(p.period_days))+'"> Trial days <input id="plTrial" type="number" min="0" value="'+esc(String(p.trial_days))+'"> <label><input id="plActive" type="checkbox"'+(p.active?" checked":"")+'> On sale</label></div><div class="row">Usage limits (JSON, numbers) <input id="plLimits" style="min-width:320px" value="'+esc(lim)+'"></div><button class="p" onclick="planSave(\''+esc(code)+'\')">Save</button> <span id="planMsg" class="muted"></span>'}
async function planSave(code){const p=STATE.plans.find(x=>x.code===code);let limits={};try{limits=JSON.parse(document.querySelector("#plLimits").value||"{}")}catch(e){document.querySelector("#planMsg").textContent="Limits must be JSON like {\"radio_minutes_per_day\": 60}";return}
  const ent=Object.assign({},p.entitlements||{},{limits});const body={name:p.name,audience:p.audience,price:Number(document.querySelector("#plPrice").value),period_days:Number(document.querySelector("#plDays").value),trial_days:Number(document.querySelector("#plTrial").value),credits:p.credits||0,entitlements:ent,active:document.querySelector("#plActive").checked};
  try{await call("growth/plans/"+encodeURIComponent(code),"PUT",body);plansadmin()}catch(e){document.querySelector("#planMsg").textContent=String(e.message||e).includes("LIVE_PRICING_OFF")?"Not saved: a paid plan can go on sale only after the Owner turns on billing.live_pricing.":"Not saved: "+(e.message||e)}}

async function billingadmin(){const d=await call("billing/status");const m=can("growth:manage");const pm=can("payments:manage");
  document.querySelector("#page").innerHTML=head("Billing, gateways & push","Payments run in TEST (sandbox) mode for staff-chosen billing testers only. LIVE needs the Owner: the deployment variable "+esc(d.live_approval_variable)+"=yes (not settable here), the flag billing.live_pricing and a plan on sale. Secrets are never shown.")+
  '<div class="kpis"><div class="kpi"><div class="l">Checkout gateway</div><div class="v">'+esc(d.checkout_provider||"none")+'</div></div><div class="kpi"><div class="l">Live payments</div><div class="v">'+badge(d.live_payments_approved?"APPROVED":"LOCKED")+'</div></div><div class="kpi"><div class="l">billing.live_pricing</div><div class="v">'+badge(d.flags["billing.live_pricing"]?"ON":"OFF")+'</div></div><div class="kpi"><div class="l">Radio billing</div><div class="v">'+badge(d.flags["billing.radio_checkout"]?"ON":"OFF")+'</div></div><div class="kpi"><div class="l">Firebase push</div><div class="v">'+badge(d.firebase.state)+'</div></div></div>'+
  '<h3>Payment gateways</h3>'+grid(d.gateways,[["label","Gateway"],["status","Status",badge],["mode","Mode"],["readiness","Readiness",badge],["missing","Missing",v=>esc((v||[]).join(", "))],["warnings","Notes",v=>esc((v||[]).join("; "))]])+
  '<h3>Firebase push</h3>'+grid([d.firebase],[["state","State",badge],["android_client","App client"],["device_tokens","Devices"],["missing","Missing",v=>esc((v||[]).join(" | "))]])+
  '<h3>Plans (base and Travel Radio add-on)</h3>'+grid(d.plans,[["code","Plan"],["audience","Kind"],["price","Rs"],["period_days","Days"],["trial_days","Trial"],["on_sale","",v=>badge(v?"ON SALE":"NOT ON SALE")]])+
  (m?'<h3>Billing testers (TEST mode only)</h3><div class="row"><input id="btUser" placeholder="phone (98XXXXXXXX) or app-phone-91XXXXXXXXXX" style="min-width:280px"> <button class="p" onclick="billingAddTester()">Add tester</button></div>':'<h3>Billing testers</h3>')+
  grid(d.testers,[["user_id","User"],["added_by","Added by"],["created_at","Added",when]].concat(m?[["user_id","",v=>'<button onclick="billingRemoveTester(\''+esc(v)+'\')">Remove</button>']]:[]))+
  '<h3>Recent purchases</h3>'+grid(d.purchases,[["id","Purchase"],["plan_code","Plan"],["kind","Kind"],["amount","Rs"],["provider","Gateway"],["mode","Mode",badge],["status","Status",badge],["created_at","Created",when]].concat(pm?[["id","",(v,r)=>'<button onclick="billingReconcile(\''+esc(v)+'\')">Check with gateway</button>'+(r.status==="ACTIVE"||r.status==="TEST_PAID"?' <button onclick="billingRefund(\''+esc(v)+'\')">Refund</button>':"")]]:[]))+'<div id="bpEvents"></div>'}
async function billingReconcile(id){try{const r=await call("billing/purchases/"+encodeURIComponent(id)+"/reconcile","POST",{});await billingadmin();document.querySelector("#bpEvents").innerHTML='<h3>Purchase '+esc(id)+': '+esc(r.purchase.status)+(r.gateway&&r.gateway.gateway_state?' · gateway: '+esc(r.gateway.gateway_state):'')+'</h3>'+grid(r.events,[["at","When",when],["event","Event"],["actor","By"],["detail","Detail",v=>esc(JSON.stringify(v))]])}catch(e){alert("Not checked: "+errText(e))}}
async function billingAddTester(){const u=document.querySelector("#btUser").value.trim();if(!u)return;try{await call("billing/testers","POST",{user_id:u})}catch(e){alert("Not added: "+errText(e));return}billingadmin()}
async function billingRemoveTester(u){if(!confirm("Remove billing tester "+u+"?"))return;await call("billing/testers/"+encodeURIComponent(u),"DELETE");billingadmin()}
async function billingRefund(id){if(!confirm("Ask the gateway to refund purchase "+id+"? The plan ends when the gateway confirms."))return;try{await call("billing/purchases/"+encodeURIComponent(id)+"/refund","POST",{confirm:true})}catch(e){alert("Refund not requested: "+errText(e))}billingadmin()}

/* ------------------------------------------------------------- money -- */
async function payments(){const d=await call("platform/payments");STATE.pay=d.items;const rc=d.reconciliation;const m=can("payments:manage");
  document.querySelector("#page").innerHTML=head("Payments","Direct methods (COD, cash, direct UPI) work today. Gateways stay unavailable until configured in Integrations. Card data is never stored.",m?'<button class="p" onclick="payForm()">+ Record payment</button>':'')+
  '<div class="kpis">'+Object.entries(rc.totals_by_state||{}).map(([s,v])=>'<div class="kpi"><div class="l">'+badge(s)+'</div><div class="v">'+money(v)+'</div></div>').join("")+'<div class="kpi"><div class="l">Needs attention</div><div class="v">'+(rc.issues||[]).length+'</div></div></div>'+
  grid(d.items,[["id","Payment"],["order_ref","Order"],["method","Method"],["provider","Provider"],["amount","Amount",money],["refunded_amount","Refunded",money],["status","Status",badge],["updated_at","Updated",when]],"payOpen")}
function payForm(){drawer("Record payment",'<label class="f">Idempotency key<input id="p_k" value="pay-'+Date.now()+'"></label><label class="f">Method<select id="p_m">'+SCHEMA.payment_methods.map(x=>'<option>'+x+'</option>').join("")+'</select></label><label class="f">Amount ₹<input id="p_a" type="number"></label><label class="f">Order ref<input id="p_o"></label><label class="f">Provider (gateway methods)<input id="p_p" placeholder="razorpay / cashfree / …"></label><div id="ferr" class="err"></div>',
  '<button class="p" onclick="paySave()">Create</button>')}
async function paySave(){const v=s=>document.querySelector(s).value;try{await call("platform/payments","POST",{idempotency_key:v("#p_k"),method:v("#p_m"),amount:Number(v("#p_a")),order_ref:v("#p_o")||null,provider:v("#p_p")||null});closeDrawer();payments()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function payOpen(i){const p=STATE.pay[i],m=can("payments:manage");drawer(p.id,'<table>'+Object.entries(p).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',
  m?[["confirm","Mark received"],["refund","Refund"],["settle","Settle"],["cancel","Cancel"],["fail","Mark failed"],["dispute","Dispute"]].concat(p.provider==="sandbox_gateway"?[["simulate_paid","Sandbox: simulate paid"],["simulate_failed","Sandbox: simulate failed"]]:[]).map(([a,l])=>'<button onclick="payAct(\''+p.id+'\',\''+a+'\')">'+l+'</button>').join(""):'')}
async function payAct(id,a){const body={confirm:true};if(a==="refund"){const x=prompt("Refund amount (empty = full)");if(x===null)return;if(x)body.amount=Number(x)}if(a==="settle"||a==="confirm"){const x=prompt(a==="settle"?"Settlement reference":"Payment reference (optional)");if(x===null)return;body.reference=x}
  if(!["confirm","settle"].includes(a)&&!confirm("Confirm "+a+"?"))return;try{await call("platform/payments/"+id+"/"+a,"POST",body);closeDrawer();payments()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function ledger(){const d=await call("platform/ledger");STATE.lg=d.items;const s=d.summary;document.querySelector("#page").innerHTML=head("Revenue ledger","Expected → Pending → Confirmed → Paid (or Rejected / Reversed). Confirmed and paid are real revenue; expected is not.",can("finance:manage")?'<button class="p" onclick="lgForm()">+ Add entry</button>':'')+
  '<div class="kpis">'+Object.entries(s.by_state||{}).map(([k,v])=>'<div class="kpi"><div class="l">'+badge(k)+'</div><div class="v">'+money(v)+'</div></div>').join("")+'</div>'+
  grid(d.items,[["kind","Kind"],["amount","Amount",money],["state","State",badge],["partner_id","Partner"],["campaign_id","Campaign"],["order_ref","Order"],["note","Note"],["updated_at","Updated",when]],"lgOpen")}
function lgForm(){drawer("Add ledger entry",'<label class="f">Idempotency key<input id="l_k" value="led-'+Date.now()+'"></label><label class="f">Kind<select id="l_t">'+SCHEMA.ledger_kinds.map(x=>'<option>'+x+'</option>').join("")+'</select></label><label class="f">Amount ₹<input id="l_a" type="number"></label><label class="f">State<select id="l_s">'+SCHEMA.ledger_states.map(x=>'<option>'+x+'</option>').join("")+'</select></label><label class="f">Note<input id="l_n"></label><div id="ferr" class="err"></div>','<button class="p" onclick="lgSave()">Add</button>')}
async function lgSave(){const v=s=>document.querySelector(s).value;try{await call("platform/ledger","POST",{idempotency_key:v("#l_k"),kind:v("#l_t"),amount:Number(v("#l_a")),state:v("#l_s"),note:v("#l_n")});closeDrawer();ledger()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function lgOpen(i){const e=STATE.lg[i];drawer(e.kind,'<table>'+Object.entries(e).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',can("finance:manage")?SCHEMA.ledger_states.map(s=>'<button onclick="lgState(\''+e.id+'\',\''+s+'\')">'+s+'</button>').join(""):'')}
async function lgState(id,s){if(["PAID","REVERSED"].includes(s)&&!confirm("Mark "+s+"?"))return;try{await call("platform/ledger/"+id+"/state","POST",{state:s,confirm:true});closeDrawer();ledger()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function rewards(){const d=await call("platform/rewards");STATE.rw=d.items;document.querySelector("#page").innerHTML=head("Rewards ledger","Cashback, points, merchant and referral rewards with their full state history.")+
  '<div class="kpis">'+Object.entries(d.by_state).map(([k,v])=>'<div class="kpi"><div class="l">'+badge(k)+'</div><div class="v">'+v+'</div></div>').join("")+'</div>'+
  grid(d.items,[["title","Reward"],["reward_type","Type"],["amount","Amount",money],["points","Points"],["state","State",badge],["source","Source"],["expires_at","Expires",when]],"rwOpen")}
function rwOpen(i){const r=STATE.rw[i];drawer(r.title||r.reward_type,'<table>'+Object.entries(r).filter(([k])=>k!=="idempotency_key").map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',can("rewards:manage")?["AVAILABLE","LOCKED","REDEEMED","EXPIRED","REVERSED"].map(s=>'<button onclick="rwState(\''+r.id+'\',\''+s+'\')">'+s+'</button>').join(""):'')}
async function rwState(id,s){try{await call("platform/rewards/"+id+"/state","POST",{state:s,confirm:true});closeDrawer();rewards()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function transactions(){const s=STATE.tx||(STATE.tx={kind:"",status:"",q:""});const d=await call("platform/transactions?"+new URLSearchParams(s));
  document.querySelector("#page").innerHTML=head("Transaction center","Payments, refunds, settlements, commissions, rewards, conversions and orders in one place.",'<input placeholder="Search" value="'+esc(s.q)+'" onchange="STATE.tx.q=this.value;transactions()"><select onchange="STATE.tx.kind=this.value;transactions()"><option value="">All kinds</option>'+d.kinds.map(k=>'<option '+(s.kind===k?"selected":"")+'>'+k+'</option>').join("")+'</select>')+
  grid(d.items,[["kind","Kind"],["id","Id"],["amount","Amount",money],["status","Status",badge],["ref","Reference"],["party","Party"],["at","When",when]])}

/* ---------------------------------------------------------- customers -- */
async function support(){const s=STATE.sup||(STATE.sup={status:"",priority:"",sla:"",q:""});const d=await call("escalations?"+new URLSearchParams(s));STATE.tk=d.items;
  document.querySelector("#page").innerHTML=head("Support tickets","SLA: urgent 2 h · high 8 h · normal 24 h · low 72 h. Requesters are masked.",
   ['status','priority','sla'].map(k=>'<select onchange="STATE.sup.'+k+'=this.value;support()"><option value="">'+k+': any</option>'+({status:["OPEN","IN_PROGRESS","WAITING_FOR_USER","RESOLVED","CLOSED"],priority:["URGENT","HIGH","NORMAL","LOW"],sla:["ON_TRACK","DUE_SOON","OVERDUE","MET","BREACHED"]}[k]).map(o=>'<option '+(s[k]===o?"selected":"")+'>'+o+'</option>').join("")+'</select>').join("")+Object.entries(d.sla_summary||{}).map(([k,v])=>badge(k)+' '+v).join(" ")+'<input placeholder="Search tickets" value="'+esc(s.q)+'" onchange="STATE.sup.q=this.value;support()">')+
  grid(d.items,[["id","#"],["issue","Issue",v=>esc(String(v).slice(0,70))],["handoff","Request",h=>esc(((h&&h.request)||"—").slice(0,50))],["category","Category"],["priority","Priority",badge],["channel","Channel"],["status","Status",badge],["sla_state","SLA",badge],["assigned_to","Assigned"],["created_at","Opened",when]],"tkOpen")}
async function tkOpen(i){const t=await call("escalations/"+STATE.tk[i].id);const m=can("support:manage");
  const hf=t.handoff||{};drawer("Ticket #"+t.id,'<div>'+badge(t.status)+' '+badge(t.priority)+' '+badge(t.sla_state)+' <span class="muted">'+esc(t.channel)+' · due '+when(t.sla_due_at)+'</span></div><p>'+esc(t.issue)+'</p>'+
   '<div class="card" style="margin-bottom:10px"><b>Handoff summary</b><p>'+esc(hf.summary||"—")+'</p><table>'+[["Request",hf.request],["Request category",hf.request_category],["Previous actions",(hf.previous_actions||[]).join("; ")],["Deal / order status",hf.status],["Role",hf.role],["Language",hf.language],["Last messages",(hf.last_messages||[]).join(" | ")],["Next step",hf.suggested_next_step]].map(([k,v])=>'<tr><td class="muted">'+k+'</td><td>'+esc(v||"—")+'</td></tr>').join("")+'</table></div><table>'+[["Requester",t.requester],["Category",t.category],["Assigned",t.assigned_to],["First response",when(t.first_response_at)],["Resolved",when(t.resolved_at)],["Resolution",t.resolution_note],["Attachments",(t.attachments||[]).join(", ")]].map(([k,v])=>'<tr><td class="muted">'+k+'</td><td>'+esc(v??"—")+'</td></tr>').join("")+'</table>'+
   (m?'<h3>Update</h3><label class="f">Status<select id="t_s"><option value=""></option>'+["OPEN","IN_PROGRESS","WAITING_FOR_USER","RESOLVED","CLOSED"].map(x=>'<option>'+x+'</option>').join("")+'</select></label><label class="f">Priority<select id="t_p"><option value=""></option>'+["URGENT","HIGH","NORMAL","LOW"].map(x=>'<option>'+x+'</option>').join("")+'</select></label><label class="f">Assign to<input id="t_a" value="'+esc(t.assigned_to||"")+'"></label><label class="f">Internal note<textarea id="t_n"></textarea></label><label class="f">Resolution note<textarea id="t_r"></textarea></label>':'')+
   '<h3>Conversation</h3><div class="hist">'+(t.thread||[]).map(m=>'<div class="'+(m.kind==="note"?"muted":"")+'"><b>'+esc(m.kind==="note"?"Internal note":m.from)+'</b> <span class="muted">'+when(m.at)+'</span><div>'+esc(m.body)+'</div></div>').join("")+'</div>'+
   (can("support:edit")?'<h3>Reply to customer</h3><label class="f">Message (the customer sees this in the app)<textarea id="t_reply"></textarea></label><label class="f">Then<select id="t_after"><option value="WAITING_FOR_USER">Waiting for customer</option><option value="IN_PROGRESS">Keep in progress</option><option value="RESOLVED">Resolve</option></select></label><button class="p" onclick="tkReply('+t.id+','+i+')">Send reply</button> <button onclick="tkEsc('+t.id+','+i+')">Escalate</button> '+(["RESOLVED","CLOSED"].includes(t.status)?'<button onclick="tkReopen('+t.id+','+i+')">Reopen</button>':''):'')+
   '<h3>History</h3><div class="hist">'+t.history.map(h=>'<div><b>'+esc(h.action)+'</b> by '+esc(h.actor)+' <span class="muted">'+when(h.at)+'</span><div class="mono muted">'+esc(JSON.stringify(h.detail))+'</div></div>').join("")+'</div><div id="ferr" class="err"></div>',
   m?'<button class="p" onclick="tkSave('+t.id+','+i+')">Save</button>':'')}
async function tkSave(id,i){const v=s=>document.querySelector(s).value.trim();const b={confirm:true};if(v("#t_s"))b.status=v("#t_s");if(v("#t_p"))b.priority=v("#t_p");if(v("#t_a"))b.assigned_to=v("#t_a");if(v("#t_n"))b.note=v("#t_n");if(v("#t_r"))b.resolution_note=v("#t_r");
  try{await call("escalations/"+id,"PATCH",b);await support();tkOpen(i)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function tkReply(id,i){const m=document.querySelector("#t_reply").value.trim();if(!m)return;try{await call("escalations/"+id+"/reply","POST",{message:m,status:document.querySelector("#t_after").value});await support();tkOpen(i)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function tkEsc(id,i){const r=prompt("Why escalate?");if(!r)return;try{await call("escalations/"+id+"/escalate","POST",{reason:r});await support();tkOpen(i)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function tkReopen(id,i){try{await call("escalations/"+id+"/reopen","POST");await support();tkOpen(i)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function accounts(){const [u,st]=await Promise.all([call("users"),call("platform/accounts/user")]);const s={};st.items.forEach(x=>s[x.subject_ref]=x);STATE.us=u.items;
  document.querySelector("#page").innerHTML=head("Users & accounts","Contact details stay masked. Blocking signs the person out everywhere at once.")+
  grid(u.items.map(x=>({...x,state:s[x.user_ref]||{}})),[["user","User"],["role","Role"],["business_name","Business"],["active_listings","Listings"],["state","Verified",v=>v.verified?badge("VERIFIED"):""],["state","Access",v=>v.blocked?badge("BLOCKED"):badge("ACTIVE")]],"usOpen")}
function usOpen(i){const u=STATE.us[i],m=can("users:manage");drawer(u.user,'<table>'+Object.entries(u).map(([k,v])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(v)+'</td></tr>').join("")+'</table><label class="f">Note<input id="u_n"></label><div id="ferr" class="err"></div>',
  m?[["blocked",true,"Block"],["blocked",false,"Unblock"],["verified",true,"Verify"],["verified",false,"Unverify"]].map(([k,v,l])=>'<button '+(l==="Block"?'class="d"':'')+' onclick="usSet(\''+u.user_ref+'\',\''+k+'\','+v+')">'+l+'</button>').join(""):'')}
async function usSet(ref,k,v){if(k==="blocked"&&v&&!confirm("Block this account? All sessions stop."))return;try{await call("platform/accounts/user/"+ref,"POST",{[k]:v,confirm:true,note:document.querySelector("#u_n").value});closeDrawer();accounts()}catch(e){document.querySelector("#ferr").textContent=e.message}}

/* ------------------------------------------------------------- system -- */
function envHint(x){const n=[];x.missing.forEach(k=>{const e=(x.env_vars||{})[k];if(e)n.push(e);((x.env_aliases||{})[k]||[]).forEach(a=>n.push(a))});return n.length?"<br>Railway variable: "+n.map(esc).join(" or "):""}
async function integrations(){const d=await call("platform/integrations");STATE.ig=d.items;const groups={};d.items.forEach(x=>(groups[x.group]=groups[x.group]||[]).push(x));const rt=d.runtime||{};
  document.querySelector("#page").innerHTML=head("Integrations","Secrets are encrypted and write-only; nothing is marked LIVE until a live check passes.")+
  '<div class="card" style="margin-bottom:10px"><b>This console reads the '+esc(rt.environment||"local")+' environment</b>'+(rt.service?' · service '+esc(rt.service):'')+(rt.branch?' · branch '+esc(rt.branch):'')+(rt.commit?' · commit '+esc(rt.commit):'')+'<div class="muted">Deployment variables are per Railway environment: a key set on production is not visible here unless this is production.</div></div>'+
  Object.entries(groups).map(([g,items])=>'<h3 style="margin:18px 0 8px;text-transform:capitalize">'+esc(g)+'</h3><div class="cols">'+items.map(x=>'<div class="card"><div style="display:flex;justify-content:space-between;align-items:center"><b>'+esc(x.label)+'</b>'+badge(x.status)+'</div><div class="muted" style="margin:6px 0">'+(x.internal?"Built in":(x.available===false?"Not available in this environment":(x.missing.length?"Missing: "+esc(x.missing.join(", "))+envHint(x):"Configured · "+esc(x.mode||""))+(x.readiness?" · "+esc(x.readiness):"")+(x.status==="MOCK"?" · mock: nothing leaves ASKODOX":"")+((x.warnings||[]).length?'<br><span style="color:#b45309">⚠ '+x.warnings.map(esc).join("<br>⚠ ")+'</span>':"")+(Object.keys(x.sources||{}).length?"<br>Set: "+Object.entries(x.sources).map(([k,v])=>esc(k)+" ("+(v==="environment"?"deployment variable":"Command Center")+")").join(", "):"")))+(x.last_check_at?'<br>Last check '+when(x.last_check_at)+' '+esc(x.last_check_detail||""):'')+'</div>'+(can("integrations:manage")&&!x.internal?'<button onclick="igForm(\''+x.provider+'\')">Configure</button> <button onclick="igCheck(\''+x.provider+'\')">Check</button>'+(["whatsapp_cloud","sms","email","fcm_push"].includes(x.provider)?' <button onclick="igTest(\''+x.provider+'\')">Test send</button>':''):'')+'</div>').join("")+'</div>').join("")}
function igForm(p){const x=STATE.ig.find(i=>i.provider===p);const env=x.env_vars||{};
  const fld=(k,secret)=>'<label class="f">'+esc(k)+(x.required.includes(k)?' *':' <span class="muted">(optional)</span>')+(x.sources&&x.sources[k]?' <span class="muted">— set via '+(x.sources[k]==="environment"?"deployment variable "+esc(env[k]||""):"Command Center")+(secret?"; leave empty to keep":"")+'</span>':(env[k]?' <span class="muted">— or Railway variable '+esc(env[k])+'</span>':''))+'<input id="ig_'+k+'" data-kind="'+(secret?"secret":"config")+'" type="'+(secret?"password":"text")+'" value="'+(secret?"":esc(x.config[k]||""))+'" autocomplete="off"></label>';
  drawer("Configure "+x.label,'<div class="muted">Secret values are write-only: never shown again, never logged. Mock mode needs no credentials and never contacts the provider.</div>'+
  x.secret_names.map(k=>fld(k,true)).join("")+x.config_keys.map(k=>fld(k,false)).join("")+
  '<label class="f">Mode<select id="ig_mode">'+["mock","test","live"].map(m=>'<option '+(x.mode===m?"selected":"")+'>'+m+'</option>').join("")+'</select></label><label class="f">Enabled<select id="ig_en"><option value="true" '+(x.enabled?"selected":"")+'>Yes</option><option value="false" '+(!x.enabled?"selected":"")+'>No</option></select></label><div class="muted">LIVE needs mode "live" and a passed Check.</div><div id="ferr" class="err"></div>','<button class="p" onclick="igSave(\''+p+'\')">Save</button>')}
async function igSave(p){const config={},secrets={};document.querySelectorAll("[id^=ig_][data-kind]").forEach(e=>{if(!e.value)return;(e.dataset.kind==="secret"?secrets:config)[e.id.slice(3)]=e.value});
  try{await call("platform/integrations/"+p,"PUT",{enabled:document.querySelector("#ig_en").value==="true",mode:document.querySelector("#ig_mode").value,config,secrets});closeDrawer();integrations()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function igTest(p){const to=prompt(p==="email"?"Send a test e-mail to (your own address)":p==="fcm_push"?"Send a test push to user id (app-phone-…)":"Send a test message to (your own mobile, e.g. 98XXXXXXXX)");if(!to)return;
  try{const r=await call("platform/integrations/"+p+"/test-send","POST",{to});alert(r.status+(r.error?" — "+r.error:"")+" · to "+r.to_masked)}catch(e){alert(errText(e))}}
async function igCheck(p){try{const r=await call("platform/integrations/"+p+"/check","POST");alert(r.note||("Status: "+r.status));integrations()}catch(e){alert(errText(e))}}
async function runtimeCheck(name){const map={"Web search (Brave)":"brave_search","Google Maps":"google_maps","Mobility (rides / delivery matching)":"mobility","Gemini (conversation brain)":"gemini","OpenAI (AI fallback)":"openai","YouTube Data API":"youtube_data_api","Sarvam speech-to-text (voice input)":"sarvam","Sarvam text-to-speech (reply voice)":"sarvam"};const p=map[name];if(!p)return;try{const r=await call("integrations/"+p+"/check","POST");const x=r.result||{};const lbl={LIVE:"LIVE",QUOTA_EXHAUSTED:"QUOTA EXHAUSTED",NEEDS_CONFIGURATION:"NEEDS CONFIGURATION",DISABLED:"DISABLED",DEGRADED:"DEGRADED",ERROR:"ERROR",UNAVAILABLE:"NOT CHECKABLE"};alert((r.checked?"Check finished":"Check unavailable")+" · "+(lbl[x.state]||x.state||"unknown")+(x.detail?" · "+x.detail:""));readiness()}catch(e){alert("Check could not run · "+errText(e))}}
async function readiness(){const d=await call("platform/readiness");let fr=null;try{fr=await call("feature-registry")}catch(e){fr=null}let rg=null;try{rg=await call("release-gate")}catch(e){rg=null}let axe=null;try{axe=await call("axe/brief")}catch(e){axe=null}const yn=v=>v===true?badge("YES"):v===false?badge("NO"):'<span class="muted">tests</span>';
  const checkable=new Set(["Web search (Brave)","Google Maps","Mobility (rides / delivery matching)","Gemini (conversation brain)","OpenAI (AI fallback)","YouTube Data API","Sarvam speech-to-text (voice input)","Sarvam text-to-speech (reply voice)"]);
  document.querySelector("#page").innerHTML=head("Integration readiness","Computed from live state ("+esc(d.environment)+"). LIVE needs real credentials and a passed live check; a mock delivery proves the wiring only.")+
  (axe?'<h3>Executive brief (AXE) '+badge(axe.overall)+'</h3><div class="muted" style="font-size:12px">'+esc(axe.rule)+'</div>'+grid(axe.findings,[["area","Area"],["grade","Grade",badge],["text","Finding"]])+(axe.owner_decisions.length?'<h4>Owner decisions</h4><ul>'+axe.owner_decisions.map(x=>'<li>'+esc(x.text)+'</li>').join('')+'</ul>':''):'')+
  (rg?'<h3>Release gate '+badge(rg.overall)+'</h3><div class="muted" style="font-size:12px">'+esc(rg.rule)+'</div>'+grid(rg.conditions,[["id","Condition"],["kind","Kind"],["status","Status",badge],["evidence","Evidence"]]):'')+
  (fr?'<h3>Approved features</h3><div class="muted" style="font-size:12px">'+esc(fr.policy||"")+'</div>'+grid(fr.items,[["name","Feature"],["state","State",badge],["why","Why"]]):'')+
  '<h3>Runtime services</h3>'+grid(d.runtime||[],[["integration","Service"],["state","State",badge],["reason","Why"],["integration","",(v,r)=>can("integrations:manage")&&checkable.has(v)?'<button data-runtime-check="'+esc(v)+'" onclick="runtimeCheck(this.dataset.runtimeCheck)">Check now</button>':""]])+'<h3>Credential integrations</h3>'+
  grid(d.items,[["integration","Integration"],["state","State",badge],["health","Health",(v,r)=>badge(v)+'<div class="muted" style="font-size:12px">'+esc(r.health_reason||"")+'</div>'],["status","Status",badge],["backend_ready","Backend",yn],["admin_control_ready","Admin control",yn],["mock_verified","Mock verified",yn],["real_credential_required","Credential still needed",yn],["providers","Providers",v=>v.map(p=>esc(p.label)+" "+badge(p.status)+(p.missing.length?' <span class="muted">needs '+esc(p.missing.join(", "))+'</span>':'')).join("<br>")],["integration","",(v,r)=>can("integrations:manage")&&checkable.has(v)?'<button data-runtime-check="'+esc(v)+'" onclick="runtimeCheck(this.dataset.runtimeCheck)">Check now</button>':""]])}
async function outbox(){const d=await call("platform/outbox");document.querySelector("#page").innerHTML=head("Message deliveries","Every WhatsApp / SMS / e-mail / push attempt: MOCK_DELIVERED never left ASKODOX; SKIPPED_* was never sent; recipients are masked.")+
  '<div class="kpis">'+Object.entries(d.summary||{}).map(([c,st])=>'<div class="kpi"><div class="l">'+esc(c)+'</div><div class="v" style="font-size:14px">'+Object.entries(st).map(([k,v])=>esc(k)+": "+v).join("<br>")+'</div></div>').join("")+'</div>'+
  (Object.keys(d.opt_outs||{}).length?'<div class="muted">Customers opted out: '+Object.entries(d.opt_outs).map(([c,n])=>esc(c)+" "+n).join(", ")+'</div>':'')+
  grid(d.items,[["created_at","When",when],["channel","Channel"],["provider","Provider"],["status","Status",badge],["delivery_status","Receipt"],["attempts","Tries"],["to_masked","To"],["event","Event"],["title","Title"],["error","Error"]])}
async function discovered(){const d=await call("platform/web-videos");STATE.wv=d.items;const m=can("content:manage");
  document.querySelector("#page").innerHTML=head("Discovered videos","Real videos found through search. Send one to Pending Review to link it to products, sellers, creators or an affiliate link -- nothing changes for customers until it is approved.")+
  grid(d.items,[["title","Title"],["platform","Platform"],["creator","Channel"],["products","Products",v=>esc((v||[]).join(", "))],["embeddable","Plays in app",v=>v===false?"no":v?"yes":"?"],["last_seen","Last seen",when],["ref","",(r,v)=>v.in_review_queue?badge("IN_REVIEW_QUEUE"):(m?'<button onclick="promote(\''+r+'\')">Send to review</button>':'')]])}
async function promote(ref){try{await call("platform/web-videos/"+ref+"/promote","POST",{});discovered()}catch(e){alert(errText(e))}}
async function flags(){const d=await call("config");document.querySelector("#page").innerHTML=head("Feature flags","Every module can be switched off without a release. Switching off needs confirmation and is audited.")+
  grid(d.flags,[["key","Flag",v=>'<span class="mono">'+esc(v)+'</span>'],["description","What it controls"],["enabled","State",v=>v?badge("ENABLED"):badge("DISABLED")],["updated_by","Changed by"],["key","",(k,f)=>can("config:manage")?'<button onclick="flagSet(\''+k+'\','+(!f.enabled)+')">'+(f.enabled?"Switch off":"Switch on")+'</button>':""]])+
  '<div class="card" style="margin-top:14px"><h3>Test targeting</h3><div class="muted">Global flag = master switch; "Feature flag targeting" rules narrow it by category / role / platform / location / %.</div>'+
  '<input id="ft_c" placeholder="category (e.g. footwear)"><input id="ft_r" placeholder="role (buyer, seller…)"><input id="ft_p" placeholder="platform (android, web)"><input id="ft_l" placeholder="location"><input id="ft_s" placeholder="person id (for %)"><button class="p" onclick="flagTest()">Evaluate</button><div id="ft_out"></div></div>'}
async function flagTest(){const v=id=>document.querySelector(id).value.trim();const out=document.querySelector("#ft_out");
  try{const r=await call("flags/evaluate","POST",{category:v("#ft_c"),role:v("#ft_r"),platform:v("#ft_p"),location:v("#ft_l"),subject:v("#ft_s")});
   out.innerHTML='<div class="muted">'+r.rules+' active targeting rule(s)</div>'+grid(Object.entries(r.flags).map(([k,x])=>({key:k,enabled:x.enabled,reason:x.reason})),[["key","Flag",v=>'<span class="mono">'+esc(v)+'</span>'],["enabled","Here",v=>v?badge("ENABLED"):badge("DISABLED")],["reason","Why"]])}catch(e){out.innerHTML=explainError(e)}}
async function flagSet(k,v){if(!v&&!confirm("Switch off "+k+"?"))return;try{await call("config/"+k,"PUT",{enabled:v,confirm:true});flags()}catch(e){alert(errText(e))}}
async function staff(){const d=await call("staff");document.querySelector("#page").innerHTML=head("Staff & roles","Staff get a one-time token. A manager can only grant permissions they hold.",'<input id="s_n" placeholder="Name"><select id="s_r">'+Object.keys(d.roles).map(r=>'<option>'+r+'</option>').join("")+'</select><button class="p" onclick="staffAdd()">+ Add staff</button><span id="s_out" class="okm"></span>')+
  grid(d.items,[["name","Name"],["role","Role"],["active","Active",v=>v?badge("ACTIVE"):badge("DISABLED")],["permissions","Permissions",v=>'<span class="muted">'+esc((v||[]).length)+'</span>'],["created_at","Added",when]],"stOpen")+'<h3 style="margin-top:18px">Role presets</h3>'+grid(Object.entries(d.roles).map(([r,p])=>({role:r,permissions:p.join(", ")})),[["role","Role"],["permissions","Permissions"]])}
function stOpen(i){STATE.stSel=i;call("staff").then(d=>{const st=d.items[i];STATE.stData=d;drawer(st.name,'<div>'+badge(st.role)+' '+(st.active?badge("ACTIVE"):badge("DISABLED"))+'</div><label class="f">Grant (comma-separated)<input id="st_g"></label><label class="f">Revoke (comma-separated)<input id="st_r"></label><label class="f">Reason<input id="st_why"></label><label class="f">Staff member\'s own mobile (signs in to the Staff Workspace with WhatsApp OTP; blank = keep, "-" = unlink)<input id="st_ph" placeholder="91 98xxxxxxxx" value="'+esc(st.app_user_id?"linked":"")+'"></label><div id="st_adv"></div><div id="ferr" class="err"></div><h3>Permissions</h3><div class="mono muted">'+esc(st.permissions.join(", "))+'</div>',
  '<button onclick="stAdvise('+st.id+')">Check risk</button>'+(st.active?'<button id="st_act" onclick="stActive('+st.id+',false)">Deactivate చేయండి</button>':'<button id="st_act" onclick="stActive('+st.id+',true)">Activate చేయండి</button>')+'<button class="p" onclick="stSave('+st.id+')">Save</button>')})}
async function stActive(id,on){const b=document.querySelector("#st_act");if(!on&&b.dataset.arm!=="1"){b.dataset.arm="1";b.textContent="ఖచ్చితంగా? మళ్ళీ నొక్కండి -- token, login ఆగిపోతాయి";return}try{await call("staff/"+id,"PATCH",{active:on,confirm:true,reason:document.querySelector("#st_why").value||(on?"reactivated":"deactivated")});closeDrawer();await staff()}catch(e){document.querySelector("#ferr").textContent=e.message}}
const stList=id=>document.querySelector(id).value.split(",").map(x=>x.trim()).filter(Boolean);
async function stAdvise(id){try{const a=await call("staff/advise","POST",{staff_id:id,grant:stList("#st_g"),revoke:stList("#st_r")});document.querySelector("#st_adv").innerHTML='<div class="card">'+badge(a.risk)+' Permission Safety Advisor'+a.warnings.map(w=>'<div>'+badge(w.level)+' '+esc(w.message)+'</div>').join("")+(a.needs_approval.length?'<div class="muted">Needs Owner approval: '+esc(a.needs_approval.join(", "))+'</div>':'')+(a.cannot_grant.length?'<div class="err">You cannot grant: '+esc(a.cannot_grant.join(", "))+'</div>':'')+'</div>'}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function stSave(id){try{const ph=document.querySelector("#st_ph").value.trim();const body={grant:stList("#st_g"),revoke:stList("#st_r"),reason:document.querySelector("#st_why").value};if(ph&&ph!=="linked")body.phone=ph==="-"?"":ph;const r=await call("staff/"+id,"PATCH",body);closeDrawer();await staff();if(r.approval)alert(r.approval.message)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function staffAdd(){try{const r=await call("staff","POST",{name:document.querySelector("#s_n").value,role:document.querySelector("#s_r").value});await staff();document.querySelector("#s_out").textContent="Token (shown once): "+r.token}catch(e){alert(errText(e))}}
async function audit(){const f=STATE.au||(STATE.au={risk:"",q:"",days:"0"});const d=await call("audit?limit=300&"+new URLSearchParams(f));document.querySelector("#page").innerHTML=head("Audit log","Append-only: who, role, what, target, when, result and risk. Secret values are never stored; nobody can edit this log.",'<select onchange="STATE.au.risk=this.value;audit()"><option value="">risk: any</option>'+["GREEN","ORANGE","RED"].map(x=>'<option '+(f.risk===x?"selected":"")+'>'+x+'</option>').join("")+'</select><input placeholder="Search" value="'+esc(f.q)+'" onchange="STATE.au.q=this.value;audit()">'+(can("audit:export")?'<button onclick="auExport()">Export CSV</button>':''))+grid(d.items,[["created_at","When",when],["actor","Who"],["actor_role","Role"],["action","Action"],["entity_type","Entity"],["entity_id","Target"],["risk","Risk",badge],["result","Result",badge],["before","Old",v=>'<span class="mono muted">'+esc(JSON.stringify(v)).slice(0,120)+'</span>'],["after","New",v=>'<span class="mono muted">'+esc(JSON.stringify(v)).slice(0,120)+'</span>'],["reason","Note"]])}
async function auExport(){const r=await fetch("/admin/cc/audit/export.csv",{headers:hdr()});if(!r.ok){alert("Export failed: "+r.status);return}const b=await r.blob();const a=document.createElement("a");a.href=URL.createObjectURL(b);a.download="askodox-audit.csv";a.click()}
async function events(){const f=STATE.ev||(STATE.ev={event:"",category:"",q:"",days:"7"});const d=await call("platform/events?limit=300&"+new URLSearchParams(f));document.querySelector("#page").innerHTML=head("Event stream","The whole journey with the specific category ASKODOX detected (domain kept separately).",'<select onchange="STATE.ev.event=this.value;events()"><option value="">event: any</option>'+(d.events||[]).map(x=>'<option '+(f.event===x?"selected":"")+'>'+x+'</option>').join("")+'</select><input placeholder="Category" value="'+esc(f.category)+'" onchange="STATE.ev.category=this.value;events()"><input placeholder="Search" value="'+esc(f.q)+'" onchange="STATE.ev.q=this.value;events()"><select onchange="STATE.ev.days=this.value;events()">'+[["1","24 h"],["7","7 days"],["30","30 days"],["0","All"]].map(([v,l])=>'<option value="'+v+'" '+(f.days===v?"selected":"")+'>'+l+'</option>').join("")+'</select>')+grid(d.items,[["at","When",when],["event","Event"],["category","Category"],["subcategory","Subcategory"],["domain","Domain"],["intent","Intent"],["location","Location"],["campaign_id","Campaign"],["click_id","Click"],["value","Value",money],["source","Source"]])}
async function analytics(){const s=STATE.an||(STATE.an={days:30,category:"",location:""});const d=await call("platform/analytics?"+new URLSearchParams(s));const bar=(rows)=>{const mx=Math.max(1,...rows.map(r=>r.count));return '<div class="funnel">'+rows.map(r=>'<div class="row"><span>'+esc(r.step.replace(/_/g," "))+'</span><div class="track"><div class="fill" style="width:'+(r.count/mx*100)+'%"></div></div><b>'+r.count+'</b></div>').join("")+'</div>'};
  document.querySelector("#page").innerHTML=head("Analytics","Filter by period, category and location. Counts come from recorded events only.",'<select onchange="STATE.an.days=this.value;analytics()">'+[7,30,90,365].map(x=>'<option '+(s.days==x?"selected":"")+' value="'+x+'">Last '+x+' days</option>').join("")+'</select><input placeholder="Category" value="'+esc(s.category)+'" onchange="STATE.an.category=this.value;analytics()"><input placeholder="Location" value="'+esc(s.location)+'" onchange="STATE.an.location=this.value;analytics()">')+
  '<div class="kpis"><div class="kpi"><div class="l">Searches</div><div class="v">'+d.searches+'</div></div><div class="kpi"><div class="l">No match</div><div class="v">'+d.no_match+'</div></div><div class="kpi"><div class="l">Active users (24 h)</div><div class="v">'+d.daily_active_users+'</div></div><div class="kpi"><div class="l">Coupon claims / redeemed</div><div class="v">'+d.coupon_claims+' / '+d.coupon_redemptions+'</div></div></div>'+
  '<div class="cols"><div class="card"><h3>Commerce funnel</h3>'+bar(d.funnel)+'</div><div class="card"><h3>Video funnel</h3>'+bar(d.video_funnel)+'</div></div>'}
async function insights(){const d=await call("platform/insights");document.querySelector("#page").innerHTML=head("AI insights",esc(d.note))+'<div class="cols">'+d.items.map(i=>'<div class="card">'+badge(i.severity)+' '+badge(i.confidence||"")+' <b>'+esc(i.observation||i.title)+'</b>'+(i.possible_reason?'<div style="margin-top:6px"><span class="muted">Possible reason:</span> '+esc(i.possible_reason)+'</div>':'')+(i.recommended_action||i.suggestion?'<div style="margin-top:6px"><span class="muted">Recommended:</span> '+esc(i.recommended_action||i.suggestion)+'</div>':'')+(i.impact?'<div style="margin-top:6px"><span class="muted">Impact:</span> '+esc(i.impact)+'</div>':'')+'<div class="mono muted" style="margin-top:6px">'+esc(i.evidence?JSON.stringify(i.evidence):"")+'</div></div>').join("")+'</div>'}

/* ------------------------------------------------------------ approvals -- */
async function approvals(){const f=STATE.ap||(STATE.ap={status:"PENDING"});const d=await call("approvals?"+new URLSearchParams(f));STATE.apItems=d.items;
  document.querySelector("#page").innerHTML=head("Approvals","ORANGE changes need a second person; RED changes need the Owner / Super Admin. Nobody approves their own request.",'<select onchange="STATE.ap.status=this.value;approvals()">'+["PENDING","EXECUTED","REJECTED","FAILED","CANCELLED",""].map(x=>'<option value="'+x+'" '+(f.status===x?"selected":"")+'>'+(x||"all")+'</option>').join("")+'</select>')+
  grid(d.items,[["id","#"],["risk","Risk",badge],["action","Action"],["target","Target"],["requested_by","Requested by"],["requested_at","When",when],["status","Status",badge],["decided_by","Decided by"]],"apOpen")}
function apOpen(i){const a=STATE.apItems[i];drawer("Approval #"+a.id,'<div>'+badge(a.risk)+' '+badge(a.status)+'</div><table>'+[["Action",a.action],["Target",a.target],["Reason",a.reason],["Requested by",a.requested_by+" ("+(a.requested_role||"")+")"],["Requested",when(a.requested_at)],["Decided by",a.decided_by],["Note",a.decision_note]].map(([k,v])=>'<tr><td class="muted">'+k+'</td><td>'+esc(v??"—")+'</td></tr>').join("")+'</table><h3>Current → proposed</h3><div class="mono">'+esc(JSON.stringify(a.old))+'<br>→ '+esc(JSON.stringify(a.proposed))+'</div>'+(a.result?'<h3>Result</h3><div class="mono">'+esc(JSON.stringify(a.result))+'</div>':'')+'<label class="f">Note<input id="ap_n"></label><div id="ferr" class="err"></div>',
  a.status==="PENDING"&&can("approvals:approve")?'<button class="p" onclick="apDecide('+a.id+',true,\''+a.risk+'\')">Approve</button><button class="d" onclick="apDecide('+a.id+',false)">Reject</button>':'')}
async function apDecide(id,ok,risk){if(ok&&risk==="RED"&&!confirm("Approve a RED change? It is applied immediately."))return;try{await call("approvals/"+id+"/"+(ok?"approve":"reject"),"POST",{note:document.querySelector("#ap_n").value,confirm:true});closeDrawer();approvals()}catch(e){document.querySelector("#ferr").textContent=e.message}}

/* ---------------------------------------------------------- self-heal -- */
async function aicredits(){const [st,sum,co,us,pl]=await Promise.all([call("ai-credits/settings"),call("ai-credits/summary"),call("ai-credits/costs?days="+(STATE.acDays||7)).catch(()=>null),call("ai-credits/users?days="+(STATE.acDays||7)).catch(()=>null),call("ai-credits/plan?days="+(STATE.acDays||7)).catch(()=>null)]);const m=can("growth:manage");const F=["chat","reasoning","voice","web_search","image","shop_message"];
  const rs=p=>'₹'+(Number(p||0)/100).toFixed(2);
  document.querySelector("#page").innerHTML=head("AI Credits","Pay-as-you-go AI. Charging OFF ఉన్నంతవరకు ఏమీ కట్ అవ్వదు. Gateway confirm చేసిన payment తోనే credits add అవుతాయి (manual top-up లేదు).",'')+
  '<div class="card"><b>Charging:</b> '+badge(st.charging?"ON":"OFF")+' <span class="muted">'+esc(st.updated_by?("by "+st.updated_by+" · "+st.updated_at):"ఇంకా మార్చలేదు")+'</span>'+
  '<table><tr><th>Feature</th><th>ఒక్కో use కి Rate (paise)</th><th>రోజుకు Free</th></tr>'+F.map(f=>'<tr><td>'+f+'</td><td><input id="acr_'+f+'" type="number" min="0" value="'+(st.rates_paise[f]||0)+'" '+(m?'':'disabled')+'></td><td><input id="acf_'+f+'" type="number" min="0" value="'+(st.free_per_day[f]||0)+'" '+(m?'':'disabled')+'></td></tr>').join("")+'</table>'+
  (m?'<label><input type="checkbox" id="ac_on" '+(st.charging?'checked':'')+'> Charging ON చేయండి</label> <label><input type="checkbox" id="ac_show" '+(st.show_usage!==false?'checked':'')+'> Trial meter: users కి వాళ్ళ వాడకం విలువ చూపించు (ఏమీ కట్ అవ్వదు)</label> <button class="p" onclick="acSave()">Save చేయండి</button>':'<div>Trial meter: '+badge(st.show_usage!==false?"ON":"OFF")+'</div>')+'<div id="ferr" class="err"></div></div>'+
  (pl?acPlanCard(pl,m):'')+
  (us?'<div class="card"><h3>Trial meter: ఒక్కో user వాడకం (చివరి '+us.days+' రోజులు)</h3><div class="muted">'+esc(us.basis)+' User కి చూపించేది = మన ఖర్చు × '+us.markup+'.</div>'+
   '<div><b>Users:</b> '+us.user_count+' · <b>మన ఖర్చు:</b> '+money(us.totals.cost_inr)+' · <b>users కి చూపిన విలువ:</b> '+money(us.totals.value_inr)+' · <b>ఒక్కో user సగటు ఖర్చు:</b> '+money(us.totals.avg_cost_per_user_inr)+' · <b>సగటు విలువ:</b> '+money(us.totals.avg_value_per_user_inr)+'</div>'+
   '<div class="muted">మొత్తం AI ఖర్చు '+money(us.totals.all_ai_cost_inr)+' · user లేని ఖర్చు (staff / background / sign-in లేని chat) '+money(us.totals.unattributed_cost_inr)+'</div>'+
   grid(us.users.map(u=>Object.assign({},u,{chat:(u.by_feature.chat||{}).uses||0,voice:(u.by_feature.voice||{}).uses||0,web:(u.by_feature.web_search||{}).uses||0,img:(u.by_feature.image||{}).uses||0})),[["user","User"],["uses","Uses"],["chat","Chat"],["voice","Voice"],["web","Search"],["img","Photo"],["active_days","రోజులు"],["cost_inr","మన ఖర్చు ₹",v=>money(v)],["per_day_cost_inr","రోజుకు ఖర్చు ₹",v=>money(v)],["value_inr","User కి విలువ ₹",v=>money(v)]])+'</div>':'')+
  ((st.free_forever||[]).length?'<div class="card"><h3>🔒 ఎప్పటికీ Free (Rate పెట్టలేరు)</h3><div class="muted">Shop రోజూ వాడే ఈ tools కి ఎప్పుడూ charge ఉండదు, plan వెనక పెట్టరు. ఇది owner నిర్ణయం; మార్చాలంటే owner చెప్పాలి.</div><table>'+st.free_forever.map(x=>'<tr><td><b>'+esc(x.label)+'</b></td><td class="muted">'+esc(x.what)+'</td><td>'+badge("FREE")+'</td></tr>').join("")+'</table></div>':'')+
  '<div class="card"><h3>Ledger మొత్తాలు</h3>'+["live","test"].map(md=>'<div><b>'+md.toUpperCase()+'</b> outstanding '+rs(sum.outstanding_paise[md])+' · '+Object.entries(sum.by_mode[md]||{}).map(([k,v])=>esc(k)+': '+v.count+' / '+rs(v.paise)).join(" · ")+'</div>').join("")+
  '<div class="muted">Buyers: '+sum.buyers+' · negative balances (after refunds): '+sum.negative_balances+'</div></div>'+
  (co?'<div class="card"><h3>Real AI usage & cost (చివరి '+co.days+' రోజులు)</h3><div class="muted">'+esc(co.basis)+' '+co.prices.target_margin_pct+'% net margin కి Markup: ×'+co.markup+'</div>'+
   '<div class="bar">'+[1,7,30].map(d=>'<button onclick="STATE.acDays='+d+';aicredits()">'+d+' days</button>').join(" ")+'</div>'+
   grid(co.features,[["feature","Feature"],["calls","Uses"],["cost_inr","Est. cost ₹",v=>money(v)],["cost_per_use_paise","Cost / use (paise)"],["suggested_rate_paise","సూచించిన Rate (paise)"]])+
   '<h3>By provider & model</h3>'+grid(co.rows,[["feature","Feature"],["provider","Provider"],["model","Model"],["calls","Calls"],["input_tokens","In tokens"],["output_tokens","Out tokens"],["chars","TTS chars"],["seconds","STT sec"],["cost_inr","Est. ₹",v=>money(v)]])+
   '<div class="muted">వాడిన ధరలు: $1 = ₹'+co.prices.usd_inr+' · STT ₹'+co.prices.stt_inr_per_minute+'/min · TTS ₹'+co.prices.tts_inr_per_1000_chars+'/1000 chars · search $'+co.prices.search_usd_per_1000+'/1000 · '+(co.prices.updated_by?'edited by '+esc(co.prices.updated_by):'defaults (2026-10-27)')+'</div></div>':'')}
function acPlanCard(pl,m){const P=pl.plan,rs=p=>'₹'+(Number(p||0)/100).toFixed(2),dis=m?'':'disabled',f=pl.free,r=pl.recharges;
  const net=r.paid_paise-r.refunded_paise-r.store_fee_paise;
  return '<div class="card"><h3>AI ప్లాన్</h3><div class="muted">అన్ని సంఖ్యలు ఇక్కడ మార్చుకోవచ్చు. Charging ON ఉన్నప్పుడే ఇవి పనిచేస్తాయి. Payment voice, బిల్, బాకీ, sales report ఎప్పుడూ free.</div>'+
  '<table><tr><td>రోజుకి అందరికీ free (₹)</td><td><input id="acp_free" type="number" min="0" value="'+(P.daily_free_paise/100)+'" '+dis+'></td><td class="muted">రీఛార్జ్ లేకపోయినా. రాత్రి 12 కి అయిపోతుంది, దాచుకోలేరు.</td></tr>'+
  '<tr><td>Free ఎన్ని రోజులు</td><td><input id="acp_days" type="number" min="0" placeholder="ఎప్పటికీ" value="'+(P.daily_free_days||"")+'" '+dis+'></td><td class="muted">ఖాళీ = ఎప్పటికీ. సంఖ్య = user మొదటి అన్ని రోజులు మాత్రమే.</td></tr>'+
  '<tr><td>మొదటి రీఛార్జ్ అదనం (%)</td><td><input id="acp_first" type="number" min="0" value="'+P.first_bonus_pct+'" '+dis+'></td><td class="muted">100 = డబుల్ (₹100 → ₹200). ఖాతాకి ఒక్కసారే.</td></tr>'+
  '<tr><td>రోజులో మొదటి రీఛార్జ్ అదనం (%)</td><td><input id="acp_daily" type="number" min="0" value="'+P.daily_bonus_pct+'" '+dis+'></td><td class="muted">అదే రోజు మళ్ళీ చేస్తే 1:1.</td></tr>'+
  '<tr><td>ఫ్రెండ్ join అయితే ఆ రోజు free refill</td><td><input id="acp_friend" type="checkbox" '+(P.friend_refill?'checked':'')+' '+dis+'></td><td class="muted">రోజుకి ఒక్కసారి.</td></tr>'+
  '<tr><td>Store fee అంచనా (%)</td><td><input id="acp_fee" type="number" min="0" value="'+P.play_fee_pct+'" '+dis+'></td><td class="muted">Play billing ద్వారా వచ్చే రీఛార్జ్ లో Google వాటా (అంచనా కోసం మాత్రమే).</td></tr></table>'+
  (m?'<button class="p" onclick="acPlanSave()">AI ప్లాన్ Save చేయండి</button>':'')+'<div id="perr" class="err"></div>'+
  '<h3>ఖర్చు అంచనా (చివరి '+pl.days+' రోజులు)</h3>'+
  '<div><b>Free వాడినవాళ్ళు:</b> '+f.people+' · <b>ఇచ్చిన free విలువ:</b> '+rs(f.used_paise)+' · <b>అందరూ పూర్తిగా వాడితే:</b> '+rs(f.most_paise)+' · <b>ఫ్రెండ్ refills:</b> '+f.refills+'</div>'+
  '<div><b>రీఛార్జ్‌లు:</b> '+r.count+' · <b>కట్టినది:</b> '+rs(r.paid_paise)+' · <b>అదనంగా ఇచ్చినది:</b> '+rs(r.extra_given_paise)+' · <b>refund:</b> '+rs(r.refunded_paise)+' · <b>store fee (అంచనా):</b> '+rs(r.store_fee_paise)+' · <b>fee తర్వాత:</b> '+rs(net)+'</div>'+
  '<div class="muted">'+(pl.ai_cost?'మన నిజమైన AI ఖర్చు (అంచనా): '+money(pl.ai_cost.cost_inr)+'. ':'')+'Free విలువ = users కి పెట్టిన rates ప్రకారం; మన సొంత AI bill కాదు. GST, gateway ఖర్చు ఇందులో లేవు.</div></div>'}
async function acPlanSave(){const v=id=>document.querySelector(id).value;
  try{await call("ai-credits/settings","PUT",{plan:{daily_free_paise:Math.round(Number(v("#acp_free")||0)*100),daily_free_days:v("#acp_days")===""?0:Number(v("#acp_days")),first_bonus_pct:Number(v("#acp_first")||0),daily_bonus_pct:Number(v("#acp_daily")||0),friend_refill:document.querySelector("#acp_friend").checked,play_fee_pct:Number(v("#acp_fee")||0)}});aicredits()}catch(e){document.querySelector("#perr").textContent=errText(e)}}
async function acSave(){const F=["chat","reasoning","voice","web_search","image","shop_message"];const rates={},free={};F.forEach(f=>{rates[f]=Number(document.querySelector("#acr_"+f).value||0);free[f]=Number(document.querySelector("#acf_"+f).value||0)});
  const on=document.querySelector("#ac_on").checked;if(on&&!confirm("Charging ON చేయాలా? Sign-in అయిన users AI జవాబులకు credits pay చేస్తారు."))return;
  try{await call("ai-credits/settings","PUT",{charging:on,show_usage:document.querySelector("#ac_show").checked,rates_paise:rates,free_per_day:free});aicredits()}catch(e){document.querySelector("#ferr").textContent=errText(e)}}
async function apibilling(){const d=await call("api-billing");STATE.ab=d;const m=can("integrations:manage");
  const pct=c=>c.remaining_pct==null?'<span class="muted">UNKNOWN</span>':(c.remaining_pct+"% left")+(c.source==="estimate"?' <span class="muted">(estimate)</span>':'');
  document.querySelector("#page").innerHTML=head("API Health & Billing","Real provider state and failure type. A balance is shown only when the provider reports it (Brave headers) or as a labelled ESTIMATE from your monthly budget; otherwise UNKNOWN. Actual cost = the provider's bill. "+esc(d.recharge_policy),'<button class="p" onclick="abScan()">Check alerts now</button>')+
  grid(d.providers,[["label","Provider"],["state","State",badge],["failure_type","Failure",v=>v?badge(v):'<span class="muted">—</span>'],["credits","Credits",pct],["usage","Today",u=>u.daily?(u.daily.calls+" calls · "+u.daily.errors+" errors"):'<span class="muted">not counted</span>'],["usage","This month",u=>u.monthly?(u.monthly.calls+" calls"):'<span class="muted">—</span>'],["cost","Est. cost (month)",c=>c.estimated_inr?money(c.estimated_inr.month)+' <span class="muted">est.</span>':'<span class="muted">—</span>'],["credits","Resets",c=>when(c.reset_at)],["timestamps","Last success",t=>when(t.last_success_at)],["dashboard_url","Dashboard",u=>'<a href="'+esc(u)+'" target="_blank" rel="noopener">open</a>']],"abOpen")+
  '<h3>Alerts</h3>'+grid(d.alerts,[["created_at","When",v=>when(v*1000)],["severity","Severity",badge],["provider","Provider"],["kind","Kind"],["message","Message"],["status","Status",badge]],"abAlert")}
function abOpen(i){const x=STATE.ab.providers[i],m=can("integrations:manage");drawer(x.label,'<div>'+badge(x.state)+'</div><p class="muted">'+esc(x.credits.label)+'</p><p>'+esc(x.recharge)+'</p>'+
  (m?'<label>Monthly budget ₹ (for an estimate)<input id="abBudget" type="number" min="0"></label><label>Reset day (1-28)<input id="abReset" type="number" min="1" max="28"></label><label>Dashboard URL (https://)<input id="abUrl"></label>':'')+'<div id="ferr" class="err"></div>',
  (x.gateway?'<h3>Gateway</h3><p>Mode <b>'+esc(x.gateway.mode)+'</b> · key '+esc(x.gateway.key_kind)+' · key check '+badge(x.gateway.key_check)+' · webhook signing '+esc(x.gateway.webhook_signing)+' · checkout '+(x.gateway.checkout_ready?'ready':'not ready')+'</p><p class="muted">'+esc(x.gateway.reason)+'</p><p>Verified webhook events: '+esc(x.gateway.webhooks.verified_events)+(x.gateway.webhooks.last_verified_at?' · last '+when(x.gateway.webhooks.last_verified_at):'')+' · rejected signatures since deploy: '+esc(x.gateway.webhooks.rejected_signatures_since_deploy)+'</p>'+(m?'<button onclick="abGatewayCheck()">Check with gateway</button> <span class="muted">read-only: nothing is charged or refunded</span>':''):''),
  m?'<button class="p" onclick="abSave(\''+x.provider+'\')">Save</button>':'')}
async function abGatewayCheck(){try{const r=await call("api-billing/razorpay/check","POST");closeDrawer();await apibilling();alert("Razorpay: "+r.state+" · key check "+r.key_check+(r.checked_at?" · "+r.checked_at:"")+"\n"+r.reason)}catch(e){alert("Not checked: "+errText(e))}}
async function abSave(p){const n=v=>v===""?null:Number(v);try{await call("api-billing/"+p,"PUT",{monthly_budget_inr:n(document.querySelector("#abBudget").value),reset_day:n(document.querySelector("#abReset").value),dashboard_url:document.querySelector("#abUrl").value||null});closeDrawer();apibilling()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function abAlert(i){const a=STATE.ab.alerts[i];drawer("Alert",'<p>'+esc(a.message)+'</p><p class="muted">Evidence: '+esc(a.evidence||"")+'</p><div id="ferr" class="err"></div>',
  '<button onclick="abAct('+a.id+',\'acknowledge\')">Acknowledge</button> <button class="p" onclick="abAct('+a.id+',\'resolve\')">Resolve</button>')}
async function abAct(id,a){try{await call("api-billing/alerts/"+id+"/"+a,"POST");closeDrawer();apibilling()}catch(e){document.querySelector("#ferr").textContent=e.message}}
/* ------------------------------------------------------- shops: do they keep using ASKODOX? -- */
async function guidefeedback(){const d=await call("guide-feedback?days=30");
  const C=[["path","పేజీ"],["not_understood","అర్థం కాలేదు"],["understood","అర్థమైంది"],["not_understood_share","అర్థం కాని %",v=>v==null?"—":Math.round(v*100)+"%"],["simpler","సులభంగా చెప్పాక"],["shown","స్క్రీన్‌పై చూపించాక"],["told","చాట్‌కి చెప్పారు"]];
  document.querySelector("#page").innerHTML=head("గైడ్ అర్థమైందా","గత "+d.days+" రోజుల్లో ఒక్కో పేజీ గైడ్ విని 'అర్థం కాలేదు' అన్నవి. ఎవరి పేరు / ఫోన్ ఇక్కడ ఉండదు.","")+(d.pages.length?grid(d.pages,C):'<div class="card muted">ఇంకా ఎవరూ గైడ్ మీద నొక్కలేదు.</div>')}
async function automations(){const d=await call("automations");STATE.auShops=d.shops;const g=d.cost_guard;
  const gcol={ok:"OK",warn:"WARN",over:"OVER",off:"OFF"};
  const C=[["list","List",v=>v==="stopped"?"ఆగిపోయింది":"నెమ్మదించింది"],["name","Shop"],["phone","Shop phone",(v,r)=>v?esc(v):'<span class="muted">owner '+esc(r.owner||"—")+'</span>'],["last_day","చివరిగా వాడిన రోజు",v=>v?esc(v):"—"],["silent_days","ఎన్ని రోజులుగా లేదు",v=>v==null?"—":esc(v)],["help_push_at","చివరి help push",v=>v?when(v):'<span class="muted">ఇంకా లేదు</span>']];
  document.querySelector("#page").innerHTML=head("ఆగిన Shops & AI ఖర్చు guard","ASKODOX తనంతట గమనించేవి. Push మీరు నొక్కితేనే వెళ్తుంది; ఒక shop కి వారానికి ఒక్కసారే.",d.can_push&&d.shops.length?'<button class="p" onclick="auPush()">అందరికీ Help push పంపు</button>':'')+
  '<div id="ferr" class="err"></div>'+
  '<div class="card"><h3>AI ఖర్చు guard</h3>'+(g?('<div>'+badge(gcol[g.state]||g.state)+' ఈ రోజు AI ఖర్చు (అంచనా): <b>'+money(g.today_cost_inr)+'</b>'+(g.state==="off"?' · <span class="muted">Budget పెట్టలేదు. Settings లో automation.ai_cost_daily_inr పెట్టండి.</span>':' · budget '+money(g.budget_inr)+' లో <b>'+g.percent+'%</b>')+'</div>'+
    '<div class="muted">80% కి, 100% కి ఒక్కోసారి హెచ్చరిక వస్తుంది. ఇది హెచ్చరిక మాత్రమే: ఎవరి AI ని ఆపదు, shop core ఎప్పుడూ free.</div>'+
    (g.heavy_users.length?'<h3>ఈ రోజు ఎక్కువ వాడినవాళ్ళు (ఒక్కరికి '+money(g.per_user_inr)+' పైన)</h3>'+grid(g.heavy_users,[["user","User"],["uses","Uses"],["cost_inr","మన ఖర్చు ₹",v=>money(v)]]):'')):'<div class="muted">AI ఖర్చు ఇప్పుడు చదవలేకపోయాం.</div>')+'</div>'+
  '<div class="card"><h3>Call list ('+d.shops.length+')</h3>'+(d.can_see_shops?(d.shops.length?grid(d.shops,C):'<div class="muted">ఇప్పుడు నెమ్మదించిన / ఆగిన shops లేవు.</div>'):'<div class="muted">Shop పేర్లు చూడటానికి users:view permission కావాలి. మొత్తాలు: నెమ్మదించినవి '+(d.totals?d.totals.quiet:"—")+', ఆగినవి '+(d.totals?d.totals.stopped:"—")+'.</div>')+'</div>'}
async function auPush(){try{const r=await call("automations/stopped-shops/push","POST",{shop_ids:(STATE.auShops||[]).map(s=>s.id)});await automations();document.querySelector("#ferr").textContent="Push పంపినవి: "+r.sent+" · ఈ వారం ఇప్పటికే పంపినవి: "+r.skipped_recent}catch(e){document.querySelector("#ferr").textContent=errText(e)}}
async function featurerequests(){const d=await call("feature-requests");STATE.fr=d.requests;
  const S={new:"కొత్త",approved:"ఓకే",building:"చేస్తున్నాం",done:"అయింది",declined:"వద్దు"};
  const C=[["text","అడిగినది"],["count","ఎంతమంది"],["waiting","చెప్పమన్నవాళ్ళు"],["status","స్థితి",v=>S[v]||v],["note","గమనిక"],["id","",(v,r)=>'<button onclick="frSet('+v+',\'approved\')">ఓకే</button> <button onclick="frSet('+v+',\'building\')">చేస్తున్నాం</button> <button class="p" onclick="frSet('+v+',\'done\')">అయింది</button> <button onclick="frSet('+v+',\'declined\')">వద్దు</button>']];
  document.querySelector("#page").innerHTML=head("యాప్ లో లేనివి కావాలన్నవి","గైడ్ తో మాట్లాడిన వాళ్ళు తమ అనుమతితో పంపిన అవసరాలు. ఎవరి పేరు, నంబర్ ఇక్కడ ఉండవు.","")+'<div id="ferr" class="err"></div>'+(d.requests.length?grid(d.requests,C):'<div class="card muted">ఇంకా ఎవరూ పంపలేదు.</div>')}
async function frSet(id,status){try{await call("feature-requests/"+id,"POST",{status:status});await featurerequests()}catch(e){document.querySelector("#ferr").textContent=errText(e)}}
async function phonereports(){const d=await call("phone-reports?days=30");
  const N={notifications:"ASKODOX notifications ఆఫ్",battery:"Battery restriction",autostart:"Autostart",payment_access:"Payment voice access",payment_alive:"ఫోన్ ASKODOX ని ఆపేసింది",voice:"ఫోన్ voice",voice_language:"Voice భాష",volume:"Volume",internet:"Internet",pending_upload:"పంపనివి మిగిలాయి"};
  const W={payment_voice_missing:"Payment voice రాలేదు",setup_stuck:"Setup మధ్యలో ఆగింది",user_asked:"User అడిగారు"};
  const nm=k=>N[k]||k;
  document.querySelector("#page").innerHTML=head("Phone reports","గత "+d.days+" రోజుల్లో users 'పంపు' నొక్కి పంపినవి మాత్రమే. App తన సొంత settings మాత్రమే చూస్తుంది; వేరే apps, messages ఇందులో ఉండవు.","")+
  '<div class="kpis"><div class="kpi"><div class="l">Reports</div><div class="v">'+d.reports+'</div></div><div class="kpi"><div class="l">సమస్య ఉన్నవి</div><div class="v">'+d.with_problem+'</div></div></div>'+
  '<div class="card"><h3>ఏది ఎక్కువగా తప్పుతోంది</h3>'+(d.by_check.length?grid(d.by_check.map(x=>({check:nm(x.check),count:x.count})),[["check","Setting"],["count","ఎన్ని ఫోన్లు"]]):'<div class="muted">ఇంకా సమస్యలు రాలేదు.</div>')+'</div>'+
  '<div class="card"><h3>Brand వారీగా</h3>'+(d.by_maker.length?grid(d.by_maker.map(m=>Object.assign({},m,{top:m.top?nm(m.top):"—"})),[["maker","Brand"],["reports","Reports"],["with_problem","సమస్య ఉన్నవి"],["top","ఎక్కువగా తప్పేది"]]):'<div class="muted">ఇంకా reports లేవు.</div>')+'</div>'+
  '<div class="card"><h3>కొత్త reports</h3>'+(d.newest.length?grid(d.newest.map(r=>Object.assign({},r,{failing:r.failing.map(nm).join(", ")||"అన్నీ సరే",why:W[r.why]||"—"})),[["at","ఎప్పుడు",when],["user","User"],["maker","Brand"],["android","Android"],["app_build","App build"],["why","ఎందుకు"],["failing","సరిగా లేనివి"]]):'<div class="muted">ఇంకా reports లేవు.</div>')+'</div>'}
async function shopretention(fresh){const d=await call("shop-retention"+(fresh===true?"?fresh=true":""));const T=d.totals,K=d.kept,U=d.tools_30,L=d.lists;
  const k=(l,v,s)=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div><div class="s">'+(s||"")+'</div></div>';
  const pc=c=>c.pct==null?'<span class="muted">— ఇంకా తొందర</span>':'<b>'+c.pct+'%</b> <span class="muted">('+c.kept+' / '+c.of+')</span>';
  const top=Math.max(0,...d.trend.map(x=>x.active)),mx=Math.max(1,top);
  const C=[["name","Shop"],["phone","Shop phone",(v,r)=>v?esc(v):'<span class="muted">owner '+esc(r.owner||"—")+'</span>'],["address","చిరునామా"],["joined","చేరిన రోజు"],["last_day","చివరిగా వాడిన రోజు",v=>v?esc(v):'<span class="muted">ఎప్పుడూ లేదు</span>'],["silent_days","ఎన్ని రోజులుగా లేదు",v=>v==null?"—":esc(v)],["days_used","వాడిన రోజులు"],["bills","బిల్లులు"],["payment_voice","Payment వాయిస్"]];
  const sec=(t,why,rows)=>'<h3>'+t+' ('+rows.length+(rows.length>=L.limit?'+':'')+')</h3><div class="muted">'+why+'</div>'+grid(rows,C);
  document.querySelector("#page").innerHTML=head("Shops వాడకం","Shops చేరాక ASKODOX ని వాడుతూనే ఉన్నాయా, ఆపేశాయా అనే లెక్క. 'వాడింది' అంటే ఆ రోజు bill, payment, payment వాయిస్, day close లాంటి నిజమైన పని జరిగింది. App తెరవడం మాత్రమే లెక్క కాదు.",'<button onclick="shopretention(true)">ఇప్పుడే మళ్ళీ లెక్కించు</button><span class="muted">'+esc(d.as_of)+' వరకు</span>')+
  '<div class="kpis">'+k("మొత్తం Shops",T.shops,"ఈ 7 రోజుల్లో కొత్తవి: "+T.new_7)+k("ఈ 7 రోజుల్లో వాడినవి",T.active_7,"30 రోజుల్లో: "+T.active_30)+k("నెమ్మదిస్తున్నవి",T.quiet,d.rules.quiet_days+" రోజులుగా పని లేదు. ఇప్పుడే call చేయండి")+k("ఆపేసినవి",T.stopped,d.rules.stop_days+" రోజులుగా ఏమీ లేదు")+k("ఎప్పుడూ వాడనివి",T.never_used,"Shop పెట్టి వదిలేశారు")+'</div>'+
  '<div class="card"><h3>చేరిన తర్వాత కూడా వాడుతున్నారా?</h3><table><tr><td>మొదటి వారంలో వాడినవి</td><td>'+pc(K.week_1)+'</td></tr><tr><td>2వ వారంలో కూడా వాడినవి</td><td>'+pc(K.week_2)+'</td></tr><tr><td>2వ నెలలో కూడా వాడినవి (30 రోజుల తర్వాత)</td><td>'+pc(K.month_2)+'</td></tr></table><div class="muted">ఆ కాలం పూర్తిగా గడిచిన shops మాత్రమే లెక్కలోకి వస్తాయి (7, 14, 60 రోజులు). అంతవరకు "ఇంకా తొందర" అని చూపిస్తుంది, ఊహించి చెప్పదు.</div></div>'+
  '<div class="card"><h3>రోజూ ఎన్ని shops వాడాయి (30 రోజులు)</h3><div style="display:flex;align-items:flex-end;gap:2px;height:84px">'+d.trend.map(x=>'<div title="'+esc(x.day)+': '+x.active+'" style="flex:1;border-radius:2px 2px 0 0;background:#0e9384;opacity:'+(x.active?1:.15)+';height:'+Math.max(3,Math.round(80*x.active/mx))+'px"></div>').join("")+'</div><div class="muted">'+esc(d.trend[0].day)+' నుండి '+esc(d.as_of)+' వరకు. ఒక రోజులో ఎక్కువగా: '+top+' shops</div></div>'+
  '<div class="card"><h3>గత 30 రోజుల్లో వాడిన shops ఏ tool వాడాయి</h3><table><tr><td>బిల్లులు</td><td><b>'+U.bills+'</b></td></tr><tr><td>Payment నమోదు</td><td><b>'+U.payments+'</b></td></tr><tr><td>Payment వాయిస్</td><td><b>'+U.payment_voice+'</b></td></tr><tr><td>Day close, attendance, orders, purchases</td><td><b>'+U.other+'</b></td></tr></table><div class="muted">ఒక shop ఒకటి కన్నా ఎక్కువ tools వాడితే ప్రతి వరుసలో లెక్కకు వస్తుంది. మొత్తం: '+T.active_30+' shops.</div></div>'+
  '<div class="card"><h3>చేరిన నెల వారీగా</h3>'+grid(d.months,[["month","చేరిన నెల"],["shops","Shops"],["week_1","మొదటి వారం",pc],["week_2","2వ వారం",pc],["month_2","2వ నెల",pc],["active_7","ఇప్పుడు వాడుతున్నవి"]])+'</div>'+
  (L?'<div class="card">'+sec("నెమ్మదిస్తున్నవి","ఈ నెలలో వాడారు, కానీ "+d.rules.quiet_days+" రోజులుగా పని లేదు. ఎక్కువ రోజులుగా ఆగినవి పైన ఉంటాయి: ముందు వీళ్ళకే call చేయండి.",L.quiet)+sec("ఆపేసినవి","ముందు వాడి, "+d.rules.stop_days+" రోజులుగా ఏమీ చేయనివి. ఈ మధ్య ఆపినవి పైన ఉంటాయి.",L.stopped)+sec("ఎప్పుడూ వాడనివి","Shop పెట్టారు కానీ ఒక్క bill / payment కూడా లేదు. Setup లో సాయం కావాలేమో అడగండి.",L.never_used)+'<div class="muted">Shop phone = shop తన bill మీద పెట్టుకున్న number. Owner సొంత number ఎప్పుడూ పూర్తిగా చూపించదు (చివరి 4 అంకెలు మాత్రమే).</div></div>':'<div class="card muted">Shops పేర్లు, phone చూడాలంటే users:view permission కావాలి. మీకు లెక్కలు మాత్రమే కనిపిస్తాయి.</div>')}
async function rechargeshops(){const d=await call("services");const S=d.states||{};
  const k=(l,v,x)=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div><div class="s">'+(x||"")+'</div></div>';
  const inp=(id,ph,v)=>'<input id="'+id+'" placeholder="'+ph+'" value="'+esc(v||"")+'" style="width:130px">';
  document.querySelector("#page").innerHTML=head("రీఛార్జ్ / బిల్ షాప్స్","దగ్గర్లో షాప్ user కోసం రీఛార్జ్ / బిల్ చేస్తుంది. డబ్బు నేరుగా షాప్ UPI కి వెళ్తుంది, ASKODOX దగ్గర ఉండదు. Flag services.assisted: "+(d.flag_on?"<b>ON</b>":"<b>OFF</b> (owner, shops, distributors మాత్రమే test చేయగలరు)"),'<button onclick="rechargeshops()">Refresh</button>')+
  '<div class="kpis">'+k("పంపినవి (Accept కోసం)",S.offered||0)+k("Accept అయినవి",S.accepted||0)+k("పే అయినవి",S.paid||0)+k("పూర్తయినవి",S.done||0)+k("రాలేదు అన్నవి",S.disputed||0,"24 గంటల్లో refund రావాలి")+k("షాప్ దొరకనివి",S.expired||0)+'</div>'+
  '<div class="card"><h3>షాప్స్</h3><div class="muted">Owner phone + UPI పెట్టేవరకు ఆ షాప్‌కి రిక్వెస్ట్‌లు వెళ్లవు. 2 strikes = ఆగుతుంది, 3 = కనిపించదు.</div>'+grid(d.shops,[["name","Shop"],["effect","స్థితి",v=>badge(v)],["strikes","Strikes"],["completed","పూర్తి ✓"],["owner_phone_masked","Owner",(v,r)=>(v?esc(v):'<span class="muted">లేదు</span>')+'<br>'+inp("svp_"+r.id,"10 అంకెల phone","")],["has_upi","UPI",(v,r)=>(v?"✓":'<span class="muted">లేదు</span>')+'<br>'+inp("svu_"+r.id,"shop@upi","")],["id","",(v,r)=>'<button onclick="svcShopSave(\''+v+'\')">సేవ్</button> <button onclick="svcShop(\''+v+'\',{clear_strikes:true})">Strikes clear</button> <button onclick="svcStrike(\''+v+'\')">+ Strike</button> <button onclick="svcShop(\''+v+'\',{status:\''+(r.status==="paused"?"active":"paused")+'\'})">'+(r.status==="paused"?"మళ్ళీ ఆన్":"Pause")+'</button>']])+'</div>'+
  '<div class="card"><h3>తెరిచి ఉన్న tickets ("రీఛార్జ్ రాలేదు")</h3>'+grid(d.tickets,[["created_at","ఎప్పుడు",when],["kind","రకం",v=>badge(v)],["request_id","Request"],["shop_id","Shop"],["id","",v=>'<button onclick="svcTicket(\''+v+'\')">Close</button>']])+'</div>'+
  '<div class="card"><h3>షాప్ దొరకని demand</h3><div class="muted">ఏ ఏరియాలో ఏ సర్వీస్ కోసం షాప్ లేదు: అక్కడ రిటైలర్‌ని చేర్చండి.</div>'+grid(d.demand,[["day","రోజు"],["service","సర్వీస్"],["operator","ఆపరేటర్"],["area","ఏరియా / సర్కిల్"],["count","ఎన్ని సార్లు"]])+'</div>'+
  '<div class="card"><h3>Distributors</h3>'+grid(d.distributors,[["name","పేరు"],["created_at","ఎప్పుడు",when]])+'<div class="bar">'+inp("svdPhone","10 అంకెల phone","")+inp("svdName","పేరు","")+'<button onclick="svcDist()">Distributor account చేయి</button></div></div>'+
  '<div class="card muted">ప్లాన్లు, నంబర్ series, కమిషన్ టేబుల్, సర్వీస్ రకాలు: Advisor లో "రీఛార్జ్ ..." పేజీలు. ఈ రోజు ప్లాన్ ఆ ధరకి లేకపోతే user పే చేయలేరు.</div>'}
async function svcShop(id,body){try{await call("services/shops/"+encodeURIComponent(id),"PUT",body)}catch(e){alert("Not saved: "+errText(e));return}rechargeshops()}
function svcShopSave(id){const b={};const p=document.querySelector("#svp_"+id).value.trim(),u=document.querySelector("#svu_"+id).value.trim();if(p)b.owner_phone=p;if(u)b.upi_vpa=u;if(!p&&!u){alert("Phone లేదా UPI పెట్టండి");return}svcShop(id,b)}
async function svcStrike(id){try{await call("services/shops/"+encodeURIComponent(id)+"/strike","POST",{})}catch(e){alert("Not done: "+errText(e));return}rechargeshops()}
async function svcTicket(id){try{await call("services/tickets/"+encodeURIComponent(id)+"/close","POST",{note:"staff"})}catch(e){alert("Not closed: "+errText(e));return}rechargeshops()}
async function svcDist(){const p=document.querySelector("#svdPhone").value.trim(),n=document.querySelector("#svdName").value.trim();if(!p||!n){alert("Phone, పేరు రెండూ కావాలి");return}try{await call("services/distributors","POST",{phone:p,name:n})}catch(e){alert("Not made: "+errText(e));return}rechargeshops()}
async function incidents(){const [d,a]=await Promise.all([call("incidents?language=te"),call("actions")]);STATE.inc=d;STATE.acts=a.runs;
  const L={problem:"సమస్య",impact:"Impact",reason:"కారణం",evidence:"Evidence",solution:"పరిష్కారం",action_status:"Action స్థితి",retest:"మళ్ళీ Test",ai_explanation:"AI వివరణ"};
  document.querySelector("#page").innerHTML=head("Incidents","Record అయిన telemetry నుండే. Provider తన జవాబులో చెప్తేనే కారణం confirm; correlations POSSIBLE మాత్రమే, proof కాదు. Read-only checks ఇప్పుడే run చేయవచ్చు; మార్పులకు approval కావాలి. "+esc(d.basis),'')+
  '<div class="card">Release సిద్ధత: '+badge(d.release_readiness.state)+' <span class="muted">'+esc(d.release_readiness.why)+'</span></div>'+
  (d.incidents.length?d.incidents.map((x,i)=>'<div class="card">'+badge(x.severity)+' <b>'+esc(x.problem)+'</b>'+(x.correlation?' '+badge(x.correlation.label):'')+'<table>'+
    [["impact",x.impact],["reason",x.reason],["evidence",(x.evidence||[]).join("; ")],["solution",x.solution],["action_status",x.action_status],["retest",x.retest],["ai_explanation",x.ai_explanation]].map(([k,v])=>'<tr><td class="muted">'+esc(L[k])+'</td><td>'+esc(v||"—")+'</td></tr>').join("")+'</table>'+
    (x.proposed_action?'<button onclick="incPropose('+i+')">Propose చేయండి: '+esc(x.proposed_action)+'</button>':'')+'</div>').join(""):'<div class="card">Record అయిన telemetry లో open సమస్య ఏమీ లేదు.</div>')+
  '<h3>Actions (audit)</h3>'+grid(a.runs,[["id","#"],["action","Action"],["target","Target"],["risk","Risk",badge],["status","స్థితి",badge],["verification","Verify అయిందా",v=>v?badge(v):'<span class="muted">—</span>'],["result","Result"],["approved_by","Approve చేసినవారు"]],"incAct")}
async function incPropose(i){const x=STATE.inc.incidents[i];const [kind,action,target]=x.proposed_action.split(":");try{await call("actions","POST",{action,target:target||"",incident_key:x.key});incidents()}catch(e){alert(errText(e))}}
function incAct(i){const r=STATE.acts[i];drawer("Action #"+r.id,'<div>'+badge(r.risk)+' '+badge(r.status)+'</div><table>'+(r.timeline||[]).map(t=>'<tr><td class="muted">'+when(t.at*1000)+'</td><td>'+esc(t.step)+' — '+esc(t.by)+'</td></tr>').join("")+'</table><p class="muted">Rollback: '+esc(r.rollback||"—")+'</p><div id="ferr" class="err"></div>',
  (r.status==="PROPOSED"&&r.risk==="change"?'<button class="p" onclick="incStep('+r.id+',\'approve\')">Approve</button> ':'')+((r.status==="APPROVED")||(r.status==="PROPOSED"&&r.risk==="read_only")?'<button class="p" onclick="incStep('+r.id+',\'execute\')">Run + verify</button> ':'')+(r.status==="PROPOSED"||r.status==="APPROVED"?'<button onclick="incStep('+r.id+',\'reject\')">Reject</button>':''))}
async function incStep(id,step){try{await call("actions/"+id+"/"+step,"POST");closeDrawer();incidents()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function abScan(){try{await call("api-billing/scan","POST");apibilling()}catch(e){alert(errText(e))}}

async function selfheal(){const d=await call("selfheal");STATE.sh=d.items;const m=can("selfheal:manage"),st=d.settings;
  document.querySelector("#page").innerHTML=head("Self-healing","GREEN: safe, temporary and reversible (auto only when switched on). ORANGE: proposed, a person approves. RED (payments, refunds, credentials, security, permissions, deploys, privacy, ledgers, deletions): never automated — Owner alert only.",(m?'<button class="p" onclick="shScan()">Scan now</button>':'')+' Self-healing '+badge(st.enabled?"ON":"OFF")+' · GREEN auto '+badge(st.green_auto?"ON":"OFF")+' · ORANGE '+badge("APPROVAL")+' · RED '+badge("OWNER ONLY")+' <span class="muted">(switch in Feature flags: selfheal.enabled, selfheal.green_auto)</span>')+
  (d.bypassed_sources.length?'<div class="card">Bypassed now: '+d.bypassed_sources.map(esc).join(", ")+'</div>':'')+
  grid(d.items,[["created_at","When",when],["risk","Risk",badge],["issue","Issue"],["action","Action"],["status","Status",badge],["verification","Recovery",v=>v?badge(v.state):'<span class="muted">—</span>'],["result","Result"],["expires_at","Until",when]],"shOpen")}
function shOpen(i){const x=STATE.sh[i],m=can("selfheal:manage");drawer("Issue #"+x.id,'<div>'+badge(x.risk)+' '+badge(x.status)+'</div><table>'+[["Issue",x.issue],["Action",x.action+" "+(x.target||"")],["Reason",x.reason],["Result",x.result],["Rollback",x.rollback],["Evidence",JSON.stringify(x.evidence)],["Approval",x.approval_id]].map(([k,v])=>'<tr><td class="muted">'+k+'</td><td>'+esc(v??"—")+'</td></tr>').join("")+'</table><div id="ferr" class="err"></div>',
  m?(x.risk==="GREEN"&&x.status==="PROPOSED"?'<button class="p" onclick="shDo('+x.id+',\'apply\')">Apply</button>':'')+(x.status==="APPLIED"?'<button onclick="shDo('+x.id+',\'rollback\')">Rollback</button>':''):'')}
async function shDo(id,what){try{await call("selfheal/"+id+"/"+what,"POST");closeDrawer();selfheal()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function shScan(){try{const r=await call("selfheal/scan","POST");await selfheal();if(r.ran===false)alert(r.reason)}catch(e){alert(errText(e))}}

/* ---------------------------------------------------- revenue command -- */
async function revcmd(){const f=STATE.rc||(STATE.rc={period:"30d",start:"",end:""});const d=await call("platform/revenue-command?"+new URLSearchParams(f));const t=d.totals;
  document.querySelector("#page").innerHTML=head("Revenue command center","Only recorded revenue, each record counted once. Expected / pending are not revenue until confirmed; customer payments to merchants are GMV.",'<select onchange="STATE.rc.period=this.value;revcmd()">'+[["today","Today"],["7d","7 days"],["30d","30 days"],["month","This month"],["custom","Custom"]].map(([v,l])=>'<option value="'+v+'" '+(f.period===v?"selected":"")+'>'+l+'</option>').join("")+'</select>'+(f.period==="custom"?'<input type="date" value="'+esc(f.start)+'" onchange="STATE.rc.start=this.value"><input type="date" value="'+esc(f.end)+'" onchange="STATE.rc.end=this.value"><button onclick="revcmd()">Apply</button>':''))+
  '<div class="kpis">'+[["Gross (confirmed + paid)",t.gross],["Net",t.net],["Expected",t.expected],["Pending",t.pending],["Confirmed",t.confirmed],["Paid",t.paid],["Refunds / reversals",t.refund],["Reward cost",t.reward_cost],["GMV (merchant payments)",d.gmv_customer_payments]].map(([l,v])=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+money(v)+'</div></div>').join("")+'</div>'+
  '<h3>By source</h3>'+grid(Object.entries(d.by_source).map(([k,v])=>({source:k,...v})).filter(x=>x.expected_total||x.refund),[["source","Source"],["expected","Expected",money],["pending","Pending",money],["confirmed","Confirmed",money],["paid","Paid",money],["refund","Refund",money],["gross","Gross",money]])+
  ["campaign","merchant","affiliate","category","location"].map(k=>'<h3>By '+k+'</h3>'+grid(d.breakdowns[k],[["key",k],["gross","Gross",money],["expected","Expected",money],["refund","Refund",money]])).join("")+
  '<h3>Reconciliation</h3><div class="card">'+(d.reconciliation.issues.length?d.reconciliation.issues.map(x=>'<div>'+badge("ERROR")+' '+esc(x.ledger_id+": "+x.issue)+'</div>').join(""):badge("OK")+' '+d.reconciliation.checked+' ledger entries checked')+(d.duplicates_skipped.length?'<div class="muted">Counted once: '+d.duplicates_skipped.length+' duplicate record(s)</div>':'')+'</div><div class="muted">'+d.notes.map(esc).join("<br>")+'</div>'}

/* -------------------------------------------------------- screen guide -- */
async function screenguide(){const d=await call("companion/screen-guide");const s=d.stats;const kv=o=>Object.entries(o||{}).map(([k,v])=>esc(k)+': <b>'+v+'</b>').join(" · ")||"—";
  document.querySelector("#page").innerHTML=head("AI Companion — Screen Guide","Aggregate counts only: no screenshots, screen text or personal content ever reach the Command Center.",'Feature '+badge(d.enabled?"ON":"OFF")+' <span class="muted">(flag '+esc(d.flag)+')</span> · AI model '+badge(d.model_configured?"OK":"RULES ONLY"))+
  '<div class="kpis">'+[["Sessions (30 d)",s.sessions_started],["Active now",s.active_sessions],["Completed",s.successes],["Abandoned",s.abandoned],["Failed",s.failures],["Resumes after pause",s.resumes]].map(([l,v])=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div></div>').join("")+'</div>'+
  '<div class="cols">'+[["Privacy pauses / blocks",s.privacy_pauses],["Failure points",s.failure_points],["Languages",s.languages],["Task categories",s.categories],["Steps (model / rules)",s.steps]].map(([l,v])=>'<div class="card"><h3>'+l+'</h3>'+kv(v)+'</div>').join("")+'<div class="card"><h3>Permission health</h3>'+Object.entries(s.permission_health||{}).map(([k,v])=>esc(k)+': '+kv(v)).join("<br>")+'</div></div>'+
  '<div class="card"><h3>Privacy</h3>'+d.privacy.map(esc).join("<br>")+'</div>'}

async function wizard(){const [d,c]=await Promise.all([call("integrations/catalog"),call("integrations/owner-checklist")]);STATE.wz=d;
  const cat=STATE.wzCat||"";const items=d.items.filter(x=>!cat||x.category===cat);
  const link=u=>u?'<a href="'+esc(u)+'" target="_blank" rel="noopener">'+esc(u.replace(/^https?:\/\//,"").split("/")[0])+'</a>':'<span class="muted">—</span>';
  document.querySelector("#page").innerHTML=head("ASKODOX — Integration Setup Wizard","Every integration, what it needs and its REAL state (computed from live checks, never set by hand). Mock / recorded tests never count as SANDBOX TESTED or LIVE VERIFIED. NOT BUILT = no adapter yet (development work, not an Owner task). Secrets are never shown.")+
  '<div class="kpis">'+Object.entries(d.summary).map(([k,v])=>'<div class="kpi"><div class="l">'+esc(k)+'</div><div class="v">'+esc(v)+'</div></div>').join("")+'</div>'+
  '<h3>Owner Action Checklist ('+c.owner_actions.length+')</h3>'+grid(c.owner_actions,[["name","Integration"],["category","Area"],["status","Status",badge],["why","Why"],["signup_url","Sign up",link],["costs","Costs"]],"wzTodo")+
  '<h3>All integrations</h3><div class="row"><select id="wzCat" onchange="STATE.wzCat=this.value;wizard()"><option value="">All areas</option>'+Object.entries(d.categories).map(([k,v])=>'<option value="'+esc(k)+'"'+(k===cat?" selected":"")+'>'+esc(v)+'</option>').join("")+'</select></div>'+
  grid(items,[["name","Integration"],["category_label","Area"],["adapter","Code"],["status","Status",badge],["reason","Why"]],"wzOpen")+
  '<h3>Development still pending (NOT BUILT)</h3>'+grid(c.development_pending,[["name","Integration"],["category","Area"],["note","Note"]]);STATE.wzTodo=c.owner_actions}
function wzShow(x){const li=a=>(a||[]).length?'<ol>'+a.map(t=>'<li>'+esc(t)+'</li>').join("")+'</ol>':'<span class="muted">—</span>';
  drawer(x.name,'<div>'+badge(x.status)+' <span class="muted">'+esc(x.reason||x.why||"")+'</span></div><p>'+esc(x.does||"")+'</p>'+
  '<p>Account needed: <b>'+(x.account_required?"yes":"no")+'</b> · Provider approval: <b>'+(x.approval_required?"yes":"no")+'</b> · Code: <b>'+esc(x.adapter||"")+'</b></p>'+
  (x.costs?'<p>Costs: '+esc(x.costs)+'</p>':'')+(x.signup_url?'<p>Sign up: <a href="'+esc(x.signup_url)+'" target="_blank" rel="noopener">'+esc(x.signup_url)+'</a></p>':'')+
  (x.docs_url?'<p>Docs: <a href="'+esc(x.docs_url)+'" target="_blank" rel="noopener">'+esc(x.docs_url)+'</a></p>':'')+
  (x.credentials&&x.credentials.length?'<h4>Where the credentials go (names only)</h4>'+li(x.credentials):'')+'<h4>Steps</h4>'+li(x.steps)+(x.how_to_test?'<h4>How to test</h4><p>'+esc(x.how_to_test)+'</p>':'')+(x.notes?'<p class="muted">'+esc(x.notes)+'</p>':''),'')}
function wzOpen(i){const cat=STATE.wzCat||"";wzShow(STATE.wz.items.filter(x=>!cat||x.category===cat)[i])}
function wzTodo(i){const t=STATE.wzTodo[i];wzShow(Object.assign({},STATE.wz.items.find(x=>x.key===t.key)||{},t))}
async function kycqueue(){const d=await call("kyc/queue");STATE.kq=d.items;const m=can("kyc:approve");
  document.querySelector("#page").innerHTML=head("KYC review queue","AI-extracted details are NEVER a verification. Staff may verify only business registration and professional licence documents; identity (PAN / DigiLocker), GST and bank checks need an authorised provider. Values are masked; full ID numbers are never stored.")+
  '<div class="card">Providers: '+Object.entries(d.providers).map(([k,v])=>esc(k)+' '+badge(v)).join(" · ")+'</div>'+
  grid(d.items,[["created_at","Received",when],["label","Document"],["status","Status",badge],["fields","Details (masked)",v=>esc(Object.entries(v||{}).map(([a,b])=>a+": "+b).join(", "))],["issues","Issues",v=>esc((v||[]).join(" | "))],["missing","Missing",v=>esc((v||[]).join(", "))]].concat(m?[["id","",(v,r)=>r.staff_reviewable?'<button onclick="kycReview(\''+esc(v)+'\',\'approve\')">Verify</button> <button onclick="kycReview(\''+esc(v)+'\',\'reject\')">Reject</button>':'<button onclick="kycReview(\''+esc(v)+'\',\'reject\')">Reject</button> <span class="muted">provider needed</span>']]:[]))}
async function kycReview(id,decision){const note=prompt((decision==="approve"?"Verify":"Reject")+" this document? Note for the audit log:","");if(note===null)return;try{await call("kyc/checks/"+encodeURIComponent(id)+"/review","POST",{decision:decision,note:note,confirm:true})}catch(e){alert("Not saved: "+errText(e))}kycqueue()}
async function commissions(){const d=await call("commissions/summary");STATE.cm=d;const m=can("commissions:approve");
  const rows=Object.entries(d.by_state).map(([k,v])=>({state:k,count:v.count,commission:v.commission,expected_only:v.expected_only}));
  document.querySelector("#page").innerHTML=head("Commission dashboard","Only partner-confirmed conversions count (signed postbacks / report imports). A click is never an install or a sale. 'Expected' amounts come from the commission rule until the partner reports the amount. Lifecycle: PENDING → CONFIRMED → PAYABLE → PAID; REJECTED and REVERSED are final.",m?'<button class="p" onclick="cmPromote()">Move confirmed past hold → PAYABLE</button>':'')+
  '<h3>By state</h3>'+grid(rows,[["state","State",badge],["count","Conversions"],["commission","Commission ₹",money],["expected_only","Expected only (rule)"]])+
  '<h3>By partner</h3>'+grid(Object.entries(d.by_partner).map(([k,v])=>Object.assign({partner:k},v)),[["partner","Partner"],["model","Model"],["conversions","Conversions"],["by_event","Events",v=>esc(Object.entries(v||{}).map(([a,b])=>a+" "+b).join(", "))],["commission","Commission ₹ (not rejected / reversed)",money]])+
  '<h3>Fraud review ('+d.fraud_review.length+')</h3>'+grid(d.fraud_review,[["partner","Partner"],["external_id","Conversion"],["status","Status",badge],["flags","Flags",v=>esc((v||[]).join(", "))]].concat(m?[["id","",v=>'<button onclick="cmMove('+Number(v)+',\'CONFIRMED\')">Approve</button> <button onclick="cmMove('+Number(v)+',\'REJECTED\')">Reject</button>']]:[]))+
  '<h3>CPC (expected from clicks only)</h3>'+grid(d.cpc_expected,[["partner","Partner"],["clicks","Clicks"],["expected_cpc_amount","Expected ₹",money],["label","Note"]])+
  '<h3>Move one conversion</h3>'+(m?'<div class="row"><input id="cmId" placeholder="conversion id" style="width:140px"> <select id="cmTo"><option>CONFIRMED</option><option>PAYABLE</option><option>PAID</option><option>REJECTED</option><option>REVERSED</option></select> <button onclick="cmMove(Number(document.querySelector(\'#cmId\').value),document.querySelector(\'#cmTo\').value)">Move</button></div>':'<span class="muted">commissions:approve needed</span>')+
  '<h3>Reconcile a partner statement (read-only)</h3><div class="row"><input id="cmPartner" placeholder="partner id" style="width:120px"></div><textarea id="cmCsv" rows="4" style="width:100%" placeholder="order_id,status,commission"></textarea><button onclick="cmReconcile()">Compare</button><pre id="cmRec"></pre>'}
async function cmMove(id,to){if(!id||!confirm("Move conversion "+id+" to "+to+"?"))return;try{await call("commissions/conversions/"+id+"/transition","POST",{to:to,confirm:true})}catch(e){alert("Not moved: "+errText(e))}commissions()}
async function cmPromote(){if(!confirm("Move every CONFIRMED conversion whose hold period ended (and has no fraud flag) to PAYABLE?"))return;const r=await call("commissions/promote-payable","POST",{confirm:true});alert("Moved: "+r.moved_to_payable.length);commissions()}
async function cmReconcile(){try{const r=await call("commissions/reconcile/"+encodeURIComponent(document.querySelector("#cmPartner").value),"POST",{csv:document.querySelector("#cmCsv").value});document.querySelector("#cmRec").textContent=JSON.stringify(r,null,2)}catch(e){document.querySelector("#cmRec").textContent="Error: "+(e.message||e)}}
async function setup(){const d=await call("owner/setup");const kv=o=>Object.entries(o||{}).map(([k,v])=>esc(k)+': <b>'+esc(String(v))+'</b>').join("<br>")||"—";
  document.querySelector("#page").innerHTML=head("ASKODOX setup","What is configured, what is not, and what only the Owner can do. Environment: "+esc(d.environment),can("config:manage")&&d.environment!=="production"?'<button class="btn" id="seed">Load staging test defaults</button>':'<span class="muted">Staging defaults: not available here</span>')+
  '<div class="cols"><div class="card"><h3>Domain &amp; e-mail roles</h3>'+(d.email_roles.map(e=>esc(e.role)+': '+esc(e.address)+' · '+esc(e.mode)+' · '+badge(e.status)+(e.verified_on?' · verified '+esc(e.verified_on):' · <span class="muted">not verified</span>')).join("<br>")||"None yet — add them under Domain &amp; e-mail roles.")+'</div>'+
  '<div class="card"><h3>Phone-test findings</h3>'+kv(d.qa)+'</div><div class="card"><h3>Owner OS switches</h3>'+Object.entries(d.flags).map(([k,v])=>esc(k)+' '+badge(v?"ON":"OFF")).join("<br>")+'<br><span class="muted">Change in Feature flags (approval rules apply).</span></div>'+
  '<div class="card"><h3>Referral credit rule</h3>'+(d.credit_rule?esc(d.credit_rule):'<span class="muted">No ACTIVE rule — referrals earn no credits.</span>')+'</div>'+
  '<div class="card"><h3>Integrations</h3>'+d.integrations.map(i=>esc(i.key)+' '+badge(i.status)).join("<br>")+'</div></div>';
  const b=document.querySelector("#seed");if(b)b.onclick=async()=>{const r=await call("owner/seed-staging","POST",{});alert("Created: "+JSON.stringify(r.created));setup()}}

/* ------------------------------------------- affiliate product manager -- */
const AFP={meesho:"Meesho",amazon:"Amazon",flipkart:"Flipkart",wishlink:"Wishlink",other:"Other"};
function afWhy(ev){return (ev.reasons||[]).map(r=>r.replace(/_/g," ")).join(", ")}
async function affproducts(){const s=STATE.af||(STATE.af={q:"",platform:"",stock:"",commission:"",state:""});
  const d=await call("affiliate-products?"+new URLSearchParams(s));STATE.afcan=d.can;const sm=d.summary;
  const sel=(k,opts,label)=>'<select onchange="STATE.af.'+k+'=this.value;affproducts()"><option value="">'+label+': any</option>'+opts.map(o=>'<option '+(s[k]===o?"selected":"")+'>'+o+'</option>').join("")+'</select>';
  const k=(l,v)=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div></div>';
  document.querySelector("#page").innerHTML=head("Affiliate products","Staff-managed Meesho / Amazon / Flipkart / Wishlink products. Out of stock = not recommended; commission ACTIVE + affiliate link = monetized link, otherwise the normal (organic) link.",
   '<input placeholder="Search…" value="'+esc(s.q)+'" onchange="STATE.af.q=this.value;affproducts()">'+sel("platform",Object.keys(AFP),"Source")+sel("stock",["IN_STOCK","OUT_OF_STOCK","UNKNOWN"],"Stock")+sel("commission",["ACTIVE","INACTIVE","UNKNOWN"],"Commission")+sel("state",["ACTIVE","DISABLED"],"Result")+
   '<span class="right"></span>'+(d.can.bulk_import?'<button onclick="affBulk()">Bulk / feed import</button>':'')+(d.can.create?'<button class="p" onclick="affForm()">+ Add product</button>':''))+
   '<div class="kpis">'+k("Products",sm.total)+k("Shown in results",sm.eligible)+k("Out of stock",sm.out_of_stock)+k("Commission active",sm.commission_active)+k("Affiliate-routed",sm.affiliate_routed)+'</div>'+
   '<div class="tbl">'+(d.items.length?'<table><thead><tr><th>Product</th><th>Price</th><th>Stock</th><th>Commission</th><th>Link</th><th>Result</th><th>Last checked</th></tr></thead><tbody>'+
   d.items.map(i=>'<tr class="r" onclick="affOpen('+i.id+')"><td>'+(i.image_url?'<img src="'+esc(i.image_url)+'" style="width:34px;height:34px;object-fit:cover;border-radius:6px;vertical-align:middle;margin-right:8px">':'')+'<b>'+esc(i.title)+'</b><div class="muted">'+esc(i.platform_name)+(i.seller?' · '+esc(i.seller):'')+(i.sponsored?' · sponsored':'')+'</div></td>'+
    '<td>'+money(i.price)+(i.mrp?'<div class="muted"><s>'+money(i.mrp)+'</s>'+(i.discount_percent?' '+i.discount_percent+'% off':'')+'</div>':'')+'</td><td>'+badge(i.stock_status)+'</td><td>'+badge(i.commission_status)+'</td><td>'+badge(i.eligibility.link)+'<div class="muted">routes '+i.eligibility.routing+'</div></td>'+
    '<td>'+badge(i.eligibility.state)+'<div class="muted">'+esc(afWhy(i.eligibility))+'</div></td><td class="muted">'+when(i.eligibility.last_checked)+'<div>'+esc(i.stock_check_source||i.commission_check_source||"")+'</div></td></tr>').join("")+'</tbody></table>'
   :'<div class="empty">No products yet.'+(d.can.create?' Use <b>+ Add product</b> or <b>Bulk / feed import</b>.':'')+'</div>')+'</div>'}
async function affApi(id){try{const r=await call("affiliate-products/"+id+"/api-refresh","POST");
  alert(r.applied?"Updated from the marketplace API":(r.mock?"MOCK answer (preview only, nothing saved): "+(r.fields||{}).title:(r.error||r.reason||"Not available")));if(r.applied)affOpen(id)}catch(e){alert(errText(e))}}
async function affOpen(id){const d=await call("affiliate-products/"+id),i=d.item,c=STATE.afcan||{},ev=i.eligibility;
  const row=(l,v)=>'<tr><td class="muted" style="width:38%">'+l+'</td><td>'+v+'</td></tr>';
  const link=u=>u?'<a href="'+esc(u)+'" target="_blank" rel="noopener">'+esc(String(u).slice(0,48))+'</a>':'<span class="muted">—</span>';
  const st=(kind,val)=>'<button onclick="affState('+id+',\''+kind+'\',\''+val+'\')">'+val.replace(/_/g," ")+'</button>';
  drawer(i.title,'<div style="margin-bottom:10px">'+badge(ev.state)+' '+badge(i.stock_status)+' '+badge("commission "+i.commission_status)+' '+badge(ev.link)+'</div>'+
   (ev.reasons.length?'<div class="card err">Not shown in results: '+esc(afWhy(ev))+'</div>':'')+
   '<div class="muted" style="margin:6px 0 12px">Opens via the <b>'+ev.routing+'</b> link'+(ev.routing_reasons.length?' ('+esc(ev.routing_reasons.join(", ").replace(/_/g," "))+')':'')+'.</div>'+
   (i.images.length?'<div style="display:flex;gap:6px;overflow:auto;margin-bottom:10px">'+i.images.map(u=>'<img src="'+esc(u)+'" style="height:70px;border-radius:8px">').join("")+'</div>':'')+
   '<table>'+row("Source",esc(i.platform_name))+row("Normal URL",link(i.original_product_url))+row("Affiliate URL",link(i.affiliate_url))+row("Price",money(i.price)+(i.mrp?' · MRP '+money(i.mrp):''))+
   row("Category",esc(i.category)+(i.subcategory?' / '+esc(i.subcategory):''))+row("Sizes / variants",esc(i.variants.join(", "))||"—")+row("Seller",esc(i.seller)||"—")+row("Location / availability",esc([i.location,i.availability].filter(Boolean).join(" · "))||"—")+
   row("Stock checked",when(i.stock_checked_at)+' '+esc(i.stock_check_source))+row("Commission checked",when(i.commission_checked_at)+' '+esc(i.commission_check_source)+(i.verified_commission_rate!=null?' · '+i.verified_commission_rate+'%':''))+
   row("Description",esc(i.description)||"—")+row("Added by",esc(i.created_by)+' · '+when(i.created_at))+'</table>'+
   (c.stock?'<h3 style="margin:14px 0 6px;font-size:14px">Stock</h3>'+["IN_STOCK","OUT_OF_STOCK","UNKNOWN"].map(v=>st("stock",v)).join("")+(["amazon","flipkart"].includes(i.platform)?' <button onclick="affApi('+id+')">Refresh from marketplace API</button>':''):'')+
   (c.commission?'<h3 style="margin:14px 0 6px;font-size:14px">Commission</h3>'+["ACTIVE","INACTIVE","UNKNOWN"].map(v=>st("commission",v)).join(""):'')+
   '<h3 style="margin:18px 0 8px;font-size:14px">History</h3><div class="hist">'+d.history.map(h=>'<div><b>'+esc(h.action)+'</b> by '+esc(h.actor)+' <span class="muted">'+when(h.at)+' · '+esc(h.check_source)+'</span><div class="muted mono">'+esc(Object.entries(h.changes).filter(([k,v])=>v&&typeof v==="object"&&"to" in v).map(([k,v])=>k+": "+(v.from??"—")+" → "+(v.to??"—")).join("; "))+'</div></div>').join("")+'</div><div id="ferr" class="err"></div>',
   (c.edit?'<button class="p" onclick="affForm('+id+')">Edit</button><button onclick="affToggle('+id+','+(i.active?"'disable'":"'enable'")+')">'+(i.active?"Disable":"Enable")+'</button>':'')+(c.delete?'<button class="d" onclick="affDelete('+id+')">Delete</button>':''))}
async function affState(id,kind,val){try{await call("affiliate-products/"+id+"/"+kind,"POST",{status:val});await affproducts();await affOpen(id)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function affToggle(id,a){try{await call("affiliate-products/"+id+"/"+a,"POST",{});await affproducts();await affOpen(id)}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function affDelete(id){if(!confirm("Delete this product? It stops showing; its history is kept."))return;try{await call("affiliate-products/"+id+"?confirm=true","DELETE");closeDrawer();affproducts()}catch(e){document.querySelector("#ferr").textContent=e.message}}
const AFF_FIELDS=[["original_product_url","Normal product URL *"],["platform","Source"],["title","Product name *"],["affiliate_url","Affiliate URL / deep link"],["images","Image URLs (comma separated)"],["price","Current price (₹)"],["mrp","Original price / MRP (₹)"],["category","Category"],["subcategory","Subcategory"],["description","Description"],["variants","Sizes / variants (comma separated)"],["seller","Seller"],["brand","Brand"],["product_id","Marketplace product ID"],["canonical_url","Canonical URL"],["location","Location"],["availability","Availability (e.g. All India)"],["sponsored","Sponsored"],["stock_status","Stock"],["commission_status","Commission"]];
async function affForm(id){const c=STATE.afcan||{};const i=id?(await call("affiliate-products/"+id)).item:{};
  const f=([k,l])=>{const v=i[k];let el;
    if(k==="platform")el='<select id="af_platform">'+Object.entries(AFP).map(([p,n])=>'<option value="'+p+'" '+(v===p?"selected":"")+'>'+n+'</option>').join("")+'</select>';
    else if(k==="sponsored")el='<select id="af_sponsored"><option value="false">No</option><option value="true" '+(v?"selected":"")+'>Yes</option></select>';
    else if(k==="stock_status"){if(!c.stock||id)return "";el='<select id="af_stock_status"><option>UNKNOWN</option><option>IN_STOCK</option><option>OUT_OF_STOCK</option></select>'}
    else if(k==="commission_status"){if(!c.commission||id)return "";el='<select id="af_commission_status"><option>UNKNOWN</option><option>ACTIVE</option><option>INACTIVE</option></select>'}
    else if(k==="description")el='<textarea id="af_description">'+esc(v||"")+'</textarea>';
    else el='<input id="af_'+k+'" value="'+esc(Array.isArray(v)?v.join(", "):(v??""))+'"'+(k==="affiliate_url"&&!c.links?' disabled title="Needs the affiliate_products:links permission"':'')+'>';
    return '<label class="f">'+l+el+'</label>'};
  drawer(id?"Edit product":"Add product",(id?'':qaStrip("catalog"))+AFF_FIELDS.map(f).join("")+'<div id="ferr" class="err"></div>',
   '<button class="p" onclick="affSave('+(id||0)+')">Save</button><button onclick="closeDrawer()">Cancel</button>');qaSetup("catalog","af_",QA_FORMS.catalog.groups,!id)}
async function affSave(id){const snap=qaSnap();const out={};for(const [k] of AFF_FIELDS){const el=document.querySelector("#af_"+k);if(!el||el.disabled)continue;let v=el.value.trim();
    if(k==="images"||k==="variants")v=v?v.split(",").map(x=>x.trim()).filter(Boolean):[];else if(k==="price"||k==="mrp")v=v===""?null:Number(v);else if(k==="sponsored")v=v==="true";else if(v==="")v=null;
    if(!id&&(v===null||(Array.isArray(v)&&!v.length)))continue;out[k]=v}
  try{const r=id?await call("affiliate-products/"+id,"PATCH",out):await call("affiliate-products","POST",out);qaKeep(snap);await affproducts();affOpen(r.item.id)}catch(e){document.querySelector("#ferr").textContent=e.message}}
const SE_CSV={catalog:"url,title,price,brand,category,image_url,description",content:"url,title,description,image_url",affiliate_link:"title,affiliate_url,url,image_url,category",source:"name,domain",video:"title,url,platform",merchant_offer:"title,merchant,discount_percent,min_spend,max_benefit,ends_on,terms"};
const SE_VERDICT={NEW:"b-ok",UPDATE:"b-info",DUPLICATE:"b-grey",INVALID:"b-bad",NEEDS_REVIEW:"b-warn"};
function seBadge(v){return '<span class="badge '+(SE_VERDICT[v]||"")+'">'+esc(v==="NEEDS_REVIEW"?"NEEDS REVIEW":v||"?")+'</span>'}
async function smartentry(){const s=STATE.se||(STATE.se={target:"auto",items:[]});
  document.querySelector("#page").innerHTML=head("Smart Entry","Paste links or offer text (one link per line; separate texts with a blank line), or upload a CSV. ASKODOX reads each one, checks it against what is already stored and marks it NEW / UPDATE / DUPLICATE / INVALID / NEEDS REVIEW. Nothing is saved until you open it in a form or import the ones you select as drafts.",
   '<select id="se_t" onchange="STATE.se.target=this.value;seCsvHint()">'+["auto","offer","merchant_offer","affiliate_link","catalog","content","source","video","sponsored"].map(t=>'<option '+(s.target===t?"selected":"")+'>'+t+'</option>').join("")+'</select><button class="p" onclick="seRun()">Read &amp; prepare</button>')+
   '<textarea id="se_in" style="width:100%;min-height:120px" placeholder="https://www.meesho.com/…&#10;https://amzn.to/…&#10;&#10;10% instant discount on HDFC credit cards, min purchase ₹5,000 …"></textarea>'+
   '<div class="bar" style="margin-top:8px"><label class="muted">CSV file <input type="file" id="se_csv" accept=".csv,text/csv"></label><span id="se_csvhint" class="muted"></span></div>'+
   '<div id="se_err" class="err"></div><div id="se_out"></div>';
  if(STATE.sePrefill){document.querySelector("#se_in").value=STATE.sePrefill;STATE.sePrefill=""}seCsvHint();seShow()}
function seCsvHint(){const t=(STATE.se||{}).target||"auto",h=document.querySelector("#se_csvhint");if(!h)return;const cols=SE_CSV[t==="auto"?"catalog":t];
  h.innerHTML=cols?'Columns for '+esc(t==="auto"?"catalog":t)+': <span class="mono">'+esc(cols)+'</span> <button onclick="seCsvTemplate()">Download CSV template</button>':'Pick a form that supports CSV (catalog, content, affiliate_link, source, video, merchant_offer).'}
function seCsvTemplate(){const t=(STATE.se.target==="auto"?"catalog":STATE.se.target);const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([SE_CSV[t]+"\n"],{type:"text/csv"}));a.download="askodox-"+t+"-template.csv";a.click()}
function seInputs(text){const out=[];for(const block of text.split(/\n\s*\n/)){const lines=block.split("\n").map(x=>x.trim()).filter(Boolean);if(!lines.length)continue;
  if(lines.every(l=>/^https?:\/\//i.test(l)))out.push(...lines);else out.push(lines.join("\n"))}return out}
async function seRun(){const t=document.querySelector("#se_t").value;STATE.se.target=t;const o=document.querySelector("#se_out");document.querySelector("#se_err").textContent="";o.innerHTML='<div class="muted">Reading…</div>';
  try{const file=document.querySelector("#se_csv").files[0];const body={inputs:seInputs(document.querySelector("#se_in").value),target:t};
    if(file){if(file.size>500000)throw new Error("The CSV is larger than 500 KB — split it.");body.csv=await file.text();body.inputs=[]}
    const r=await call("smart-entry","POST",body);STATE.se.items=r.items;STATE.se.summary=r;STATE.se.done=null;seShow()}catch(e){o.innerHTML="";document.querySelector("#se_err").textContent=e.message}}
function sePickable(it){return it.importable&&it.can_save!==false&&!["INVALID","DUPLICATE"].includes(it.verdict)}
function seShow(){const s=STATE.se,o=document.querySelector("#se_out");if(!o||!s.items.length)return;const r=s.summary||{},v=r.verdicts||{};
  const picks=s.items.filter(sePickable).length,done=s.done||{};
  o.innerHTML='<div class="card" style="margin:10px 0"><b>Preview</b> · '+s.items.length+' item(s) · '+Object.keys(SE_VERDICT).map(k=>seBadge(k)+' '+(v[k]||0)).join(" &nbsp; ")+
    '<div class="muted" style="margin-top:6px">'+(r.duplicates_skipped||0)+' identical input(s) skipped · '+(r.failed||0)+' could not be read'+(r.truncated?' · '+r.truncated+' over the limit, not read':'')+'</div>'+
    (picks?'<div class="bar" style="margin:8px 0 0"><select id="se_tpl"><option value="">Defaults: none</option></select><button class="p" onclick="seImport()">Import selected as drafts</button><span class="muted">Imported items are drafts / review items — nothing goes live from here.</span></div>':'<div class="muted" style="margin-top:6px">Nothing here can be imported in bulk — open each one in its form.</div>')+'</div>'+
   s.items.map((it,i)=>'<div class="card" style="margin-bottom:10px">'+(sePickable(it)?'<input type="checkbox" id="se_pick_'+i+'" '+(it.verdict==="UPDATE"?"":"checked")+'> ':'')+seBadge(it.verdict)+' <b>'+esc(it.target||"?")+'</b> '+badge(it.status)+' <span class="muted">'+esc(it.kind||"")+' · '+esc((it.input||"").slice(0,90))+'</span>'+
    (done[i]?'<div class="'+(done[i].ok?"okm":"err")+'">'+(done[i].ok?'Saved #'+esc(done[i].id)+' ('+esc(done[i].status||"")+')':esc(done[i].error))+'</div>':'')+
    (it.existing?'<div class="muted">Matches '+(it.existing.id?'#'+esc(it.existing.id)+' ':'')+esc(it.existing.title||"")+'</div>':'')+
    (it.changes&&Object.keys(it.changes).length?'<div class="muted">Differs: '+esc(Object.entries(it.changes).map(([k,c])=>k+": "+c.from+" → "+c.to).join("; "))+(sePickable(it)?' — tick to apply to the stored record':'')+'</div>':'')+
    ((it.errors||[]).length?'<div class="err">'+esc(it.errors.join("; "))+'</div>':'')+(it.note?'<div class="muted">'+esc(it.note)+'</div>':'')+
    '<table>'+Object.entries(it.fields||{}).map(([k,f])=>'<tr><td class="muted">'+esc(k)+'</td><td>'+cell(f.value)+'</td><td><span class="fs fs-'+(f.confidence==="high"?"FETCHED":"REVIEW")+'">'+(f.confidence==="high"?"FETCHED":"NEEDS REVIEW")+'</span></td><td class="muted">'+esc(f.provenance)+'</td></tr>').join("")+'</table>'+
    (it.not_found&&it.not_found.length?'<div class="muted">Not found (fill by hand): '+esc(it.not_found.join(", "))+'</div>':'')+
    (it.can_save===false?'<div class="muted">You do not have permission to create this kind of record.</div>':'<button onclick="seUse('+i+')">Open in form</button>')+'</div>').join("");
  if(picks)seTplOptions()}
async function seTplOptions(){const t=STATE.se.items.find(sePickable).target;const sel=document.querySelector("#se_tpl");if(!sel)return;
  try{const d=await call("smart-entry/templates?target="+(t==="content"?"catalog":t));STATE.se.templates=d.items;sel.innerHTML='<option value="">Defaults: none</option>'+d.items.map((x,i)=>'<option value="'+i+'">Defaults: '+esc(x.label)+'</option>').join("")}catch(e){sel.style.display="none"}}
async function seImport(){const s=STATE.se;const chosen=s.items.map((it,i)=>[it,i]).filter(([it,i])=>{const c=document.querySelector("#se_pick_"+i);return c&&c.checked});
  if(!chosen.length){document.querySelector("#se_err").textContent="Tick at least one item.";return}
  const tpl=(s.templates||[])[document.querySelector("#se_tpl").value];const defaults={};for(const [k,v] of Object.entries((tpl&&tpl.defaults)||{}))if(!QA_FACT.has(k))defaults[k]=v;
  const upd=chosen.filter(([it])=>it.verdict==="UPDATE").length;
  if(!confirm("Save "+(chosen.length-upd)+" new item(s) as drafts / review items"+(upd?" and apply "+upd+" update(s) to stored records":"")+"? Nothing goes live from here."))return;
  try{const r=await call("smart-entry/import","POST",{confirm:true,defaults,items:chosen.map(([it])=>({target:it.target,fields:it.fields,update_id:it.verdict==="UPDATE"&&it.existing?it.existing.id:null}))});
    s.done={};r.results.forEach(x=>{s.done[chosen[x.index][1]]=x});seShow();document.querySelector("#se_err").textContent=r.failed?r.failed+" item(s) were not saved — see each card.":""}
  catch(e){document.querySelector("#se_err").textContent=e.message}}
function seV(it,k){const f=(it.fields||{})[k];return f?f.value:undefined}
function seIso(v){if(!v)return "";const d=new Date(String(v).replace(/(\d)(st|nd|rd|th)/,"$1"));if(isNaN(d))return "";const z=n=>String(n).padStart(2,"0");return d.getFullYear()+"-"+z(d.getMonth()+1)+"-"+z(d.getDate())}
async function seUse(i){const it=STATE.se.items[i];const t=it.target;
  if(t==="catalog"||t==="content")await affForm();else if(t==="offer")bfForm();else if(t==="sponsored")spForm();else{const F=QA_FORMS[t];if(!F||!F.res)return;openForm(F.res)}
  qaFill(it);if(t==="offer")seOfferType(it);const n=document.querySelector("#qa_note");if(n)n.textContent="Filled from Smart Entry: "+(it.input||"").slice(0,80)+" — check every NEEDS REVIEW field."}
/* ---------------------------------- Quick Add: Smart Entry inside every create form -- */
// Never carried by a template or "Duplicate previous": facts that differ per record.
const QA_FACT=new Set(["price","mrp","stock_status","commission_status","title","name","original_product_url","affiliate_url","destination_url","source_url","url","coupons","budget","daily_budget","discount_percent","discount_amount","max_discount","min_purchase","images","image_url","product_id","canonical_url","tracking_url","deep_link","cost_per_click","cost_per_thousand","max_impressions","max_clicks","value","max_benefit","min_bill","valid_to","valid_from","starts_at","ends_at","thumbnail_url","feed_url","logo_url","verified_commission_rate","commission_percent","commission_fixed","advertiser_id","terms","description","variants","video_id","subtitle","keywords","domains","code"]);
const QA_FORMS={
  catalog:{prefix:"af_",map:{original_product_url:"source_url",title:"title",brand:"brand",category:"category",price:"price",description:"description",images:"image_url",variants:"variant",stock_status:"stock"},
    groups:{required:["original_product_url","title"],recommended:["price","images","platform","category","brand","affiliate_url","stock_status"]},
    example:"https://www.amazon.in/dp/… or any product page"},
  offer:{prefix:"bf_",map:{name:"title",provider_name:"merchant",discount_percent:"discount_percent",discount_amount:"discount_amount",min_purchase:"min_spend",max_discount:"max_benefit",payment_methods:"payment_eligibility",terms:"terms",source_url:"source_url",coupons:"coupon_code",starts_at:x=>seIso(seV(x,"starts_on")),ends_at:x=>seIso(seV(x,"ends_on"))},
    groups:{required:["name","offer_type","source_url"],recommended:["provider_name","payment_methods","discount_percent","discount_amount","ends_at","coupons"]},
    example:"Offer page URL, or paste the offer text"},
  sponsored:{prefix:"sp_",map:{title:"title",destination_url:"destination_url",image_url:"image_url"},
    groups:{required:["advertiser_id","name","kind","title","destination_url"],recommended:["image_url","categories","keywords","locations","starts_at","ends_at","budget","daily_budget"]},
    example:"Advertiser landing page (https)",defaults:{language:"en"}},
  merchant_offer:{prefix:"fld_",res:"merchant_offers",map:{title:"title",merchant_name:"merchant",max_discount:"max_benefit",min_bill:"min_spend",terms:"terms",value:x=>seV(x,"discount_percent")??seV(x,"discount_amount"),valid_to:x=>seIso(seV(x,"ends_on"))},example:"Merchant offer page, or paste the offer text"},
  affiliate_link:{prefix:"fld_",res:"affiliate_links",map:{title:"title",affiliate_url:"destination_url",original_url:x=>seV(x,"source_url")!==seV(x,"destination_url")?seV(x,"source_url"):null,image_url:"image_url",category:"category"},example:"https://amzn.to/… tracking link",defaults:{country:"IN"}},
  source:{prefix:"fld_",res:"sources",map:{name:"name",domains:"domain"},example:"https://shop.example.in"},
  video:{prefix:"fld_",res:"videos",map:{title:"title",platform:"platform",url:"source_url"},example:"https://www.youtube.com/watch?v=…"},
};
const QA_RES=Object.fromEntries(Object.entries(QA_FORMS).filter(([k,v])=>v.res).map(([k,v])=>[v.res,k]));
const QA_STATES=["FETCHED","REVIEW","MISSING","TEMPLATE","PREVIOUS","DEFAULT","MANUAL"];
function qaStrip(target){const F=QA_FORMS[target];if(!F)return "";
  return '<div class="card qa" id="qa_box"><b>Quick add</b> <span class="muted">Paste a link or text, press <b>Fetch details</b>: only what the page states is filled, each field shows where it came from. Nothing is saved until you press Save.</span>'+
   '<div class="bar" style="margin:8px 0"><input id="qa_in" style="flex:1;min-width:200px" placeholder="'+esc(F.example)+'"><button class="p" id="qa_fetch" onclick="qaFetch()">Fetch details</button></div>'+
   '<div class="bar" style="margin:0"><select id="qa_tpl" onchange="qaTemplate(this.value)"><option value="">Start from a template…</option></select><button id="qa_prev" onclick="qaPrevious()">Duplicate previous</button><button id="qa_savetpl" onclick="qaSaveTemplate()">Save as template</button></div>'+
   '<div id="qa_note" class="muted" style="margin-top:6px"></div><div class="muted" style="margin-top:6px;font-size:11.5px">Field states: '+QA_STATES.map(s=>'<span class="fs fs-'+s+'">'+(s==="REVIEW"?"NEEDS REVIEW":s)+'</span>').join(" ")+'</div></div>'}
// After a form is drawn: progressive sections, completion count, field states,
// templates and smart defaults (new records only).
function qaSetup(target,prefix,groups,isNew){STATE.qa={target,prefix};
  const db=document.querySelector("#db");if(!document.querySelector("#pd_done"))db.insertAdjacentHTML("afterbegin",'<div id="pd_done" class="muted" style="margin:0 0 8px;font-weight:600"></div>');
  if(groups)pdApply(prefix,groups);
  db.querySelectorAll("[id^='"+prefix+"']").forEach(el=>{if(!/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName))return;el.addEventListener("input",()=>{fsMark(el,"MANUAL","Entered by staff");pdCount()});el.addEventListener("change",()=>{fsMark(el,"MANUAL","Entered by staff");pdCount()})});
  const F=target&&QA_FORMS[target];
  if(F&&isNew){for(const [k,v] of Object.entries(F.defaults||{})){const el=document.querySelector("#"+F.prefix+k);if(el&&!pdFilled(el)){el.value=v;fsMark(el,"DEFAULT","Smart default (India-first) — change it if it does not apply")}}qaTemplates()}
  pdCount()}
function pdApply(prefix,groups){const db=document.querySelector("#db");
  const labels=[...db.querySelectorAll("label.f")].filter(l=>{const el=l.querySelector("input,select,textarea");return el&&el.id&&el.id.startsWith(prefix)});if(labels.length<5)return; // short forms stay flat
  const key=l=>l.querySelector("input,select,textarea").id.slice(prefix.length);
  const sec=(t,open,id)=>{const d=document.createElement("details");d.className="pd";d.id=id;if(open)d.open=true;d.innerHTML='<summary><b>'+t+'</b> <span class="muted" id="'+id+'_n"></span></summary>';return d};
  const req=sec("Required",true,"pd_req"),rec=sec("Recommended",true,"pd_rec"),adv=sec("Advanced",false,"pd_adv");
  labels[0].before(req);req.after(rec);rec.after(adv);
  for(const l of labels){const k=key(l);(groups.required.includes(k)?req:groups.recommended.includes(k)?rec:adv).appendChild(l)}
  for(const d of [req,rec,adv])if(d.querySelectorAll("label.f").length===0)d.remove()}
function pdFilled(el){return !!el&&!el.disabled&&String(el.value||"").trim()!==""}
function pdCount(){const out=[];for(const [id,t] of [["pd_req","Required"],["pd_rec","Recommended"],["pd_adv","Advanced"]]){const d=document.querySelector("#"+id);if(!d)continue;
    const els=[...d.querySelectorAll("label.f")].map(l=>l.querySelector("input,select,textarea"));const n=els.filter(pdFilled).length;document.querySelector("#"+id+"_n").textContent=n+"/"+els.length;out.push(t+" "+n+"/"+els.length)}
  const box=document.querySelector("#pd_done");if(box)box.textContent=out.length?"Completion: "+out.join(" · "):""}
function fsMark(el,state,why){if(!el)return;const l=el.closest("label.f");if(!l)return;let c=l.querySelector(".fs");if(!c){c=document.createElement("span");l.insertBefore(c,el)}
  c.className="fs fs-"+state;c.textContent=state==="REVIEW"?"NEEDS REVIEW":state;c.title=why||"";el.title=why||""}
function qaForm(){const q=STATE.qa||{};return QA_FORMS[q.target==="content"?"catalog":q.target]}
function qaFill(it){const F=qaForm();if(!F)return 0;let n=0;
  for(const [k,src] of Object.entries(F.map)){const el=document.querySelector("#"+F.prefix+k);if(!el||el.disabled)continue;
    const v=typeof src==="function"?src(it):seV(it,src);const f=typeof src==="string"?(it.fields||{})[src]:null;
    if(v==null||v===""){if(!pdFilled(el)&&typeof src==="string"&&(it.not_found||[]).includes(src))fsMark(el,"MISSING","Not stated on the page — enter it by hand or leave it empty");continue}
    el.value=Array.isArray(v)?v.join(", "):v;n++;
    fsMark(el,f&&f.confidence==="high"?"FETCHED":"REVIEW",f?"From "+f.provenance+" ("+f.confidence+" confidence)":"Derived from the page text — check it")}
  pdCount();return n}
async function qaFetch(){const q=STATE.qa||{},note=document.querySelector("#qa_note");const raw=document.querySelector("#qa_in").value.trim();
  if(!raw){note.textContent="Paste a link or the offer text first.";return}
  if(raw.split(/\s+/).filter(x=>/^https?:\/\//i.test(x)).length>1){note.innerHTML='Several links pasted — check them together in bulk. <button onclick="qaToBulk()">Open bulk Smart Entry</button>';return}
  note.textContent="Reading…";
  try{const r=await call("smart-entry","POST",{inputs:[raw],target:q.target});const it=r.items[0];q.last=it;const n=qaFill(it);
    if(q.target==="offer")seOfferType(it);
    let html=esc(n+" field(s) filled from "+(it.kind||"input")+(it.status!=="ok"?" · page: "+it.status:"")+(it.note?" · "+it.note:""));
    if(it.verdict==="DUPLICATE"||it.verdict==="UPDATE")html+='<div class="err">Already stored'+(it.existing&&it.existing.id?' as #'+esc(it.existing.id):'')+(it.verdict==="UPDATE"?' — the page now differs in: '+esc(Object.keys(it.changes||{}).join(", ")):'')+'. Edit that record instead of adding a second one.</div>';
    const still=(it.errors||[]).filter(e=>/missing$/.test(e)).map(e=>e.replace(/ missing$/,""));if(still.length)html+='<div>Still needed: '+esc(still.join(", "))+'</div>';
    const bad=(it.errors||[]).filter(e=>!/missing$/.test(e));if(bad.length)html+='<div class="err">'+esc(bad.join("; "))+'</div>';
    note.innerHTML=html}catch(e){note.textContent=e.message}}
function qaToBulk(){STATE.sePrefill=document.querySelector("#qa_in").value;STATE.se={target:(STATE.qa||{}).target||"auto",items:[]};closeDrawer();go("smartentry")}
async function qaTemplates(){const q=STATE.qa||{};const t=q.target==="content"?"catalog":q.target;
  try{STATE.qaT=STATE.qaT||{};const d=STATE.qaT[t]||await call("smart-entry/templates?target="+t);STATE.qaT[t]=d;q.templates=d.items;
    const s=document.querySelector("#qa_tpl");if(s)s.innerHTML='<option value="">Start from a template…</option>'+d.items.map((x,i)=>'<option value="'+i+'">'+esc(x.label)+(x.builtin?"":" (saved)")+'</option>').join("")}
  catch(e){const s=document.querySelector("#qa_tpl");if(s)s.style.display="none"}}
function qaApply(values,state,why){const F=qaForm();let n=0;for(const [k,v] of Object.entries(values||{})){if(QA_FACT.has(k))continue;const el=document.querySelector("#"+F.prefix+k);if(!el||el.disabled||v==null||v==="")continue;el.value=Array.isArray(v)?v.join(", "):v;fsMark(el,state,why);n++}pdCount();return n}
function qaTemplate(i){const q=STATE.qa||{},t=(q.templates||[])[i];if(!t)return;const n=qaApply(t.defaults,"TEMPLATE","From template: "+t.label);
  const inp=document.querySelector("#qa_in");if(inp&&t.example)inp.placeholder=t.example;
  document.querySelector("#qa_note").textContent=t.label+": "+n+" default(s) set. "+(t.hint||"")+" Templates never fill a price, stock, rating or commission."}
function qaValues(){const F=qaForm(),out={};if(!F)return out;document.querySelectorAll("#db [id^='"+F.prefix+"']").forEach(el=>{if(!/^(INPUT|SELECT|TEXTAREA)$/.test(el.tagName)||el.disabled)return;
    const k=el.id.slice(F.prefix.length);if(QA_FACT.has(k))return;const v=String(el.value||"").trim();if(v)out[k]=v});return out}
function qaSnap(){const q=STATE.qa;return q&&qaForm()&&document.querySelector("#db [id^='"+qaForm().prefix+"']")?{t:q.target,v:qaValues()}:null}
function qaKeep(s){if(!s)return;try{localStorage.setItem("askodox_qa_prev_"+s.t,JSON.stringify(s.v))}catch(e){}}
function qaPrevious(){const q=STATE.qa||{},note=document.querySelector("#qa_note");let v=null;try{v=JSON.parse(localStorage.getItem("askodox_qa_prev_"+q.target)||"null")}catch(e){}
  if(!v){note.textContent="Nothing saved from this form in this browser yet.";return}
  const n=qaApply(v,"PREVIOUS","Copied from the last record you saved here");note.textContent=n+" setting(s) copied from your last saved record (never its link, name, price, stock or dates)."}
async function qaSaveTemplate(){const q=STATE.qa||{},note=document.querySelector("#qa_note");const values=qaValues();
  if(!Object.keys(values).length){note.textContent="Set some reusable fields (category, platform, type …) first.";return}
  const name=prompt("Template name (it keeps: "+Object.keys(values).join(", ")+")");if(!name)return;
  try{await call("platform/r/entry_templates","POST",{data:{name,target:q.target==="content"?"catalog":q.target,defaults:values}});if(STATE.qaT)delete STATE.qaT[q.target==="content"?"catalog":q.target];await qaTemplates();note.textContent="Saved template '"+name+"'. It appears in every "+q.target+" form."}
  catch(e){note.textContent=e.message}}
function seOfferType(it){const pe=seV(it,"payment_eligibility");const ty=document.querySelector("#bf_offer_type");if(ty&&(pe||seV(it,"coupon_code"))){ty.value=pe?(String(pe).includes("UPI")?"upi_wallet":"bank_card"):"coupon";fsMark(ty,"REVIEW","Inferred from the payment / coupon wording")}}
const BF_FIELDS=[["name","Offer name *"],["offer_type","Type *"],["provider_name","Bank / merchant / partner"],["description","Description"],["payment_methods","Payment methods (comma separated)"],["discount_percent","Discount %"],["discount_amount","Flat discount (₹)"],["min_purchase","Minimum purchase (₹)"],["max_discount","Maximum discount (₹)"],["starts_at","Starts (YYYY-MM-DD)"],["ends_at","Ends (YYYY-MM-DD)"],["terms","Terms"],["source_url","Source URL (where the offer is published, https)"],["coupons","Coupon codes (comma separated)"]];
function bfForm(){drawer("New offer",qaStrip("offer")+'<div class="muted" style="margin-bottom:8px">Bank / UPI / merchant / partner offers need the page where the offer is published. The offer stays unverified until staff verify it.</div>'+
   BF_FIELDS.map(([k,l])=>'<label class="f">'+l+(k==="offer_type"?'<select id="bf_offer_type">'+["bank_card","upi_wallet","merchant_brand","affiliate_partner","coupon","cashback","askodox_credit","referral_reward","free_gift","scratch_reward","other"].map(o=>'<option>'+o+'</option>').join("")+'</select>':k==="terms"||k==="description"?'<textarea id="bf_'+k+'"></textarea>':'<input id="bf_'+k+'">')+'</label>').join("")+'<div id="ferr" class="err"></div>',
   '<button class="p" onclick="bfSave()">Save (not live until activated)</button><button onclick="closeDrawer()">Cancel</button>');qaSetup("offer","bf_",QA_FORMS.offer.groups,true)}
async function bfSave(){const snap=qaSnap();const out={active:false};let codes=[];for(const [k] of BF_FIELDS){const el=document.querySelector("#bf_"+k);let v=el?el.value.trim():"";if(v==="")continue;
    if(k==="coupons"){codes=v.split(",").map(x=>x.trim()).filter(Boolean);continue}
    if(k==="payment_methods")v=v.split(",").map(x=>x.trim()).filter(Boolean);else if(["discount_percent","discount_amount","min_purchase","max_discount"].includes(k))v=Number(v);out[k]=v}
  if(out.source_url)out.source_kind="admin_entered";
  try{const c=await call("benefits","POST",out);if(codes.length)await call("benefits/"+c.id+"/coupons","POST",{codes});qaKeep(snap);closeDrawer();if(VIEW==="benefits")benefits();else alert("Saved as a paused offer: "+c.name)}catch(e){document.querySelector("#ferr").textContent=e.message}}
function affBulk(){const c=STATE.afcan||{};drawer("Bulk / feed import",'<div class="muted">CSV with a header row, e.g.<div class="mono">platform,title,url,affiliate_url,price,original_price,category,stock,commission,image</div>'+
   '<b>Add / update</b> creates or edits products. <b>Status feed</b> only updates stock / commission / price of products already in the catalog (from a trusted partner feed) and never creates any. Stock, commission and affiliate-link columns need their own permissions.</div>'+
   '<label class="f">Mode<select id="ab_mode"><option value="upsert">Add / update products</option><option value="status">Status feed (stock / commission / price)</option></select></label>'+
   '<label class="f">Check source<select id="ab_src"><option value="manual">Manual (staff)</option><option value="feed">Trusted feed</option></select></label>'+
   '<label class="f">CSV<textarea id="ab_csv" class="mono" style="min-height:180px"></textarea></label><div id="ab_out"></div><div id="ferr" class="err"></div>',
   '<button onclick="affBulkRun(true)">Check (dry run)</button><button class="p" onclick="affBulkRun(false)">Import</button><button onclick="closeDrawer()">Close</button>')}
async function affBulkRun(dry){try{const r=await call("affiliate-products/bulk","POST",{csv:document.querySelector("#ab_csv").value,mode:document.querySelector("#ab_mode").value,check_source:document.querySelector("#ab_src").value,dry_run:dry});
  document.querySelector("#ab_out").innerHTML='<div class="card"><b>'+(dry?"Dry run: ":"")+r.ok+' ok, '+r.failed+' failed</b>'+r.results.filter(x=>!x.ok).map(x=>'<div class="err">Row '+(x.row+1)+': '+esc(x.error)+'</div>').join("")+'</div>';if(!dry)affproducts()}catch(e){document.querySelector("#ferr").textContent=e.message}}
const AHS={READY:"Ready",NEEDS_REVIEW:"Needs review",MANUAL_ENTRY:"Enter details by hand",DUPLICATE:"Already in catalog",INVALID:"Invalid link"};
async function affhub(){const s=STATE.ah||(STATE.ah={text:"",items:[],sel:{},done:{},list:null});
  if(!s.list){try{s.list=await call("affiliate-products?include_deleted=true&limit=200")}catch(e){s.list={items:[],can:{}}}}
  const c=s.list.can||{};
  document.querySelector("#page").innerHTML=head("Affiliate Product Hub","Paste one or many product / affiliate links (Meesho first; Amazon, Flipkart, Wishlink and any shop work too). Each page is read only for what it states about itself — nothing is guessed. Commission stays <b>Unknown — needs verification</b> until verified. Save as draft; publishing needs the publish permission.",'')+
   '<div class="card"><textarea id="ah_txt" class="mono" style="width:100%;min-height:110px" placeholder="https://www.meesho.com/...  (one or many links)" oninput="STATE.ah.text=this.value">'+esc(s.text)+'</textarea>'+
   '<div style="margin-top:8px"><button class="p" onclick="ahPreview()">Preview</button> <button onclick="ahRetry()">Retry failed</button> <button onclick="STATE.ah.items=[];STATE.ah.sel={};STATE.ah.done={};affhub()">Clear</button></div><div id="ferr" class="err"></div></div>'+
   (s.items.length?ahTable(c):'')+ahManage(c)}
function ahTable(c){const s=STATE.ah;
  const prov=p=>p?(p.source+(p.verified?" (verified)":" (unverified)")):"";
  const inp=(i,k,v,w)=>'<input style="width:'+w+'" value="'+esc(v==null?"":v)+'" oninput="ahEdit('+i+',\''+k+'\',this.value)">';
  return '<div class="tbl"><table><thead><tr><th></th><th>Link</th><th>Status</th><th>Title</th><th>Price</th><th>MRP</th><th>Seller / category</th><th>Missing</th></tr></thead><tbody>'+
   s.items.map((it,i)=>{const f=it.fields||{},e=it.edited||{},done=s.done[i];const ok=!["INVALID","DUPLICATE"].includes(it.status)&&!(done&&done.ok);
    return '<tr><td>'+(ok?'<input type="checkbox" '+(s.sel[i]?"checked":"")+' onchange="STATE.ah.sel['+i+']=this.checked">':'')+'</td>'+
     '<td>'+(f.image_url?'<img src="'+esc(f.image_url)+'" style="width:34px;height:34px;object-fit:cover;border-radius:6px;vertical-align:middle;margin-right:6px">':'')+'<span class="muted">'+esc(it.provider_name||"")+' · '+esc(it.link_kind||"")+'</span><div class="mono" style="max-width:220px;overflow:hidden;text-overflow:ellipsis">'+esc(it.url)+'</div></td>'+
     '<td>'+badge(AHS[it.status]||it.status)+(it.error?'<div class="err">'+esc(it.error)+'</div>':'')+(done?'<div class="'+(done.ok?"muted":"err")+'">'+(done.ok?"Saved #"+done.id+" · "+esc(done.review_status):esc(done.error))+((done.warnings||[]).length?'<div class="muted">'+esc(done.warnings.join("; "))+'</div>':'')+'</div>':'')+'</td>'+
     '<td title="'+esc(prov((it.provenance||{}).title))+'">'+inp(i,"title",e.title??f.title,"220px")+'</td>'+
     '<td title="'+esc(prov((it.provenance||{}).price))+'">'+inp(i,"price",e.price??f.price,"80px")+'</td>'+
     '<td title="'+esc(prov((it.provenance||{}).mrp))+'">'+inp(i,"mrp",e.mrp??f.mrp,"80px")+(f.discount_percent?'<div class="muted">'+f.discount_percent+'% off (derived)</div>':'')+'</td>'+
     '<td>'+esc(f.seller||"—")+'<div class="muted">'+esc(f.category||"")+((f.variants||[]).length?' · '+esc(f.variants.join(", ")):'')+'</div></td>'+
     '<td class="muted">'+esc((it.missing||[]).join(", ")||"—")+'</td></tr>'}).join("")+'</tbody></table></div>'+
   '<div style="margin:8px 0 18px"><button onclick="ahImport(false)">Save selected as drafts</button> <button class="p" onclick="ahImport(true)">'+(c.publish?"Publish selected":"Submit selected for review")+'</button></div>'}
function ahEdit(i,k,v){const it=STATE.ah.items[i];it.edited=it.edited||{};it.edited[k]=(k==="price"||k==="mrp")?(v===""?null:Number(v)):v}
async function ahPreview(urls){const s=STATE.ah;try{const r=await call("affiliate-hub/preview","POST",urls?{urls}:{text:s.text});
  if(urls){r.items.forEach(n=>{const at=s.items.findIndex(o=>o.url===n.url);if(at>=0){s.items[at]={...n,index:at};delete s.done[at]}else s.items.push(n)})}else{s.items=r.items;s.sel={};s.done={}}
  s.items.forEach((it,i)=>{if(it.status==="READY"&&!(i in s.sel))s.sel[i]=true});affhub()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function ahRetry(){const s=STATE.ah;const urls=s.items.filter((it,i)=>it.status==="MANUAL_ENTRY"||it.status==="INVALID"||(s.done[i]&&!s.done[i].ok&&s.done[i].retry)).map(it=>it.url);if(!urls.length){alert("Nothing to retry");return}ahPreview(urls)}
async function ahImport(publish){const s=STATE.ah;const idx=Object.keys(s.sel).filter(k=>s.sel[k]).map(Number);if(!idx.length){alert("Select at least one item");return}
  try{const r=await call("affiliate-hub/import","POST",{items:idx.map(i=>({...s.items[i],publish}))});r.results.forEach((x,n)=>{s.done[idx[n]]=x;if(x.ok)s.sel[idx[n]]=false});s.list=null;affhub()}catch(e){document.querySelector("#ferr").textContent=e.message}}
function ahManage(c){const s=STATE.ah;const items=(s.list&&s.list.items)||[];s.msel=s.msel||{};
  const acts=[["publish","Publish",c.publish],["enable","Enable",c.edit],["disable","Disable",c.edit],["draft","Back to draft",c.edit],["archive","Archive",c.delete],["restore","Restore",c.delete]].filter(a=>a[2]);
  return '<h3 style="margin:18px 0 8px;font-size:15px">Catalog items — review, publish, enable, archive</h3>'+
   (items.length?'<div style="margin-bottom:8px">'+acts.map(a=>'<button onclick="ahBulk(\''+a[0]+'\')">'+a[1]+'</button>').join(" ")+'</div><div id="ah_bulk"></div>'+
   '<div class="tbl"><table><thead><tr><th></th><th>Product</th><th>Review</th><th>Enabled</th><th>Commission</th><th>In results</th></tr></thead><tbody>'+
   items.map(i=>'<tr><td><input type="checkbox" '+(s.msel[i.id]?"checked":"")+' onchange="STATE.ah.msel['+i.id+']=this.checked"></td><td><b>'+esc(i.title)+'</b><div class="muted">'+esc(i.platform_name)+(i.deleted_at?' · archived':'')+'</div></td><td>'+badge(i.review_status)+'</td><td>'+badge(i.active?"ON":"OFF")+'</td><td>'+esc(i.commission_label||i.commission_status)+'</td><td>'+badge(i.eligibility.eligible?"YES":"NO")+'<div class="muted">'+esc(afWhy(i.eligibility))+'</div></td></tr>').join("")+'</tbody></table></div>'
   :'<div class="empty">No catalog items yet.</div>')}
async function ahBulk(action){const s=STATE.ah;const ids=Object.keys(s.msel).filter(k=>s.msel[k]).map(Number);if(!ids.length){alert("Select items first");return}
  if(action==="archive"&&!confirm("Archive "+ids.length+" item(s)? They stop showing; history is kept and they can be restored."))return;
  try{const r=await call("affiliate-hub/bulk-action","POST",{ids,action});s.list=null;s.msel={};await affhub();
   document.querySelector("#ah_bulk").innerHTML='<div class="card"><b>'+esc(action)+': '+r.ok+' ok, '+r.failed+' failed</b>'+r.results.filter(x=>!x.ok).map(x=>'<div class="err">#'+x.id+': '+esc(x.error)+'</div>').join("")+'</div>'}catch(e){alert(errText(e))}}
async function affsources(){const d=await call("affiliate-sources");const manage=can("affiliate:manage")||can("integrations:manage");
  const yn=(p,k,v)=>manage?'<select onchange="affSrc(\''+p+'\',\''+k+'\',this.value===\'true\')"><option value="true" '+(v?"selected":"")+'>On</option><option value="false" '+(!v?"selected":"")+'>Off</option></select>':badge(v?"ON":"OFF");
  const pick=(p,k,v,opts)=>manage?'<select onchange="affSrc(\''+p+'\',\''+k+'\',this.value)">'+opts.map(o=>'<option '+(v===o?"selected":"")+'>'+o+'</option>').join("")+'</select>':badge(v);
  document.querySelector("#page").innerHTML=head("Affiliate sources","One place per provider: organic results, affiliate monetization, data mode, commission state and health. Credentials are never shown here.")+
   '<div class="card muted" style="margin-bottom:12px">'+esc(d.notes.organic)+'<br>'+esc(d.notes.api)+'<div style="margin-top:8px">Product APIs: '+Object.values(d.apis||{}).map(a=>'<span title="'+esc(a.reason)+'">'+esc(a.platform)+' '+badge(a.status)+'</span>').join(" ")+'</div></div>'+
   '<div class="tbl"><table><thead><tr><th>Source</th><th>Organic results</th><th>Affiliate monetization</th><th>Mode</th><th>Commission (source)</th><th>Health</th><th>Catalog</th><th>Tracking / API</th></tr></thead><tbody>'+
   d.items.map(s=>'<tr><td><b>'+esc(s.name)+'</b><div class="muted">'+(s.organic_search?"web search + staff catalog":"staff catalog only")+'</div></td><td>'+yn(s.platform,"organic_enabled",s.organic_enabled)+'</td><td>'+yn(s.platform,"monetization_enabled",s.monetization_enabled)+'</td>'+
    '<td>'+pick(s.platform,"mode",s.mode,["manual","feed","api"])+'</td><td>'+pick(s.platform,"commission_state",s.commission_state,["UNKNOWN","ACTIVE","INACTIVE"])+'</td>'+
    '<td>'+badge(s.health.status)+'<div class="muted">'+(s.health.method?esc(s.health.method)+' · ':'')+'last ok '+when(s.health.last_success_at)+'</div><div class="muted">checked '+when(s.health.last_check_at)+'</div></td>'+
    '<td>'+s.catalog.products+' products<div class="muted">'+s.catalog.eligible+' shown · '+s.catalog.out_of_stock+' out of stock · '+s.catalog.affiliate_routed+' affiliate</div></td>'+
    '<td class="muted">'+[s.tracking_template_set?"tracking template":"",s.deep_link_set?"deep link":"",s.api_enabled?"API on":"",s.callback_enabled?"callbacks on":"",s.has_credentials?"credentials stored":""].filter(Boolean).join(", ")+'</td></tr>').join("")+'</tbody></table></div>'+
   '<div class="muted" style="margin-top:10px">Staff permissions: '+esc(d.items[0].staff_permissions.join(", "))+'. Grant them in Staff &amp; roles (preset <b>affiliate_catalog_staff</b>).</div>'}
async function affSrc(p,k,v){try{await call("affiliate-sources/"+p,"PUT",{[k]:v});affsources()}catch(e){alert(errText(e));affsources()}}

/* ------------------------------------------- demand intelligence / ops -- */
async function demand(){const s=STATE.dm||(STATE.dm={days:7,category:"",area:""});
  const [d,o,g]=await Promise.all([call("demand/insights?"+new URLSearchParams(s)),call("demand/opportunities"),call("demand/supply-gaps").catch(()=>({items:[]}))]);STATE.dmo=o.items;
  const k=(l,v,x)=>'<div class="kpi"><div class="l">'+l+'</div><div class="v">'+v+'</div><div class="s">'+(x||"")+'</div></div>';
  const list=(rows,f)=>rows.length?'<table>'+rows.map(f).join("")+'</table>':'<div class="muted">Nothing recorded in this period.</div>';
  const notify=can("demand:notify");
  document.querySelector("#page").innerHTML=head("Demand intelligence","What customers search for, what they fail to find, and which registered sellers could serve it. Recorded events only -- nothing estimated.",
   '<select onchange="STATE.dm.days=this.value;demand()">'+[1,7,30,90].map(n=>'<option '+(String(s.days)===String(n)?"selected":"")+' value="'+n+'">'+(n===1?"Today":n+" days")+'</option>').join("")+'</select><input placeholder="Category" value="'+esc(s.category)+'" onchange="STATE.dm.category=this.value;demand()"><input placeholder="Area" value="'+esc(s.area)+'" onchange="STATE.dm.area=this.value;demand()">'+
   (notify?'<span class="right"></span><button onclick="demandRun()">Run all active rules</button>':''))+
   '<div class="kpis">'+k("Searches",d.totals.searches,"previous period "+d.totals.previous_searches)+k("Distinct needs",d.totals.distinct_needs)+k("No result",d.totals.no_result_searches,"rate "+Math.round(d.rates.no_result_rate*100)+"%")+k("No local supply",d.totals.no_local_supply_searches)+k("Requests / search",d.rates.request_per_search)+k("Accept / request",d.rates.accept_per_request)+'</div>'+
   '<div class="cols"><div class="card"><h3>Most searched</h3>'+list(d.top_searches,t=>'<tr><td>'+esc(t.subject)+'</td><td><b>'+t.count+'</b></td><td class="muted">'+(t.no_local_supply?t.no_local_supply+' without local supply':'')+'</td><td class="muted">'+esc(Object.keys(t.budget_bands).join(", "))+'</td></tr>')+'</div>'+
   '<div class="card"><h3>Unmet demand</h3>'+list(d.unmet,t=>'<tr><td>'+esc(t.subject)+'</td><td><b>'+t.count+'</b></td><td class="muted">'+Math.round(t.share_no_local*100)+'% no local</td></tr>')+'</div>'+
   '<div class="card"><h3>AI తెలియనివి / user సరిచేసినవి</h3><p class="muted">AI confirm చేయలేని, లేదా user "తప్పు" అన్న subjects. Live check, catalogue లేదా answer update చేయండి.</p>'+list(d.knowledge_gaps||[],t=>'<tr><td>'+esc(t.subject)+'</td><td><b>'+t.count+'</b></td><td class="muted">'+esc(Object.entries(t.reasons||{}).map(([k,v])=>k+" "+v).join(", "))+'</td></tr>')+'</div>'+
   '<div class="card"><h3>Rising</h3>'+list(d.rising,t=>'<tr><td>'+esc(t.subject)+'</td><td><b>'+t.now+'</b></td><td class="muted">'+(t.change_pct==null?"new":"+"+t.change_pct+"%")+'</td></tr>')+'</div>'+
   '<div class="card"><h3>By area</h3>'+list(d.by_area,t=>'<tr><td>'+esc(t.area)+'</td><td><b>'+t.count+'</b></td></tr>')+'</div>'+
   '<div class="card"><h3>Funnel</h3>'+list(Object.entries(d.funnel),([e,n])=>'<tr><td>'+esc(e.replace(/_/g," "))+'</td><td><b>'+n+'</b></td></tr>')+'</div>'+
   '<div class="card" id="dm_gaps"><h3>Missing listing details</h3><div class="muted" style="font-size:12px">Customers asked; the seller\'s listing does not say.</div>'+list(g.items,t=>'<tr><td>'+esc(t.subject)+'</td><td>'+esc(t.field)+'</td><td><b>'+t.hits+'</b></td><td class="muted">'+esc(t.seller)+'</td></tr>')+'</div></div>'+
   '<h3 style="margin:18px 0 8px">Opportunities (from ACTIVE demand alert rules)</h3>'+(o.note?'<div class="card muted">'+esc(o.note)+' <a onclick="go(\'r:demand_alert_rules\')">Demand alert rules</a></div>':'')+
   '<div class="tbl">'+(o.items.length?'<table><thead><tr><th>Need</th><th>Area</th><th>Searches</th><th>Budget</th><th>Local results</th><th>Rule</th><th></th></tr></thead><tbody>'+
   o.items.map((x,i)=>'<tr><td><b>'+esc(x.subject)+'</b></td><td>'+esc(x.area||"—")+'</td><td>'+x.searches+'</td><td>'+esc(x.budget_band||"—")+'</td><td>'+x.local_results_median+'</td><td class="muted">'+esc(x.rule)+'</td><td><button onclick="demandPreview('+i+')">Who &amp; why</button></td></tr>').join("")+'</tbody></table>':'<div class="empty">No demand passes the rule thresholds right now.</div>')+'</div>'}
async function demandPreview(i){const x=STATE.dmo[i];const p=await call("demand/opportunities/preview","POST",{rule_id:x.rule_id,opportunity_key:x.key});
  drawer(x.subject+(x.area?" · "+x.area:""),'<div class="muted">'+x.searches+' searches · budget '+esc(x.budget_band||"—")+' · rule '+esc(x.rule)+'</div>'+
   '<h3 style="margin:14px 0 6px;font-size:14px">Would be alerted ('+p.eligible.length+')</h3>'+(p.eligible.length?p.eligible.map(e=>'<div class="card" style="margin-bottom:6px"><b class="mono">'+esc(e.recipient)+'</b> score '+e.score+'<ul>'+e.reasons.map(r=>'<li>'+esc(r)+'</li>').join("")+'</ul></div>').join(""):'<div class="muted">Nobody eligible -- consider recruiting sellers for this need.</div>')+
   '<h3 style="margin:14px 0 6px;font-size:14px">Not alerted ('+p.excluded.length+')</h3>'+p.excluded.map(e=>'<div class="mono">'+esc(e.recipient)+' -- '+esc(e.reason)+'</div>').join("")+'<div id="ferr" class="err"></div>',
   (can("demand:notify")&&p.eligible.length?'<button class="p" onclick="demandNotify('+i+')">Alert '+p.eligible.length+' seller(s)</button>':'')+'<button onclick="closeDrawer()">Close</button>')}
async function demandNotify(i){const x=STATE.dmo[i];if(!confirm("Send an in-app opportunity to the eligible sellers? Customers' identities are never shared."))return;
  try{const r=await call("demand/opportunities/notify","POST",{rule_id:x.rule_id,opportunity_key:x.key,confirm:true});alert("Sent to "+r.sent+" seller(s)"+(r.note?"\n"+r.note:""));closeDrawer();demand()}catch(e){document.querySelector("#ferr").textContent=e.message}}
async function demandRun(){if(!confirm("Evaluate every ACTIVE demand rule now and alert matching sellers?"))return;try{const r=await call("demand/run","POST",{confirm:true});alert(r.rules+" rule(s), "+r.opportunities+" opportunit(ies), "+r.sent+" alert(s) sent");demand()}catch(e){alert(errText(e))}}
async function cfgbundle(){const d=await call("config-bundle/resources");const snaps=await call("config-bundle/snapshots");STATE.cfg=null;
  document.querySelector("#page").innerHTML=head("Config import / export","Move Command Center configuration between environments. Preview validates every record and shows what changes; applying stores a snapshot you can roll back. Secrets are never exported.")+
   '<div class="card"><h3>Export</h3>'+d.resources.map(r=>'<label style="display:inline-block;margin:4px 10px 4px 0"><input type="checkbox" class="cb_r" value="'+r.name+'" '+(r.can_export?"checked":"disabled")+'> '+esc(r.label)+'</label>').join("")+
   '<label style="display:block;margin:6px 0"><input type="checkbox" id="cb_f" checked> Feature flag states</label><button class="p" onclick="cfgExport()">Download bundle</button>'+
   '<div class="muted">Never exported: '+esc(d.never_exported.join(", "))+'</div></div>'+
   '<div class="card" style="margin-top:12px"><h3>Import</h3><input type="file" id="cb_file" accept=".json,application/json"><textarea id="cb_txt" rows="5" style="width:100%" placeholder="…or paste a bundle here"></textarea><button onclick="cfgPreview()">Preview</button><div id="cb_out"></div></div>'+
   '<h3 style="margin-top:14px">Applied imports</h3>'+grid(snaps.items,[["created_at","When",when],["actor","Who"],["kind","Kind"],["reason","Reason"],["applied","Changes",a=>esc(JSON.stringify(a.summary||{}))+' · flags '+((a.flags||[]).length)],["rolled_back_at","Rolled back",v=>v?when(v):"—"],["id","",(id,x)=>!x.rolled_back_at&&can("config:manage")?'<button onclick="cfgRollback(\''+id+'\')">Roll back</button>':""]]);
  document.querySelector("#cb_file").addEventListener("change",async e=>{const f=e.target.files[0];if(f)document.querySelector("#cb_txt").value=await f.text()})}
async function cfgExport(){const names=[...document.querySelectorAll(".cb_r:checked")].map(x=>x.value);try{const b=await call("config-bundle/export","POST",{resources:names,include_flags:document.querySelector("#cb_f").checked});
  const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([JSON.stringify(b,null,2)],{type:"application/json"}));a.download="askodox-config-"+b.exported_at.slice(0,10)+".json";a.click()}catch(e){alert(errText(e))}}
async function cfgPreview(){const out=document.querySelector("#cb_out");let bundle;try{bundle=JSON.parse(document.querySelector("#cb_txt").value)}catch(e){out.innerHTML='<div class="err">Not valid JSON</div>';return}
  try{const p=await call("config-bundle/preview","POST",{bundle});STATE.cfg=bundle;
   out.innerHTML='<div>'+(p.valid?badge("VALID"):badge("INVALID"))+' create '+p.summary.create+' · update '+p.summary.update+' · unchanged '+p.summary.unchanged+' · invalid '+p.summary.invalid+'</div>'+
    (p.errors.length?'<div class="err">'+p.errors.map(esc).join("<br>")+'</div>':'')+(p.conflicts.length?'<div class="err"><b>Conflicts</b> (changed here after export):<br>'+p.conflicts.map(esc).join("<br>")+'</div>':'')+
    Object.entries(p.resources).map(([n,rows])=>'<div><b>'+esc(n)+'</b> '+rows.filter(r=>r.op!=="unchanged").map(r=>badge(r.op)+' '+esc(r.name||r.id||"")+(r.changed_fields?' <span class="muted">('+esc(r.changed_fields.join(", "))+')</span>':'')+(r.error?' <span class="err">'+esc(r.error)+'</span>':'')).join(" · ")+'</div>').join("")+
    (p.flags.length?'<div><b>Flags</b> '+p.flags.map(f=>esc(f.key)+': '+f.from+' → '+f.to).join(" · ")+'</div>':'')+(p.needs_owner.length?'<div class="muted">Owner only: '+esc(p.needs_owner.join(", "))+'</div>':'')+
    (p.valid&&can("config:manage")?'<input id="cb_reason" placeholder="Reason"><label><input type="checkbox" id="cb_conf"> apply despite conflicts</label><button class="p" onclick="cfgApply()">Apply</button>':'')}catch(e){out.innerHTML=explainError(e)}}
async function cfgApply(){if(!confirm("Apply this configuration? A snapshot is stored so it can be rolled back."))return;try{const r=await call("config-bundle/apply","POST",{bundle:STATE.cfg,confirm:true,allow_conflicts:document.querySelector("#cb_conf").checked,reason:document.querySelector("#cb_reason").value});alert("Applied. Snapshot "+r.snapshot_id);cfgbundle()}catch(e){alert(errText(e))}}
async function cfgRollback(id){if(!confirm("Roll back this import? Changed records are restored, records it created are archived."))return;try{const r=await call("config-bundle/rollback/"+id,"POST",{confirm:true});alert("Restored "+r.restored+", archived "+r.archived+", flags "+r.flags);cfgbundle()}catch(e){alert(errText(e))}}
async function workspace(){window.open("/staff","_blank");document.querySelector("#page").innerHTML=head("Staff Workspace","Opened in a new tab: /staff -- phone, tablet or laptop. Staff sign in with their own linked mobile (WhatsApp OTP) or their staff token.")}
async function sourcehealth(){const d=await call("workspace/analytics");document.querySelector("#page").innerHTML=head("Source health","Every configured source with its last success, last error and failures in a row. A failing source is skipped -- it never breaks results.")+
  '<div class="tbl"><table><thead><tr><th>Source</th><th>Connector</th><th>Status</th><th>Health</th><th>Last success</th><th>Last error</th></tr></thead><tbody>'+(d.sources.map(x=>'<tr><td><b>'+esc(x.name)+'</b><div class="muted">'+esc(x.domains.join(", "))+'</div></td><td>'+esc(x.connector)+'</td><td>'+badge(x.status)+'</td><td>'+badge(x.health.status)+(x.health.failures_in_row?' <span class="muted">'+x.health.failures_in_row+' fails</span>':'')+'</td><td class="muted">'+when(x.health.last_success_at)+'</td><td class="muted">'+esc(x.health.last_error||"")+'</td></tr>').join("")||'<tr><td colspan="6" class="empty">No sources yet -- add one in Sources.</td></tr>')+'</tbody></table></div>'}
async function resultdiag(q){q=q??(STATE.rdq||"");STATE.rdq=q;const d=await call("results/diagnostics?limit=20&q="+encodeURIComponent(q));
  const kv=o=>Object.entries(o||{}).map(([k,v])=>'<span class="muted">'+esc(k)+'</span> <b>'+esc(typeof v==="object"?JSON.stringify(v):v)+'</b>').join(" · ")||'<span class="muted">none</span>';
  document.querySelector("#page").innerHTML=head("Result diagnostics","One query at a time: what ASKODOX understood, the constraints it kept exactly, every source tried (and its outcome), counts per source, the merge decision, the sections returned and the sections the app actually drew -- with the reason for anything not shown. Contract v"+d.contract_version+".")+
  '<div class="card"><input id="rdq" placeholder="Filter by query (e.g. walking shoes)" value="'+esc(q)+'"> <button onclick="resultdiag(document.querySelector(\'#rdq\').value)">Search</button></div>'+
  (d.items.map(x=>'<div class="card"><h3>'+esc(x.query||"(no subject)")+' <span class="muted">'+esc(x.trace_key)+' · '+when(new Date(x.created_at*1000).toISOString())+'</span></h3>'+
   '<div><b>Understood</b> '+kv(x.understood)+'</div><div><b>Constraints kept</b> '+kv(x.preserved_constraints)+'</div>'+
   (x.advisor?'<div><b>Advisor</b> '+kv(x.advisor)+'</div>':'')+
   '<div><b>Sources attempted</b> '+Object.entries(x.sources_attempted||{}).map(([k,v])=>esc(k)+' '+badge(v)).join(" ")+'</div>'+
   '<div><b>Counts per source</b> '+kv(x.counts_per_source)+'</div><div><b>Merge decision</b> '+esc(x.merge_decision||"")+' · duplicates dropped <b>'+esc(x.duplicates_dropped)+'</b></div>'+
   '<div><b>Sections returned</b> '+(x.sections_returned.map(s=>badge(s.kind+" "+s.count)+(s.empty_reason?' <span class="muted">'+esc(s.empty_reason)+'</span>':'')).join(" ")||'<span class="muted">none</span>')+'</div>'+
   '<div><b>Sections rendered</b> '+(x.sections_rendered===null?'<span class="muted">app has not reported yet</span>':(x.sections_rendered.map(badge).join(" ")||'<span class="muted">none</span>'))+'</div>'+
   '<div><b>Suppressed</b> '+kv(Object.assign({},x.suppressed||{},typeof x.render_suppressed==="object"?x.render_suppressed:{}))+'</div>'+
   '<div><b>Answer</b> '+kv(x.answer)+(x.errors&&x.errors.length?' · errors '+esc(x.errors.join(", ")):'')+'</div>'+
   (x.mode?'<div><b>Mode</b> '+esc(x.mode)+' · <b>Requested location</b> '+esc(x.requested_location||"none (device / not given)")+'</div>':'')+
   (x.counts_raw_vs_kept?'<div><b>Raw vs kept</b> '+kv(x.counts_raw_vs_kept)+' · <b>Filtered</b> '+kv(x.filtered)+'</div>':'')+
   (x.price_provenance?'<div><b>Price provenance</b> '+kv(x.price_provenance)+' · <b>Budget fit</b> '+kv(x.budget_fit)+'</div>':'')+
   (x.rejected&&x.rejected.length?'<div><b>Rejected</b> '+x.rejected.map(r=>esc((r.title||r.id||"?").toString().slice(0,50))+' <span class="muted">('+esc(r.reason)+(r.price!=null?' ₹'+esc(r.price):'')+')</span>').join(" · ")+'</div>':'')+
   (x.actions?'<div><b>Card actions</b> '+Object.entries(x.actions).map(([sec,a])=>esc(sec)+': '+kv(a)).join(" | ")+'</div>':'')+
   (x.ranking&&x.ranking.length?'<details><summary><b>Ranking</b> (top '+x.ranking.length+')</summary><ol>'+x.ranking.map(r=>'<li>'+esc(r.title)+' <span class="muted">'+esc(r.section)+(r.price_kind?' · '+esc(r.price_kind):'')+(r.budget_fit?' · '+esc(r.budget_fit):'')+(r.fit?' · fit '+esc(r.fit):'')+'</span></li>').join("")+'</ol></details>':'')+
   '</div>').join("")||'<div class="card empty">No searches recorded yet.</div>')}
async function mobility(){const d=await call("mobility/overview?limit=50");const a=d.analytics||{};const kv=o=>Object.entries(o||{}).map(([k,v])=>'<span class="muted">'+esc(k)+'</span> <b>'+esc(v)+'</b>').join(" · ")||'<span class="muted">none</span>';
  document.querySelector("#page").innerHTML=head("Mobility overview","Rides, parcels, local and order deliveries and carpool -- one system. Requests are offered only to APPROVED partners; nothing is confirmed until a partner accepts. Customer ids and phones never appear here; unmet demand is shown by ~10 km area. Approve / reject / ask for correction / pause / disable partners in Delivery partners; services and fare rates in Mobility services & fares.")+
  '<div class="kpis"><div class="kpi"><div class="l">Requests</div><div class="v">'+esc(a.requests??0)+'</div></div><div class="kpi"><div class="l">Acceptance rate</div><div class="v">'+(a.acceptance_rate==null?"—":Math.round(a.acceptance_rate*100)+"%")+'</div></div><div class="kpi"><div class="l">No driver found</div><div class="v">'+esc(a.no_provider_found??0)+'</div></div><div class="kpi"><div class="l">Completed</div><div class="v">'+esc(a.completed??0)+'</div></div><div class="kpi"><div class="l">Avg time to accept</div><div class="v">'+(a.avg_match_seconds==null?"—":Math.round(a.avg_match_seconds/60)+" min")+'</div></div><div class="kpi"><div class="l">Partners online</div><div class="v">'+esc(d.partners.online)+'</div></div></div>'+
  '<div class="card"><div><b>By service</b> '+kv(a.by_kind)+'</div><div><b>By status</b> '+kv(a.by_status)+'</div><div><b>Partners</b> '+kv(d.partners.by_status)+'</div><div><b>Carpool seat requests</b> '+kv(a.carpool_requests)+'</div><div><b>Unmet demand (area)</b> '+kv(a.unmet_by_area)+'</div></div>'+
  '<h3>Recent requests</h3><div class="tbl"><table><thead><tr><th>Request</th><th>Service</th><th>Status</th><th>Route</th><th>Offered / declined</th><th>Estimate</th><th>Updated</th></tr></thead><tbody>'+(d.requests.map(j=>'<tr><td>'+esc(j.id)+(j.order_id?'<div class="muted">order '+esc(j.order_id)+'</div>':'')+'</td><td>'+esc(j.kind)+'</td><td>'+badge(j.status)+'<div class="muted">'+esc(j.stage||"")+'</div></td><td>'+esc(j.pickup)+' → '+esc(j.drop)+'<div class="muted">'+esc(j.distance_km)+' km</div></td><td>'+j.offered+' / '+j.declined+'</td><td>'+(j.quote?money(j.quote.amount):'<span class="muted">no rate</span>')+'</td><td class="muted">'+when(j.updated_at)+'</td></tr>').join("")||'<tr><td colspan="7" class="empty">No requests yet.</td></tr>')+'</tbody></table></div>'+
  '<h3>Safety reports</h3><div class="tbl"><table><thead><tr><th>Report</th><th>About</th><th>Reason</th><th>Status</th><th></th></tr></thead><tbody>'+(d.reports.map(r=>'<tr><td>'+esc(r.id)+'<div class="muted">'+when(r.created_at)+'</div></td><td>'+esc(r.subject_type)+' '+esc(r.subject_id)+'</td><td>'+esc(r.reason)+'</td><td>'+badge(r.status)+'</td><td>'+(can("delivery:manage")?['REVIEWING','RESOLVED','DISMISSED'].map(s=>'<button onclick="mobReport(\''+r.id+'\',\''+s+'\')">'+s.toLowerCase()+'</button>').join(" ")+(r.subject_type==="carpool_ride"?' <button onclick="mobRide(\''+r.subject_id+'\',\'HIDDEN\')">hide ride</button>':''):'')+'</td></tr>').join("")||'<tr><td colspan="5" class="empty">No reports.</td></tr>')+'</tbody></table></div>'}
async function videoreports(){const d=await call("videos/reports");document.querySelector("#page").innerHTML=head("Video reports","Customer reports on ASKODOX videos. Three different reporters pause a published video automatically; open it in Videos to approve again, reject or disable.")+
  grid(d.items,[["video_id","Video"],["reports","Reports"],["reasons","Reasons"],["last_at","Last report",when]])}
async function mobReport(id,s){try{await call("mobility/reports/"+id,"POST",{status:s});mobility()}catch(e){alert(errText(e))}}
async function mobRide(id,s){if(!confirm("Hide this carpool ride from search?"))return;try{await call("mobility/carpool/"+id,"POST",{status:s});mobility()}catch(e){alert(errText(e))}}
async function eadash(){const d=await call("early-access/dashboard");const kv=o=>Object.entries(o||{}).map(([k,v])=>'<div>'+esc(k)+' <b>'+esc(v)+'</b></div>').join("")||'<div class="muted">none</div>';
  document.querySelector("#page").innerHTML=head("Early Access dashboard",d.programme?("Programme: "+esc(d.programme.name)+" ("+esc(d.programme.label||"Early Access")+")"):"No ACTIVE Early Access programme -- create one in Early Access programme.")+
  '<div class="kpis"><div class="kpi"><div class="l">Early Access users ('+d.days+' d)</div><div class="v">'+d.early_access_users+'</div></div><div class="kpi"><div class="l">Feedback</div><div class="v">'+d.feedback.total+'</div></div><div class="kpi"><div class="l">Open reports</div><div class="v">'+d.feedback.open+'</div></div><div class="kpi"><div class="l">No-result searches</div><div class="v">'+esc((d.poor_results||{}).no_result_searches??"-")+'</div></div></div>'+
  '<div class="card"><h3>Active by day</h3>'+kv(d.active_by_day)+'</div><div class="card"><h3>Feedback by kind</h3>'+kv(d.feedback.by_kind)+'<h3>By feature</h3>'+kv(d.feedback.by_feature)+'</div>'+
  '<div class="card"><h3>App errors (with consent)</h3>'+(d.errors.map(e=>'<div>'+badge(e.count+"x")+' '+esc(e.screen)+' -- '+esc(e.error)+' <span class="muted">'+esc(e.versions.join(", "))+'</span></div>').join("")||'<div class="muted">none reported</div>')+'</div>'+
  '<div class="card"><h3>Failed searches</h3>'+((d.poor_results||{}).failed_searches||[]).map(x=>'<div>'+esc(x[0])+' <b>'+esc(x[1])+'</b></div>').join("")+'</div>'}
async function socialdm(){const d=await call("social-dm");const m=can("autoresponse:manage");
  document.querySelector("#page").innerHTML=head("Social auto-DM","Facebook / Instagram DMs answered by the business's approved auto-response rule. Nothing reaches Meta unless the channel is LIVE (or being tested) and the account has a token; mock mode records replies only.")+
   '<div class="card"><h3>Channels</h3>'+Object.entries(d.channels).map(([c,v])=>'<div style="margin:6px 0"><b>'+esc(c)+'</b> '+badge(v.status)+' <span class="muted">'+esc(v.reason)+'</span></div>').join("")+'<div class="muted">Webhook: '+esc(d.webhook)+' · recent: '+esc(JSON.stringify(d.recent))+'</div></div>'+
   '<div class="tbl"><table><thead><tr><th>Account</th><th>Channel</th><th>Business</th><th>Status</th><th>Page token</th></tr></thead><tbody>'+
   (d.accounts.length?d.accounts.map(a=>'<tr><td><b>'+esc(a.name)+'</b><div class="muted">'+esc(a.account_id)+'</div></td><td>'+esc(a.channel)+'</td><td>'+esc(a.business_ref)+'</td><td>'+badge(a.status)+'</td><td>'+badge(a.token_set?"SET":"NOT SET")+(m?' <button onclick="dmToken(\''+esc(a.channel)+'\',\''+esc(a.account_id)+'\')">Set token</button>':'')+'</td></tr>').join(""):'<tr><td colspan="5" class="empty">No linked accounts. Add one under Social auto-DM accounts.</td></tr>')+'</tbody></table></div>'+
   (m?'<div class="card"><h3>Simulate a DM (mock delivery, never contacts Meta)</h3><select id="dm_ch"><option>facebook</option><option>instagram</option></select> <input id="dm_acc" placeholder="Page / account id"> <input id="dm_text" placeholder="Customer message" style="width:40%"> <button class="p" onclick="dmSim()">Run</button><pre id="dm_out" class="muted" style="white-space:pre-wrap"></pre></div>':'')}
async function dmToken(ch,acc){const t=prompt("Page access token for "+ch+" "+acc+" (stored encrypted, never shown again)");if(!t)return;
  try{await call("social-dm/token","PUT",{channel:ch,account_id:acc,token:t});alert("Token saved");socialdm()}catch(e){alert(errText(e))}}
async function dmSim(){try{const r=await call("social-dm/simulate","POST",{channel:document.querySelector("#dm_ch").value,account_id:document.querySelector("#dm_acc").value,text:document.querySelector("#dm_text").value});
  document.querySelector("#dm_out").textContent=JSON.stringify(r.results,null,1)}catch(e){alert(errText(e))}}
async function outcomes(){const f=STATE.oc||(STATE.oc={days:"30",category:"",location:"",source:"",role:""});const d=await call("platform/analytics/outcomes?"+new URLSearchParams(f));
  const inp=(k,ph)=>'<input placeholder="'+ph+'" value="'+esc(f[k])+'" onchange="STATE.oc.'+k+'=this.value;outcomes()">';
  const kv=o=>Object.entries(o||{}).map(([k,v])=>'<div><span class="muted">'+esc(k.replace(/_/g," "))+'</span> <b>'+esc(typeof v==="object"&&v!==null?JSON.stringify(v):v??"—")+'</b></div>').join("");
  const top=(t,rows)=>'<div class="card"><h3>'+t+'</h3>'+((rows||[]).length?rows.map(([k,v])=>'<div>'+esc(k)+' <b>'+v+'</b></div>').join(""):'<div class="muted">None recorded</div>')+'</div>';
  document.querySelector("#page").innerHTML=head("Outcomes & gaps",esc(d.basis),'<select onchange="STATE.oc.days=this.value;outcomes()">'+["7","30","90","365"].map(x=>'<option '+(f.days===x?"selected":"")+'>'+x+'</option>').join("")+'</select> days'+inp("category","category")+inp("location","location")+inp("source","source (segment)")+inp("role","role"))+
   '<div class="cards" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px">'+
   '<div class="card"><h3>Demand</h3>'+kv({searches:d.demand.searches,no_result_searches:d.demand.no_result_searches,no_local_supply:d.demand.no_local_supply})+'</div>'+
   '<div class="card"><h3>Funnel</h3>'+d.funnel.map(s=>'<div>'+esc(s.step.replace(/_/g," "))+' <b>'+s.count+'</b></div>').join("")+'</div>'+
   top("Supply gaps (no local seller)",d.supply_gaps)+top("Failed / no-result searches",d.failed_searches)+top("Top categories",d.demand.by_category)+top("Top locations",d.demand.by_location)+
   '<div class="card"><h3>Source performance</h3>'+kv(d.source_performance.results)+'<div class="muted">clicks</div>'+kv(d.source_performance.clicks)+'</div>'+
   '<div class="card"><h3>Organic vs affiliate</h3>'+kv(d.organic_vs_affiliate)+'</div>'+
   '<div class="card"><h3>Seller response</h3>'+kv({accepted:d.seller_response.accepted,declined:d.seller_response.declined,acceptance_rate:d.seller_response.acceptance_rate})+top("Rejection reasons",d.seller_response.rejection_reasons)+'</div>'+
   '<div class="card"><h3>Opportunities</h3>'+kv(d.opportunities.by_status||{})+kv({unfulfilled:d.opportunities.unfulfilled})+'</div>'+
   '<div class="card"><h3>Advisor</h3>'+kv({questions_asked:d.advisor.questions_asked})+kv(d.advisor.by_field)+'</div>'+
   '<div class="card"><h3>Video</h3>'+kv(d.video)+'</div><div class="card"><h3>Offers</h3>'+kv(d.offers)+'</div>'+
   '<div class="card"><h3>Operations</h3>'+kv({escalations:d.escalations,stock_changes:d.stock_changes,commission_changes:d.commission_changes})+kv(d.auto_responses)+'</div>'+
   '<div class="card"><h3>Integration health</h3>'+Object.entries(d.integration_health||{}).map(([k,v])=>badge(k)+' '+v).join("<br>")+'</div></div>'}
async function workqueue(){const d=await call("staff/work-queue");STATE.wq=d.items;const st=d.status||{};
  document.querySelector("#page").innerHTML=head("My work queue","మీ role కి అనుమతించిన పని మాత్రమే, నిజమైన records నుండి లెక్కించాం. "+'🔴 '+(st.red||0)+' · 🟠 '+(st.orange||0)+' · 🟢 '+(st.green||0),'')+
   (d.items.length?d.items.map((i,n)=>{const x=i.explain||{};return '<div class="card wq" data-key="'+esc(i.key)+'" style="margin-bottom:10px"><div style="display:flex;justify-content:space-between;gap:8px"><b>'+(i.icon||"")+' '+esc(x.what||i.title)+'</b><b>'+i.count+'</b></div>'+
    '<div><b>చేయండి:</b> '+esc(x.action||i.what_to_do||"")+'</div>'+
    '<div id="wq_x'+n+'" class="muted" style="display:none;margin-top:6px">'+(x.why?'<div><b>ఎందుకు:</b> '+esc(x.why)+'</div>':'')+(x.impact?'<div><b>Impact:</b> '+esc(x.impact)+'</div>':'')+'<div><b>ఎప్పుడు పూర్తి:</b> '+esc(i.done_when||"")+'</div>'+(i.check_error?'<div class="err">Check run కాలేదు: '+esc(i.check_error)+'</div>':'')+'</div>'+
    '<div style="margin-top:6px"><button onclick="const e=document.querySelector(\'#wq_x'+n+'\');e.style.display=e.style.display===\'none\'?\'block\':\'none\'">వివరించు</button>'+(i.count?' <a class="btn" href="'+esc(i.where)+'" onclick="if(this.getAttribute(\'href\').startsWith(\'/admin/console#\')){go(this.getAttribute(\'href\').split(\'#\')[1]);return false}">'+esc(x.button||"Open చేయండి")+'</a>':'')+'</div></div>'}).join(""):'<div class="empty">మీ list లో పని ఏమీ లేదు.</div>')}
async function assistant(){document.querySelector("#page").innerHTML=head("Admin assistant","Answers from recorded ASKODOX data only: what was observed, what might explain it (unverified), and what to do. Commands never change data by themselves: each one opens the right screen with a preview, and saving there asks you to confirm.",
   '<input id="as_q" style="min-width:360px" placeholder="e.g. add these links https://… · show products with missing prices"><select id="as_l"><option value="">Auto language</option><option value="en">English</option><option value="te">తెలుగు</option></select><button class="p" onclick="assistantAsk()">Ask</button>')+
   '<div class="muted" style="margin-bottom:10px">Questions: what increased today? · which sellers are not responding? · which integrations are failing?<br>Commands: add these links https://… · draft an offer from https://… · show products with missing prices · find duplicates · which sources are failing? · what needs review? · why didn\'t "product name" appear? · assign opportunities · Price లేని products చూపించు</div><div id="as_out"></div>';
  document.querySelector("#as_q").addEventListener("keydown",e=>{if(e.key==="Enter")assistantAsk()})}
async function assistantAsk(){const q=document.querySelector("#as_q").value.trim();if(!q)return;const out=document.querySelector("#as_out");out.innerHTML='<div class="muted">Checking the data…</div>';
  try{const r=await call("assistant/ask","POST",{question:q,language:document.querySelector("#as_l").value});STATE.asOps=r.answers.map(a=>a.operation);const te=r.language==="te";
   const sec=(t,rows)=>rows&&rows.length?'<div><b>'+t+'</b><ul>'+rows.map(x=>'<li>'+esc(x)+'</li>').join("")+'</ul></div>':'';
   out.innerHTML=r.answers.map((a,i)=>'<div class="card" style="margin-bottom:10px"><h3>'+esc(a.title||a.topic.replace(/_/g," "))+'</h3>'+sec(te?"గమనించినది":"Observed",a.observed)+sec(te?"కారణం కావచ్చు (నిర్ధారించలేదు)":"Might explain it (unverified)",a.likely)+sec(te?"సూచన":"Recommended",a.actions)+
     (a.operation?'<button class="p" id="as_op_'+i+'" onclick="assistantOp('+i+')">'+esc(a.operation.label)+'</button>':'')+'</div>').join("")+'<div class="muted">'+esc(r.basis)+'</div>'}catch(e){out.innerHTML=explainError(e)}}
function assistantOp(i){const op=(STATE.asOps||[])[i];if(!op)return;
  if(op.kind==="open_smart_entry"){const v=Object.entries(op.preview||{}).filter(([k,n])=>n).map(([k,n])=>k+" "+n).join(", ");
    if(!confirm("Open "+op.inputs.length+" link(s) in Smart Entry ("+(v||"not checked")+")? Nothing is saved until you import them there and confirm."))return;
    STATE.sePrefill=op.inputs.join("\n");STATE.se={target:op.target||"auto",items:[]};go("smartentry");return}
  if(op.kind==="open_view"){if(op.view==="resultdiag"&&op.query)STATE.rdq=op.query;go(op.view)}}

window.addEventListener("hashchange",()=>{const h=location.hash.slice(1);if(h&&h!==VIEW&&ME){VIEW=h;renderNav();render()}});
if(CRED)signIn();else document.querySelector("#login").style.display="block";
document.querySelector("#cred").addEventListener("keydown",e=>{if(e.key==="Enter")signIn()});
</script></body></html>'''


# The ONE console map (heading -> category -> page) goes in as data.
PAGE = PAGE.replace("__NAV_JSON__", json.dumps(NAV, ensure_ascii=False).replace("</", "<\\/"))
PAGE = PAGE.replace("__SEARCH_WORDS_JSON__", json.dumps(SEARCH_WORDS, ensure_ascii=False).replace("</", "<\\/"))


@router.get("/admin/console", response_class=HTMLResponse, include_in_schema=False)
def admin_console() -> HTMLResponse:
    return HTMLResponse(PAGE, headers={
        "Cache-Control": "no-store", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
        # Inline code is the page itself (no third-party scripts); data only
        # from this origin; never framed (clickjacking).
        "Content-Security-Policy": "default-src 'self'; script-src 'self' 'unsafe-inline'; "
                                   "style-src 'self' 'unsafe-inline'; img-src 'self' https: data:; "
                                   "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; "
                                   "form-action 'self'; object-src 'none'",
        "Permissions-Policy": "camera=(), microphone=(), geolocation=()"})
