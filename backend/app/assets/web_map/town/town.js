// The toy town: real roads, water and houses of the place, drawn square by square near the one who brings the goods.
// Heights, colours, roofs and trees are ours; a house that the map does not have is never drawn.
import * as T from './three-lib.js';

export const SQUARE = 160; // metres
const WIDE = { motorway: 15, trunk: 12, primary: 10, secondary: 8.5, tertiary: 7.5, minor: 6, service: 4, track: 3.4, path: 2 };
const ORDER = ['path', 'track', 'service', 'minor', 'tertiary', 'secondary', 'primary', 'trunk', 'motorway'];
// What the ground is: its colour and how many trees stand on it (of 1).
const LAND = { '': ['#B3BE78', .2], homes: ['#CBC38F', .36], works: ['#D3C99F', .2], green: ['#98B95C', .55], wood: ['#86A94F', .95], farm: ['#BFC97F', .07], sand: ['#EBD9AA', .05], rock: ['#CDBF9F', .04] };
const LAND_OF = { residential: 'homes', suburb: 'homes', quarter: 'homes', neighbourhood: 'homes', commercial: 'works', retail: 'works', industrial: 'works', school: 'works', university: 'works', college: 'works', kindergarten: 'works', hospital: 'works', railway: 'works', bus_station: 'works', military: 'works', garages: 'works', quarry: 'rock', cemetery: 'green', pitch: 'green', playground: 'green', stadium: 'green', track: 'green', grass: 'green', wetland: 'green', wood: 'wood', farmland: 'farm', sand: 'sand', beach: 'sand', rock: 'rock' };
const WALLS = ['#FFF4DC', '#FBE6B8', '#DDEBD3', '#F8D9BF', '#FDF8EC', '#D5E6E4', '#F4E0E0'], TILES = ['#BC6A4A', '#B15E40', '#C67A56', '#A65339'], ROOFS = ['#DDD2B8', '#CFBEA3', '#E6DECB', '#CDB79F', '#D9C6B4'], AWNINGS = ['#D9653B', '#0E6A6F', '#E3A93A', '#5A9E8F', '#C24B4B'];
const TEAL = '#0E6A6F', SKY = '#F3E6C8';

const dice = seed => () => (seed = (seed * 16807) % 2147483647) / 2147483647;
const area = p => { let a = 0; for (let i = 0, j = p.length - 1; i < p.length; j = i++) a += p[j][0] * p[i][1] - p[i][0] * p[j][1]; return a / 2; };
const box = p => p.reduce((b, q) => [Math.min(b[0], q[0]), Math.min(b[1], q[1]), Math.max(b[2], q[0]), Math.max(b[3], q[1])], [1e9, 1e9, -1e9, -1e9]);

/** The smallest rectangle round an outline: {x, z, w, h, cos, sin, full: how much of it the outline fills}. */
function rectOf(p) {
  let best = null;
  for (let i = 0; i < p.length; i++) {
    const a = p[i], b = p[(i + 1) % p.length], L = Math.hypot(b[0] - a[0], b[1] - a[1]); if (L < .6) continue;
    const c = (b[0] - a[0]) / L, s = (b[1] - a[1]) / L; let u0 = 1e9, u1 = -1e9, v0 = 1e9, v1 = -1e9;
    for (const q of p) { const u = q[0] * c + q[1] * s, v = -q[0] * s + q[1] * c; u0 = Math.min(u0, u); u1 = Math.max(u1, u); v0 = Math.min(v0, v); v1 = Math.max(v1, v); }
    const A = (u1 - u0) * (v1 - v0); if (!best || A < best.A) { const u = (u0 + u1) / 2, v = (v0 + v1) / 2; best = { A, w: u1 - u0, h: v1 - v0, cos: c, sin: s, x: u * c - v * s, z: u * s + v * c }; }
  }
  if (best) best.full = Math.abs(area(p)) / best.A;
  return best;
}

/** Flat faces with their own colours, all in ONE mesh: a whole square of houses is drawn in one go. */
class Faces {
  constructor() { this.p = []; this.n = []; this.c = []; this.col = new T.Color(); }
  face(pts, colour) {
    const [a, b, c] = pts, ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2], vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2];
    let nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx; const L = Math.hypot(nx, ny, nz) || 1; nx /= L; ny /= L; nz /= L;
    const { r, g, b: bl } = this.col.set(colour);
    for (let i = 2; i < pts.length; i++) for (const q of [pts[0], pts[i - 1], pts[i]]) { this.p.push(q[0], q[1], q[2]); this.n.push(nx, ny, nz); this.c.push(r, g, bl); }
  }
  /** A box on the rectangle [m] (its middle and turn): from (u0, v0) to (u1, v1), y0 to y1; no bottom. */
  box(m, u0, v0, u1, v1, y0, y1, colour, top = colour) {
    const P = (u, v, y) => [m.x + u * m.cos - v * m.sin, y, m.z + u * m.sin + v * m.cos], A = [[u0, v0], [u0, v1], [u1, v1], [u1, v0]];
    for (let i = 0; i < 4; i++) { const a = A[i], b = A[(i + 1) % 4]; this.face([P(...a, y0), P(...b, y0), P(...b, y1), P(...a, y1)], colour); }
    if (top) this.face([P(u0, v0, y1), P(u0, v1, y1), P(u1, v1, y1), P(u1, v0, y1)], top);
  }
  mesh(mat) {
    if (!this.p.length) return null;
    const g = new T.BufferGeometry(); g.setAttribute('position', new T.BufferAttribute(new Float32Array(this.p), 3)); g.setAttribute('normal', new T.BufferAttribute(Int8Array.from(this.n, v => v * 127), 3, true)); g.setAttribute('color', new T.BufferAttribute(Uint8Array.from(this.c, v => v * 255), 3, true));
    return new T.Mesh(g, mat);
  }
}

