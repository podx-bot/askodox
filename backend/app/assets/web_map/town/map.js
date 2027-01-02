// The page of the toy town map. The app says where the shop, the home and the rider are (askodoxTown); the page draws the real
// town round the way, finds the way and counts the minutes by itself, and tells the app: here, ready, minutes, failed.
import { readTile } from './tiles.js';
import { roadNet, quickest, along, smooth, whole, secondsAt, pointAt, RealPace } from './ways.js';
import { Land, Town } from './town.js';

const $ = i => document.getElementById(i), TILES = document.querySelector('meta[name=tiles]').content, Z = 2 ** 14, EARTH = 40075016.686;
const LAYERS = ['transportation', 'building', 'water', 'waterway', 'landuse', 'landcover', 'park'];
const MOST_TILES = 12, OFF_THE_WAY = 45, DOOR = 45; // squares of 2.3 km, metres, seconds at the door
const memory = navigator.deviceMemory || 4, low = memory <= 3, calm = matchMedia('(prefers-reduced-motion:reduce)').matches;
const tell = (event, more = {}) => { const m = { event, ...more }; (window.townSaid ??= []).push(m); window.AskodoxTown?.postMessage(JSON.stringify(m)); };
const note = what => fetch('/api/town-map/said/' + what, { keepalive: true }).catch(() => {}), began = performance.now(); // for our log: never a place
let over = false; const fail = why => { if (over) return; over = true; tell('failed', { why }); note(why); };

let town = null, home0 = null, got = null, net = null, way = null, at = 0, goal = 0, speed = 0, lastPoint = 0, pointKey = '', stale = false, minutes = 0, resting = false, big = false, ready = false, ticket = 0;
let yaw = null, turn = 0, tilt = 0, zoom = 1, eye = null, touched = true, dpr = Math.min(devicePixelRatio || 1, low ? 1.25 : 2);
const pace = new RealPace(), loaded = new Map(), point = p => (p && Number.isFinite(+p.lat) && Number.isFinite(+p.lng) ? { lat: +p.lat, lng: +p.lng, at: Date.parse(p.at || '') || Date.now() } : null), OLD = 90; // seconds: later than this he is shown pale, where he was last seen

const mx = lng => (lng + 180) / 360, my = lat => .5 - Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360)) / (2 * Math.PI);
const metres = p => [(mx(p.lng) - home0.x) * home0.k, (my(p.lat) - home0.y) * home0.k];

async function fetched(url, as) { const stop = new AbortController(), t = setTimeout(() => stop.abort(), 15000); try { const r = await fetch(url, { signal: stop.signal }); if (r.status === 404 || r.status === 204) return null; if (!r.ok) throw new Error(r.status); return await r[as](); } finally { clearTimeout(t); } }
let address = null; const tileAddress = () => (address ??= fetched(`${TILES}/planet`, 'json').then(j => j.tiles[0], e => { address = null; throw e; }));

/** The tiles round these places, those that are not here yet. False = too far apart. */
async function bring(places) {
  const xs = places.map(p => mx(p.lng) * Z), ys = places.map(p => my(p.lat) * Z), rim = 420 / (home0.k / Z), list = [];
  for (let x = Math.floor(Math.min(...xs) - rim); x <= Math.max(...xs) + rim; x++) for (let y = Math.floor(Math.min(...ys) - rim); y <= Math.max(...ys) + rim; y++) list.push([x, y]);
  if (list.length > MOST_TILES) return false;
  const one = async t => { const k = t.join(','), [x, y] = t; if (!loaded.has(k)) loaded.set(k, tileAddress().then(url => fetched(url.replace('{z}', 14).replace('{x}', x).replace('{y}', y), 'arrayBuffer')).then(raw => { net = null; if (raw?.byteLength) town.land.add(readTile(raw, LAYERS), (u, v) => [((x + u) / Z - home0.x) * home0.k, ((y + v) / Z - home0.y) * home0.k], c => c[0] >= 0 && c[0] < 1 && c[1] >= 0 && c[1] < 1); }, e => { loaded.delete(k); throw e; })); await loaded.get(k); };
  const wait = [...list], worker = async () => { while (wait.length) await one(wait.shift()); }; await Promise.all([worker(), worker(), worker()]); return true;
}

function roads() { return (net ??= roadNet(town.land.roads, [-1e6, -1e6, 1e6, 1e6])); }
function lay(from, to) { const w = quickest(roads(), from, to); way = w && smooth(w); window.townMetres = way && Math.round(whole(way)); window.townHouses = town.land.houses; at = goal = speed = 0; pace.forget(); town.way(way); touched = true; return !!way; }

