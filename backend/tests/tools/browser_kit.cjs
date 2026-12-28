// What both browser walks of the AI team meeting use: meeting_browser.cjs (a small stub server) and meeting_walk.cjs (the real server).
const fs = require("fs"), path = require("path");

let chromium;
try { ({ chromium } = require("playwright")); } catch (e) {
  try { ({ chromium } = require(path.join(process.execPath, "../../lib/node_modules/playwright"))); } catch (x) { console.error("no playwright"); process.exit(3); }
}
// Chromium's own errands (its maker's counters, updates) stay at home: only this machine is found
const AT_HOME = ["--no-proxy-server", "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"];
const sleep = ms => new Promise(r => setTimeout(r, ms));

function wav(seconds, loud = 0.4, after = 0) { // a tone, then nothing
  const rate = 16000, n = Math.round(rate * seconds), all = n + Math.round(rate * after), b = Buffer.alloc(44 + all * 2);
  b.write("RIFF", 0); b.writeUInt32LE(36 + all * 2, 4); b.write("WAVEfmt ", 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22);
  b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 2, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write("data", 36); b.writeUInt32LE(all * 2, 40);
  for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(Math.sin(i / 8) * 32767 * loud), 44 + i * 2);
  return b;
}
function talking(seconds, all) { // like a voice: a low tone with overtones, in syllables, then a quiet room (a plain tone is taken for noise and removed)
  const rate = 16000, b = wav(all, 0); for (let i = 0; i < rate * all; i++) { const t = i / rate; let v = (Math.random() - 0.5) * 0.004;
    if (t > 0.3 && t < 0.3 + seconds) for (let h = 1; h < 14; h++) v += Math.sin(2 * Math.PI * 135 * h * t) / h * Math.max(0, Math.sin(t * 25)) * 0.25; b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, v)) * 32767), 44 + i * 2); }
  return b;
}

/* the letters of a phone: the Telugu font Android has, not the dotted one a bare Linux falls back to (its widths are different) */
function phoneLetters(dir) {
  const noto = path.resolve(__dirname, "../../../assets/fonts/noto"), file = path.resolve(dir, "fonts.conf");
  fs.writeFileSync(file, '<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig><include ignore_missing="yes">/etc/fonts/fonts.conf</include><dir>' + noto +
    "</dir><selectfont><rejectfont><glob>*unifont*</glob></rejectfont></selectfont></fontconfig>");
  return { ...process.env, FONTCONFIG_FILE: file };
}

// what a person would call "cut off": wider than the screen, or words that do not fit in their own box
const CUT = () => { const out = []; if (document.documentElement.scrollWidth > innerWidth + 1) out.push("page is " + document.documentElement.scrollWidth + " wide");
  document.querySelectorAll("#mt *").forEach(e => { const r = e.getBoundingClientRect(); if (!r.width || e.closest(".mtwv")) return; if (r.right > innerWidth + 1 || r.left < -1) out.push(e.className + " at " + Math.round(r.right));
    if (e.children.length === 0 && e.scrollWidth > e.clientWidth + 2 && getComputedStyle(e).display !== "inline" && e.tagName !== "INPUT") out.push("text of " + (e.className || e.tagName) + ": " + e.textContent.slice(0, 20));
    if (e.classList.contains("mtt") || e.parentNode.classList.contains("mtdays")) { const box = e.parentNode.classList.contains("mtdays") ? r : e.parentNode.getBoundingClientRect(), g = document.createRange(); g.selectNodeContents(e); const w = g.getBoundingClientRect().width; if (w > box.width + 1) out.push("too wide: " + e.textContent + " " + w.toFixed(0) + " in " + box.width.toFixed(0)); } });
  document.querySelectorAll(".mtf,.mtcard,.mt3 button,.mtbar").forEach(box => { const b = box.getBoundingClientRect(); if (!b.width) return; const g = document.createRange(); g.selectNodeContents(box); for (const r of g.getClientRects()) if (r.width && (r.left < b.left - 1 || r.right > b.right + 1)) { out.push("runs out of its box: " + box.textContent.slice(0, 40)); break; } });
  document.querySelectorAll("#mt button").forEach(b => { const r = b.getBoundingClientRect(); if (r.height && r.height < 47.5) out.push("small button: " + b.textContent + " " + r.height); }); return [...new Set(out)]; };

module.exports = { chromium, AT_HOME, sleep, wav, talking, phoneLetters, CUT };