/** All that the tiles hold, in metres round the shop, laid into squares. */
export class Land {
  constructor() { this.squares = new Map(); this.roads = []; this.houses = 0; }
  at(x, z) { const k = x + ',' + z; let s = this.squares.get(k); if (!s) this.squares.set(k, s = { houses: [], plots: [], built: 0, roads: [], water: [], greens: [], rails: [] }); return s; }
  each(b, rim, f) { for (let x = Math.floor((b[0] - rim) / SQUARE); x <= (b[2] + rim) / SQUARE; x++) for (let z = Math.floor((b[1] - rim) / SQUARE); z <= (b[3] + rim) / SQUARE; z++) f(this.at(x, z)); }
  add(tile, place, own) { // place: 0..1 of the tile -> metres; own: is this point the tile's (the rim belongs to the neighbour)
    const line = p => p.map(q => place(q[0], q[1]));
    for (const f of tile.landcover || []) this.ground(f, line);
    for (const f of tile.landuse || []) this.ground(f, line);
    for (const f of tile.park || []) if (f.kind === 3) this.ground({ ...f, tags: { class: 'grass' } }, line);
    for (const f of tile.water || []) if (f.kind === 3 && f.tags.class !== 'swimming_pool') { const w = { sea: f.tags.class === 'ocean', rings: f.parts.map(p => ({ raw: p, p: line(p) })) }; let b = [1e9, 1e9, -1e9, -1e9]; for (const r of w.rings) { const q = box(r.p); b = [Math.min(b[0], q[0]), Math.min(b[1], q[1]), Math.max(b[2], q[2]), Math.max(b[3], q[3])]; } w.own = own; this.each(b, 2, s => s.water.push(w)); }
    for (const f of tile.waterway || []) if (f.kind === 2 && f.tags.brunnel !== 'tunnel' && f.tags.class !== 'dam') for (const q of f.parts) { const p = line(q), w = { wide: { river: 16, canal: 9, stream: 4 }[f.tags.class] || 2.4, line: p }; this.each(box(p), w.wide, s => s.water.push(w)); }
    for (const f of tile.transportation || []) if (f.kind === 2) for (const q of f.parts) {
      const k = f.tags.class; if (k === 'rail') { const p = line(q); this.each(box(p), 3, s => s.rails.push(p)); continue; } if (!(k in WIDE)) continue;
      for (const part of inTile(q)) { const r = { k, over: f.tags.brunnel === 'bridge' || f.tags.brunnel === 'tunnel' ? f.tags.brunnel : '', one: +f.tags.oneway || 0, p: line(part) }; this.roads.push(r); if (r.over !== 'tunnel') this.each(box(r.p), WIDE[k], s => s.roads.push(r)); }
    }
    for (const f of tile.building || []) if (f.kind === 3) for (const q of f.parts) {
      const raw = q.length > 1 && q[0][0] === q[q.length - 1][0] && q[0][1] === q[q.length - 1][1] ? q.slice(0, -1) : q; if (raw.length < 3) continue;
      const c = raw.reduce((a, b) => [a[0] + b[0] / raw.length, a[1] + b[1] / raw.length], [0, 0]); if (!own(c)) continue;
      const p = line(raw), a = area(p); if (a < 9) continue; // a hole in a house, or a hut
      const [x, z] = place(...c), s = this.at(Math.floor(x / SQUARE), Math.floor(z / SQUARE)), high = +f.tags.render_height; s.houses.push({ p, a, high: high > 0 && high !== 5 ? high : 0 }); s.built += a; this.houses++; this.each(box(p), 3, q => q.plots.push(p)); // a big one stands on its neighbours' ground too
    }
  }
  ground(f, line) { const kind = LAND_OF[f.tags.subclass] || LAND_OF[f.tags.class]; if (f.kind !== 3 || !kind) return; const rings = f.parts.map(line); let b = [1e9, 1e9, -1e9, -1e9]; for (const r of rings) { const q = box(r); b = [Math.min(b[0], q[0]), Math.min(b[1], q[1]), Math.max(b[2], q[2]), Math.max(b[3], q[3])]; } const g = { kind, rings }; this.each(b, 1, s => s.greens.push(g)); }
  /** Built share of the ground round a square: a village, a town or a city street. */
  city(x, z) { let a = 0; for (let i = -1; i < 2; i++) for (let j = -1; j < 2; j++) a += this.squares.get(x + i + ',' + (z + j))?.built || 0; a /= 9 * SQUARE * SQUARE; return a > .21 ? 2 : a > .12 ? 1 : 0; }
}

