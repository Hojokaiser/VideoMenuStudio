"""The web page that shows a menu and plays the films."""
PAGE = r"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="video-menu" content="1">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Menu</title>
<style>
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:#000;color:#fff;font:16px/1.4 system-ui,sans-serif;overflow:hidden}
#stage{position:absolute;inset:0;margin:auto;width:min(100vw,177.78vh);height:min(100vh,56.25vw)}
#stage video{position:absolute;inset:0;width:100%;height:100%;object-fit:fill;opacity:0}
#stage video.on{opacity:1}
#spots button{position:absolute;margin:0;padding:0;border:0;background:none;cursor:pointer;outline:none;font-size:0}
#film{position:absolute;inset:0;width:100%;height:100%;background:#000}
#words{position:absolute;left:5%;right:5%;bottom:6%;text-align:center;font-size:clamp(18px,3.4vh,44px);font-weight:600;text-shadow:0 0 4px #000,0 2px 6px #000,0 0 2px #000;white-space:pre-line;pointer-events:none}
.bar #words{bottom:120px}
#bar{position:absolute;left:0;right:0;bottom:0;padding:44px 22px 16px;background:linear-gradient(transparent,#000c);opacity:0;pointer-events:none;transition:opacity .2s}
.bar #bar{opacity:1;pointer-events:auto}
#watch:not(.bar){cursor:none}
#row{display:flex;align-items:center;gap:10px;margin-top:10px;flex-wrap:wrap}
#row button,#row select,#start button{color:#fff;background:#ffffff24;border:0;border-radius:8px;padding:9px 14px;font:inherit;cursor:pointer}
#start button:disabled{opacity:.6;cursor:default}
#row select{max-width:210px}#row option{color:#000}
#row button:hover,#row select:hover{background:#ffffff45}
#row :focus-visible,#line:focus-visible,#start button:focus-visible{outline:3px solid #6db3ff}
#gap{flex:1}
#line{position:relative;height:18px;cursor:pointer;touch-action:none}
#line i{position:absolute;top:7px;height:5px;border-radius:3px;left:0}
#line .all{right:0;background:#ffffff40}#line .now{background:#4a9eff}
#line b{position:absolute;top:5px;width:2px;height:9px;background:#fff}
#hint{position:absolute;bottom:100%;transform:translateX(-50%);background:#000d;padding:4px 9px;border-radius:6px;white-space:nowrap;font-size:14px;pointer-events:none}
#start{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:18px;text-align:center;padding:24px;background:#0d1117}
#start h1{margin:0;font-size:clamp(24px,5vh,48px)}#start p{margin:0;max-width:560px;color:#aeb8c6}
#start button{font-size:22px;padding:14px 38px;background:#2f7fe8}#start button:hover{background:#4a94f5}
#wait{position:absolute;top:22px;left:0;right:0;text-align:center;pointer-events:none}
#wait span{background:#000b;padding:8px 16px;border-radius:8px}
[hidden]{display:none!important}
</style>
</head>
<body>
<div id="stage" hidden><video id="a" muted playsinline preload="auto"></video><video id="b" muted playsinline preload="auto"></video><div id="spots"></div></div>
<audio id="music" preload="auto"></audio>
<div id="watch" hidden>
  <video id="film" playsinline></video><div id="words"></div>
  <div id="bar">
    <div id="line" role="slider" tabindex="0" aria-label="Position"><i class="all"></i><i class="now"></i><span id="ticks"></span><div id="hint" hidden></div></div>
    <div id="row">
      <button id="home">☰ Menu</button><button id="play">Pause</button><span id="time"></span><span id="gap"></span>
      <select id="chap" aria-label="Chapter"></select><select id="aud" aria-label="Sound"></select><select id="sub" aria-label="Subtitles"></select>
      <input id="vol" type="range" min="0" max="1" step="0.05" value="1" aria-label="Volume"><button id="full">Full screen</button>
    </div>
  </div>