window.askodoxTown = async d => {
  if (over || !d) return; const mine = ++ticket;
  try {
    big = !!d.big; document.body.classList.toggle('big', big); document.documentElement.style.fontSize = 100 * Math.min(1.6, Math.max(1, +d.scale || 1)) + '%'; $('shop').textContent = d.words?.shop || ''; $('home').textContent = d.words?.home || '';
    const shop = point(d.shop), drop = point(d.drop), rider = point(d.rider), picked = d.state === 'picked', to = picked ? drop : shop, from = picked ? shop || rider : rider;
    if (!to || !from) return fail('places');
    if (!town) { if (memory < 2) return fail('phone'); home0 = { x: mx(to.lng), y: my(to.lat), k: EARTH * Math.cos(to.lat * Math.PI / 180) }; try { town = new Town($('map'), low); } catch { return fail('phone'); } $('map').addEventListener('webglcontextlost', () => fail('phone')); size(); }
    if (!await bring([shop, drop, rider].filter(Boolean))) return fail('far'); if (mine !== ticket || over) return;
    const key = JSON.stringify([picked, to.lat, to.lng]), T2 = metres(to), R2 = rider && metres(rider), fresh = R2 && pointKey !== `${rider.lat},${rider.lng},${d.rider.at || ''}`;
    if (!got || got.key !== key) { got = { key, off: 0, shop: shop && metres(shop), drop: drop && metres(drop) }; lastPoint = 0; if (!lay(metres(from), T2) && !(R2 && lay(R2, T2))) return fail('way'); }
    if (R2 && (fresh || !lastPoint)) {
      const now = rider.at / 1000; pointKey = `${rider.lat},${rider.lng},${d.rider.at || ''}`; let on = along(way, R2, lastPoint ? goal : null);
      if (on.off > OFF_THE_WAY) { if (++got.off > 1 || !lastPoint) { if (!lay(R2, T2)) return fail('way'); got.off = 0; on = along(way, R2); lastPoint = 0; } } else got.off = 0; // another street: a new way from where he is
      if (on.off <= OFF_THE_WAY || !lastPoint) { if (!lastPoint || on.at < goal - 40) at = goal = on.at; else if (on.at > goal) { goal = on.at; speed = (goal - at) / Math.max(5, Math.min(14, now - lastPoint)); } pace.note(now, secondsAt(way, goal)); }
      lastPoint = now;
    } else if (!R2) lastPoint = 0;
    stale = !!R2 && (Date.now() - rider.at) / 1000 > OLD; town.bike.visible = town.ring.visible = !!R2; town.ring.children[1].material.color.set(stale ? '#8A8578' : '#0E6A6F'); got.moves = picked && !!R2 && !d.busy; touched = true; count(); start();
  } catch (e) { console.error(e); fail(ready ? 'later' : 'net'); }
};
window.askodoxTownRest = rest => { resting = !!rest; touched = true; };

// for tool/town_map/look.py and the tests only: a point on the way, and what was drawn
window.townWay = part => { if (!way) return null; const q = pointAt(way, whole(way) * part), y = home0.y + q[1] / home0.k; return { lat: Math.atan(Math.sinh(Math.PI * (1 - 2 * y))) * 180 / Math.PI, lng: (home0.x + q[0] / home0.k) * 360 - 180 }; };

function count() { if (!got?.moves) { if (minutes) tell('minutes', { n: minutes = 0 }); return; } let n = Math.max(1, Math.round(((secondsAt(way, whole(way)) - secondsAt(way, goal)) * pace.factor + DOOR) / 60)); if (minutes) n = Math.max(minutes - 2, Math.min(minutes + 2, n)); if (n !== minutes) tell('minutes', { n: minutes = n }); }

function size() { const w = innerWidth, h = innerHeight; if (w < 2 || h < 2) return; town.size(w, h, dpr); touched = true; }
addEventListener('resize', () => town && size());

function pin(el, p) { if (!p || !el.textContent) { el.style.visibility = 'hidden'; return; } const v = town.ring.position.clone().set(p[0], 3, p[1]).project(town.cam), x = (v.x + 1) / 2 * innerWidth, y = (1 - v.y) / 2 * innerHeight, w = el.offsetWidth / 2 + 6, seen = v.z < 1 && x > -20 && x < innerWidth + 20 && y > 30 && y < innerHeight; el.style.visibility = seen ? 'visible' : 'hidden'; if (seen) el.style.transform = `translate(${Math.max(w, Math.min(innerWidth - w, x))}px,${y}px) translate(-50%,-115%)`; }

