"""Body View test page (owner 2026-12-01, after the "X-Ray Mirror" videos): the phone / tab camera finds the hip, knee
and ankle (Google MediaPipe Pose, Apache 2.0, runs IN the browser) and draws simple knee bones on the person so a
doctor can SHOW where the trouble is. It is NOT an X-ray: the drawing is the same for everybody, says so on screen all
the time, and is never used to decide anything. Nothing is uploaded: the video never leaves the phone; "Save picture"
only saves to the phone. A test page first (knee only), so the owner can try it on a good and a small phone before
the full Body View is built."""
from __future__ import annotations

from fastapi import APIRouter
from fastapi.responses import HTMLResponse

router = APIRouter(tags=["Body View"])

CSP = ("default-src 'self'; script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://cdn.jsdelivr.net; "
       "connect-src 'self' https://cdn.jsdelivr.net https://storage.googleapis.com; worker-src 'self' blob:; "
       "img-src 'self' data: blob:; media-src 'self' blob: mediastream:; style-src 'unsafe-inline'; frame-ancestors 'none'")

PAGE = r"""<!doctype html>
<html lang="te"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ASKODOX Body View</title>
<style>
body{margin:0;background:#FFF6E8;color:#2B1A0B;font-family:system-ui,'Noto Sans Telugu',sans-serif}
header{padding:12px 16px;font-weight:800}
#stage{position:relative;margin:0 12px;border-radius:18px;overflow:hidden;background:#162023;aspect-ratio:3/4;max-height:70vh}
video,canvas{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
#note{position:absolute;left:10px;right:10px;bottom:10px;background:rgba(255,244,226,.95);color:#6B4A1E;border-radius:10px;padding:8px 10px;font-size:13px}
.row{display:flex;gap:8px;flex-wrap:wrap;padding:12px}
button{min-height:48px;border-radius:12px;border:1.5px solid #B4510A;background:#fff;color:#B4510A;font-weight:700;padding:0 14px;font-size:15px}
button.main{background:#B4510A;color:#fff}
#status{padding:0 16px;font-size:13px;color:#5B6468}
small{display:block;padding:8px 16px 20px;color:#6B5A47}
</style></head><body>
<header id="title">Body View · మోకాలు</header>
<div id="stage"><video id="cam" playsinline muted></video><canvas id="draw"></canvas>
<div id="note"></div></div>
<div class="row">
<button class="main" id="start"></button><button id="flip"></button><button id="mark"></button><button id="save"></button>
</div>
<div id="status"></div>
<small id="credit"></small>
<script type="module">
const te = !(new URLSearchParams(location.search).get('lang') || 'te').startsWith('en');
const T = te ? {
  title: 'Body View · మోకాలు', note: 'ఇది X-ray కాదు — అందరికీ ఒకే బొమ్మ. వివరించడానికి మాత్రమే, ఏ నిర్ణయానికీ కాదు.',
  start: 'కెమెరా ఆన్', flip: 'కెమెరా మార్చు', mark: 'నొప్పి చోటు గుర్తు', save: 'ఫోటో సేవ్ (ఫోన్‌లో)',
  loading: 'మోడల్ లోడ్ అవుతోంది…', show: 'కాలు మొత్తం (తొడ నుంచి పాదం) కెమెరాలో కనిపించేలా పెట్టండి.',
  none: 'కాలు కనిపించడం లేదు — కొంచెం వెనక్కి జరగండి.', tapmark: 'నొప్పి ఉన్న చోట స్క్రీన్‌పై నొక్కండి.',
  femur: 'తొడ ఎముక', patella: 'మోకాలి చిప్ప', tibia: 'కాలి ఎముకలు', pain: 'నొప్పి',
  credit: 'వీడియో ఫోన్ నుంచి బయటకు వెళ్ళదు · Google MediaPipe (Apache 2.0)', failed: 'కెమెరా / మోడల్ తెరవలేకపోయాం: '
} : {
  title: 'Body View · knee', note: 'This is NOT an X-ray -- the same drawing for everyone. Only to explain, never to decide.',
  start: 'Camera on', flip: 'Switch camera', mark: 'Mark the pain spot', save: 'Save picture (on this phone)',
  loading: 'Loading the model…', show: 'Keep the whole leg (thigh to foot) in the camera.',
  none: 'Cannot see the leg -- step back a little.', tapmark: 'Tap the screen where it hurts.',
  femur: 'Thigh bone', patella: 'Knee cap', tibia: 'Shin bones', pain: 'Pain',
  credit: 'The video never leaves this phone · Google MediaPipe (Apache 2.0)', failed: 'Could not open the camera / model: '
};
const $ = (id) => document.getElementById(id);
for (const k of ['title','note','start','flip','mark','save','credit']) $(k).textContent = T[k];
const video = $('cam'), canvas = $('draw'), ctx = canvas.getContext('2d');
let landmarker = null, facing = 'environment', stream = null, marking = false, pain = null, last = null;

async function load() {
  if (landmarker) return;
  $('status').textContent = T.loading;
  const v = await import('https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14/vision_bundle.mjs');
  const files = await v.FilesetResolver.forVisionTasks('https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14/wasm');
  landmarker = await v.PoseLandmarker.createFromOptions(files, {
    baseOptions: {modelAssetPath: 'https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task', delegate: 'GPU'},
    runningMode: 'VIDEO', numPoses: 1});
}
async function camera() {
  if (stream) stream.getTracks().forEach(t => t.stop());
  stream = await navigator.mediaDevices.getUserMedia({video: {facingMode: facing, width: {ideal: 720}}, audio: false});
  video.srcObject = stream; await video.play();
}
function seg(a, b, off, color, width) {
  const dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy) || 1, nx = -dy / len * off, ny = dx / len * off;
  ctx.strokeStyle = color; ctx.lineWidth = width; ctx.lineCap = 'round';
  ctx.beginPath(); ctx.moveTo(a.x + nx, a.y + ny); ctx.lineTo(b.x + nx, b.y + ny); ctx.stroke();
}
function label(text, x, y) {
  ctx.font = '600 14px system-ui'; const w = ctx.measureText(text).width + 12;
  ctx.fillStyle = 'rgba(0,0,0,.6)'; ctx.fillRect(x, y - 16, w, 22); ctx.fillStyle = '#fff'; ctx.fillText(text, x + 6, y);
}
function draw(points) {
  canvas.width = video.videoWidth; canvas.height = video.videoHeight;
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  if (points) {
    const P = (i) => ({x: points[i].x * canvas.width, y: points[i].y * canvas.height, v: points[i].visibility ?? 1});
    // the leg the camera sees best: left (23,25,27) or right (24,26,28)
    const L = [P(23), P(25), P(27)], R = [P(24), P(26), P(28)];
    const score = (s) => s.reduce((a, p) => a + p.v, 0);
    const [hip, knee, ankle] = score(L) >= score(R) ? L : R;
    if (Math.min(hip.v, knee.v, ankle.v) > 0.4) {
      const w = Math.max(6, Math.hypot(knee.x - hip.x, knee.y - hip.y) / 14);
      seg(hip, knee, 0, 'rgba(159,227,218,.95)', w * 1.4);
      seg(knee, ankle, -w * 0.6, 'rgba(159,227,218,.95)', w);
      seg(knee, ankle, w * 0.9, 'rgba(159,227,218,.8)', w * 0.6);
      ctx.strokeStyle = 'rgba(201,242,236,1)'; ctx.lineWidth = 3;
      ctx.beginPath(); ctx.ellipse(knee.x, knee.y, w * 1.3, w, 0, 0, Math.PI * 2); ctx.stroke();
      label(T.femur, (hip.x + knee.x) / 2 + w * 2, (hip.y + knee.y) / 2);
      label(T.patella, knee.x + w * 2, knee.y);
      label(T.tibia, (knee.x + ankle.x) / 2 + w * 2, (knee.y + ankle.y) / 2);
      last = {knee};
      $('status').textContent = marking ? T.tapmark : '';
    } else { $('status').textContent = T.none; }
  }
  if (pain) {
    ctx.fillStyle = 'rgba(232,115,26,.25)'; ctx.strokeStyle = '#F59E4B'; ctx.lineWidth = 3; ctx.setLineDash([8, 6]);
    ctx.beginPath(); ctx.arc(pain.x * canvas.width, pain.y * canvas.height, canvas.width / 12, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
    ctx.setLineDash([]); label(T.pain, pain.x * canvas.width + canvas.width / 11, pain.y * canvas.height);
  }
}
let lastTime = -1;
function loop() {
  if (video.readyState >= 2 && landmarker && video.currentTime !== lastTime) {
    lastTime = video.currentTime;
    const res = landmarker.detectForVideo(video, performance.now());
    draw(res.landmarks && res.landmarks[0]);
  }
  requestAnimationFrame(loop);
}
$('start').onclick = async () => {
  try { await camera(); $('status').textContent = T.show; await load(); $('status').textContent = T.show; loop(); }
  catch (e) { $('status').textContent = T.failed + (e && e.message ? e.message : e); }
};
$('flip').onclick = async () => { facing = facing === 'environment' ? 'user' : 'environment'; try { await camera(); } catch (e) {} };
$('mark').onclick = () => { marking = true; $('status').textContent = T.tapmark; };
canvas.onclick = (e) => {
  if (!marking) return;
  const r = canvas.getBoundingClientRect(); pain = {x: (e.clientX - r.left) / r.width, y: (e.clientY - r.top) / r.height}; marking = false;
};
$('save').onclick = () => {
  const out = document.createElement('canvas'); out.width = canvas.width; out.height = canvas.height + 40;
  const o = out.getContext('2d'); o.drawImage(video, 0, 0, canvas.width, canvas.height); o.drawImage(canvas, 0, 0);
  o.fillStyle = '#FFF4E2'; o.fillRect(0, canvas.height, out.width, 40); o.fillStyle = '#6B4A1E'; o.font = '600 16px system-ui';
  o.fillText('ASKODOX Body View · ' + T.note, 10, canvas.height + 26);
  const a = document.createElement('a'); a.download = 'askodox-body-view.png'; a.href = out.toDataURL('image/png'); a.click();
};
</script></body></html>"""


@router.get("/body-view", response_class=HTMLResponse)
def body_view() -> HTMLResponse:
    return HTMLResponse(PAGE, headers={"Content-Security-Policy": CSP, "Cache-Control": "no-store",
                                       "Permissions-Policy": "camera=(self)", "Referrer-Policy": "no-referrer"})