</div>
<div id="wait" hidden><span></span></div>
<div id="start"><h1></h1><p>Use the mouse, or the arrow keys and Enter.</p><button>▶ Start</button></div>
<script>
"use strict";
const D = /*DATA*/null;
const $ = id => document.getElementById(id), W = 1024, H = 576;
const stage = $("stage"), watch = $("watch"), film = $("film"), music = $("music"), wait = $("wait");
const start = $("start"), startText = start.querySelector("p"), startButton = start.querySelector("button");
let info = null;                                // what the player program knows about the films
let front = $("a"), back = $("b");              // the page on screen, and one that gets the next picture ready
let P = null, sel = 0, clip = 0, coming = false, entering = false, turn = 0, ready = null;   // the page, the chosen button, its place in the menu video
let F = null, base = 0, dur = 0, dragging = null, texts = [], filmTurn = 0, convert = false, hideAt = 0, wanted = 0;

const named = t => { document.title = start.querySelector("h1").textContent = t; };
named((D.films[0] || {}).name || "Menu");
const say = t => { wait.hidden = !t; wait.firstChild.textContent = t || ""; };
const clock = s => { s = Math.max(0, Math.floor(s)); const h = s / 3600 | 0, m = (s / 60 | 0) % 60, z = n => String(n).padStart(2, "0"); return h ? h + ":" + z(m) + ":" + z(s % 60) : m + ":" + z(s % 60); };

/* ---------------------------------------------------------------- menus */
function spots() {
  $("spots").replaceChildren(...P.buttons.map((b, k) => {
    const e = document.createElement("button");
    e.style.cssText = `left:${b.x / W * 100}%;top:${b.y / H * 100}%;width:${b.w / W * 100}%;height:${b.h / H * 100}%`;
    e.setAttribute("aria-label", b.label);
    e.tabIndex = -1;
    e.onpointermove = () => pick(k);
    e.onclick = () => { pick(k); go(b.go); };
    return e;
  }));
}
// Gets a moment of the menu video ready behind the page, then shows it: so nothing flickers.
function show(from, offset, then) {
  const mine = ++turn, v = back, to = (from + offset) / 1000 + 0.001;
  ready = null;
  const done = () => { if (mine === turn) then(v); };
  v.pause();
  v.onseeked = done;
  if (Math.abs(v.currentTime - to) < 0.0005 && v.readyState > 1) done(); else v.currentTime = to;
}
function swap(v) {
  coming = false;
  v.play().catch(() => {});
  v.classList.add("on");
  if (v !== front) { front.classList.remove("on"); front.pause(); back = front; front = v; }
}
function page(id) {
  leave();
  P = D.pages.find(m => m.id === id);
  sel = 0;
  entering = P.enter !== null;
  clip = entering ? P.enter : P.states[0];
  stage.hidden = false;
  spots();
  coming = true;
  show(clip, 0, swap);
  tune();
}
function tune() { music.currentTime = clip / 1000 + 0.001; music.play().catch(() => {}); }
function pick(k) {
  if (!P || k === sel) return;
  const at = coming ? 0 : Math.min(P.ms - 80, Math.max(0, front.currentTime * 1000 - clip));
  sel = k;
  entering = false;
  clip = P.states[k];
  coming = true;
  show(clip, at, swap);
}
function tick() {
  requestAnimationFrame(tick);
  if (P && !coming) {
    const left = clip + P.ms - front.currentTime * 1000;
    if (front.classList.contains("on") && left < P.ms + 500) {
      if (left < 500 && left > 60 && !ready && !(P.after && !entering)) {
        const next = P.states[sel];
        show(next, 0, v => { ready = { v, next }; });
      }
      if (left <= 45) {
        if (P.after && !entering) return go(P.after);
        entering = false;
        clip = P.states[sel];
        if (ready) { const v = ready.v; ready = null; swap(v); } else if (!front.seeking) front.currentTime = clip / 1000 + 0.001;
        tune();
      }
    }
  } else if (F && !P) {
    const t = now();
    if (!dragging) line(t);
    const c = texts.filter(x => t >= x.a && t < x.b).map(x => x.n);
    if (c.length !== $("words").childNodes.length || c.some((n, i) => n !== $("words").childNodes[i])) $("words").replaceChildren(...c);
    watch.classList.toggle("bar", film.paused || performance.now() < hideAt || dragging !== null);
  }
}
function leave() {
  P = null; turn++; ready = null;
  stage.hidden = true;
  for (const v of [front, back]) { v.pause(); v.classList.remove("on"); }
  music.pause();
  if (F) { filmTurn++; film.pause(); film.removeAttribute("src"); film.load(); F = null; watch.hidden = true; say(""); }
}
function go(t) {
  if (t.type === "menu") page(t.id);
  else if (t.type === "title") { const f = D.films.find(x => x.id === t.id); open(f, (f.chapters[t.chapter || 0] || { at: 0 }).at); }
  else { leave(); if (document.fullscreenElement) document.exitFullscreen(); startText.textContent = "The end. You can close this page."; startButton.textContent = "▶ Start again"; start.hidden = false; }
}

