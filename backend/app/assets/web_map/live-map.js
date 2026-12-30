// The live map on a link page (services/live_map.py). It asks our server where the parcel or the ride is; the map picture
// comes from OpenFreeMap. When the map cannot be drawn the page goes on without it.
(function () {
  'use strict';
  var box = document.getElementById('live');
  if (!box) return;
  var d = box.dataset, lib = d.lib, shown = null, me = null, mover = null, map = null, gl = null;
  var note = document.getElementById('live-note'), other = document.getElementById('live-other'), mins = document.getElementById('mins');

  function ends(p) { return [p.lng, p.lat]; }
  function mark(sign, words) {
    var el = document.createElement('div');
    el.textContent = sign;
    el.setAttribute('role', 'img');
    el.setAttribute('aria-label', words);
    el.style.fontSize = '30px';
    el.style.lineHeight = '1';
    return el;
  }
  function fit() {
    var all = [shown, me, d.shopLat ? { lat: +d.shopLat, lng: +d.shopLng } : null].filter(Boolean), b = new gl.LngLatBounds();
    all.forEach(function (p) { b.extend(ends(p)); });
    map.fitBounds(b, { padding: 48, maxZoom: 15.5, duration: 600 });
  }
  function go(to) {
    var from = shown, began = performance.now();
    shown = to;
    if (!mover) return;
    (function step(now) {
      if (shown !== to) return;
      var t = Math.min(1, Math.max(0, (now - began) / 2000));
      mover.setLngLat([from.lng + (to.lng - from.lng) * t, from.lat + (to.lat - from.lat) * t]);
      if (t < 1) return requestAnimationFrame(step);
      if (!map.getBounds().contains(ends(to))) map.easeTo({ center: ends(to) });
    })(began);
  }
  function old(yes) {
    note.textContent = yes ? d.old : d.now;
    if (mover) mover.getElement().style.opacity = yes ? '0.45' : '1';
  }
  function told(a) {
    if (a.v !== d.v) return location.replace(d.home); // a step was taken: the page itself says it
    if (mins && a.minutes) mins.textContent = a.minutes;
    if (a.at) { if (a.at.lat !== shown.lat || a.at.lng !== shown.lng) go(a.at); if (other) other.href = 'https://www.google.com/maps?q=' + a.at.lat + ',' + a.at.lng; }
    old(!a.at || a.old);
  }
  function ask() {
    if (document.hidden) return;
    fetch(d.url, { cache: 'no-store' }).then(function (r) {
      if (r.status === 404) return location.replace(d.home);
      if (r.ok) return r.json().then(told);
    }).catch(function () {});
  }
  function without() { // no map on this phone, or its pictures did not come: the link to a map stays
    box.hidden = note.hidden = true;
    var here = document.getElementById('live-me');
    if (here) here.hidden = true;
    if (map) { try { map.remove(); } catch (_) {} }
    map = mover = null;
  }

  shown = { lat: +d.lat, lng: +d.lng };
  old(d.isOld === '1');
  setInterval(ask, 12000);
  document.addEventListener('visibilitychange', ask);

  var late = setTimeout(without, 20000);
  Promise.all([import(lib + 'maplibre-gl.mjs'), fetch(d.style).then(function (r) { if (!r.ok) throw r.status; return r.json(); })]).then(function (got) {
    gl = got[0];
    gl.setWorkerUrl(lib + 'maplibre-gl-worker.mjs');
    var style = got[1];
    // Country and state lines are not ours to draw: the map is a town's streets.
    style.layers = style.layers.filter(function (l) { return l['source-layer'] !== 'boundary'; });
    map = new gl.Map({
      container: box, style: style, center: ends(shown), zoom: 14, minZoom: 9, cooperativeGestures: d.whole !== '1', attributionControl: { compact: false },
      locale: { 'CooperativeGesturesHandler.MobileHelpText': d.fingers, 'CooperativeGesturesHandler.WindowsHelpText': d.fingers, 'CooperativeGesturesHandler.MacHelpText': d.fingers }
    });
    map.addControl(new gl.NavigationControl({ showCompass: false }), 'top-right');
    map.once('load', function () { clearTimeout(late); box.dataset.ready = '1'; });
    mover = new gl.Marker({ element: mark(d.sign, d.now) }).setLngLat(ends(shown)).addTo(map);
    if (d.shopLat) new gl.Marker({ element: mark('🏪', d.shop) }).setLngLat([+d.shopLng, +d.shopLat]).addTo(map);
    old(d.isOld === '1');
    fit();
    var here = document.getElementById('live-me');
    if (here && navigator.geolocation) {
      here.hidden = false;
      here.addEventListener('click', function () { // stays on this phone: never sent
        navigator.geolocation.getCurrentPosition(function (p) {
          if (!map) return;
          var first = !me;
          me = { lat: p.coords.latitude, lng: p.coords.longitude };
          if (first) new gl.Marker({ element: mark('🏠', d.me) }).setLngLat(ends(me)).addTo(map);
          here.hidden = true;
          fit();
        }, function () { here.textContent = d.no; }, { enableHighAccuracy: true, timeout: 15000 });
      });
    }
  }).catch(function () { clearTimeout(late); without(); });
})();