/** The part of a line inside its own tile: the rim comes with the neighbour too. */
function inTile(p) {
  const out = []; let now = null;
  for (let i = 1; i < p.length; i++) {
    const a = p[i - 1], b = p[i], d = [b[0] - a[0], b[1] - a[1]]; let t0 = 0, t1 = 1;
    for (const e of [0, 1]) { if (!d[e]) { if (a[e] < 0 || a[e] > 1) t1 = -1; continue; } const u = (0 - a[e]) / d[e], v = (1 - a[e]) / d[e]; t0 = Math.max(t0, Math.min(u, v)); t1 = Math.min(t1, Math.max(u, v)); }
    if (t0 >= t1) { now = null; continue; }
    const at = t => [a[0] + t * d[0], a[1] + t * d[1]]; if (!now || t0 > 0) out.push(now = [at(t0)]); now.push(at(t1)); if (t1 < 1) now = null;
  }
  return out;
}

const flat = (c, o = 1, e = {}) => new T.MeshBasicMaterial({ color: c, transparent: true, opacity: o, side: T.DoubleSide, depthWrite: false, toneMapped: false, fog: false, ...e });

export class Town {
  constructor(canvas, low) {
    this.low = low; this.r = new T.WebGLRenderer({ canvas, antialias: !low, powerPreference: 'high-performance' });
    Object.assign(this.r, { toneMapping: T.ACESFilmicToneMapping, toneMappingExposure: 1.02 }); this.r.shadowMap.enabled = !low; this.r.shadowMap.type = T.PCFShadowMap; this.r.shadowMap.autoUpdate = false;
    const s = this.s = new T.Scene(); s.background = new T.Color(SKY); s.fog = new T.Fog(SKY, 300, 560); s.add(new T.HemisphereLight('#FFF6E0', '#A9B784', low ? 2.5 : 2.1));
    this.sun = new T.DirectionalLight('#FFE2B0', 3); this.sun.castShadow = !low; this.sun.shadow.mapSize.setScalar(2048); Object.assign(this.sun.shadow.camera, { left: -270, right: 270, top: 270, bottom: -270, near: 1, far: 620 }); Object.assign(this.sun.shadow, { bias: -.0008, normalBias: .35 }); s.add(this.sun, this.sun.target);
    this.cam = new T.PerspectiveCamera(34, 1, 4, 1400); this.land = new Land(); this.there = new Map(); this.far = low ? 230 : 320;
    this.mat = new T.MeshLambertMaterial({ vertexColors: true, side: T.DoubleSide }); this.plain = new T.MeshLambertMaterial({ color: '#fff' }); this.leaf = new T.MeshLambertMaterial({ color: '#fff', side: T.DoubleSide });
    this.px = low ? 256 : 512; this.grain = this.noise(); this.shapes(); this.bring();
  }

  noise() { // soft patches, the same at both ends, so that squares meet without a seam
    const c = document.createElement('canvas'), R = dice(11); c.width = c.height = 256; const g = c.getContext('2d');
    for (let i = 0; i < 170; i++) { const x = R() * 256, y = R() * 256, r = 8 + R() * 34, k = R() < .5 ? '255,246,205' : '92,122,52'; for (const X of [x - 256, x, x + 256]) for (const Y of [y - 256, y, y + 256]) { if (X < -r || X > 256 + r || Y < -r || Y > 256 + r) continue; const f = g.createRadialGradient(X, Y, 0, X, Y, r); f.addColorStop(0, `rgba(${k},.24)`); f.addColorStop(1, `rgba(${k},0)`); g.fillStyle = f; g.fillRect(X - r, Y - r, 2 * r, 2 * r); } }
    return c;
  }

  shapes() {
    this.blob = T.mergeGeometries([[0, 0, 0, 1], [.75, -.25, .2, .68], [-.6, -.2, .45, .7], [.1, -.3, -.75, .66], [-.1, .5, .1, .62]].map(([x, y, z, w]) => new T.IcosahedronGeometry(w, this.low ? 0 : 1).translate(x, y, z)));
    this.stem = new T.CylinderGeometry(.16, .24, 1, 5).translate(0, .5, 0);
    this.palmStem = new T.TubeGeometry(new T.CatmullRomCurve3([[0, 0], [.25, 2.6], [.9, 5.2], [1.5, 7]].map(p => new T.Vector3(...p, 0))), 4, .2, 5);
    this.palmTop = T.mergeGeometries([...Array(this.low ? 7 : 10)].map((_, i, all) => { const g = new T.PlaneGeometry(.95, 3.9, 2, 3).translate(0, 1.95, 0), p = g.attributes.position; for (let j = 0; j < p.count; j++) { const y = p.getY(j) / 3.9, x = p.getX(j) * (1 - .75 * y * y) * (y < .05 ? .3 : 1); p.setXYZ(j, x, Math.sin(y * 1.9) * 1.15 - y * y * 1.7 - Math.abs(x) * .45, y * 3.3); } g.computeVertexNormals(); return g.rotateY(i / all.length * 6.283 + (i % 2) * .2).translate(1.5, 7, 0); }));
  }