/* ---------------------------------------------------------------- films */
const now = () => base + film.currentTime;
function mime(v) {
  const ten = /10/.test(v.pix || "");
  return { h264: ten ? "avc1.6E0033" : "avc1.640033", av1: ten ? "av01.0.13M.10" : "av01.0.13M.08", hevc: ten ? "hvc1.2.4.L153.B0" : "hvc1.1.6.L153.B0",
    vp9: ten ? "vp09.02.51.10" : "vp09.00.51.08" }[v.codec];
}
function open(f, at) {
  leave();
  F = f;
  const i = info.films[D.films.indexOf(f)];
  dur = i.length;
  convert = !mime(i.video) || !film.canPlayType(`video/mp4; codecs="${mime(i.video)}"`);
  watch.hidden = false;
  const fill = (e, list, none) => { e.replaceChildren(...(none ? [new Option(none, -1)] : []), ...list.map((x, k) => new Option(x.name, k))); e.hidden = list.length < (none ? 1 : 2); };
  fill($("aud"), i.sounds);
  fill($("sub"), i.texts, "No subtitles");
  fill($("chap"), f.chapters.length > 1 ? f.chapters : []);
  $("aud").value = Math.max(0, i.sounds.findIndex(x => x.first));
  $("sub").value = i.texts.findIndex(x => x.first);
  $("ticks").replaceChildren(...f.chapters.filter(c => c.at > 0).map(c => { const b = document.createElement("b"); b.style.left = c.at / dur * 100 + "%"; return b; }));
  subtitles();
  awake();
  play(at);
}
async function play(at) {
  const mine = ++filmTurn, n = D.films.indexOf(F);
  at = Math.max(0, Math.min(at, dur - 1));
  wanted = at;
  say(convert ? "Converting for this browser…" : "Loading…");
  film.pause();
  let from = at;
  if (!convert && at > 0) from = (await (await fetch(`near?film=${n}&at=${at}`)).json()).at;     // copied video can only start at a full picture
  if (mine !== filmTurn) return;
  base = from;
  film.src = `film?film=${n}&at=${from}&sound=${$("aud").value || 0}&convert=${convert ? 1 : 0}`;
  film.play().catch(() => {});
}
function seek(t) {
  t = Math.max(0, Math.min(t, dur - 1));
  for (let i = 0; i < film.buffered.length; i++)
    if (t - base >= film.buffered.start(i) && t - base < film.buffered.end(i) - 0.5) { film.currentTime = t - base; return; }
  play(t);
}
film.onplaying = () => say("");
film.onwaiting = () => { if (F) say("Loading…"); };
film.onended = () => { if (F) now() < dur - 15 ? play(now()) : go(F.end); };    // ended early: the program was interrupted
film.onerror = () => { if (!F || !film.getAttribute("src")) return; if (!convert) { convert = true; play(wanted); } else say("This film cannot be played here."); };
film.onclick = () => toggle();
film.onplay = film.onpause = () => { $("play").textContent = film.paused ? "Play" : "Pause"; };
const toggle = () => film.paused ? film.play().catch(() => {}) : film.pause();
const awake = () => { hideAt = performance.now() + 3000; };
const home = () => { const m = F && F.end.type === "menu" ? F.end.id : D.first.type === "menu" ? D.first.id : (D.pages[0] || {}).id; if (m) page(m); };

