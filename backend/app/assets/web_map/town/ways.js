// The quickest way on the real roads, found on the phone itself: no service is asked, nothing is paid.
// A road = {k: kind of road, over: 'bridge' | 'tunnel' | '', one: 1 | -1 | 0, p: [[x, z], ..]} in metres.

// How fast a two-wheeler gets on in a town, km/h, by kind of road (a guess; the rider's own pace corrects it while he rides).
export const PACE = { motorway: 45, trunk: 38, primary: 30, secondary: 27, tertiary: 24, minor: 18, service: 12, track: 12, path: 8 };
const BIG = new Set(['motorway', 'trunk', 'primary', 'secondary']), TOUCH = 1.6, SAME = 1.2, AT_A_CROSSING = 2; // metres, metres, seconds
const kindOf = k => (k in PACE ? k : '');

/** Where the lines meet is found by geometry: a straight road loses its crossing points in the tile. A bridge does not meet the road below. */
export function roadNet(roads, box) {
  const S = [], inside = (a, b) => Math.max(a[0], b[0]) > box[0] && Math.min(a[0], b[0]) < box[2] && Math.max(a[1], b[1]) > box[1] && Math.min(a[1], b[1]) < box[3];
  roads.forEach((r, n) => { if (kindOf(r.k)) for (let i = 1; i < r.p.length; i++) { const a = r.p[i - 1], b = r.p[i], m = Math.hypot(b[0] - a[0], b[1] - a[1]); if (m > .05 && inside(a, b)) S.push({ a, b, m, r, n, i, cut: [] }); } });

  const points = [], near = new Map(), key = (x, z) => x * 73856093 ^ z * 19349663;
  const node = (x, z) => {
    const X = Math.floor(x / 2), Z = Math.floor(z / 2);
    for (let i = -1; i < 2; i++) for (let j = -1; j < 2; j++) for (const n of near.get(key(X + i, Z + j)) || []) if (Math.hypot(points[n][0] - x, points[n][1] - z) < SAME) return n;
    const k = key(X, Z); if (!near.has(k)) near.set(k, []); near.get(k).push(points.length); points.push([x, z]); return points.length - 1;
  };
  for (const s of S) s.cut.push([0, node(...s.a)], [1, node(...s.b)]);

  const C = 40, cells = new Map(), seen = new Set();
  S.forEach((s, n) => { for (let x = Math.floor((Math.min(s.a[0], s.b[0]) - 2) / C); x <= (Math.max(s.a[0], s.b[0]) + 2) / C; x++) for (let z = Math.floor((Math.min(s.a[1], s.b[1]) - 2) / C); z <= (Math.max(s.a[1], s.b[1]) + 2) / C; z++) { const k = x + ',' + z; if (!cells.has(k)) cells.set(k, []); cells.get(k).push(n); } });
  const on = (p, s) => { const dx = s.b[0] - s.a[0], dz = s.b[1] - s.a[1], t = Math.max(0, Math.min(1, ((p[0] - s.a[0]) * dx + (p[1] - s.a[1]) * dz) / (s.m * s.m))); return [t, Math.hypot(p[0] - s.a[0] - t * dx, p[1] - s.a[1] - t * dz)]; };
  for (const list of cells.values()) for (let i = 0; i < list.length; i++) for (let j = i + 1; j < list.length; j++) {
    const s = S[list[i]], o = S[list[j]], id = list[i] * S.length + list[j]; if (s.n === o.n && Math.abs(s.i - o.i) < 2 || seen.has(id)) continue; seen.add(id);
    const level = s.r.over === o.r.over;
    for (const [p, q] of [[s, o], [o, s]]) for (const e of [0, 1]) { // an end that touches the other road
      if (!level && !(p.i === (e ? p.r.p.length - 1 : 1))) continue; // a bridge meets a road only with its own ends
      const at = e ? p.b : p.a, [t, d] = on(at, q); if (d < TOUCH) q.cut.push([t, p.cut[e][1]]);
    }
    if (!level) continue;
    const ax = s.b[0] - s.a[0], az = s.b[1] - s.a[1], bx = o.b[0] - o.a[0], bz = o.b[1] - o.a[1], D = ax * bz - az * bx; if (Math.abs(D) < 1e-6) continue;
    const t = ((o.a[0] - s.a[0]) * bz - (o.a[1] - s.a[1]) * bx) / D, u = ((o.a[0] - s.a[0]) * az - (o.a[1] - s.a[1]) * ax) / D;
    if (t > 0 && t < 1 && u > 0 && u < 1) { const n = node(s.a[0] + t * ax, s.a[1] + t * az); s.cut.push([t, n]); o.cut.push([u, n]); }
  }
  const go = points.map(() => []);
  for (const s of S) {
    s.cut.sort((p, q) => p[0] - q[0]); const v = PACE[kindOf(s.r.k)] / 3.6, one = BIG.has(s.r.k) ? s.r.one : 0;
    for (let i = 1; i < s.cut.length; i++) { const [t, n] = s.cut[i - 1], [u, m] = s.cut[i]; if (n === m) continue; const sec = Math.hypot(points[n][0] - points[m][0], points[n][1] - points[m][1]) / v; go[n].push([m, sec, one < 0]); go[m].push([n, sec, one > 0]); }
  }
  const part = new Int32Array(points.length).fill(-1); // roads that hang together: a piece that leads nowhere is no start
  for (let n = 0; n < points.length; n++) if (part[n] < 0) { const wait = [n]; part[n] = n; while (wait.length) for (const [m] of go[wait.pop()]) if (part[m] < 0) { part[m] = n; wait.push(m); } }
  return { S, points, go, on, part };
}