  bring() { // the one who brings it, larger than life so that he is seen, and a ring that shows through houses
    const b = this.bike = new T.Group(), dark = '#1E2626', bit = (g, c, x, y, z, rz = 0) => { const m = new T.Mesh(g, new T.MeshLambertMaterial({ color: c })); m.position.set(x, y, z); m.rotation.z = rz; b.add(m); };
    for (const x of [-.72, .72]) { bit(new T.CylinderGeometry(.32, .32, .16, 18).rotateX(Math.PI / 2), dark, x, .32, 0); bit(new T.CylinderGeometry(.15, .15, .18, 12).rotateX(Math.PI / 2), '#E8E2D2', x, .32, 0); }
    bit(new T.CapsuleGeometry(.24, .62, 5, 12).rotateZ(Math.PI / 2), TEAL, -.42, .68, 0); bit(new T.BoxGeometry(.75, .1, .36), TEAL, .18, .42, 0); bit(new T.CapsuleGeometry(.17, .62, 5, 10), TEAL, .66, .78, 0, .28); bit(new T.CapsuleGeometry(.13, .4, 5, 8).rotateZ(Math.PI / 2), dark, -.35, .95, 0); bit(new T.CylinderGeometry(.035, .035, .72, 6).rotateX(Math.PI / 2), dark, .55, 1.22, 0);
    bit(new T.CapsuleGeometry(.2, .46, 5, 12), '#12868A', -.12, 1.38, 0, -.12); bit(new T.SphereGeometry(.17, 14, 10), '#B97B50', 0, 1.86, 0); bit(new T.SphereGeometry(.215, 16, 12), TEAL, -.02, 1.93, 0);
    for (const z of [-.2, .2]) { bit(new T.CapsuleGeometry(.065, .5, 4, 8), '#12868A', .2, 1.4, z, -1.15); bit(new T.CapsuleGeometry(.09, .42, 4, 8), '#33414A', .12, .95, z * .8, 1.35); }
    bit(new T.BoxGeometry(.6, .56, .6), '#F4C04A', -.78, 1.28, 0); bit(new T.BoxGeometry(.62, .1, .62), TEAL, -.78, 1.58, 0); b.scale.setScalar(6);
    const ring = this.ring = new T.Group(); [[0, 9.5, '#fff', .4, true], [9.5, 11, TEAL, .9, false]].forEach(([a, c, k, o, deep], i) => { const m = new T.Mesh(new T.RingGeometry(a || .01, c, 48).rotateX(-Math.PI / 2), flat(k, o, { depthTest: deep })); m.position.y = .3; m.renderOrder = 6 + i; ring.add(m); });
    b.visible = ring.visible = false; this.s.add(b, ring);
  }

  size(w, h, dpr, up = 0) { this.r.setPixelRatio(dpr); this.r.setSize(w, h, false); this.cam.aspect = w / h; if (up) this.cam.setViewOffset(w, h, 0, up, w, h); else this.cam.clearViewOffset(); this.cam.updateProjectionMatrix(); }

  /** The way in gold; what he has already ridden is pale. */
  way(w) {
    for (const m of this.gold || []) { this.s.remove(m); m.geometry.dispose(); m.material.dispose(); } this.gold = []; this.w = w; if (!w) return;
    const ribbon = (wide, y) => { const n = w.p.length, pos = new Float32Array(n * 6), id = []; for (let i = 0; i < n; i++) { const a = w.p[Math.max(0, i - 1)], b = w.p[Math.min(n - 1, i + 1)], L = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1, x = -(b[1] - a[1]) / L * wide / 2, z = (b[0] - a[0]) / L * wide / 2; pos.set([w.p[i][0] + x, y, w.p[i][1] + z, w.p[i][0] - x, y, w.p[i][1] - z], i * 6); if (i) { const o = i * 2 - 2; id.push(o, o + 1, o + 2, o + 1, o + 3, o + 2); } } const g = new T.BufferGeometry(); g.setAttribute('position', new T.BufferAttribute(pos, 3)); g.setIndex(id); return g; };
    [[8, .1, '#FFF3C4', .75], [5.6, .14, '#E59A12', 1], [4.4, .18, '#FFC22E', 1], [5, .2, '#FFF7DF', .72]].forEach(([wide, y, c, o], i) => { const m = new T.Mesh(ribbon(wide, y), flat(c, o)); m.renderOrder = i + 1; m.frustumCulled = false; this.s.add(m); this.gold.push(m); }); const ghost = new T.Mesh(ribbon(3.4, .2), flat('#FFC22E', .38, { depthTest: false })); ghost.renderOrder = 5; ghost.frustumCulled = false; this.s.add(ghost); this.gold.push(ghost); this.ridden(0);
  }
  ridden(at) { if (!this.gold?.length) return; let i = 0; while (i < this.w.m.length - 1 && this.w.m[i + 1] <= at) i++; const all = this.w.m.length - 1; this.gold.forEach((m, n) => (n === 3 ? m.geometry.setDrawRange(0, i * 6) : n === 4 ? m.geometry.setDrawRange(Math.min(all, i + 7) * 6, Math.max(0, all - i - 7) * 6) : n ? m.geometry.setDrawRange(i * 6, (all - i) * 6) : 0)); }

