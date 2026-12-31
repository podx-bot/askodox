"""The page of the AI team meeting in the Command Center (/admin/console#meeting, docs/designs/admin-meeting/design_draft.md V2).

Only the look and the behaviour: two strings that admin_console.py joins into its one page. What is said, counted and paid lives on the
server (routes/company_meeting.py); the page plays it, listens and draws. Every name here begins with ``mt``.

How it holds together (read before changing):
* ONE ``turn``: whoever starts something new (a question, the next start, the end) takes the next turn, and the older loop sees that it is
  not its turn any more and leaves. So two voices never speak at once.
* ONE ``Audio`` element, woken with a silent clip inside his tap: an iPhone lets only such an element speak later by itself.
* A pause keeps the place (the voice goes on in the middle of the word); a question says its interrupted line again from the start.
* Nothing waits without words: ``mtState`` always holds the line that says what is going on, with a button when it is his turn.
* A voice that does not come never stands in the way: the words stand long enough to be read and the meeting goes on.
"""

# The six faces are known before the meeting is opened. Names and titles come from the server as soon as it answers
# (tests/test_admin_meeting_page.py holds the two together); ``does`` is the small line of the owner's picture.
SEATS = (
    {"key": "ceo", "name": "విక్రమ్", "title": "CEO", "does": "అందరి మాట కలిపి"},
    {"key": "cfo", "name": "జయ్", "title": "CFO", "does": "డబ్బు, ఖర్చు"},
    {"key": "shops", "name": "మాధవి", "title": "షాపులు", "does": "ఎవరు ఆగారు"},
    {"key": "marketing", "name": "విజయ", "title": "మార్కెటింగ్", "does": "జనం ఏం అడిగారు"},
    {"key": "quality", "name": "రవి", "title": "క్వాలిటీ", "does": "ఏం పాడైంది"},
    {"key": "care", "name": "చైత్ర", "title": "కేర్", "does": "ఎవరు ఎదురు చూస్తున్నారు"},
)