/** The nearest road of every piece of the net within [far] metres. */
function nearest(net, p, far) {
  const best = new Map();
  for (const s of net.S) {
    if (Math.min(s.a[0], s.b[0]) - far > p[0] || Math.max(s.a[0], s.b[0]) + far < p[0] || Math.min(s.a[1], s.b[1]) - far > p[1] || Math.max(s.a[1], s.b[1]) + far < p[1]) continue;
    const [t, d] = net.on(p, s), k = net.part[s.cut[0][1]];
    if (d < far && d < (best.get(k)?.d ?? 1e9)) best.set(k, { s, t, d, at: [s.a[0] + t * (s.b[0] - s.a[0]), s.a[1] + t * (s.b[1] - s.a[1])] });
  }
  return best;
}

/** {p: [[x, z], ..], sec: seconds from the start at each point, m: metres at each} or null. One-way streets count first; when that leads nowhere they don't. */
export function quickest(net, from, to, far = 300) {
  const starts = nearest(net, from, far), ends = nearest(net, to, far); let A = null, B = null;
  for (const [k, a] of starts) { const b = ends.get(k); if (b && (!A || a.d + b.d < A.d + B.d)) { A = a; B = b; } }
  if (!A) return null;
  return search(net, A, B, true) || search(net, A, B, false);
}

function search(net, A, B, rules) {
  const speed = s => PACE[kindOf(s.r.k)] / 3.6, one = s => (rules && BIG.has(s.r.k) ? s.r.one : 0), N = net.points.length, START = N, END = N + 1;
  const sides = e => { const c = e.s.cut; let i = 1; while (i < c.length - 1 && c[i][0] < e.t) i++; return [c[i - 1], c[i]]; };
  const first = new Map(), last = new Map(), put = (m, n, v) => m.set(n, Math.min(v, m.get(n) ?? 1e9));
  for (const [i, c] of sides(A).entries()) if (!(one(A.s) > 0 && !i) && !(one(A.s) < 0 && i)) put(first, c[1], Math.abs(c[0] - A.t) * A.s.m / speed(A.s));
  for (const [i, c] of sides(B).entries()) if (!(one(B.s) > 0 && i) && !(one(B.s) < 0 && !i)) put(last, c[1], Math.abs(c[0] - B.t) * B.s.m / speed(B.s));
  const cost = new Float64Array(N + 2).fill(1e12), came = new Int32Array(N + 2).fill(-1), heap = [[0, START]]; cost[START] = 0;
  const push = e => { let i = heap.push(e) - 1; while (i) { const u = (i - 1) >> 1; if (heap[u][0] <= heap[i][0]) break; [heap[u], heap[i]] = [heap[i], heap[u]]; i = u; } };
  const pop = () => { const top = heap[0], end = heap.pop(); if (heap.length) { heap[0] = end; for (let i = 0; ;) { let c = 2 * i + 1; if (c >= heap.length) break; if (c + 1 < heap.length && heap[c + 1][0] < heap[c][0]) c++; if (heap[i][0] <= heap[c][0]) break; [heap[i], heap[c]] = [heap[c], heap[i]]; i = c; } } return top; };
  const reach = (n, v, from) => { if (v < cost[n]) { cost[n] = v; came[n] = from; push([v, n]); } };
  const same = A.s === B.s && sides(A)[0] === sides(B)[0] && !(one(A.s) > 0 && B.t < A.t) && !(one(A.s) < 0 && B.t > A.t); if (same) reach(END, Math.abs(A.t - B.t) * A.s.m / speed(A.s), START);
  for (const [n, v] of first) reach(n, v, START);
  while (heap.length) {
    const [v, n] = pop(); if (v > cost[n]) continue; if (n === END) break;
    if (last.has(n)) reach(END, v + last.get(n), n);
    if (n < N) { const wait = net.go[n].length > 2 ? AT_A_CROSSING : 0; for (const [m, sec, no] of net.go[n]) if (!(rules && no)) reach(m, v + sec + wait, n); }
  }
  if (cost[END] > 1e11) return null;
  const line = []; for (let n = END; n !== -1; n = came[n]) line.unshift(n === START ? [A.at, 0] : n === END ? [B.at, cost[n]] : [net.points[n], cost[n]]);
  const p = [], sec = [], m = []; for (const [q, t] of line) { const e = p[p.length - 1]; if (e && Math.hypot(e[0] - q[0], e[1] - q[1]) < .3) { sec[sec.length - 1] = t; continue; } m.push(e ? m[m.length - 1] + Math.hypot(e[0] - q[0], e[1] - q[1]) : 0); p.push(q); sec.push(t); }
  return p.length > 1 ? { p, sec, m } : null;
}