  /** Draws the nearest squares that are missing ([many] at most) and lets go of the far ones. True = something new stands. */
  near(x, z, many = 1) {
    const want = [], R = this.far; for (let i = Math.floor((x - R) / SQUARE); i <= (x + R) / SQUARE; i++) for (let j = Math.floor((z - R) / SQUARE); j <= (z + R) / SQUARE; j++) { const d = Math.hypot((i + .5) * SQUARE - x, (j + .5) * SQUARE - z); if (d < R + SQUARE * .5) want.push([d, i, j]); }
    want.sort((a, b) => a[0] - b[0]); let made = 0, left = 0;
    for (const [, i, j] of want) { const k = i + ',' + j; if (this.there.has(k)) continue; if (made >= many) { left++; continue; } const g = this.square(i, j); this.there.set(k, { g, x: (i + .5) * SQUARE, z: (j + .5) * SQUARE }); this.s.add(g); made++; }
    for (const [k, o] of this.there) if (Math.hypot(o.x - x, o.z - z) > R + SQUARE * 1.6) { this.s.remove(o.g); o.g.traverse(m => { if (!m.isMesh) return; if (!m.isInstancedMesh) m.geometry.dispose(); else m.dispose(); if (m.userData.own) { m.material.map?.dispose(); m.material.dispose(); } }); this.there.delete(k); }
    const sx = Math.round(x / 40) * 40, sz = Math.round(z / 40) * 40; if (made || this.sun.target.position.x !== sx || this.sun.target.position.z !== sz) { this.sun.position.set(sx - 150, 215, sz + 150); this.sun.target.position.set(sx, 0, sz); this.sun.target.updateMatrixWorld(); this.r.shadowMap.needsUpdate = true; }
    this.left = left; return made > 0;
  }

