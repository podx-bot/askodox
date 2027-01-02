// Reads a vector tile (Mapbox Vector Tile 2) without a library: only the layers that are asked for.
// {layer: [{kind: 1 point | 2 line | 3 area, tags: {..}, parts: [[[x, y], ..], ..]}]}, x and y = 0 .. 1 of the tile (a little outside too: its rim).

class Bytes {
  constructor(u8, at = 0, end = u8.length) { this.b = u8; this.p = at; this.end = end; }
  more() { return this.p < this.end; }
  n() { let r = 0, m = 1, x; do { x = this.b[this.p++]; r += (x & 127) * m; m *= 128; } while (x > 127); return r; }
  part() { const size = this.n(), at = this.p; this.p += size; return new Bytes(this.b, at, at + size); }
  skip(wire) { if (wire === 0) this.n(); else if (wire === 1) this.p += 8; else if (wire === 2) { const size = this.n(); this.p += size; } else if (wire === 5) this.p += 4; else throw new Error('tile'); }
  text() { const s = new TextDecoder().decode(this.b.subarray(this.p, this.end)); this.p = this.end; return s; }
}

const back = n => (n % 2 ? -(n + 1) / 2 : n / 2);

function value(b) {
  let out = '';
  while (b.more()) {
    const t = b.n(), f = t >> 3, wire = t & 7;
    if (f === 1) out = b.part().text();
    else if (f === 2) { out = new DataView(b.b.buffer, b.b.byteOffset + b.p, 4).getFloat32(0, true); b.p += 4; }
    else if (f === 3) { out = new DataView(b.b.buffer, b.b.byteOffset + b.p, 8).getFloat64(0, true); b.p += 8; }
    else if (f === 4 || f === 5) out = b.n() | 0;
    else if (f === 6) out = back(b.n());
    else if (f === 7) out = !!b.n();
    else b.skip(wire);
  }
  return out;
}

function shape(b, kind, size) {
  const parts = []; let now = null, x = 0, y = 0;
  while (b.more()) {
    const c = b.n(), what = c & 7, times = Math.floor(c / 8);
    if (what === 7) continue; // an area closes by itself
    for (let i = 0; i < times; i++) {
      x += back(b.n()); y += back(b.n());
      if (what === 1) { if (kind === 1 && now) now.push([x / size, y / size]); else parts.push(now = [[x / size, y / size]]); } else now.push([x / size, y / size]);
    }
  }
  return parts;
}

export function readTile(buffer, want) {
  const all = new Bytes(new Uint8Array(buffer)), out = {};
  while (all.more()) {
    const t = all.n(); if (t >> 3 !== 3) { all.skip(t & 7); continue; }
    const layer = all.part(), keys = [], values = [], rows = []; let name = '', size = 4096;
    while (layer.more()) {
      const q = layer.n(), f = q >> 3;
      if (f === 1) name = layer.part().text(); else if (f === 2) rows.push(layer.part()); else if (f === 3) keys.push(layer.part().text());
      else if (f === 4) values.push(layer.part()); else if (f === 5) size = layer.n(); else layer.skip(q & 7);
    }
    if (!want.includes(name)) continue;
    const words = values.map(value);
    out[name] = rows.map(r => {
      const o = { kind: 0, tags: {}, parts: [] }; let geo = null;
      while (r.more()) {
        const q = r.n(), f = q >> 3;
        if (f === 2) { const p = r.part(); while (p.more()) { const k = keys[p.n()]; o.tags[k] = words[p.n()]; } }
        else if (f === 3) o.kind = r.n(); else if (f === 4) geo = r.part(); else r.skip(q & 7);
      }
      if (geo) o.parts = shape(geo, o.kind, size);
      return o;
    });
  }
  return out;
}