/** Where on the way a point is: metres from its start, and how far beside it. [last] = where he was: on a way that meets itself the near part counts. */
export function along(way, q, last = null) {
  let best = { at: 0, off: 1e9, score: 1e9 };
  for (let i = 1; i < way.p.length; i++) { const a = way.p[i - 1], b = way.p[i], dx = b[0] - a[0], dz = b[1] - a[1], L = dx * dx + dz * dz, t = L ? Math.max(0, Math.min(1, ((q[0] - a[0]) * dx + (q[1] - a[1]) * dz) / L)) : 0, off = Math.hypot(q[0] - a[0] - t * dx, q[1] - a[1] - t * dz), at = way.m[i - 1] + t * (way.m[i] - way.m[i - 1]), score = off + (last === null ? 0 : Math.abs(at - last) * .04); if (score < best.score) best = { at, off, score }; }
  return best;
}

export const whole = way => way.m[way.m.length - 1];
function find(way, at) { let lo = 1, hi = way.m.length - 1; while (lo < hi) { const mid = (lo + hi) >> 1; if (way.m[mid] < at) lo = mid + 1; else hi = mid; } return [lo, Math.max(0, Math.min(1, (at - way.m[lo - 1]) / (way.m[lo] - way.m[lo - 1] || 1)))]; }
export function secondsAt(way, at) { const [i, t] = find(way, at); return way.sec[i - 1] + t * (way.sec[i] - way.sec[i - 1]); }
export function pointAt(way, at) { const [i, t] = find(way, at), a = way.p[i - 1], b = way.p[i]; return [a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]; }

/** The corners made round (at most 5 m before and after), then a point every [step] metres; the metres stay the way's own. */
export function smooth(way, step = 4) {
  const q = [[...way.p[0], 0]];
  for (let i = 1; i < way.p.length - 1; i++) {
    const a = way.p[i - 1], b = way.p[i], c = way.p[i + 1], A = way.m[i] - way.m[i - 1], C = way.m[i + 1] - way.m[i], r = Math.min(5, A / 2, C / 2);
    const s = [b[0] + (a[0] - b[0]) * r / A, b[1] + (a[1] - b[1]) * r / A], e = [b[0] + (c[0] - b[0]) * r / C, b[1] + (c[1] - b[1]) * r / C];
    for (let k = 0; k <= 4; k++) { const t = k / 4, u = 1 - t; q.push([u * u * s[0] + 2 * u * t * b[0] + t * t * e[0], u * u * s[1] + 2 * u * t * b[1] + t * t * e[1], way.m[i] - r + 2 * r * t]); }
  }
  q.push([...way.p[way.p.length - 1], whole(way)]);
  const p = [], m = [], sec = [];
  for (let i = 0; i < q.length; i++) { if (i) { const a = q[i - 1], b = q[i], n = Math.floor((b[2] - a[2]) / step); for (let k = 1; k < n; k++) { const t = k / n; p.push([a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])]); m.push(a[2] + t * (b[2] - a[2])); } } const e = m.length ? m[m.length - 1] : -1; if (q[i][2] - e > .2) { p.push([q[i][0], q[i][1]]); m.push(q[i][2]); } }
  for (const at of m) sec.push(secondsAt(way, at));
  return { p, m, sec };
}

/** How much slower (or faster) than the guess this rider really is: the last minutes weigh more the longer we have seen him. A short halt is no slow rider. */
export class RealPace {
  constructor() { this.seen = []; this.was = 1.15; }
  note(now, sec) { const e = this.seen[this.seen.length - 1]; if (e && now <= e[0]) return; if (e && (sec < e[1] - 20 || now - e[0] > 180)) this.forget(); this.seen.push([now, sec]); while (this.seen.length > 2 && now - this.seen[0][0] > 300) this.seen.shift(); }
  forget() { this.was = this.factor; this.seen = []; }
  get factor() { const a = this.seen[0], b = this.seen[this.seen.length - 1]; if (!a || b[0] - a[0] < 40) return this.was; const real = Math.max(.6, Math.min(1.8, (b[0] - a[0]) / Math.max(1, b[1] - a[1]))), w = Math.min(.7, (b[0] - a[0]) / 300); return this.was * (1 - w) + real * w; }
}