  square(i, j) {
    const d = this.land.squares.get(i + ',' + j) || { houses: [], plots: [], roads: [], water: [], greens: [], rails: [] }, x0 = i * SQUARE, z0 = j * SQUARE, R = dice(Math.abs(i * 7919 + j * 104729) % 2147483000 + 1), pick = a => a[Math.floor(R() * a.length)], out = new T.Group(), N = this.px;
    const paper = (n, read) => { const c = document.createElement('canvas'); c.width = c.height = n; const g = c.getContext('2d', read ? { willReadFrequently: true } : undefined); g.setTransform(n / SQUARE, 0, 0, n / SQUARE, -x0 * n / SQUARE, -z0 * n / SQUARE); g.lineCap = g.lineJoin = 'round'; return [c, g]; };
    const rings = (g, list) => { g.beginPath(); for (const p of list) { p.forEach((q, n) => (n ? g.lineTo(q[0], q[1]) : g.moveTo(q[0], q[1]))); g.closePath(); } }, stroke = (g, p, w, c) => { g.beginPath(); p.forEach((q, n) => (n ? g.lineTo(q[0], q[1]) : g.moveTo(q[0], q[1]))); g.lineWidth = w; g.strokeStyle = c; g.stroke(); };
    const wet = g => { for (const w of d.water) if (w.line) stroke(g, w.line, w.wide, '#000'); else { rings(g, w.rings.map(r => r.p)); g.fillStyle = '#000'; g.fill('evenodd'); } };

    // the ground: what it is, water cut out, roads over it
    const [c, g] = paper(N), rank = ['homes', 'works', 'farm', 'rock', 'sand', 'green', 'wood'], greens = [...d.greens].sort((a, b) => rank.indexOf(a.kind) - rank.indexOf(b.kind)), roads = [...d.roads].sort((a, b) => ORDER.indexOf(a.k) - ORDER.indexOf(b.k));
    g.fillStyle = LAND[''][0]; g.fillRect(x0, z0, SQUARE, SQUARE);
    for (const q of greens) { rings(g, q.rings); g.fillStyle = LAND[q.kind][0]; g.fill('evenodd'); }
    for (const h of d.plots) { rings(g, [h]); g.strokeStyle = 'rgba(233,221,184,.55)'; g.lineWidth = 5; g.stroke(); } // swept ground round a house
    g.save(); g.setTransform(1, 0, 0, 1, 0, 0); g.scale(N / 256, N / 256); g.drawImage(this.grain, 0, 0); g.restore();
    if (d.water.length) { for (const w of d.water) if (!w.line) { rings(g, w.rings.map(r => r.p)); g.strokeStyle = w.sea ? '#EBD9AA' : '#D9CDA4'; g.lineWidth = w.sea ? 46 : 7; g.stroke(); } g.globalCompositeOperation = 'destination-out'; wet(g); g.globalCompositeOperation = 'source-over'; }
    for (const p of d.rails) { stroke(g, p, 4.5, '#B7AB90'); g.setLineDash([1, 1.4]); g.lineCap = 'butt'; stroke(g, p, 2.6, '#7C6A55'); g.setLineDash([]); g.lineCap = 'round'; stroke(g, p, 1.7, '#8D8674'); stroke(g, p, 1.2, '#B7AB90'); }
    for (const r of roads) stroke(g, r.p, WIDE[r.k] + 2.6, '#F2E7CB'); for (const r of roads) stroke(g, r.p, WIDE[r.k], r.k === 'path' || r.k === 'track' ? '#DCCB9E' : ORDER.indexOf(r.k) > 3 ? '#DDCFAE' : '#E6DAB9');
    for (const r of roads) if (ORDER.indexOf(r.k) > 4) { g.setLineDash([3, 4.5]); g.lineCap = 'butt'; stroke(g, r.p, .4, '#FFFBEC'); g.setLineDash([]); g.lineCap = 'round'; }
    const t = new T.CanvasTexture(c); t.colorSpace = T.SRGBColorSpace; t.anisotropy = this.low ? 2 : 8;
    const mine = (geo, mat) => { const m = new T.Mesh(geo, mat); m.userData.own = true; m.receiveShadow = true; out.add(m); return m; }, plane = y => new T.PlaneGeometry(SQUARE, SQUARE).rotateX(-Math.PI / 2).translate(x0 + SQUARE / 2, y, z0 + SQUARE / 2);
    mine(plane(0), new T.MeshLambertMaterial({ map: t, alphaTest: d.water.length ? .5 : 0 }));

    const F = new Faces();
    if (d.water.length) {
      const sea = d.water.some(w => w.sea), [wc, w2] = paper(256); w2.fillStyle = '#3397AB'; w2.fillRect(x0, z0, SQUARE, SQUARE);
      if (sea) for (const w of d.water) if (w.sea) for (const [L, o] of [[52, .1], [34, .12], [20, .16], [9, .5]]) { rings(w2, w.rings.map(r => r.p)); w2.strokeStyle = `rgba(226,246,238,${o})`; w2.lineWidth = L; w2.stroke(); }
      for (let n = 0; n < 70; n++) { const x = x0 + R() * SQUARE, z = z0 + R() * SQUARE; stroke(w2, [[x, z], [x + 4 + 8 * R(), z]], .5, `rgba(${R() < .5 ? '255,255,255' : '10,80,100'},${.1 + .14 * R()})`); }
      const wt = new T.CanvasTexture(wc); wt.colorSpace = T.SRGBColorSpace; mine(plane(sea ? -.3 : -1.7), new T.MeshLambertMaterial({ map: wt }));
      const [, w3] = paper(SQUARE, true); w3.clearRect(x0, z0, SQUARE, SQUARE); wet(w3); const wets = w3.getImageData(0, 0, SQUARE, SQUARE).data, isWet = (x, z) => wets[(Math.min(SQUARE - 1, Math.max(0, Math.floor(z - z0))) * SQUARE + Math.min(SQUARE - 1, Math.max(0, Math.floor(x - x0)))) * 4 + 3] > 127;
      const shore = (A, B) => { const L = Math.hypot(B[0] - A[0], B[1] - A[1]) || 1, x = (A[0] + B[0]) / 2, z = (A[1] + B[1]) / 2, nx = -(B[1] - A[1]) / L * 1.8, nz = (B[0] - A[0]) / L * 1.8; return isWet(x + nx, z + nz) !== isWet(x - nx, z - nz); }; // where two waters meet there is no wall
      const here = (a, b) => { const x = (a[0] + b[0]) / 2, z = (a[1] + b[1]) / 2; return x >= x0 && x < x0 + SQUARE && z >= z0 && z < z0 + SQUARE; };
      if (!sea) for (const w of d.water) { // a stone bank down to the water
        if (w.line) { for (let n = 1; n < w.line.length; n++) { const a = w.line[n - 1], b = w.line[n], L = Math.hypot(b[0] - a[0], b[1] - a[1]); if (L < .3) continue; const k = Math.ceil(L / 20), nx = -(b[1] - a[1]) / L * w.wide / 2, nz = (b[0] - a[0]) / L * w.wide / 2; for (let q = 0; q < k; q++) { const A = [a[0] + (b[0] - a[0]) * q / k, a[1] + (b[1] - a[1]) * q / k], B = [a[0] + (b[0] - a[0]) * (q + 1) / k, a[1] + (b[1] - a[1]) * (q + 1) / k]; if (here(A, B)) for (const s of [1, -1]) if (shore([A[0] + s * nx, A[1] + s * nz], [B[0] + s * nx, B[1] + s * nz])) F.face([[A[0] + s * nx, 0, A[1] + s * nz], [B[0] + s * nx, 0, B[1] + s * nz], [B[0] + s * nx, -2.4, B[1] + s * nz], [A[0] + s * nx, -2.4, A[1] + s * nz]], '#C9B998'); } } continue; }
        for (const r of w.rings) for (let n = 0; n < r.p.length; n++) { const m = (n + 1) % r.p.length, a = r.raw[n], b = r.raw[m], mid = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; if (!w.own(mid) || here(r.p[n], r.p[m]) === false && Math.hypot(r.p[m][0] - r.p[n][0], r.p[m][1] - r.p[n][1]) < 40) continue; const A = r.p[n], B = r.p[m], L = Math.hypot(B[0] - A[0], B[1] - A[1]), k = Math.max(1, Math.ceil(L / 20)); for (let q = 0; q < k; q++) { const P = [A[0] + (B[0] - A[0]) * q / k, A[1] + (B[1] - A[1]) * q / k], Q = [A[0] + (B[0] - A[0]) * (q + 1) / k, A[1] + (B[1] - A[1]) * (q + 1) / k]; if (here(P, Q) && shore(P, Q)) F.face([[P[0], .25, P[1]], [Q[0], .25, Q[1]], [Q[0], -2.4, Q[1]], [P[0], -2.4, P[1]]], '#C9B998'); } }
      }
      for (const r of roads) if (r.over === 'bridge') for (let n = 1; n < r.p.length; n++) { const a = r.p[n - 1], b = r.p[n], L = Math.hypot(b[0] - a[0], b[1] - a[1]), W = WIDE[r.k] / 2 + 1.1; if (L < .5 || !here(a, b)) continue; const m = { x: (a[0] + b[0]) / 2, z: (a[1] + b[1]) / 2, cos: (b[0] - a[0]) / L, sin: (b[1] - a[1]) / L }; for (const s of [1, -1]) F.box(m, -L / 2, s * W - .25, L / 2, s * W + .25, -1.1, 1.15, '#EFE3C8'); }
    }

    // houses: each where the map has it, in its own size
    const city = this.land.city(i, j), beside = (this.w?.p || []).filter(q => q[0] > x0 - 45 && q[0] < x0 + SQUARE + 45 && q[1] > z0 - 45 && q[1] < z0 + SQUARE + 45);
    for (const h of d.houses) { const m = (h.m ??= rectOf(h.p)); if (m) this.house(F, h, m, city, R, pick, beside.some(q => Math.hypot(q[0] - m.x, q[1] - m.z) < 24 + Math.min(m.w, m.h) / 2) ? 2 : city ? 5 : 4); } // low beside the way: the rider is never behind a house
    const solid = F.mesh(this.mat); if (solid) { solid.castShadow = solid.receiveShadow = true; out.add(solid); }

    // trees only where nothing stands
    const M = 80, [mc, m2] = paper(M, true), kinds = ['', ...rank], code = k => `rgb(${(kinds.indexOf(k) + 1) * 20},0,0)`; m2.fillStyle = code(''); m2.fillRect(x0, z0, SQUARE, SQUARE); for (const q of greens) { rings(m2, q.rings); m2.fillStyle = code(q.kind); m2.fill('evenodd'); }
    for (const w of d.water) if (!w.line) { rings(m2, w.rings.map(r => r.p)); m2.strokeStyle = '#000'; m2.lineWidth = w.sea ? 14 : 3; m2.stroke(); } wet(m2); for (const r of roads) stroke(m2, r.p, WIDE[r.k] + 6, '#000'); for (const p of d.rails) stroke(m2, p, 8, '#000'); for (const h of d.plots) { rings(m2, [h]); m2.fillStyle = m2.strokeStyle = '#000'; m2.lineWidth = 3.4; m2.fill(); m2.stroke(); }
    const look = m2.getImageData(0, 0, M, M).data, trees = [], gap = this.low ? 12.3 : 8; for (let a = 0; a < SQUARE / gap; a++) for (let b = 0; b < SQUARE / gap; b++) { const x = (a + R()) * gap, z = (b + R()) * gap, q = look[(Math.min(M - 1, Math.floor(z / 2)) * M + Math.min(M - 1, Math.floor(x / 2))) * 4], k = kinds[Math.round(q / 20) - 1], chance = R(), palm = R(); if (q > 10 && q % 20 === 0 && x < SQUARE && z < SQUARE && chance < (LAND[k]?.[1] || 0)) trees.push({ x: x0 + x, z: z0 + z, palm: palm < (k === 'sand' ? .9 : k === 'wood' ? .15 : .34), a: R() * 6.3, k: R() }); }
    const V = new T.Vector3(), Q = new T.Quaternion(), S = new T.Vector3(), M4 = new T.Matrix4(), col = new T.Color(), Y = new T.Vector3(0, 1, 0), put = (geo, cs, list, f, mat = this.plain) => { if (!list.length) return; const m = new T.InstancedMesh(geo, mat, list.length); list.forEach((t, n) => { f(t); m.setMatrixAt(n, M4.compose(V, Q, S)); m.setColorAt(n, col.set(cs[Math.floor(t.k * 97) % cs.length])); }); m.castShadow = true; m.receiveShadow = !this.low; out.add(m); };
    const round = trees.filter(t => !t.palm), palms = trees.filter(t => t.palm); round.forEach(t => (t.s = 1.5 + 1.5 * t.k)); palms.forEach(t => (t.s = .85 + .45 * t.k));
    put(this.blob, ['#5B8F3A', '#4C7F34', '#6FA045', '#7DAE4E', '#3F7331'], round, t => { V.set(t.x, t.s * 1.35 + .9, t.z); Q.setFromAxisAngle(Y, t.a); S.setScalar(t.s); });
    put(this.stem, ['#7A5A3A'], round, t => { V.set(t.x, 0, t.z); Q.identity(); S.set(1, t.s * 1.2 + .6, 1); });
    const stand = t => { V.set(t.x, 0, t.z); Q.setFromAxisAngle(Y, t.a); S.setScalar(t.s); }; put(this.palmStem, ['#9A7B54', '#8C6E49'], palms, stand); put(this.palmTop, ['#5F8F3C', '#6E9E45', '#4F8236'], palms, stand, this.leaf);
    return out;
  }