function draw(dt) {
  const w = way, p = lastPoint ? pointAt(w, at) : got.shop || w.p[0], ahead = pointAt(w, Math.min(whole(w), at + 130)), here = [p[0], p[1]];
  if (lastPoint) { const q = pointAt(w, Math.min(whole(w), at + 3)), b = pointAt(w, Math.max(0, at - 3)), a = -Math.atan2(q[1] - b[1], q[0] - b[0]); town.bike.position.set(here[0], .2, here[1]); town.bike.rotation.y = a; town.ring.position.set(here[0], 0, here[1]); town.ridden(at); }
  const dx = ahead[0] - here[0], dz = ahead[1] - here[1], L = Math.hypot(dx, dz), want = L > 12 ? Math.atan2(-dx, -dz) : yaw ?? .3; if (yaw === null) yaw = want;
  let d = (want - yaw) % (2 * Math.PI); if (d > Math.PI) d -= 2 * Math.PI; if (d < -Math.PI) d += 2 * Math.PI; yaw += d * (1 - Math.exp(-dt * .7));
  const focus = [here[0] + (L ? dx / L : 0) * Math.min(28, L / 2), here[1] + (L ? dz / L : 0) * Math.min(28, L / 2)], k = eye ? 1 - Math.exp(-dt * 2.5) : 1; eye ??= [...focus]; eye[0] += (focus[0] - eye[0]) * k; eye[1] += (focus[1] - eye[1]) * k;
  const y = yaw + turn, t = Math.min(1.45, Math.max(.32, .76 + tilt)), D = (big ? 300 : 235) * zoom * (innerWidth < innerHeight ? 1.1 : 1), c = town.cam; c.position.set(eye[0] + Math.sin(y) * Math.cos(t) * D, Math.sin(t) * D, eye[1] + Math.cos(y) * Math.cos(t) * D); c.lookAt(eye[0], 0, eye[1]); c.updateMatrixWorld();
  town.s.fog.near = D * 1.25; town.s.fog.far = Math.max(D * 2, D + town.far * .95); const fresh = town.near(eye[0] - Math.sin(y) * 60, eye[1] - Math.cos(y) * 60, ready ? 1 : 3); town.r.render(town.s, c); pin($('shop'), got.shop); pin($('home'), got.drop);
  return fresh || town.left > 0 || Math.abs(d) > .01 || Math.hypot(focus[0] - eye[0], focus[1] - eye[1]) > .15;
}

let running = false, last = 0, n = 0, sum = 0, slow = 0;
function start() { if (running) return; running = true; last = performance.now(); requestAnimationFrame(loop); }
function loop(now) {
  if (over) return; requestAnimationFrame(loop); const dt = Math.min(.1, (now - last) / 1000), real = (now - last) / 1000; last = now; if (resting || document.hidden || !way) return;
  if (at < goal) { at = calm ? goal : Math.min(goal, at + speed * dt); touched = true; } if (!touched) return;
  touched = draw(dt); if (!ready && !town.left) { ready = true; document.body.classList.add('on'); tell('ready'); note('ready-' + Math.round(now - began)); n = sum = 0; }
  if (!ready || town.left) return; n++; sum += real;
  if (sum > 2) { const f = n / sum; if (window.townFps === undefined) note('speed-' + Math.round(f)); window.townFps = Math.round(f); if (f < 22 && dpr > 1) { dpr = Math.max(1, dpr * .8); size(); } else if (f < 16 && town.r.shadowMap.enabled) { town.r.shadowMap.enabled = false; town.sun.castShadow = false; town.s.traverse(m => m.material && (m.material.needsUpdate = true)); } slow = f < 5 ? slow + 1 : 0; if (slow > 3) fail('slow'); n = sum = 0; }
}

window.askodoxTownCloser = by => { zoom = Math.min(1.35, Math.max(.45, zoom * by)); touched = true; };
const fingers = new Map(); let gap = 0; const map = $('map');
map.addEventListener('pointerdown', e => { if (!big) return; map.setPointerCapture(e.pointerId); fingers.set(e.pointerId, [e.clientX, e.clientY]); gap = 0; });
map.addEventListener('pointermove', e => { const o = fingers.get(e.pointerId); if (!o) return; fingers.set(e.pointerId, [e.clientX, e.clientY]); if (fingers.size === 1) { turn -= (e.clientX - o[0]) * .006; tilt = Math.min(.65, Math.max(-.42, tilt + (e.clientY - o[1]) * .004)); } else { const [a, b] = [...fingers.values()], g = Math.hypot(a[0] - b[0], a[1] - b[1]); if (gap) zoom = Math.min(1.35, Math.max(.45, zoom * gap / g)); gap = g; } touched = true; });
for (const x of ['pointerup', 'pointercancel']) map.addEventListener(x, e => { fingers.delete(e.pointerId); gap = 0; });
tell('here');