function line(t) {
  document.querySelector("#line .now").style.width = Math.min(100, t / dur * 100) + "%";
  $("time").textContent = clock(t) + " / " + clock(dur);
  $("line").setAttribute("aria-valuetext", clock(t));
  let k = 0;
  F.chapters.forEach((c, i) => { if (c.at <= t + 0.2) k = i; });
  if (document.activeElement !== $("chap")) $("chap").value = k;
}
const where = e => { const r = $("line").getBoundingClientRect(); return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width)) * dur; };
$("line").onpointerdown = e => { $("line").setPointerCapture(e.pointerId); dragging = where(e); line(dragging); };
$("line").onpointermove = e => {
  const t = where(e), c = F.chapters.filter(x => x.at <= t).pop(), h = $("hint");
  h.hidden = false; h.style.left = t / dur * 100 + "%"; h.textContent = clock(t) + (c && F.chapters.length > 1 ? "  " + c.name : "");
  if (dragging !== null) { dragging = t; line(t); }
};
$("line").onpointerleave = () => { $("hint").hidden = true; };
$("line").onpointerup = () => { if (dragging !== null) { const t = dragging; dragging = null; seek(t); } };
$("home").onclick = home;
$("play").onclick = toggle;
$("chap").onchange = e => { seek(F.chapters[+e.target.value].at); e.target.blur(); };
$("aud").onchange = e => { play(now()); e.target.blur(); };
$("sub").onchange = e => { subtitles(); e.target.blur(); };
$("vol").oninput = e => { film.volume = music.volume = +e.target.value; };
$("vol").onchange = e => e.target.blur();
const full = () => document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen().catch(() => {});
$("full").onclick = full;
stage.ondblclick = e => { if (e.target.tagName !== "BUTTON") full(); };
watch.onpointermove = awake;

