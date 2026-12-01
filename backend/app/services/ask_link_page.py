"""The person's page of an AI ask link: askodox.com/c/<token> (ask_links.py).

Works with NO script: ready replies and the text box are plain forms. The one small script (/c/static/ask.js, same
origin) only adds the mic (records in the browser, sends to /c/<token>/voice), "Listen" (the phone browser's own
voice) and a quiet refresh while the box is empty, so the sender's answer shows up by itself.
"""
from __future__ import annotations

import html
from typing import Any, Dict, Optional

from app.services.ask_links import LABELS

_STYLE = (
    "body{margin:0;background:#FFF6E8;font-family:system-ui,'Noto Sans Telugu',sans-serif;color:#2B1A0B}"
    ".w{max-width:520px;margin:0 auto;padding:16px}.b{font-weight:800;color:#0F5E63;font-size:18px;margin-bottom:10px}"
    ".c{background:#fff;border:1px solid #EBD9BF;border-radius:18px;padding:14px;margin-bottom:12px}"
    "h1{font-size:17px;margin:0 0 6px}.m{color:#6B5440;font-size:13px;margin:4px 0}"
    ".t{padding:10px 12px;border-radius:14px;margin:8px 0;font-size:15px;line-height:1.45}"
    ".person{background:#FFE7D1;margin-left:40px}.ai,.owner{background:#E6F2F2;margin-right:40px}"
    ".who{font-size:11px;font-weight:700;color:#6B5440;display:block;margin-bottom:2px}"
    ".ch{display:flex;flex-wrap:wrap;gap:8px}.ch button{min-height:44px;border-radius:22px;border:1px solid #EBD9BF;"
    "background:#fff;padding:0 16px;font-size:15px}.ch button:first-child{background:#C2410C;color:#fff;border:0}"
    "textarea{width:100%;box-sizing:border-box;border:1px solid #EBD9BF;border-radius:14px;padding:10px;font-size:15px;"
    "font-family:inherit;min-height:56px}.row{display:flex;gap:8px;margin-top:8px}"
    ".row button{flex:1;min-height:48px;border-radius:24px;border:0;font-size:15px;font-weight:700}"
    ".send{background:#0F5E63;color:#fff}.mic{background:#C2410C;color:#fff}.mic[hidden]{display:none}"
    ".lis{background:none;border:0;color:#0F5E63;font-size:13px;padding:4px 0;min-height:32px}"
)


def render(data: Optional[Dict[str, Any]], token: str = "") -> str:
    e = html.escape
    lab = LABELS.get(str((data or {}).get("lang") or "en"), LABELS["en"])
    head = ('<!doctype html><html lang="' + e(str((data or {}).get("lang") or "en")) + '"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">'
            f'<title>ASKODOX</title><style>{_STYLE}</style></head><body><div class="w"><div class="b">ASKODOX</div>')
    if not data:
        return head + (f'<div class="c"><h1>{e(LABELS["te"]["gone"])}</h1><p class="m">{e(LABELS["en"]["gone"])}</p>'
                       '</div></div></body></html>')
    out = [head, '<div class="c">', f'<p class="m">{e(str(data["owner_label"]))} {e(lab["from"])}</p>',
           f'<h1>{e(str(data["ask"]))}</h1></div>', '<div id="turns">']
    for turn in data.get("turns") or []:
        who = str(turn.get("who") or "")
        name = lab["you"] if who == "person" else (lab["ai"] if who == "ai" else str(data["owner_label"]))
        out.append(f'<div class="t {e(who)}"><span class="who">{e(name)}</span>{e(str(turn.get("text") or ""))}')
        if who != "person":
            out.append(f'<br><button class="lis" type="button" data-say="{e(str(turn.get("text") or ""))}" hidden>'
                       f'{e(lab["listen"])}</button>')
        out.append('</div>')
    out.append('</div>')
    if not data.get("open"):
        out.append(f'<div class="c"><p class="m">{e(lab["closed"])}</p></div>')
    else:
        action = f'/c/{e(token)}/say'
        if data.get("choices"):
            out.append(f'<div class="c"><p class="m">{e(lab["or"])}</p><form method="post" action="{action}" class="ch">')
            for choice in data["choices"]:
                out.append(f'<button name="text" value="{e(str(choice))}">{e(str(choice))}</button>')
            out.append('</form></div>')
        out.append(f'<div class="c"><form method="post" action="{action}" id="f"><textarea name="text" id="box" '
                   f'maxlength="500" placeholder="{e(lab["reply"])}"></textarea><div class="row">'
                   f'<button type="button" class="mic" id="mic" data-stop="{e(lab["stop"])}" hidden>{e(lab["speak"])}'
                   f'</button><button class="send">{e(lab["send"])}</button></div></form></div>')
    out.append(f'<p class="m" style="text-align:center">{e(lab["note"])} · askodox.com</p></div>'
               f'<script src="/c/static/ask.js" data-token="{e(token)}" data-lang="{e(str(data.get("lang")))}">'
               '</script></body></html>')
    return "".join(out)


SCRIPT = r"""
(function () {
  var me = document.currentScript, token = me.getAttribute('data-token'), lang = me.getAttribute('data-lang');
  var tag = {te: 'te-IN', hi: 'hi-IN', en: 'en-IN'}[lang] || 'en-IN';
  if ('speechSynthesis' in window) {
    document.querySelectorAll('.lis').forEach(function (b) {
      b.hidden = false;
      b.onclick = function () {
        var u = new SpeechSynthesisUtterance(b.getAttribute('data-say')); u.lang = tag;
        speechSynthesis.cancel(); speechSynthesis.speak(u);
      };
    });
  }
  var box = document.getElementById('box');
  setInterval(function () { if (box && !box.value && !rec) location.reload(); }, 20000);
  var mic = document.getElementById('mic'), rec = null, parts = [];
  if (!mic || !navigator.mediaDevices || !window.MediaRecorder) return;
  mic.hidden = false;
  var label = mic.textContent;
  mic.onclick = function () {
    if (rec) { rec.stop(); return; }
    navigator.mediaDevices.getUserMedia({audio: true}).then(function (stream) {
      parts = []; rec = new MediaRecorder(stream);
      rec.ondataavailable = function (ev) { if (ev.data.size) parts.push(ev.data); };
      rec.onstop = function () {
        stream.getTracks().forEach(function (t) { t.stop(); });
        mic.disabled = true; mic.textContent = '…';
        var form = new FormData();
        form.append('audio', new Blob(parts, {type: rec.mimeType || 'audio/webm'}), 'voice.webm');
        fetch('/c/' + token + '/voice', {method: 'POST', body: form}).then(function () { location.reload(); },
          function () { mic.disabled = false; mic.textContent = label; rec = null; });
      };
      rec.start(); mic.textContent = mic.getAttribute('data-stop');
      setTimeout(function () { if (rec && rec.state === 'recording') rec.stop(); }, 45000);
    }, function () { mic.hidden = true; });
  };
})();
"""