CSS = r'''
/* ---- AI team meeting (admin_meeting_page.py): its own dark teal, the same in light and dark */
.mt{background:#07292c;color:#fff;border-radius:22px;padding:14px;display:flex;flex-direction:column;gap:12px;max-width:1080px;font-size:16px;
line-height:1.45}
.mt *{min-width:0}.mt button{font-size:16px;min-height:48px;border-radius:14px;touch-action:manipulation}
.mt button:focus-visible,.mtcard button:focus-visible{outline:3px solid #fff}
.mtL,.mtR{display:contents}.mthead{order:0;display:flex;flex-wrap:wrap;justify-content:space-between;align-items:center;gap:2px 10px}
.mthead h2{margin:0;font-size:20px}
.mtai{flex:1 0 100%;color:#a9cfd0;font-size:13.5px}.mtai span+span{display:none}.mtpill{background:#0f4a4e;color:#cfe6e6;border-radius:99px;
padding:5px 12px;font-size:13.5px;white-space:nowrap}
.mtme{order:1;display:flex;align-items:center;gap:12px;background:#0f4a4e;border-radius:18px;padding:10px 12px}.mtme i{flex:none;width:44px;
height:44px;border-radius:50%;background:#f0bc3f;
color:#2b1a0b;font-size:14px;font-style:normal;font-weight:800;line-height:44px;text-align:center}.mtme small{display:block;color:#a9cfd0;
font-size:13.5px}
.mtfaces{order:2;display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.mt .mtf{position:relative;display:flex;flex-direction:column;align-items:center;gap:1px;background:#0d3a3e;color:#fff;border:2px solid transparent;
border-radius:18px;padding:10px 4px 9px;font-weight:400;text-align:center}
.mtf .mtpic{width:62px;height:62px;border-radius:50%;overflow:hidden;background:#2b8a86;color:#fff;font-weight:800;font-size:24px;line-height:62px;
margin-bottom:4px}
.mtpic img{width:100%;height:100%;object-fit:cover;display:block}.mtf b{font-size:15.5px;line-height:1.35}.mtf .mtt{font-size:13px;color:#f0d58c;
line-height:1.4}.mtf small{font-size:12px;color:#a9cfd0;line-height:1.4}
.mtf.on{background:#114e52;border-color:#f0bc3f}.mtf.quiet:not(.on) .mtpic{filter:grayscale(1);opacity:.5}
.mtf.quiet:not(.on) b,.mtf.quiet:not(.on) .mtt{opacity:.7}.mtf.pick{border-color:#fff}
.mtwv{display:none;flex:none;align-items:center;justify-content:center;gap:3px;height:18px}.mtf.on .mtwv,.mtrec .mtwv{display:flex}
.mtwv i{width:4px;height:8px;border-radius:4px;background:#f0bc3f;animation:mtwv .8s ease-in-out infinite alternate}
.mtwv i:nth-child(2){animation-delay:.2s}.mtwv i:nth-child(3){animation-delay:.45s}
.mtwv i:nth-child(4){animation-delay:.1s}.mtwv i:nth-child(5){animation-delay:.35s}@keyframes mtwv{to{height:18px}}
.mtstill .mtwv i{animation-play-state:paused;height:5px}
@media(prefers-reduced-motion:reduce){.mtwv i{animation:none;height:12px}}
.mtstate{order:3;display:flex;flex-wrap:wrap;align-items:center;gap:8px 12px;min-height:26px;color:#cfe6e6;font-size:15px}
.mtstate.stop{background:#0f4a4e;border-radius:16px;padding:10px 12px;color:#fff}.mtstate span{flex:1 1 150px}
.mtgold{background:#f0bc3f!important;border-color:#f0bc3f!important;color:#2b1a0b!important;font-weight:700!important}
.mtnow{order:4;display:flex;flex-direction:column;gap:10px}.mt_idle .mtnow{position:sticky;bottom:0;z-index:3;background:#07292c;padding:10px 0 14px}
.mtnow:empty,.mtdecide:empty,.mtoffer:empty,.mtlist:empty{display:none}
.mtw{background:#fff;color:#12282a;border-radius:18px;padding:12px 14px;font-size:17px;overflow-wrap:anywhere}.mtw,.mtcard{scroll-margin:76px 0 92px}
.mtw b{color:#8c5a07}.mtw.mtyou{background:#f7e0aa;align-self:flex-end;max-width:92%}
.mtqa{display:flex;flex-direction:column;gap:10px}.mtwhich{display:flex;flex-wrap:wrap;gap:8px}.mt .mtwhich button{background:#f0bc3f;
border-color:#f0bc3f;color:#2b1a0b;flex:1 1 40%}
.mtcard{background:#fff;color:#12282a;border-radius:18px;padding:14px;border:0}.mtcard h3{margin:0 0 6px;font-size:19px;line-height:1.4}
.mtcard .muted{color:#56696b;font-size:14.5px}
.mtdecide{order:5;display:flex;flex-direction:column;gap:12px}.mt3{display:grid;grid-template-columns:1fr 1.25fr .85fr;gap:8px;margin-top:12px}
.mt .mtcard button{background:#fff;color:#12282a;border:1.5px solid #12282a;padding:8px 4px}
.mtready{white-space:pre-wrap;overflow-wrap:anywhere;background:#f3f7f6;border-radius:12px;padding:10px 12px;margin-top:10px;font-size:15px}
.mtask{order:6;display:flex;flex-direction:column;gap:8px}.mtq{display:flex;flex-wrap:wrap;gap:8px}.mt .mtq button,.mt .mtto{background:#0f4a4e;
border-color:#2b6f74;color:#fff;font-weight:500;text-align:left;padding:8px 14px}
.mtrow2{display:flex;gap:8px}.mtrow2 input{flex:1;font-size:16px;min-height:48px;border-radius:14px;border:1px solid #2b6f74;background:#0d3a3e;
color:#fff;padding:8px 14px}.mtrow2 input::placeholder{color:#a9cfd0}
.mt .mtrow2 button{background:#0f4a4e;border-color:#2b6f74;color:#fff}.mt .mtcard .mtrow2 button{padding:8px 14px}
.mtcard .mtrow2 input{background:#fff;color:#12282a;border-color:#12282a}.mtcard .mtrow2 input::placeholder{color:#56696b}
.mtover .mtoffer{order:5}.mtover .mtafter{order:6}.mtoffer{order:7;background:#0d3a3e;border:1px dashed #2b6f74;border-radius:16px;padding:12px;font-size:14.5px;color:#dcecec}
.mtoffer .bar{margin:10px 0 0}.mt .mtoffer button{background:#0f4a4e;border-color:#2b6f74;color:#fff;min-width:96px}
.mtlist{order:8;display:flex;flex-direction:column;gap:6px}.mtlist h4{margin:4px 0 0;font-size:13.5px;color:#a9cfd0;font-weight:600}
.mtlist>.mtw{background:#0d3a3e;color:#dcecec;font-size:15px;padding:9px 12px;border-radius:14px}
.mtlist>.mtw b{color:#f0d58c}.mtlist .mtqa .mtw{font-size:15px}
.mtdock{order:9;position:sticky;bottom:0;z-index:3;display:flex;gap:8px;background:#07292c;padding:10px 0 calc(10px + env(safe-area-inset-bottom));
margin:auto -2px -14px}
.mt .mtmic{flex:1.7;display:flex;align-items:center;justify-content:center;gap:10px;min-height:56px;border-radius:28px;font-size:18px;line-height:1.3;
touch-action:none;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
/* the box he writes in never comes to stand behind the big buttons */
.mt input{scroll-margin:84px 0 120px}
.mt .mtend{flex:1;min-height:56px;border-radius:28px;background:#0f4a4e;border-color:#2b6f74;color:#fff;line-height:1.3;padding:6px 10px}
.mtover .mtmic{flex:1}.mtover .mtend{flex:1.4;font-size:18px}
.mt .mtrec{background:#b42318!important;border-color:#fff!important;color:#fff!important}.mt .mtmic.mtrec{font-size:15.5px;flex:2.2}
.mtrec .mtwv i{background:#fff;animation:none;height:calc(5px + var(--lv,0)*16px)}
.mtcost{order:10;color:#a9cfd0;font-size:13px;text-align:center}.mtbegin{min-height:58px!important;font-size:19px!important;
border-radius:29px!important;width:100%}
.mtch{background:#fff;color:#12282a;border-radius:18px;padding:12px 10px 10px}.mtch h3{margin:0 4px 8px;font-size:16px}.mtplot{display:grid;
grid-template-columns:repeat(var(--n),1fr);gap:4px;align-items:end;height:158px;border-bottom:1.5px solid #9fb4b5}
.mtbar{display:flex;flex-direction:column;align-items:center;justify-content:flex-end;height:100%}.mtbar span{font-size:12px;font-weight:700;
line-height:1.3;text-align:center;white-space:nowrap;margin-bottom:3px}.mtbar .none{font-weight:500;color:#56696b;font-size:11.5px}
.mtbar i{width:100%;max-width:44px;background:#2b8a86;border-radius:6px 6px 0 0}.mtbar.last i{background:#f0bc3f}.mtdays{display:grid;
grid-template-columns:repeat(var(--n),1fr);gap:4px;margin-top:4px;font-size:12px;text-align:center;color:#33484a;white-space:nowrap}
.mtdays b{color:#12282a}.mtbasis{margin:6px 4px 0;font-size:13px;color:#56696b}
/* asked, or at the decision: the faces go into one row, as in the picture; a wide screen has room for the big ones all the time */
@media(max-width:899px){.mtone .mtfaces{grid-template-columns:repeat(6,1fr);gap:4px}.mtone .mtf{padding:6px 0 5px;border-radius:12px}
.mtone .mtf .mtpic{width:36px;height:36px;line-height:36px;font-size:15px;margin-bottom:2px}
.mtone .mtf b,.mtone .mtf small,.mtone .mtme{display:none}.mtone .mtf .mtt{font-size:10.5px;color:#fff;white-space:nowrap}
.mtone .mtf .mtwv{display:none}}
/* a phone: the words of the one who speaks must stand above the button without scrolling */
@media(max-width:700px){body.mtlive #crumbs,.mt_live .mtai span:first-child,.mt_opening .mtai span:first-child{display:none}
.mt_live .mtai span+span,.mt_opening .mtai span+span{display:inline}.mt_live .mtf small{display:none}.mt_live .mtme{padding:7px 12px}
.mt_live .mtme i{width:36px;height:36px;line-height:36px;font-size:12px}.mt_live .mtf .mtpic{margin-bottom:2px}.mtplot{height:132px}}
@media(max-width:899px){.mt_idle .mtstate{order:0}.mt_idle .mtme{display:none}}
@media(max-width:700px) and (max-height:700px){.mt_live .mtme{display:none}.mt_live.mtbig .mtf .mtpic{width:52px;height:52px;line-height:52px}}
@media(max-width:379px){.mtone .mtf .mtt{font-size:9.5px;letter-spacing:-.2px}}
@media(min-width:900px){.mt{display:grid;grid-template-columns:minmax(0,430px) minmax(0,1fr);gap:16px 22px;padding:20px;align-items:start}
.mthead{grid-column:1/-1}.mtL,.mtR{display:flex;flex-direction:column;gap:12px}
.mtdock{order:3;position:static;margin:0;padding:4px 0 0}.mtover .mtend{flex:1}.mtcost{grid-column:1/-1}.mtf .mtpic{width:84px;height:84px;line-height:84px}
.mtplot{height:220px;gap:10px}.mtbar span{font-size:14px}.mtdays{gap:10px;font-size:14px}}
@media(max-width:700px){body.mtpage #page_guide{display:none}}body.mtlive #page_guide,body.mtlive .gbtn{display:none}
/* the card on the console's home */
.mthome{display:flex;align-items:center;gap:14px;width:100%;text-align:left;background:linear-gradient(135deg,#07292c,#0f5e63);color:#fff;border:0;
border-radius:20px;padding:16px;margin:0 0 14px;min-height:92px;cursor:pointer;flex-wrap:wrap}
.mthome .mtsix{display:flex;padding-left:10px}.mthome img{width:46px;height:46px;border-radius:50%;margin-left:-10px;border:2px solid #0b3f43;
background:#2b8a86;object-fit:cover}.mthome b{display:block;font-size:19px;line-height:1.4}.mthome em{font-style:normal;color:#f0bc3f}
.mthome small{display:block;font-weight:400;color:#cfe6e6;font-size:14px}.mthome>span:nth-child(2){flex:1 1 210px}
'''