  house(F, h, m, city, R, pick, most) {
    const { w, h: dp } = m, lo = Math.min(w, dp), a = h.a, whole = m.full > .84, wall = pick(WALLS), hip = !h.high && whole && a < (city ? 110 : 190) && lo > (city ? 4 : 3.2) && lo < 16 && R() < [.78, .2, .12][city];
    const floors = h.high ? Math.max(1, Math.min(most, Math.round(h.high / 3.05))) : hip ? 1 : city ? Math.max(1, Math.min(most, Math.round((a > 900 ? 5 : a > 380 ? 4 : a > 130 ? 3 : 2) + 2 * R() - 1))) : a > 190 || R() < .3 ? 2 : 1, t = floors * 3.05 + .4;
    const P = (u, v, y) => [m.x + u * m.cos - v * m.sin, y, m.z + u * m.sin + v * m.cos];
    if (whole) {
      F.box(m, -w / 2, -dp / 2, w / 2, dp / 2, 0, t, wall, null);
      if (hip) {
        const W = w / 2 + .55, H = dp / 2 + .55, y = t - .05, up = y + lo * .34 + .3, L = w > dp, rl = L ? Math.max(.3, W - H * .85) : .01, rz = L ? .01 : Math.max(.3, H - W * .85), c = pick(TILES), A = P(-W, -H, y), B = P(W, -H, y), C = P(W, H, y), D = P(-W, H, y);
        if (L) { const p = P(-rl, 0, up), q = P(rl, 0, up); F.face([A, p, q, B], c); F.face([C, q, p, D], c); F.face([B, q, C], c); F.face([D, p, A], c); } else { const p = P(0, -rz, up), q = P(0, rz, up); F.face([B, p, q, C], c); F.face([D, q, p, A], c); F.face([A, p, B], c); F.face([C, q, D], c); }
      } else {
        F.box(m, -w / 2, -dp / 2, w / 2, dp / 2, t, t + .8, wall, null); const rf = pick(ROOFS); F.face([P(-w / 2, -dp / 2, t + .08), P(-w / 2, dp / 2, t + .08), P(w / 2, dp / 2, t + .08), P(w / 2, -dp / 2, t + .08)], rf);
        for (const s of [1, -1]) { F.box(m, -w / 2, s > 0 ? dp / 2 - .3 : -dp / 2, w / 2, s > 0 ? dp / 2 : -dp / 2 + .3, t, t + .8, wall); F.box(m, s > 0 ? w / 2 - .3 : -w / 2, -dp / 2, s > 0 ? w / 2 : -w / 2 + .3, dp / 2, t, t + .8, wall); }
        if (R() < .45 && lo > 4) F.box(m, w / 2 - 2.1, -dp / 2 + .6, w / 2 - .7, -dp / 2 + 2, t, t + 1.5, '#22302F'); // the water tank
        if (a > 60 && lo > 6) { const u = (R() - .5) * (w - 5), v = (R() - .5) * (dp - 5); F.box(m, u - 1.3, v - 1.5, u + 1.3, v + 1.5, t, t + 2.1, pick(['#D98C5F', '#E3C07A', '#9CC3B4']), '#8FA7AE'); }
        if (R() < .5 && w > 4) for (const s of [1, -1]) { const c = pick(AWNINGS), e = dp / 2; F.face([P(-w * .4, s * e, 3), P(w * .4, s * e, 3), P(w * .4, s * (e + 1.3), 2.55), P(-w * .4, s * (e + 1.3), 2.55)], c); } // a shop's sunshade
      }
      for (const ax of [0, 1]) for (const s of [1, -1]) { const len = ax ? dp : w, off = (ax ? w : dp) / 2 + .06, n = Math.min(this.low ? 5 : 14, Math.floor(len / 2.7)), C = (q, y) => (ax ? P(s * off, q, y) : P(q, s * off, y)); for (let f = 0; f < Math.min(floors, this.low ? 3 : 5); f++) for (let k = 0; k < n; k++) { const q = -len / 2 + (k + .5) * len / n, door = !f && k === n >> 1, W = door ? .5 : .45, y0 = door ? 0 : f * 3.05 + 1.28, y1 = door ? 2 : y0 + .95; F.face([C(q - W, y0), C(q + W, y0), C(q + W, y1), C(q - W, y1)], door ? '#7A4A25' : '#3E6F78'); } }
    } else {
      const p = h.p, n = p.length; for (let k = 0; k < n; k++) { const A = p[k], B = p[(k + 1) % n], L = Math.hypot(B[0] - A[0], B[1] - A[1]); if (L < .2) continue; F.face([[A[0], 0, A[1]], [B[0], 0, B[1]], [B[0], t + .7, B[1]], [A[0], t + .7, A[1]]], wall); const nx = (B[1] - A[1]) / L * .06, nz = -(B[0] - A[0]) / L * .06, c = Math.min(14, Math.floor(L / 2.9)); for (let f = 0; f < Math.min(floors, this.low ? 2 : 5); f++) for (let q = 0; q < c; q++) { const u = (q + .5) / c, D = .45 / L, y = f * 3.05 + 1.28, at = (v, yy) => [A[0] + (B[0] - A[0]) * v + nx, yy, A[1] + (B[1] - A[1]) * v + nz]; F.face([at(u - D, y), at(u + D, y), at(u + D, y + .95), at(u - D, y + .95)], '#3E6F78'); } }
      const c = pick(ROOFS); for (const [x, y, z] of T.ShapeUtils.triangulateShape(p.map(q => new T.Vector2(q[0], q[1])), [])) F.face([[p[x][0], t, p[x][1]], [p[y][0], t, p[y][1]], [p[z][0], t, p[z][1]]], c);
    }
  }
}