/* ---------------------------------------------------------------- subtitles */
let subTurn = 0;
async function subtitles() {
  const mine = ++subTurn, k = +$("sub").value;
  texts = [];
  if (k < 0 || !F) return;
  const name = $("sub").selectedOptions[0];
  const was = name.textContent;
  name.textContent = was + " (loading)";
  let s = "";
  try { const r = await fetch(`words?film=${D.films.indexOf(F)}&sub=${k}`); if (r.ok) s = await r.text(); } catch (e) {}
  name.textContent = was;
  if (mine === subTurn) texts = s.replace(/\r/g, "").split(/\n\n+(?=\d+\n)/).map(cue).filter(Boolean);
}
function cue(s) {
  const m = s.match(/(\d+):(\d+):(\d+)[,.](\d+) --> (\d+):(\d+):(\d+)[,.](\d+)[^\n]*\n([\s\S]*)/);
  if (!m) return null;
  const n = m.slice(1, 9).map(Number), box = document.createElement("div");
  let at = box;                              // built piece by piece: text from a file is never used as HTML
  for (const p of m[9].trim().replace(/\{\\[^}]*\}/g, "").split(/(<\/?(?:i|b|u|font)\b[^>]*>)/i)) {
    const t = p.match(/^<(\/?)(i|b|u|font)\b([^>]*)>$/i);
    if (!t) at.append(p);
    else if (t[1]) { if (at !== box) at = at.parentNode; }
    else {
      const e = document.createElement("span"), c = t[3].match(/color\s*=\s*["']?(#?\w+)/i), k = t[2].toLowerCase();
      if (c) e.style.color = c[1];
      if (k === "i") e.style.fontStyle = "italic"; else if (k === "b") e.style.fontWeight = "800"; else if (k === "u") e.style.textDecoration = "underline";
      at.append(e); at = e;
    }
  }
  return { a: n[0] * 3600 + n[1] * 60 + n[2] + n[3] / 1000, b: n[4] * 3600 + n[5] * 60 + n[6] + n[7] / 1000, n: box };
}

/* ---------------------------------------------------------------- keys */
addEventListener("keydown", e => {
  if (e.ctrlKey || e.altKey || e.metaKey || !start.hidden) return;
  const k = e.key;
  if (k === "f" || k === "F") return full();
  if (P) {
    const i = ["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight"].indexOf(k);
    if (i >= 0) {
      let to = P.buttons[sel].keys[i];
      if (to === sel && i > 1) to = P.buttons[sel].keys[i - 2];      // nothing beside it: go through the list
      pick(to);
    } else if (k === "Enter" || k === " ") { if (!e.repeat) go(P.buttons[sel].go); }
    else return;
  } else if (F) {
    awake();
    if (/^(SELECT|INPUT)$/.test(document.activeElement.tagName) && k !== "Escape") return;
    if (k === " " && document.activeElement.tagName !== "BUTTON" || k === "MediaPlayPause") toggle();
    else if (k === "ArrowLeft") seek(now() - 10);
    else if (k === "ArrowRight") seek(now() + 10);
    else if (k === "ArrowUp" || k === "ArrowDown") { const v = $("vol"); v.value = +v.value + (k === "ArrowUp" ? 0.05 : -0.05); v.oninput({ target: v }); }
    else if (["Escape", "Backspace", "m", "M", "BrowserBack", "GoBack"].includes(k)) home();
    else return;
  } else return;
  e.preventDefault();
});

/* ---------------------------------------------------------------- start */
startButton.onclick = () => { start.hidden = true; startButton.blur(); go(D.first); };
(async () => {
  startButton.disabled = true;
  try { info = await (await fetch("info")).json(); } catch (e) {}
  if (!info) { startText.textContent = "This page is the menu of a film. Open the MKV file with Video Menu Studio to use it."; startButton.hidden = true; return; }
  named(info.name);
  startButton.textContent = "Loading…";
  // Loaded completely, so that every button reacts at once. Old browsers get a converted one.
  const load = async name => {
    const r = await fetch(name);
    if (!r.ok) return false;
    const from = +r.headers.get("Content-Length") < 4e8 ? URL.createObjectURL(await r.blob()) : name;
    const each = v => new Promise(done => { v.oncanplay = () => done(true); v.onerror = () => done(false); v.src = from; v.load(); });
    return (await Promise.all([front, back, music].map(each))).every(Boolean);
  };
  const can = front.canPlayType(`video/mp4; codecs="${mime(info.menu)}"`);
  let fine = can && await load("menu.mp4").catch(() => false);
  if (!fine) { startButton.textContent = "Preparing the menu…"; fine = await load("menu-8.mp4").catch(() => false); }
  if (!fine) { startText.textContent = "The menu could not be loaded. Please close this page and try again."; startButton.hidden = true; return; }
  startButton.textContent = "▶ Start";
  startButton.disabled = false;
  startButton.focus();
  requestAnimationFrame(tick);
  setInterval(() => fetch("alive").catch(() => { if (P || !F) say("The player was closed."); }), 15000);
  addEventListener("pagehide", () => navigator.sendBeacon("bye"));
})();
</script>
</body>
</html>
"""