JS = r'''
/* ---------------------------------------------------- AI team meeting (admin_meeting_page.py) -- */
const MT_AT="/admin/cc/company-meeting/",MT_SEATS=__MT_SEATS__,MT_TAB=Math.random().toString(36).slice(2);
/* an agent's proposal names its role; the meeting has a face for it */
const MT_ROLE={sellers:"shops",audit:"quality",social:"marketing"},MT_DAYS=["ఆది","సోమ","మంగళ","బుధ","గురు","శుక్ర","శని"];
const MT_NOTE="వీళ్ళు AI టీమ్, నిజమైన మనుషులు కాదు. లెక్కలు మాత్రం మన యాప్‌వే.";
const MT_KINDS=["audio/webm;codecs=opus","audio/webm","audio/mp4","audio/ogg;codecs=opus"];
const MT={phase:"idle",turn:0,busy:0,next:0,log:[],voices:{},wakes:[],seat:"",on:"",say:{text:""},ready:[],reports:{state:"fresh"}};
const mtq=s=>document.querySelector(s);
const mtTe=t=>/[\u0C00-\u0C7F]/.test(String(t||""));
function mtWhy(e){if(e&&e.name==="AbortError")return "ఇప్పుడు జవాబు రాలేదు. ఇంకోసారి ప్రయత్నించండి.";const m=String(e&&e.message||"");
  return mtTe(m)?m:errWhy(e).join(" ")}
async function mtCall(path,body,ms){const off=new AbortController(),t=setTimeout(()=>off.abort(),ms||20000),form=body instanceof FormData;
  try{const r=await fetch(MT_AT+path,{method:body===undefined?"GET":"POST",headers:{...hdr(),...(body===undefined||form?{}:{
    "Content-Type":"application/json"})},body:body===undefined||form?body:JSON.stringify(body),signal:off.signal});
    const d=await r.json().catch(()=>({}));if(r.ok)return d;const x=d&&typeof d.detail==="object"&&!Array.isArray(d.detail)?d.detail||{}:d||{
      },e=new Error(typeof x.detail==="string"?x.detail:"");e.status=r.status;e.code=x.code||"";throw e}
  finally{clearTimeout(t)}}

/* ---- who sits there */
function mtSeats(){const S=MT.m&&MT.m.seats||[];return MT_SEATS.map(s=>({...s,...(S.find(x=>x.key===s.key)||{})}))}
function mtSeat(key){return mtSeats().find(s=>s.key===(MT_ROLE[key]||key))||{key:"",name:"",title:""}}
function mtOf(s){return s.name+(s.name.endsWith("\u0C4D")?"\u200C":"")+"ని"}  /* జయ్‌ని, మాధవిని */
function mtFaceOf(s){return String(s.face||"").startsWith("/")?s.face:"/admin/console/face/"+s.key+".webp"}
/* a face that does not come: the first letter stands there */
function mtNoFace(img,letter){const box=img.parentNode;if(box.classList.contains("mtpic"))box.textContent=letter;else img.style.visibility="hidden"}
function mtPic(s){return '<span class="mtpic"><img alt="" src="'+esc(mtFaceOf(s))+'" onerror="mtNoFace(this,\''+esc(s.name.slice(0,1))+'\')"></span>'}
const mtBars='<span class="mtwv" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i></span>';

/* ---- the card on the home page: his tap there is the start itself */
function mtCard(){return '<button type="button" class="mthome" id="mt_home" onclick="mtGo()"><span class="mtsix" aria-hidden="true">'+
  MT_SEATS.map(s=>'<img alt="" src="'+mtFaceOf(s)+'" onerror="mtNoFace(this)">').join("")+'</span>'+
  '<span><b>AI టీమ్ మీటింగ్ · <em>మొదలుపెట్టండి</em></b><small>ఒక్కొక్కరు నిన్నటి లెక్క చెప్తారు. మధ్యలో మీరు అడగొచ్చు.</small></span></button>'}
function mtGo(){mtWake();MT.wanted=true;go("meeting")}

/* ---- the page */
function mtPage(){document.body.classList.add("mtpage");mtDraw();mtWatch();if(!MT.wanted)return;MT.wanted=false;if(MT.phase==="live")mtResume();
  else mtStart()}
/* he went to another page: the voice and the microphone stop by themselves */
function mtWatch(){if(MT.eye)return;MT.eye=new MutationObserver(()=>{if(mtq("#mt"))return;document.body.classList.remove("mtpage","mtlive");
  mtMicOff();mtPause("away")});MT.eye.observe(mtq("#page"),{childList:true});
  document.addEventListener("visibilitychange",()=>{if(document.hidden){mtMicOff();mtPause("away")}});window.addEventListener("pagehide",()=>{
    mtMicOff();mtPause("away")})}
function mtLook(){const el=mtq("#mt");if(!el)return;el.className="mt mt_"+MT.phase+(MT.row?" mtone":" mtbig")+(MT.over?" mtover":"")+(MT.paused?
  " mtstill":"");document.body.classList.toggle("mtlive",MT.phase==="live"||MT.phase==="opening");
  document.querySelectorAll(".mtf").forEach(f=>{const k=f.dataset.seat,s=mtSeat(k);f.classList.toggle("on",MT.phase==="live"&&k===MT.on);
    f.classList.toggle("quiet",!!MT.m&&s.state==="quiet");f.classList.toggle("pick",k===MT.seat);f.setAttribute("aria-pressed",String(k===MT.seat))})}
function mtLong(){const n=MT.m?MT.m.lines.reduce((a,l)=>a+l.text.length,0):0;
  return n*.06>=30?"సుమారు "+(n*.06<75?"ఒక నిమిషం":Math.round(n*.06/60)+" నిమిషాలు"):""}
function mtDraw(){const pg=mtq("#page");if(!pg||VIEW!=="meeting")return;const live=MT.phase==="live",begun=live||MT.phase==="ended",long=mtLong();
  pg.innerHTML='<section id="mt" class="mt" aria-label="AI టీమ్ మీటింగ్"><div class="mthead"><h2>'+esc(MT.m&&MT.m.title||"AI టీమ్ మీటింగ్")+'</h2>'+
    (long?'<span class="mtpill">'+long+'</span>':'')+'<div class="mtai"><span>'+esc(MT.m&&MT.m.ai_note||MT_NOTE)+
    '</span><span>AI టీమ్</span></div></div>'+
   '<div class="mtL"><div class="mtme"><i>మీరు</i><div><b>'+esc(ME&&mtTe(ME.name)?ME.name:"మీరు")+'</b><small>మీటింగ్ మీది</small></div></div>'+
    '<div class="mtfaces">'+mtSeats().map(s=>'<button type="button" class="mtf" data-seat="'+s.key+'" onclick="mtPick(\''+s.key+'\')">'+mtPic(s)+
      '<b>'+esc(s.name)+'</b><span class="mtt">'+esc(s.title)+'</span><small>'+esc(s.state==="quiet"?"ఈ రోజు ఏమీ లేదు":s.does)+'</small>'+mtBars+
      '</button>').join("")+'</div>'+
    (live?'<div class="mtask"><div id="mt_to"></div><div class="mtq" id="mt_q"></div><form class="mtrow2" onsubmit="mtTyped();return false"><input id="mt_in" maxlength="300" autocomplete="off" enterkeyhint="send" aria-label="మీ ప్రశ్న" onfocus="mtPause(\'typing\')" onblur="setTimeout(mtBlur,180)"><button type="submit">పంపు</button></form></div>'+
     '<div class="mtdock"><button type="button" class="mtmic mtgold" id="mt_mic" onpointerdown="mtDown(event,\'ask\')" onpointerup="mtUp()" onpointercancel="mtUp()" onclick="mtTap(\'ask\')" oncontextmenu="return false">'+
       mtBars+'<span></span></button><button type="button" class="mtend" id="mt_end" onclick="mtEnd()">మీటింగ్ ముగించు</button></div>':'')+'</div>'+
   '<div class="mtR"><div class="mtstate" id="mt_state" role="status"></div><div class="mtnow" id="mt_now" aria-live="polite"></div><div class="mtdecide" id="mt_decide"></div><div class="mtoffer" id="mt_offer"></div><div class="mtafter" id="mt_after"></div><div class="mtlist" id="mt_list"></div></div>'+
   '<div class="mtcost" id="mt_cost"></div></section>';
  if(MT.phase==="idle"){mtState(MT.err||"ఒక్కొక్కరు నిన్నటి లెక్క చెప్తారు. మధ్యలో ఏదైనా అడగండి. చివర్లో నిర్ణయం మీదే.");
    mtq("#mt_now").innerHTML='<button type="button" class="mtgold mtbegin" id="mt_start" onclick="mtStart()">'+(MT.err?
    "మళ్ళీ మొదలుపెట్టండి":"మీటింగ్ మొదలుపెట్టండి")+'</button>'}
  else mtState();
  mtLook();if(begun){mtTalk();mtDecide();mtOffer()}if(live)mtBox();mtCost()}
/* the one line that says what is going on; go = what his button does */
function mtState(text,go,label){if(text!==undefined)MT.say={text,go,label};const el=mtq("#mt_state"),s=MT.say;if(!el)return;
  el.classList.toggle("stop",!!s.go);
  el.innerHTML='<span>'+esc(s.text)+'</span>'+(s.go?'<button type="button" class="mtgold" onclick="'+s.go+'">'+(s.label||"కొనసాగించు")+
    '</button>':'')}
function mtCost(){const el=mtq("#mt_cost");if(el)el.textContent=(MT.over||MT.phase==="ended")&&MT.cost&&MT.cost.text||""}

/* ---- what was said */
function mtLine(l,you){return '<div class="mtw'+(you?" mtyou":"")+'"><b>'+esc(you?"మీరు":mtSeat(l.seat).title)+':</b> '+esc(l.text)+'</div>'}
function mtBlock(b){if(b.t==="line")return mtLine(b);
  return '<div class="mtqa">'+(b.chart?mtChart(b.chart):'')+mtLine({
    text:b.q},true)+(b.wait?'<div class="mtw">చూస్తున్నాం…</div>':'')+b.lines.map(l=>mtLine(l)).join("")+(b.err?'<div class="mtw">'+esc(b.err)+
    '</div>':'')+
   (b.which&&b.which.length?'<div class="mtw"><b>ఏ షాపు?</b></div><div class="mtwhich">'+b.which.map((w,
     i)=>'<button type="button" onclick="mtWhich('+i+')">'+esc(w.name)+'</button>').join("")+'</div>':'')+'</div>'}
/* newest on top; the last question with its chart stays under the running line until the next question */
function mtTalk(){const now=mtq("#mt_now"),list=mtq("#mt_list");if(!now)return;
  const qa=MT.log.find(b=>b.t==="qa"),top=MT.log.filter((b,i)=>i===0||b===qa&&!MT.over),rest=MT.log.filter(b=>!top.includes(b));
  now.innerHTML=top.map(mtBlock).join("");list.innerHTML=rest.length?'<h4>ఇప్పటిదాకా చెప్పినవి</h4>'+rest.map(mtBlock).join(""):""}
function mtTop(b){MT.log=[b].concat(MT.log.filter(x=>x!==b&&!(b.id&&x.id===b.id)));mtTalk()}

/* ---- the chart: code's rows, bars drawn here, the number on each bar */
function mtDay(d){const t=Date.parse(String(d.day||"").slice(0,10)+"T00:00:00Z");return isNaN(t)?String(d.label||""):MT_DAYS[new Date(t).getUTCDay()]}
function mtNum(v,unit){const n=Number(unit==="paise"?v/100:v),r=["inr","rupees","rupee","paise","₹",
  "రూపాయలు"].includes(String(unit||"").toLowerCase()),a=Math.abs(n);
  const t=a>=1e7?(n/1e7).toFixed(1)+"Cr":a>=1e5?(n/1e5).toFixed(1)+"L":a>=1e4?(n/1e3).toFixed(1)+"K":a<10&&!Number.isInteger(n)?
    n.toFixed(1):Math.round(n).toLocaleString("en-IN");return (r?"₹":"")+t}
function mtChart(c){const D=(c.days||[]).slice(-7),no=d=>d.value===null||d.value===undefined,top=Math.max(0,...D.map(d=>no(d)?0:Number(d.value)))||1,
  basis=TD_BASIS[c.basis]?TD_BASIS[c.basis][0]:String(c.basis||"");
  const told=d=>mtDay(d)+": "+(no(d)?"డేటా లేదు":mtNum(d.value,c.unit));
  return '<figure class="mtch" style="--n:'+D.length+';margin:0" role="img" aria-label="'+esc(c.title+". "+D.map(told).join(", "))+'"><h3>'+
    esc(c.title)+'</h3><div class="mtplot">'+
   D.map((d,i)=>'<div class="mtbar'+(i===D.length-1?" last":"")+'" title="'+esc((d.day||"")+" "+told(d))+'">'+(no(d)?
     '<span class="none">డేటా<br>లేదు</span>':'<span>'+mtNum(d.value,c.unit)+'</span><i style="height:'+Math.max(1.5,
     Number(d.value)/top*82).toFixed(1)+'%"></i>')+'</div>').join("")+'</div>'+
   '<div class="mtdays">'+D.map((d,i)=>i===D.length-1?'<b>'+esc(mtDay(d))+'</b>':'<span>'+esc(mtDay(d))+'</span>').join("")+'</div>'+(basis?
     '<div class="mtbasis">'+esc(basis)+'</div>':'')+'</figure>'}

/* ---- the voice */
function mtQuiet(){const n=800,b=new DataView(new ArrayBuffer(44+n)),w=(at,s)=>[...s].forEach((c,i)=>b.setUint8(at+i,c.charCodeAt(0)));w(0,"RIFF");
  b.setUint32(4,36+n,true);w(8,"WAVEfmt ");b.setUint32(16,16,true);b.setUint16(20,1,true);b.setUint16(22,1,true);
  b.setUint32(24,8000,true);b.setUint32(28,8000,true);b.setUint16(32,1,true);b.setUint16(34,8,true);w(36,"data");b.setUint32(40,n,true);for(let i=0;
    i<n;i++)b.setUint8(44+i,128);return URL.createObjectURL(new Blob([b],{type:"audio/wav"}))}
/* called straight from a tap: from then on this element may speak by itself (iPhone) */
function mtWake(){if(!MT.audio){MT.audio=new Audio();MT.audio.preload="auto"}if(MT.awake||MT.sound)return;MT.audio.src=mtQuiet();
  const p=MT.audio.play();if(p)p.then(()=>{MT.awake=true}).catch(()=>{})}
/* one promise a line: asked once, however often it is said */
function mtVoice(id){const V=MT.voices;if(V[id])return V[id];return V[id]=(async()=>{
  const off=new AbortController(),t=setTimeout(()=>off.abort(),25000);
  try{const r=await fetch(MT_AT+"voice",{method:"POST",headers:{...hdr(),"Content-Type":"application/json"},body:JSON.stringify({
    meeting:MT.m.id,line:id}),signal:off.signal});
    if(r.ok){const b=await r.blob();return b.size?{url:URL.createObjectURL(b)}:{no:"no_voice"}}
    const d=await r.json().catch(()=>({})),x=d&&typeof d.detail==="object"?d.detail||{}:d||{};return {
      no:x.code||"no_voice",gone:r.status===404,text:typeof x.detail==="string"?x.detail:""}}
  catch(e){delete V[id];return {no:"net"}}finally{clearTimeout(t)}})()}
function mtWithin(p,ms){return Promise.race([p,new Promise(r=>setTimeout(()=>r({no:"slow"}),ms))])}
async function mtGate(){while(MT.paused)await new Promise(r=>MT.wakes.push(r))}
function mtLet(){MT.wakes.splice(0).forEach(r=>r())}
async function mtRest(ms,my){let left=ms,t=Date.now();while(left>0&&my===MT.turn){await new Promise(r=>setTimeout(r,Math.min(100,left)));
  const n=Date.now();if(!MT.paused)left-=n-t;t=n}}
/* true = heard to its end. A voice that stands still for five seconds is given up. A stop from outside (a call, the lock) is a pause. */
function mtPlay(url){return new Promise(done=>{const a=MT.audio;let last=-1,still=0;const end=ok=>{clearInterval(t);
  a.onended=a.onerror=a.onpause=null;MT.sound=null;done(ok)};
  const t=setInterval(()=>{if(MT.paused)return;if(a.currentTime!==last){last=a.currentTime;still=0}else if(++still>10)end(false)},500);
  MT.sound={end};a.onended=()=>end(true);a.onerror=()=>end(false);a.onpause=()=>{if(!a.ended&&!MT.paused)mtPause("call")};a.src=url;const p=a.play();
    if(p)p.catch(()=>{if(!MT.paused)end(false)})})}
/* one line, start to end; false = somebody else has the turn now */
async function mtSay(l,my,ahead){const who=mtSeat(l.seat).name,t0=Date.now();let v={no:"off"};MT.on=l.seat;mtLook();
  if(!MT.mute&&l.spoken!==false){mtState(who+" చెప్పబోతున్నారు…");v=await mtWithin(mtVoice(l.id),9000);await mtGate();if(my!==MT.turn)return false;
    if(v.gone||["day_limit","voice_off"].includes(v.no)){MT.mute=true;
      MT.why=v.gone?"ఇక వాయిస్ లేకుండా రాతలో చూపిస్తాం.":v.text||"ఈ రోజు వాయిస్ అయిపోయింది. ఇక రాతలో చూపిస్తాం."}}
  if(ahead&&ahead.spoken!==false&&!MT.mute&&!MT.paused)mtVoice(ahead.id);
  if(v.url){mtState(who+" మాట్లాడుతున్నారు");if(await mtPlay(v.url)){await mtRest(250,my);return my===MT.turn}if(my!==MT.turn)return false}
  const read=Math.max(2500,l.text.length*60);mtState(MT.mute&&MT.why?MT.why:who+" చెప్పింది కింద చదవండి");
    await mtRest(v.url?read:Math.max(1500,read-(Date.now()-t0)),my);return my===MT.turn}
/* the older loop leaves, the sound is quiet at once */
function mtHush(){MT.turn++;MT.busy=0;MT.paused=false;if(MT.sound)MT.sound.end(false);if(MT.audio&&!MT.audio.paused&&MT.awake)MT.audio.pause();
  mtLet();return MT.turn}
const MT_STOP={away:"మీరు లేనప్పుడు మీటింగ్ మీ కోసం ఆగింది.",tab:"ఇంకో tab లో మీటింగ్ నడుస్తోంది. అందుకే ఇక్కడ ఆగింది.",
  call:"సౌండ్ ఆగింది. మీరు రెడీ అయ్యాక నొక్కండి.",typing:"మీ ప్రశ్న రాయండి. అప్పటిదాకా వాళ్ళు ఆగుతారు."};
function mtPause(why){if(MT.phase!=="live"||MT.paused||!(MT.asking||MT.busy&&MT.busy===MT.turn))return;MT.paused=why;MT.was=MT.say;
  if(MT.audio&&!MT.audio.paused)MT.audio.pause();mtRestful(false);mtState(MT_STOP[why],"mtResume()");mtLook()}
function mtResume(){if(MT.phase!=="live")return;mtWake();mtTell();mtRestful(true);if(!MT.paused){
  if(!MT.asking&&!MT.rec&&!MT.hearing&&MT.busy!==MT.turn)mtRun();return}MT.paused=false;
  if(MT.asking||MT.busy===MT.turn){mtState(MT.was&&MT.was.text||"",MT.was&&MT.was.go,MT.was&&MT.was.label);if(MT.sound){
    const s=MT.sound,p=MT.audio.play();if(p)p.catch(()=>{if(!MT.paused)s.end(false)})}mtLet();mtLook()}else mtRun()}
/* a second tab with the same meeting: this one takes the word, the other one waits */
function mtTell(){try{if(!MT.line){MT.line=new BroadcastChannel("askodox_meeting");MT.line.onmessage=e=>{if(e.data!==MT_TAB){mtMicOff();
  mtPause("tab")}}}MT.line.postMessage(MT_TAB)}catch(e){}}
/* two minutes of listening without a touch: the phone must not go dark in the middle */
async function mtRestful(on){try{if(on&&!MT.light&&navigator.wakeLock){const l=await navigator.wakeLock.request("screen");MT.light=l;
  l.addEventListener("release",()=>{if(MT.light===l)MT.light=null})}else if(!on&&MT.light){const l=MT.light;MT.light=null;await l.release()}}catch(e){
  }}

/* ---- the way of a meeting */
async function mtStart(){if(MT.phase==="opening")return;mtWake();mtMicOff();mtHush();mtWatch();
  Object.values(MT.voices).forEach(p=>p.then(v=>v.url&&URL.revokeObjectURL(v.url)));
  Object.assign(MT,{phase:"opening",m:null,err:"",log:[],voices:{
    },next:0,on:"",seat:"",row:false,over:false,mute:false,why:"",asking:false,hearing:false,decision:null,ready:[],cost:null,reports:{
    state:"fresh"},shown:null,change:false,later:[],agreed:null});
  const my=MT.turn;mtDraw();window.scrollTo(0,0);mtState("టీమ్ వస్తోంది…");mtTell();mtRestful(true);const slow=setTimeout(()=>{
    if(MT.phase==="opening")mtState("లెక్కలు తెస్తున్నారు… ఇంకొంచెం సమయం.")},5000);
  try{const m=await mtCall("open",{},30000);if(my!==MT.turn)return;Object.assign(MT,{
    phase:"live",m,cost:m.cost,decision:m.decision,ready:(m.questions||[]).slice(0,3),reports:m.reports||{state:"fresh"}});if(m.voice&&!m.voice.on){
    MT.mute=true;MT.why=m.voice.why||""}
    MT.say={text:""};mtDraw();if(MT.reports.state==="making")mtPoll();const run=mtRun();if(document.hidden||!mtq("#mt"))mtPause("away");await run}
  catch(e){if(MT.phase!=="opening")return;MT.phase="idle";MT.err=mtWhy(e);mtRestful(false);mtDraw();MT.err=""}finally{clearTimeout(slow)}}
async function mtRun(){const my=mtHush();MT.busy=my;const L=MT.m.lines;
  while(MT.next<L.length){const l=L[MT.next];mtTop({t:"line",id:l.id,seat:l.seat,text:l.text});mtFollow();if(!await mtSay(l,my,L[MT.next+1]))return;
    MT.next++}
  if(my!==MT.turn)return;MT.busy=0;MT.on="";MT.over=true;MT.row=true;mtRestful(false);mtAllSaid();mtLook();mtTalk();mtDecide();mtCost();
    if((mtq("#mt_in")||{}).value==="")mtShow(MT.decision?"#mt_dcard":MT.reports.state==="offer"?"#mt_offer":"#mt_dcard")}
function mtAllSaid(){mtState(MT.m&&MT.m.lines.some(l=>l.seat!=="ceo")?"అందరూ చెప్పారు. ఇంకా ఏదైనా అడగండి, లేదా మీటింగ్ ముగించండి.":"ఈ రోజు ఇంతే. ఏదైనా అడగండి.")}
async function mtEnd(){MT.later=[];mtMicOff();mtHush();mtRestful(false);const id=MT.m&&MT.m.id;Object.assign(MT,{
  phase:"ended",on:"",seat:"",row:true,asking:false,hearing:false});mtState("మీటింగ్ అయిపోయింది.","mtStart()","మళ్ళీ మొదలుపెట్టండి");mtDraw();
  try{const s=await mtCall("state?meeting="+encodeURIComponent(id));if(MT.m&&MT.m.id===id&&s.cost){MT.cost=s.cost;mtCost()}}catch(e){}}
/* the two hours are over: nothing more can be asked of this meeting */
function mtGone(e){if(!e||e.status!==404)return false;MT.later=[];mtHush();mtRestful(false);Object.assign(MT,{
  phase:"ended",on:"",row:true,asking:false,hearing:false});mtState(mtWhy(e),"mtStart()","మళ్ళీ మొదలుపెట్టండి");mtDraw();return true}

/* ---- his question */
function mtBox(){const to=mtq("#mt_to"),s=MT.seat?mtSeat(MT.seat):null,mic=mtq("#mt_mic"),box=mtq("#mt_in");if(!box)return;
  to.innerHTML=s?'<button type="button" class="mtto" onclick="mtPick(\''+s.key+'\')">'+esc(mtOf(s))+' అడుగుతున్నారు ✕</button>':'';
    box.placeholder=s?mtOf(s)+" అడగండి…":"లేదా ఇక్కడ రాయండి…";
  mtq("#mt_q").innerHTML=MT.ready.map((q,i)=>'<button type="button"'+(MT.asking||MT.hearing?" disabled":"")+' onclick="mtReady('+i+')">'+esc(q)+'</button>').join("");
  const on=MT.rec&&MT.rec.where==="ask",hot=on&&MT.rec.rec;mic.classList.toggle("mtrec",!!hot);mic.disabled=!!(MT.asking||MT.hearing);
    mic.lastChild.textContent=hot?"వింటున్నాం… అయిపోతే నొక్కండి":on?"మైక్ తెరుస్తున్నాం…":s?"🎤 నొక్కి "+mtOf(s)+" అడగండి":"🎤 నొక్కి అడగండి"}
function mtPick(key){if(MT.phase!=="live"){if(MT.phase==="idle")mtStart();
  if(MT.phase==="ended"){mtState("ఈ మీటింగ్ అయిపోయింది. అడగాలంటే మళ్ళీ మొదలుపెట్టండి.","mtStart()","మళ్ళీ మొదలుపెట్టండి");mtSee("#mt_state")}return}MT.seat=MT.seat===key?"":key;mtLook();mtBox()}
function mtReady(i){const q=MT.ready[i];if(q&&!MT.asking)mtAsk(q)}
function mtTyped(){const box=mtq("#mt_in"),q=box.value.trim();if(!q){box.focus();return}box.value="";box.blur();
  if(MT.asking||MT.hearing){MT.later.push(q);mtState("ఇది అయ్యాక అది అడుగుతాం.");MT.was=MT.say;return}mtAsk(q)}
/* a question he wrote while another one was being answered; true = it is asked now */
function mtLater(){if(MT.phase!=="live"||MT.asking||MT.hearing||MT.rec||!MT.later.length)return false;mtAsk(MT.later.shift());return true}
function mtBlur(){const box=mtq("#mt_in");if(box&&document.activeElement!==box&&!box.value.trim()&&MT.paused==="typing")mtResume()}
function mtWhich(i){const b=MT.log.find(x=>x.which&&x.which.length),w=b&&b.which[i];if(!w||MT.asking)return;b.which=[];mtAsk(b.q,w,b)}
async function mtAsk(q,shop,again){if(MT.phase!=="live"||MT.asking||MT.hearing)return;if(MT.rec)mtMicOff(true);mtHush();mtWake();mtTell();
  const my=MT.turn,seat=again?again.seat:MT.seat,b=again||{t:"qa",q,seat,lines:[]};b.wait=true;b.err="";MT.asking=true;MT.row=true;MT.on=seat;
  MT.ready=MT.ready.filter(x=>x!==q);mtTop(b);mtState("చూస్తున్నాం…");mtLook();mtBox();mtSee("#mt_now");
    if(document.hidden||!mtq("#mt"))mtPause("away");const slow=setTimeout(()=>{if(MT.asking&&!MT.paused)mtState("ఇంకా చూస్తున్నాం…")},7000);
    let r=null;
  try{r=await mtCall("ask",{meeting:MT.m.id,question:q,seat,...(shop?{shop:shop.key,shop_name:shop.name}:{})},45000)}
  catch(e){MT.asking=false;b.wait=false;clearTimeout(slow);if(my!==MT.turn)return;if(mtGone(e))return;
    b.err=e.name==="AbortError"||e.status>=500?"ఇప్పుడు జవాబు రాలేదు. ఇంకోసారి అడగండి.":mtWhy(e);mtTalk();mtLook();mtBox();const box=mtq("#mt_in");
    if(box&&!box.value)box.value=q;
    MT.on="";MT.paused=false;mtState(b.err,"mtResume()","మీటింగ్ కొనసాగించు");mtLater();return}
  clearTimeout(slow);MT.asking=false;b.wait=false;if(my!==MT.turn)return;b.q=r.question||q;b.lines=r.lines||[];b.chart=r.chart||null;
    b.which=r.which||[];if(r.cost)MT.cost=r.cost;MT.on=r.seat||seat;MT.seat="";mtTalk();mtLook();mtBox();
  if(b.which.length){MT.on="";MT.paused=false;mtLook();mtState("ఏ షాపు గురించో కింద నొక్కండి.","mtResume()","మీటింగ్ కొనసాగించు");return}
  MT.busy=my;mtShow("#mt_now .mtqa:first-child .mtw");for(let i=0;i<b.lines.length;i++){await mtGate();
    if(my!==MT.turn||!await mtSay(b.lines[i],my,b.lines[i+1]))return}
  await mtGate();if(my===MT.turn&&!mtLater())mtRun()}
/* a phone: the whole line stands above the button, a long one moves the faces up a little; he who reads further down is left alone */
function mtFollow(){const w=mtq("#mt_now>.mtw"),d=mtq(".mtdock");if(!w||!d||innerWidth>=900||scrollY>220)return;
  const r=w.getBoundingClientRect(),low=r.bottom+scrollY-d.getBoundingClientRect().top+8;
  window.scrollTo({top:Math.max(0,Math.min(low,r.top+scrollY-76)),behavior:"smooth"})}
/* what he asked for must be in front of his eyes on a phone */
function mtShow(sel){const all=document.querySelectorAll(sel),el=all[all.length-1];if(el)el.scrollIntoView({block:"nearest",behavior:"smooth"})}
function mtSee(sel){const el=mtq(sel);if(!el)return;const r=el.getBoundingClientRect();if(r.top<60||r.top>innerHeight*.6)el.scrollIntoView({
  block:"center",behavior:"smooth"})}

/* ---- the microphone: tap and tap again, or tap and be quiet, or hold and let go */
function mtDown(e,where){if(e.button)return;MT.press=0;try{e.currentTarget.setPointerCapture(e.pointerId)}catch(x){}if(MT.rec){if(MT.rec.rec)mtSend();
  return}MT.press=Date.now();mtMic(where)}
function mtUp(){const held=MT.press&&Date.now()-MT.press>600;MT.press=0;MT.upAt=Date.now();if(held&&MT.rec&&MT.rec.rec)mtSend()}
function mtTap(where){if(Date.now()-(MT.upAt||0)<700)return;if(MT.rec){if(MT.rec.rec)mtSend();return}mtMic(where)}  /* keyboard, screen reader */
function mtMicSay(where,text){if(where==="ask"&&MT.phase==="live")mtState(text,"mtResume()","మీటింగ్ కొనసాగించు");else{const el=mtq("#mt_dmsg");
  if(el)el.textContent=text}}
async function mtMic(where){if(MT.rec||MT.asking||MT.hearing)return;if(where==="ask"&&MT.phase!=="live")return;const R=MT.rec={where,bits:[]};
  if(where==="change"&&MT.busy&&MT.busy===MT.turn)mtAllSaid();mtHush();mtWake();mtTell();MT.on="";mtLook();mtMicLook();
  const none=!navigator.mediaDevices||!window.MediaRecorder;let ok=MT.micOk;if(!ok&&!none){try{ok=(await navigator.permissions.query({
    name:"microphone"})).state==="granted"}catch(e){}}
  if(!ok)mtMicSay(where,"ఫోన్ మైక్‌కి అనుమతి అడుగుతుంది. Allow నొక్కండి.");else if(where==="ask")mtState("మైక్ తెరుస్తున్నాం…");
  try{if(none)throw new Error("none");await new Promise(r=>setTimeout(r,ok?0:350));const s=await navigator.mediaDevices.getUserMedia({audio:{
    echoCancellation:true,noiseSuppression:true}});MT.micOk=true;
    if(MT.rec!==R){s.getTracks().forEach(t=>t.stop());return}
    const kind=MT_KINDS.find(k=>MediaRecorder.isTypeSupported(k)),rec=new MediaRecorder(s,{...(kind?{mimeType:kind}:{}),audioBitsPerSecond:32000});
      R.stream=s;R.rec=rec;R.at=Date.now();
    rec.ondataavailable=e=>{if(e.data&&e.data.size)R.bits.push(e.data)};rec.onstop=()=>mtHeard(R);rec.onerror=()=>mtSend();rec.start();mtEar(R);
      if(where==="ask")mtState("వింటున్నాం… చెప్పి ఆగితే చాలు, మేమే పంపుతాం.");else mtMicSay(where,"వింటున్నాం…");mtMicLook()}
  catch(e){if(MT.rec===R)MT.rec=null;if(R.stream)R.stream.getTracks().forEach(t=>t.stop());mtMicLook();
    mtMicSay(where,e.name==="NotAllowedError"||e.name==="SecurityError"?
    "మైక్ కి అనుమతి రాలేదు. Browser settings లో మైక్ Allow చేయండి, లేదా రాయండి.":"ఇక్కడ మైక్ దొరకలేదు. మీ మాట రాయండి.")}}
/* listens for two seconds of silence; while he holds the button only letting go sends it */
function mtEar(R){let read=()=>0;try{const C=window.AudioContext||window.webkitAudioContext;R.ctx=new C();R.ctx.resume().catch(()=>{});
  const an=R.ctx.createAnalyser(),buf=new Uint8Array(1024);an.fftSize=1024;R.ctx.createMediaStreamSource(R.stream).connect(an);
    read=()=>{an.getByteTimeDomainData(buf);let s=0;for(const x of buf)s+=(x-128)*(x-128);return Math.sqrt(s/buf.length)/128}}catch(e){}
  let floor=1,peak=0,last=Date.now();R.clock=setInterval(()=>{const now=Date.now(),v=read(),btn=mtq(R.where==="ask"?"#mt_mic":"#mt_dmic");
    if(btn)btn.style.setProperty("--lv",Math.min(1,v*8).toFixed(2));if(now-R.at>=60000)return mtSend();if(!R.ctx||R.ctx.state!=="running")return;
    if(floor>.02&&v<floor*.5)last=now;if(v<floor)floor=v;else floor=Math.min(1,floor*1.004+.00002);peak=Math.max(peak,v);
      if(v>Math.max(.012,floor*3,peak*.1))last=now;const spoke=peak>Math.max(.02,floor*4);
    if(!MT.press&&spoke&&now-last>=2000){R.quiet=now-last;return mtSend()}if(!MT.press&&!spoke&&now-R.at>=10000){R.empty=true;mtSend()}},100)}
function mtSend(){const R=MT.rec;if(!R||!R.rec||R.sent)return;R.sent=true;R.long=Date.now()-R.at;clearInterval(R.clock);try{R.rec.stop()}catch(e){
  mtHeard(R)}}
/* he left, or ended the meeting: what was recorded is thrown away */
function mtMicOff(still){const R=MT.rec;if(!R)return;R.drop=true;MT.rec=null;if(R.rec&&!R.sent){R.sent=true;try{R.rec.stop()}catch(e){
  mtHeard(R)}}mtMicLook();if(!still)mtMicSay(R.where,R.where==="ask"?"మీ మాట పూర్తిగా రాలేదు. మళ్ళీ అడగండి.":"")}
function mtMicLook(){mtBox();const b=mtq("#mt_dmic"),R=MT.rec&&MT.rec.where==="change"?MT.rec:null;if(b){b.classList.toggle("mtrec",!!(R&&R.rec));
  b.disabled=!!MT.hearing;b.lastChild.textContent=R?(R.rec?"అయిపోతే నొక్కండి":"మైక్ తెరుస్తున్నాం…"):"🎤 నొక్కి చెప్పండి"}}
async function mtHeard(R){clearInterval(R.clock);if(R.stream)R.stream.getTracks().forEach(t=>t.stop());if(R.ctx)R.ctx.close().catch(()=>{});
  if(MT.rec===R)MT.rec=null;if(R.drop)return;const sorry="వినిపించలేదు. ఇంకోసారి చెప్పండి.";
  const type=R.rec.mimeType||(R.bits[0]&&R.bits[0].type)||"audio/webm",clip=new Blob(R.bits,{type});if(R.empty||R.long<500||!clip.size){mtMicLook();
    mtMicSay(R.where,sorry);return}
  MT.hearing=true;mtMicLook();const my=MT.turn;if(R.where==="ask")mtState("మీ మాట రాస్తున్నాం…");else mtMicSay(R.where,"మీ మాట రాస్తున్నాం…");
    const f=new FormData();f.append("meeting",MT.m.id);f.append("audio",clip,
    "question."+(type.includes("mp4")?"m4a":type.includes("ogg")?"ogg":"webm"));let words="";
  try{words=String((await mtCall("hear",f,30000)).words||"").trim()}catch(e){MT.hearing=false;mtMicLook();
    if(my===MT.turn&&!mtGone(e)){mtMicSay(R.where,mtWhy(e));mtLater()}return}
  MT.hearing=false;mtMicLook();if(my!==MT.turn)return;if(!words){mtMicSay(R.where,sorry);mtLater();return}
  if(R.where==="ask")return mtAsk(words);const w=mtq("#mt_dw");if(w){w.value=(w.value.trim()?w.value.trim()+" ":"")+words;
    mtMicSay(R.where,"సరిగ్గా ఉంటే పంపు నొక్కండి.")}}

/* ---- the one decision; the answer goes the same way as on the today page (agentAnswer) */
function mtDecide(){const el=mtq("#mt_decide"),d=MT.decision,x=MT.shown||{};if(!el)return;if(!MT.over&&MT.phase!=="ended"){el.innerHTML="";if(mtq("#mt_after"))mtq("#mt_after").innerHTML="";return}
  /* the CEO has just said it: not a second time on a card */
  const told=MT.m&&MT.m.lines.some(l=>l.seat==="ceo"&&l.text.includes("నిర్ణయం ఏమీ లేదు")),after=mtq("#mt_after");
  const state=d&&String(d.state||"waiting"),words=d&&d.words&&d.words!==d.text?'<div class="mtready">'+esc(d.words)+'</div>':'';
  el.innerHTML=(d?'<div class="mtcard" id="mt_dcard"><h3>'+esc(d.text)+'</h3>'+(mtSeat(d.role).name?'<div class="muted">చెప్పింది: '+
    esc(mtSeat(d.role).name+", "+mtSeat(d.role).title)+'</div>':'')+words+
    (state==="waiting"?
      '<div class="mt3"><button type="button" class="mtgold" onclick="mtAnswer(\'yes\')">అవును</button><button type="button" onclick="mtChange()">సరిచెయ్యి</button><button type="button" onclick="mtAnswer(\'no\')">కాదు</button></div>'+
      (MT.change?'<div style="margin-top:12px"><div class="muted">ఏం మార్చాలో చెప్పండి, లేదా రాయండి.</div><button type="button" class="mtgold" id="mt_dmic" style="width:100%;margin:8px 0;display:flex;align-items:center;justify-content:center;gap:10px;touch-action:none" onpointerdown="mtDown(event,\'change\')" onpointerup="mtUp()" onpointercancel="mtUp()" onclick="mtTap(\'change\')" oncontextmenu="return false">'+
        mtBars+'<span>🎤 నొక్కి చెప్పండి</span></button>'+
        '<form class="mtrow2" onsubmit="mtAnswer(\'change\');return false"><input id="mt_dw" maxlength="500" autocomplete="off" aria-label="ఎలా మార్చాలి" placeholder="ఉదా: రేపు చేద్దాం"><button type="submit">పంపు</button></form></div>':'')
     :'<div style="margin-top:10px"><b>'+(state==="yes"?"✓ అవును అన్నారు. గుర్తు పెట్టుకున్నాం.":state==="no"?
       "కాదు అన్నారు. తీసేశాం.":"దీనికి ముందే జవాబు చెప్పారు.")+'</b></div>'+(x.view?
       '<button type="button" class="mtgold" style="width:100%;margin-top:10px" onclick="go(MT.shown.view)">దాని పేజీ తెరవండి</button>':''))+
    '<div id="mt_dmsg" role="status" class="muted" style="margin-top:8px"></div></div>':told?"":'<div class="mtcard"><h3 style="margin:0">ఈ రోజు నిర్ణయం ఏమీ లేదు.</h3></div>');if(after)after.innerHTML=
   '<div class="mtcard"><h3 style="font-size:17px">మీరు అవును అన్నవి</h3>'+(MT.agreed?mtYeses(MT.agreed):'<div class="muted">ఒక నెల పాటు ఇక్కడ ఉంటాయి. మీరు చెప్పకుండా ఏదీ జరగదు.</div><button type="button" id="mt_yes" style="width:100%;margin-top:10px" onclick="mtAgreed()">అవి చూడండి</button>')+'</div>'}
/* what he agreed to in the last thirty days, with the words that were made ready */
function mtYeses(all){return all.err?'<div class="muted">'+esc(all.err)+'</div>':all.length?all.map((p,i)=>'<div class="mtw" style="background:none;color:inherit;padding:8px 0;border-top:1px solid #dfe7e7"><b>'+
  esc(p.what)+'</b>'+(p.state==="done"?' <span class="muted">✓ పూర్తయింది</span>':'')+(p.text&&p.text!==p.what?'<div class="mtready">'+esc(p.text)+'</div>':'')+(p.view?
  '<button type="button" style="margin-top:6px" onclick="go(MT.agreed['+i+'].view)">దాని పేజీ తెరవండి</button>':'')+'</div>').join(""):
  '<div class="muted">ఇంకా ఏదానికీ అవును చెప్పలేదు.</div>'}
async function mtAgreed(){const b=mtq("#mt_yes");if(b)b.disabled=true;try{MT.agreed=(await call("company-agents")).agreed||[]}catch(e){MT.agreed={err:mtWhy(e)}}
  mtDecide()}
function mtChange(){MT.change=!MT.change;if(!MT.change&&MT.rec&&MT.rec.where==="change")mtMicOff();mtDecide();const w=mtq("#mt_dw");
  if(w)w.scrollIntoView({block:"center",behavior:"smooth"})}
async function mtAnswer(what){const d=MT.decision,w=mtq("#mt_dw"),words=w?w.value.trim():"",tell=t=>{const m=mtq("#mt_dmsg");if(m)m.textContent=t};
  if(!d||MT.deciding)return;if(what==="change"&&!words){tell("ఏం మార్చాలో ఒక మాట చెప్పండి.");w.focus();return}
  if(MT.rec&&MT.rec.where==="change")mtMicOff();MT.deciding=true;document.querySelectorAll("#mt_dcard button").forEach(b=>b.disabled=true);
    tell(what==="change"?"మీరు చెప్పినట్టు మారుస్తున్నాం…":"గుర్తు పెట్టుకుంటున్నాం…");
  try{const r=await agentAnswer(d.id,what,words),p=r.proposal;MT.decision={
    ...d,state:p.state||(what==="change"?"waiting":what),text:p.what||d.text,words:what==="yes"&&r.text||p.text||d.words};MT.shown=r;if(what==="yes")MT.agreed=null;
    if(what==="change")MT.change=false;mtDecide();if(what==="change")(mtq("#mt_dmsg")||{}).textContent="మార్చాం. ఇప్పుడు సరిగ్గా ఉందా?"}
  catch(e){document.querySelectorAll("#mt_dcard button").forEach(b=>b.disabled=false);tell(mtWhy(e))}finally{MT.deciding=false}}

/* ---- today's reports: offered beside the meeting, never before it */
function mtOffer(){const el=mtq("#mt_offer"),r=MT.reports||{},done=(r.done||[]).map(k=>mtSeat(k).title).filter(Boolean);if(!el)return;
  const two=(yes,no)=>'<div class="bar"><button type="button" class="mtgold" onclick="'+yes+'">అవును</button><button type="button" onclick="'+no+
  '">కాదు</button></div>';
  el.innerHTML=r.state==="offer"&&r.offer_text?'<div>'+esc(r.offer_text)+'</div>'+two("mtReports()",
    "mtNo()"):r.state==="making"?'<div>రిపోర్టులు తయారవుతున్నాయి… '+(done.length?"వచ్చినవి: "+esc(done.join(", ")):"ఒక నిమిషం పడుతుంది.")+'</div>':
   r.state==="ready"?'<div>రిపోర్టులు వచ్చాయి. వాటితో మళ్ళీ మొదలుపెడదామా?</div>'+two("mtStart()",
     "mtNo()"):r.state==="late"?'<div>'+esc(r.text)+
     '</div><div class="bar"><button type="button" onclick="mtPoll()">మళ్ళీ చూడండి</button></div>':r.state==="told"?'<div>'+esc(r.text)+'</div>':""}
function mtNo(){MT.reports={state:"none"};mtOffer()}
async function mtReports(){const was=MT.reports;MT.reports={state:"making",done:[]};mtOffer();try{await mtCall("reports",{});mtPoll()}catch(e){
  MT.reports=e.code?{state:"told",text:mtWhy(e)}:{...was,offer_text:mtWhy(e)+" ఇంకోసారి ప్రయత్నిద్దామా?"};mtOffer()}}
function mtPoll(){const id=MT.m&&MT.m.id,from=Date.now(),mine=MT.poll=(MT.poll||0)+1;MT.reports={state:"making",done:MT.reports.done||[]};mtOffer();
  const look=async()=>{if(mine!==MT.poll||!MT.m||MT.m.id!==id)return;if(!document.hidden&&mtq("#mt")){try{
    const s=await mtCall("state?meeting="+encodeURIComponent(id));if(mine!==MT.poll||!MT.m||MT.m.id!==id)return;if(s.cost){MT.cost=s.cost;
    mtCost()}const R=s.reports||{};
      if(R.state==="fresh"){MT.reports={state:"ready"};mtOffer();return}if(R.state!=="making"){MT.reports=
        R.state==="offer"&&R.offer_text?{state:"offer",offer_text:R.offer_text}:{state:"told",text:R.text||"రిపోర్టులు రాలేదు."};mtOffer();return}MT.reports={state:"making",done:R.done||[]};
        mtOffer()}catch(e){if(e.status===404){mtNo();return}}
      if(Date.now()-from>240000){MT.reports={state:"late",text:"రిపోర్టులు ఇంకా తయారవుతున్నాయి."};mtOffer();return}}setTimeout(look,2000)};
        setTimeout(look,2000)}
'''


def script() -> str:
    """The page's JS with the six seats in it (one list, above)."""
    import json

    return JS.replace("__MT_SEATS__", json.dumps(SEATS, ensure_ascii=False).replace("</", "<\\/"))
