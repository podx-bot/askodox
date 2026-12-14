/* ASKODOX print desk (design docs/designs/qr-print section 15.8). Same-origin only, no outside script.
 * Pairing: POST /print/api/start -> code shown big -> GET /print/api/me every 3 s -> "asked" = "is this your shop?"
 * yes / no -> paired. Jobs: GET /print/api/jobs?wait=25 (live wait). Print = claim -> file.pdf as a blob into an
 * off-screen 1 px iframe -> print(). Auto print ONLY when the server says auto_ok (money confirmed by the payment
 * company); everything else waits for the tap. */
(function () {
  'use strict';

  var S = { since: -1, boot: '', polling: null, running: false, auto: {}, busy: {}, jobs: [] };

  function $(id) { return document.getElementById(id); }

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) { n.className = cls; }
    if (text !== undefined && text !== null) { n.textContent = String(text); }
    return n;
  }

  function two(te, en) {
    var span = el('span', null, te + ' ');
    span.appendChild(el('small', null, en));
    return span;
  }

  function show(id) {
    ['loading', 'off', 'pair', 'asked', 'jobs'].forEach(function (s) { $(s).hidden = s !== id; });
  }

  var msgTimer = null;
  function say(text) {
    var m = $('msg');
    m.textContent = text;
    m.hidden = false;
    clearTimeout(msgTimer);
    msgTimer = setTimeout(function () { m.hidden = true; }, 6000);
  }

  function api(method, path, body) {
    var opts = { method: method, credentials: 'same-origin', headers: { 'Accept': 'application/json' } };
    if (body !== undefined) {
      opts.headers['Content-Type'] = 'application/json';
      opts.body = JSON.stringify(body);
    }
    return fetch(path, opts).then(function (r) {
      var json = (r.headers.get('content-type') || '').indexOf('application/json') >= 0;
      return (json ? r.json() : Promise.resolve({})).then(function (data) {
        if (!r.ok) {
          var d = data && data.detail;
          var e = new Error((d && d.message) || ('HTTP ' + r.status));
          e.status = r.status;
          e.code = d && d.code;
          throw e;
        }
        return data;
      });
    });
  }

  function money(paise) {
    paise = Number(paise || 0);
    return '₹' + (paise % 100 ? (paise / 100).toFixed(2) : String(paise / 100));
  }

  /* ------------------------------------------------------------------ pairing */
  function start() {
    show('pair');
    $('newcode').hidden = true;
    $('code').textContent = '------';
    api('POST', '/print/api/start').then(function (d) {
      $('code').textContent = d.code;
      poll();
    }).catch(function (e) {
      if (e.status === 404) { show('off'); return; }
      say(e.message);
      $('newcode').hidden = false;
    });
  }

  function poll() {
    clearTimeout(S.polling);
    S.polling = setTimeout(me, 3000);
  }

  function me() {
    api('GET', '/print/api/me').then(function (d) {
      if (d.state === 'paired') {
        $('shop').textContent = d.shop || '';
        show('jobs');
        if (!S.running) { S.running = true; loop(); }
        return;
      }
      if (d.state === 'asked') {
        $('askshop').textContent = d.shop || '';
        show('asked');
        return;  // waits for the yes / no tap
      }
      if (d.state === 'expired') {
        show('pair');
        $('code').textContent = '------';
        $('newcode').hidden = false;
        return;
      }
      show('pair');
      if (d.code) { $('code').textContent = d.code; }
      poll();
    }).catch(function (e) {
      if (e.status === 404) { show('off'); return; }
      if (e.status === 401) { start(); return; }  // no cookie / removed: a new code
      say(e.message);
      poll();
    });
  }

  function answer(yes) {
    $('yes').disabled = true;
    $('no').disabled = true;
    api('POST', '/print/api/me/answer', { yes: yes }).then(function (d) {
      $('yes').disabled = false;
      $('no').disabled = false;
      if (d.state === 'paired') { me(); return; }
      say('సరే. ఈ కంప్యూటర్ జత కాలేదు. (Not paired.)');
      start();
    }).catch(function (e) {
      $('yes').disabled = false;
      $('no').disabled = false;
      say(e.message);
    });
  }

  /* ------------------------------------------------------------------ jobs */
  function loop() {
    var wait = S.since < 0 ? 0 : 25;
    var url = '/print/api/jobs?wait=' + wait + '&since=' + S.since + '&boot=' + encodeURIComponent(S.boot);
    api('GET', url).then(function (d) {
      S.since = d.v;
      S.boot = d.boot;
      render(d);
      setTimeout(loop, 400);
    }).catch(function (e) {
      if (e.status === 401 || e.status === 403) {
        S.running = false;
        say(e.message);
        if (e.status === 401) { start(); }
        return;
      }
      if (e.status === 404) { S.running = false; show('off'); return; }
      setTimeout(loop, 5000);
    });
  }

  function refresh() {
    S.since = -1;  // the running wait returns on the change anyway; the next round reads at once
  }

  function fileLine(f) {
    var bits = [f.colour === 'colour' ? 'కలర్' : 'B&W', Number(f.sides) === 2 ? 'రెండు వైపులా' : 'ఒక వైపు', f.size,
      f.copies + ' కాపీలు'];
    var pages = f.kind === 'other' ? f.pages + ' పేజీలు (Word / Excel)' : f.pages + ' పేజీలు' +
      (f.range && f.range !== 'all' ? ' (' + f.range + ')' : '');
    return el('div', 'file', '📄 ' + f.name + ' · ' + pages + ' · ' + bits.join(' · '));
  }

  function actBtn(cls, te, en, fn) {
    var b = el('button', 'btn ' + cls);
    b.type = 'button';
    b.appendChild(two(te, en));
    b.addEventListener('click', function () {
      b.disabled = true;
      Promise.resolve(fn()).then(function () { b.disabled = false; }, function () { b.disabled = false; });
    });
    return b;
  }

  function card(job) {
    var c = el('div', 'job' + (job.state === 'ready' ? ' ready' : ''));
    c.appendChild(two('టోకెన్', 'Token'));
    c.appendChild(el('p', 'tok', job.token));
    var pages = el('p', 'big', (job.printed_pages || 0) + ' పేజీలు ప్రింట్');
    c.appendChild(pages);
    var colourOrTwo = false;
    var anyCopies = false;
    var others = [];
    var printable = false;
    (job.files || []).forEach(function (f) {
      c.appendChild(fileLine(f));
      if (f.colour === 'colour' || Number(f.sides) === 2) { colourOrTwo = true; }
      if (Number(f.copies) > 1) { anyCopies = true; }
      if (f.kind === 'other') { others.push(f); } else { printable = true; }
    });
    if (colourOrTwo) {
      var w = el('div', 'warn');
      w.appendChild(two('కలర్ / రెండు వైపులా ప్రింటర్‌లో ఎంచుకోండి', 'Choose colour / both sides in the printer'));
      c.appendChild(w);
    }
    if (anyCopies && printable) {
      var cp = el('div', 'warn');
      cp.appendChild(two('కాపీలు PDF లోనే ఉన్నాయి — ప్రింటర్‌లో కాపీలు 1 ఉంచండి', 'Copies are in the PDF — keep 1 copy in the printer'));
      c.appendChild(cp);
    }
    var m = el('p', 'money');
    if (job.billed) {
      m.className = 'money ok';
      m.appendChild(two('డబ్బు అందింది ✓', 'Paid'));
    } else if (job.paid_notice) {
      m.className = 'money ok';
      m.appendChild(two('UPI డబ్బు వచ్చినట్టు కనిపించింది · ' + money(job.total_paise), 'UPI money seen'));
    } else if (job.pay_mode === 'counter') {
      m.appendChild(two('కౌంటర్‌లో డబ్బు తీసుకోండి · ' + money(job.total_paise), 'Take the money at the counter'));
    } else if (job.said_paid) {
      m.appendChild(two('కస్టమర్ "కట్టాను" అన్నారు — మీ UPI చూడండి · ' + money(job.total_paise), 'Customer says paid — check your UPI'));
    } else {
      m.appendChild(two('డబ్బు ఇంకా రాలేదు · ' + money(job.total_paise), 'Money not seen yet'));
    }
    c.appendChild(m);

    var acts = el('div', 'acts');
    if (job.state === 'ready') {
      acts.appendChild(actBtn('go', 'ప్రింట్ చేయండి', 'Print', function () { return doPrint(job, false); }));
    }
    if (job.state === 'printing') {
      if (job.claimed_here && printable) {
        acts.appendChild(actBtn('ghost', 'మళ్ళీ ప్రింట్', 'Print again', function () { return printPdf(job); }));
      }
      if (!job.claimed_here) {
        c.appendChild(two('వేరే ఫోన్ / కంప్యూటర్ ప్రింట్ చేస్తోంది', 'Another phone / computer is printing it'));
      }
      acts.appendChild(actBtn('go', 'ప్రింట్ అయింది', 'Printed', function () { return post(job, 'printed'); }));
    }
    if (!job.billed) {
      acts.appendChild(actBtn('pay', 'క్యాష్ తీసుకున్నాం', 'Cash taken', function () { return takeMoney(job, 'cash'); }));
      acts.appendChild(actBtn('pay', 'UPI తీసుకున్నాం', 'UPI taken', function () { return takeMoney(job, 'upi'); }));
    }
    c.appendChild(acts);

    if (others.length && (job.state === 'printing' || job.state === 'printed') && job.claimed_here) {
      var dl = el('div', 'dl');
      others.forEach(function (f) {
        var a = el('a', null, '⬇ ' + f.name);
        a.href = '/print/api/jobs/' + encodeURIComponent(job.order_id) + '/other/' + encodeURIComponent(f.fid);
        a.setAttribute('download', f.name);
        dl.appendChild(a);
      });
      var gone = el('div', 'warn');
      gone.appendChild(two('ప్రింట్ అయ్యాక Downloads లో తీసేయండి', 'Delete it from Downloads after printing'));
      dl.appendChild(gone);
      c.appendChild(dl);
    }
    return c;
  }

  function fill(listId, noneId, jobs) {
    var list = $(listId);
    while (list.firstChild) { list.removeChild(list.firstChild); }
    jobs.forEach(function (j) { list.appendChild(card(j)); });
    $(noneId).hidden = jobs.length > 0;
  }

  function render(d) {
    S.jobs = d.jobs || [];
    $('today').textContent = d.today_count || 0;
    fill('list-print', 'none-print', S.jobs.filter(function (j) { return j.state === 'ready' || j.state === 'printing'; }));
    fill('list-wait', 'none-wait', S.jobs.filter(function (j) { return j.state === 'waiting_money'; }));
    fill('list-done', 'none-done', S.jobs.filter(function (j) { return j.state === 'printed'; }));
    S.jobs.forEach(function (j) {
      // auto print: ONLY what the server marked auto_ok (money the payment company confirmed), once per job
      if (j.auto_ok === true && j.state === 'ready' && !S.auto[j.order_id]) {
        S.auto[j.order_id] = true;
        doPrint(j, true);
      }
    });
  }

  function post(job, what) {
    return api('POST', '/print/api/jobs/' + encodeURIComponent(job.order_id) + '/' + what).then(function () {
      refresh();
    }).catch(function (e) { say(e.message); });
  }

  function takeMoney(job, method) {
    return api('POST', '/print/api/jobs/' + encodeURIComponent(job.order_id) + '/money', { method: method }).then(function () {
      say('టోకెన్ ' + job.token + ': ' + (method === 'cash' ? 'క్యాష్' : 'UPI') + ' రాశాం ✓');
      refresh();
    }).catch(function (e) { say(e.message); });
  }

  function doPrint(job, auto) {
    if (S.busy[job.order_id]) { return Promise.resolve(); }
    S.busy[job.order_id] = true;
    return api('POST', '/print/api/jobs/' + encodeURIComponent(job.order_id) + '/claim').then(function () {
      job.claimed_here = true;
      var printable = (job.files || []).some(function (f) { return f.kind !== 'other'; });
      return printable ? printPdf(job) : null;
    }).then(function () {
      if (auto) { say('టోకెన్ ' + job.token + ' తానే ప్రింట్‌కి వెళ్ళింది. (Printed by itself.)'); }
      refresh();
    }).catch(function (e) {
      say(e.message);
    }).then(function () { S.busy[job.order_id] = false; });
  }

  function printPdf(job) {
    return fetch('/print/api/jobs/' + encodeURIComponent(job.order_id) + '/file.pdf', { credentials: 'same-origin' })
      .then(function (r) {
        if (!r.ok) {
          return r.json().then(function (d) {
            throw new Error((d && d.detail && d.detail.message) || ('HTTP ' + r.status));
          }, function () { throw new Error('HTTP ' + r.status); });
        }
        return r.blob();
      }).then(function (blob) {
        var url = URL.createObjectURL(new Blob([blob], { type: 'application/pdf' }));
        var box = $('printer');
        while (box.firstChild) { box.removeChild(box.firstChild); }
        var frame = document.createElement('iframe');
        frame.title = 'print';
        frame.addEventListener('load', function () {
          setTimeout(function () {
            try {
              frame.contentWindow.focus();
              frame.contentWindow.print();
            } catch (err) {
              window.open(url, '_blank');  // the browser would not print from the frame: open the PDF itself
            }
            setTimeout(function () { URL.revokeObjectURL(url); }, 120000);
          }, 400);
        });
        frame.src = url;
        box.appendChild(frame);
      });
  }

  document.addEventListener('DOMContentLoaded', function () {
    $('yes').addEventListener('click', function () { answer(true); });
    $('no').addEventListener('click', function () { answer(false); });
    $('newcode').addEventListener('click', start);
    me();
  });
}());
