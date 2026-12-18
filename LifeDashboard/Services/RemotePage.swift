import Foundation

// Generated from Web/remote.html by tools/embedpage.py. Edit that file, not this one.
//
// The page a web browser loads to see and control this Mac's screen. It holds no secrets:
// it can do nothing until a browser has been paired from Settings.
enum RemotePage {
    static let data = Data(html.utf8)

    static let html = ##"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta name="robots" content="noindex, nofollow">
<meta name="color-scheme" content="light dark">
<meta name="format-detection" content="telephone=no">
<link rel="icon" href="data:,">
<title>Mac screen</title>
<style>
:root {
  --bg: #f4f3f8;
  --panel: #ffffff;
  --ink: #16151c;
  --dim: #6b6a76;
  --line: rgba(20, 18, 40, .13);
  --accent: #4338ca;
  --accent-ink: #ffffff;
  --warn: #c2362f;
  --good: #16996a;
  --key: #ecebf3;
  --key-on: #dcd9f7;
  --stage: #0e0e12;
  --stage-ink: #f1f0f6;
  --stage-dim: #a9a8b5;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #131218;
    --panel: #1d1c24;
    --ink: #f1f0f6;
    --dim: #a09fad;
    --line: rgba(255, 255, 255, .13);
    --accent: #8b83f5;
    --accent-ink: #14131a;
    --warn: #f0706a;
    --good: #2db884;
    --key: #2a2933;
    --key-on: #3b3862;
  }
}
* { box-sizing: border-box; }
html, body { height: 100%; margin: 0; overscroll-behavior: none; }
body {
  font: 16px/1.35 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  background: var(--bg);
  color: var(--ink);
  -webkit-text-size-adjust: 100%;
  -webkit-tap-highlight-color: transparent;
}
button, input { font: inherit; color: inherit; }
button { cursor: pointer; touch-action: manipulation; }
button:focus-visible, input:focus-visible, #stage:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
[hidden] { display: none !important; }

#app { position: fixed; left: 0; top: 0; width: 100%; height: 100%; display: flex; flex-direction: column; }

/* Top bar */
#bar {
  display: flex; align-items: center; gap: 8px;
  padding: calc(6px + env(safe-area-inset-top)) calc(10px + env(safe-area-inset-right)) 6px calc(12px + env(safe-area-inset-left));
  background: var(--panel); border-bottom: 1px solid var(--line);
}
#dot { width: 9px; height: 9px; border-radius: 50%; background: var(--dim); flex: none; }
#dot.live { background: var(--good); }
#dot.bad { background: var(--warn); }
#who { min-width: 0; flex: 1; }
#name { font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
#state { font-size: 12.5px; color: var(--dim); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.tool {
  min-width: 40px; height: 36px; padding: 0 10px; border: 0; border-radius: 9px;
  background: var(--key); font-size: 15px; font-weight: 600;
}
.tool:disabled { opacity: .45; cursor: default; }

/* The Mac's screen */
#frame { flex: 1; min-height: 0; position: relative; background: var(--stage); }
#stage { position: absolute; inset: 0; overflow: auto; -webkit-overflow-scrolling: touch; }
#stage.grab { touch-action: none; overflow: hidden; }
#sheet { display: grid; place-items: center; min-width: 100%; min-height: 100%; }
#pic { position: relative; line-height: 0; }
#shot { width: 100%; height: 100%; display: block; -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }
#stage.stale #shot { opacity: .45; }
#mark, #trail { position: absolute; pointer-events: none; }
#mark {
  width: 30px; height: 30px; margin: -15px 0 0 -15px; border-radius: 50%;
  border: 2px solid #8b83f5; background: rgba(139, 131, 245, .28); opacity: 0;
}
#mark.show { animation: ping .55s ease-out; }
@keyframes ping { from { opacity: 1; transform: scale(.5); } to { opacity: 0; transform: scale(1.25); } }
#trail { left: 0; top: 0; width: 100%; height: 100%; overflow: visible; }
#trail line { stroke: #8b83f5; stroke-width: 3; stroke-linecap: round; stroke-dasharray: 2 7; }
@media (prefers-reduced-motion: reduce) { #mark.show { animation-duration: .01s; } }

#cover {
  position: absolute; inset: 0; display: grid; place-items: center; padding: 22px;
  background: rgba(14, 14, 18, .82); color: var(--stage-ink); overflow: auto;
}
#card { max-width: 420px; text-align: center; }
#card h1 { font-size: 20px; margin: 0 0 8px; font-weight: 650; }
#card p { margin: 0 0 14px; color: var(--stage-dim); }
#card ol { text-align: left; margin: 0 0 14px; padding-left: 22px; color: var(--stage-dim); }
#card li { margin: 4px 0; }
.go { border: 0; border-radius: 10px; padding: 10px 18px; background: #8b83f5; color: #14131a; font-weight: 650; }
.quiet { border: 0; background: none; color: var(--stage-dim); text-decoration: underline; padding: 10px; margin-left: 4px; }

#toast {
  position: absolute; left: 0; right: 0; bottom: 12px; margin: 0 auto;
  width: -moz-fit-content; width: fit-content;
  max-width: min(92%, 520px); padding: 9px 14px; border-radius: 12px;
  background: rgba(30, 29, 38, .95); color: #f1f0f6; font-size: 14px; text-align: center;
  box-shadow: 0 4px 18px rgba(0, 0, 0, .35); pointer-events: none;
}

/* Menu */
#menu {
  position: absolute; right: calc(8px + env(safe-area-inset-right)); top: calc(48px + env(safe-area-inset-top)); z-index: 5;
  width: min(300px, calc(100% - 16px)); padding: 12px; border-radius: 14px;
  background: var(--panel); border: 1px solid var(--line); box-shadow: 0 10px 34px rgba(0, 0, 0, .28);
}
#menu h2 { font-size: 12.5px; font-weight: 600; color: var(--dim); margin: 2px 2px 6px; text-transform: none; }
.seg { display: flex; gap: 4px; padding: 3px; border-radius: 11px; background: var(--key); }
.seg button { flex: 1; min-width: 0; height: 34px; border: 0; border-radius: 8px; background: none; font-size: 14px; white-space: nowrap; }
.seg button[aria-pressed="true"] { background: var(--panel); font-weight: 650; box-shadow: 0 1px 3px rgba(0, 0, 0, .18); }
.row { display: block; width: 100%; text-align: left; border: 0; background: none; padding: 10px 4px; border-radius: 8px; }
.row.danger { color: var(--warn); }
#menu hr { border: 0; border-top: 1px solid var(--line); margin: 10px 0 4px; }
#menu small { display: block; color: var(--dim); margin: 6px 2px 0; font-size: 12.5px; }

/* Goodnight: the moon in the top bar in the evening (only when the Mac allows it) */
#nightBtn { color: #8b83f5; font-size: 17px; }
#nightBtn:disabled { opacity: .45; cursor: default; }

/* Due today: the count button in the top bar and its short list (only when the Mac allows it) */
#dueBtn { font-variant-numeric: tabular-nums; }
#dueBtn.over { color: var(--warn); }
#dueBtn.clear { color: var(--good); }
#dueBtn[aria-expanded="true"] { background: var(--key-on); }
#duePanel {
  position: absolute; right: calc(8px + env(safe-area-inset-right)); top: calc(48px + env(safe-area-inset-top)); z-index: 5;
  width: min(340px, calc(100% - 16px)); padding: 12px; border-radius: 14px;
  background: var(--panel); border: 1px solid var(--line); box-shadow: 0 10px 34px rgba(0, 0, 0, .28);
}
#dueHead { display: flex; align-items: baseline; gap: 8px; margin: 2px 2px 8px; }
#dueHead h2 { font-size: 15px; font-weight: 650; margin: 0; }
#dueSum { font-size: 13px; color: var(--dim); font-variant-numeric: tabular-nums; }
#dueSum.over { color: var(--warn); }
#dueSum.clear { color: var(--good); }
#dueList { list-style: none; margin: 0; padding: 0; }
#dueList li { display: flex; align-items: center; gap: 10px; padding: 7px 2px; border-top: 1px solid var(--line); }
#dueList li:first-child { border-top: 0; }
.dueNum { width: 16px; flex: none; text-align: right; font-size: 13px; color: var(--dim); font-variant-numeric: tabular-nums; }
.dueTick {
  flex: none; width: 30px; height: 30px; border-radius: 50%; border: 2px solid var(--line);
  background: none; padding: 0; font-size: 15px; font-weight: 700; line-height: 1; color: transparent;
}
.dueTick:disabled { cursor: default; opacity: .5; }
li.done .dueTick { background: var(--good); border-color: var(--good); color: #fff; }
/* "Tomorrow": the small arrow at the end of each line; tap again to put it back */
.dueLater {
  flex: none; width: 30px; height: 30px; border-radius: 8px; border: 0; background: none;
  padding: 0; font-size: 17px; line-height: 1; color: var(--dim);
}
.dueLater:disabled { cursor: default; opacity: .35; }
li.moved .dueLater { background: var(--key-on); color: inherit; }
li.moved .dueTitle { text-decoration: line-through; color: var(--dim); }
.dueText { min-width: 0; flex: 1; }
.dueTitle { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
li.done .dueTitle { text-decoration: line-through; color: var(--dim); }
.dueSub { font-size: 12.5px; color: var(--dim); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.dueSub.over { color: var(--warn); }
/* "Add": the small box at the bottom of the list (only when the Mac allows it) */
#dueAdd { display: flex; gap: 8px; margin: 8px 0 0; padding-top: 8px; border-top: 1px solid var(--line); }
#dueText {
  flex: 1; min-width: 0; height: 36px; padding: 0 11px; border-radius: 10px;
  border: 1px solid var(--line); background: var(--bg); font-size: 16px;
}
#dueAddBtn { flex: none; height: 36px; padding: 0 14px; border: 0; border-radius: 10px; background: var(--accent); color: var(--accent-ink); font-weight: 650; }
#dueAddBtn:disabled { opacity: .45; cursor: default; }
/* "Today" / "Tomorrow": the small choice beside Add (only when the Mac allows tomorrow) */
#dueDay {
  flex: none; height: 36px; padding: 0 10px; border-radius: 10px; border: 1px solid var(--line);
  background: none; font-size: 14px; white-space: nowrap;
}
#dueDay[aria-pressed="true"] { background: var(--key-on); border-color: transparent; font-weight: 650; }
#dueDay:disabled { opacity: .45; cursor: default; }
#dueSoon { color: var(--dim); }
li.added .dueNum { color: var(--accent); font-weight: 700; }
#duePanel small { display: block; color: var(--dim); margin: 8px 2px 0; font-size: 12.5px; }

/* Controls */
#deck {
  background: var(--panel); border-top: 1px solid var(--line);
  padding: 8px calc(10px + env(safe-area-inset-right)) calc(8px + env(safe-area-inset-bottom)) calc(10px + env(safe-area-inset-left));
  display: flex; flex-direction: column; gap: 8px;
}
#typing { display: flex; gap: 8px; }
#text {
  flex: 1; min-width: 0; height: 40px; padding: 0 12px; border-radius: 10px;
  border: 1px solid var(--line); background: var(--bg); font-size: 16px;
}
#send { height: 40px; padding: 0 16px; border: 0; border-radius: 10px; background: var(--accent); color: var(--accent-ink); font-weight: 650; }
#send:disabled { opacity: .45; cursor: default; }
#keys { display: flex; gap: 6px; overflow-x: auto; padding-bottom: 2px; scrollbar-width: none; }
#keys::-webkit-scrollbar { display: none; }
.key {
  flex: none; min-width: 44px; height: 38px; padding: 0 11px; border: 0; border-radius: 9px;
  background: var(--key); font-size: 14.5px; white-space: nowrap;
}
.key:active { background: var(--key-on); }
.key.mod[aria-pressed="true"] { background: var(--accent); color: var(--accent-ink); font-weight: 650; }
.gap { flex: none; width: 4px; }
.tool[aria-pressed="true"] { background: var(--accent); color: var(--accent-ink); }
/* A phone on its side: the picture needs every bit of height it can get. */
@media (max-height: 480px) {
  #bar { padding-top: calc(3px + env(safe-area-inset-top)); padding-bottom: 3px; }
  #who { display: flex; align-items: baseline; gap: 8px; }
  .tool { height: 30px; }
  #menu, #duePanel { top: calc(38px + env(safe-area-inset-top)); max-height: calc(100% - 46px); overflow: auto; }
  #deck { flex-direction: row; flex-wrap: wrap; align-items: center; gap: 6px; padding-top: 6px; padding-bottom: calc(6px + env(safe-area-inset-bottom)); }
  #modes { flex: 0 0 310px; }
  #typing { flex: 1; min-width: 200px; }
  #keys { flex-basis: 100%; }
  .seg button { height: 30px; }
  #text, #send { height: 34px; }
  .key { height: 32px; }
}
@media (min-width: 900px) {
  #deck { flex-direction: row; align-items: center; flex-wrap: wrap; }
  #modes { width: 330px; }
  #typing { flex: 1; min-width: 260px; }
  #keys { flex-basis: 100%; }
}
</style>
</head>
<body>
<div id="app">
  <header id="bar">
    <span id="dot" aria-hidden="true"></span>
    <div id="who">
      <div id="name">Mac screen</div>
      <div id="state" role="status" aria-live="polite">Starting</div>
    </div>
    <button class="tool" id="nightBtn" hidden aria-label="Goodnight">&#9790;</button>
    <button class="tool" id="dueBtn" hidden aria-haspopup="true" aria-expanded="false" aria-label="Due today">&#10003;</button>
    <button class="tool" id="hide" aria-pressed="true" aria-label="Show or hide the keys">Keys</button>
    <button class="tool" id="zoomOut" aria-label="Zoom out" disabled>&minus;</button>
    <button class="tool" id="zoomIn" aria-label="Zoom in">+</button>
    <button class="tool" id="more" aria-label="Options" aria-haspopup="true" aria-expanded="false">&#8943;</button>
  </header>

  <div id="menu" hidden>
    <h2>Picture</h2>
    <div class="seg" id="quality" role="group" aria-label="Picture quality">
      <button data-q="low" aria-pressed="false">Low data</button>
      <button data-q="std" aria-pressed="true">Standard</button>
      <button data-q="sharp" aria-pressed="false">Sharp</button>
    </div>
    <small id="weight"></small>
    <hr>
    <button class="row" id="pause">Pause the picture</button>
    <button class="row" id="fresh">Refresh now</button>
    <button class="row danger" id="forget">Forget this Mac in this browser</button>
    <small id="private" hidden>This browser is in a private window, so it won't remember the pairing after you close it.</small>
  </div>

  <div id="duePanel" hidden>
    <div id="dueHead"><h2>Due today</h2><span id="dueSum"></span></div>
    <ol id="dueList"></ol>
    <small id="dueMore" hidden></small>
    <form id="dueAdd" hidden autocomplete="off">
      <input id="dueText" type="text" maxlength="200" placeholder="Add for today" aria-label="Add something for today"
             autocapitalize="sentences" autocomplete="off" enterkeyhint="done">
      <button id="dueDay" type="button" hidden aria-pressed="false" aria-label="Add for today. Tap to add for tomorrow instead">Today</button>
      <button id="dueAddBtn" type="submit" disabled>Add</button>
    </form>
    <small id="dueSoon" hidden></small>
    <small id="dueNote" hidden></small>
  </div>

  <main id="frame">
    <div id="stage" tabindex="0" aria-label="The Mac's screen. Keys you press here go to the Mac.">
    <div id="sheet">
      <div id="pic" hidden>
        <img id="shot" alt="The Mac's screen" draggable="false">
        <svg id="trail" hidden aria-hidden="true"><line id="line" x1="0" y1="0" x2="0" y2="0"/></svg>
        <div id="mark"></div>
      </div>
    </div>
    </div>
    <div id="cover" hidden>
      <div id="card">
        <h1 id="coverTitle"></h1>
        <p id="coverText"></p>
        <ol id="coverSteps" hidden></ol>
        <button class="go" id="coverGo" hidden></button>
        <button class="quiet" id="coverAlt" hidden></button>
      </div>
    </div>
    <div id="toast" role="alert" hidden></div>
  </main>

  <footer id="deck">
    <div class="seg" id="modes" role="group" aria-label="What a tap does">
      <button data-mode="click" aria-pressed="true">Click</button>
      <button data-mode="double" aria-pressed="false">Double</button>
      <button data-mode="right" aria-pressed="false">Right</button>
      <button data-mode="drag" aria-pressed="false">Drag</button>
      <button data-mode="scroll" aria-pressed="false">Scroll</button>
    </div>
    <form id="typing" autocomplete="off">
      <input id="text" type="text" placeholder="Type on the Mac" aria-label="Text to type on the Mac"
             autocapitalize="off" autocorrect="off" autocomplete="off" spellcheck="false" enterkeyhint="send">
      <button id="send" type="submit" disabled>Send</button>
    </form>
    <div id="keys" role="group" aria-label="Keys">
      <button class="key mod" data-mod="cmd" aria-pressed="false" aria-label="Command">&#8984;</button>
      <button class="key mod" data-mod="alt" aria-pressed="false" aria-label="Option">&#8997;</button>
      <button class="key mod" data-mod="ctrl" aria-pressed="false" aria-label="Control">&#8963;</button>
      <button class="key mod" data-mod="shift" aria-pressed="false" aria-label="Shift">&#8679;</button>
      <span class="gap"></span>
      <button class="key" data-key="Return">return</button>
      <button class="key" data-key="BackSpace" aria-label="Delete backwards">&#9003;</button>
      <button class="key" data-key="Escape">esc</button>
      <button class="key" data-key="Tab">tab</button>
      <button class="key" data-key="space">space</button>
      <button class="key" data-key="Left" aria-label="Left arrow">&larr;</button>
      <button class="key" data-key="Up" aria-label="Up arrow">&uarr;</button>
      <button class="key" data-key="Down" aria-label="Down arrow">&darr;</button>
      <button class="key" data-key="Right" aria-label="Right arrow">&rarr;</button>
      <span class="gap"></span>
      <button class="key" data-scroll="up">scroll &uarr;</button>
      <button class="key" data-scroll="down">scroll &darr;</button>
      <span class="gap"></span>
      <button class="key" data-key="cmd+space">&#8984; space</button>
      <button class="key" data-key="cmd+Tab">&#8984; tab</button>
      <button class="key" data-key="cmd+c">&#8984; C</button>
      <button class="key" data-key="cmd+v">&#8984; V</button>
      <button class="key" data-key="cmd+a">&#8984; A</button>
      <button class="key" data-key="cmd+z">&#8984; Z</button>
      <button class="key" data-key="cmd+w">&#8984; W</button>
      <button class="key" data-key="Delete">del</button>
    </div>
  </footer>
</div>

<script>
(function () {
'use strict';

/*CRYPTO-BEGIN*/
// ChaCha20-Poly1305 (RFC 8439) in plain JavaScript. The browser's built-in crypto can't be
// used here: it is switched off on plain http pages, and has no ChaCha20 anyway. The Mac
// uses Apple's CryptoKit for the same cipher; the two are tested against each other.

function rotl(v, n) { return (v << n) | (v >>> (32 - n)); }

function quarter(x, a, b, c, d) {
  x[a] += x[b]; x[d] = rotl(x[d] ^ x[a], 16);
  x[c] += x[d]; x[b] = rotl(x[b] ^ x[c], 12);
  x[a] += x[b]; x[d] = rotl(x[d] ^ x[a], 8);
  x[c] += x[d]; x[b] = rotl(x[b] ^ x[c], 7);
}

function word(bytes, at) {
  return (bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24)) >>> 0;
}

/** XORs `data` with the ChaCha20 keystream, starting at block `counter`. */
function chacha20(key, nonce, counter, data) {
  var state = new Uint32Array(16);
  state[0] = 0x61707865; state[1] = 0x3320646e; state[2] = 0x79622d32; state[3] = 0x6b206574;
  for (var k = 0; k < 8; k++) state[4 + k] = word(key, k * 4);
  state[13] = word(nonce, 0); state[14] = word(nonce, 4); state[15] = word(nonce, 8);
  var x = new Uint32Array(16);
  var out = new Uint8Array(data.length);
  var block = new Uint8Array(64);
  for (var at = 0; at < data.length; at += 64) {
    state[12] = counter++;
    x.set(state);
    for (var round = 0; round < 10; round++) {
      quarter(x, 0, 4, 8, 12); quarter(x, 1, 5, 9, 13); quarter(x, 2, 6, 10, 14); quarter(x, 3, 7, 11, 15);
      quarter(x, 0, 5, 10, 15); quarter(x, 1, 6, 11, 12); quarter(x, 2, 7, 8, 13); quarter(x, 3, 4, 9, 14);
    }
    for (var i = 0; i < 16; i++) {
      var v = (x[i] + state[i]) >>> 0;
      block[i * 4] = v & 255; block[i * 4 + 1] = (v >>> 8) & 255;
      block[i * 4 + 2] = (v >>> 16) & 255; block[i * 4 + 3] = v >>> 24;
    }
    var n = Math.min(64, data.length - at);
    for (var j = 0; j < n; j++) out[at + j] = data[at + j] ^ block[j];
  }
  return out;
}

/** The Poly1305 tag of `message` under a 32-byte one-time key. Numbers are held as ten 13-bit limbs. */
function poly1305(key, message) {
  var rb = new Uint8Array(19);
  rb.set(key.subarray(0, 16));
  rb[3] &= 15; rb[7] &= 15; rb[11] &= 15; rb[15] &= 15;
  rb[4] &= 252; rb[8] &= 252; rb[12] &= 252;
  var r = new Float64Array(10), r5 = new Float64Array(10), h = new Float64Array(10), d = new Float64Array(10);
  var i, j, o, by;
  for (i = 0; i < 10; i++) {
    o = 13 * i; by = o >> 3;
    r[i] = ((rb[by] | (rb[by + 1] << 8) | (rb[by + 2] << 16)) >>> (o & 7)) & 0x1fff;
    r5[i] = r[i] * 5;
  }
  var tmp = new Uint8Array(19);
  for (var at = 0; at < message.length; at += 16) {
    var n = Math.min(16, message.length - at);
    tmp.fill(0);
    for (j = 0; j < n; j++) tmp[j] = message[at + j];
    tmp[n] = 1;
    for (i = 0; i < 10; i++) {
      o = 13 * i; by = o >> 3;
      h[i] += ((tmp[by] | (tmp[by + 1] << 8) | (tmp[by + 2] << 16)) >>> (o & 7)) & 0x1fff;
    }
    for (i = 0; i < 10; i++) {
      var sum = 0;
      for (j = 0; j < 10; j++) sum += h[j] * (j <= i ? r[i - j] : r5[10 + i - j]);
      d[i] = sum;
    }
    var carry = 0;
    for (i = 0; i < 10; i++) {
      d[i] += carry;
      carry = Math.floor(d[i] / 8192);
      h[i] = d[i] - carry * 8192;
    }
    h[0] += carry * 5;
    carry = Math.floor(h[0] / 8192);
    h[0] -= carry * 8192;
    h[1] += carry;
  }
  var total = 0n;
  for (i = 9; i >= 0; i--) total = total * 8192n + BigInt(h[i]);
  total %= (1n << 130n) - 5n;
  var s = 0n;
  for (i = 31; i >= 16; i--) s = (s << 8n) | BigInt(key[i]);
  total = (total + s) & ((1n << 128n) - 1n);
  var tag = new Uint8Array(16);
  for (i = 0; i < 16; i++) { tag[i] = Number(total & 255n); total >>= 8n; }
  return tag;
}

function le64(value, into, at) {
  for (var i = 0; i < 8; i++) { into[at + i] = value % 256; value = Math.floor(value / 256); }
}

function aeadTag(key, nonce, aad, cipher) {
  var polyKey = chacha20(key, nonce, 0, new Uint8Array(32));
  var aadPad = (16 - (aad.length % 16)) % 16, cipherPad = (16 - (cipher.length % 16)) % 16;
  var mac = new Uint8Array(aad.length + aadPad + cipher.length + cipherPad + 16);
  mac.set(aad, 0);
  mac.set(cipher, aad.length + aadPad);
  le64(aad.length, mac, mac.length - 16);
  le64(cipher.length, mac, mac.length - 8);
  return poly1305(polyKey, mac);
}

/** Seals `plain`. The result is nonce (12 bytes), then the ciphertext, then the tag (16 bytes). */
function seal(key, plain, aad, nonce) {
  if (!nonce) { nonce = new Uint8Array(12); crypto.getRandomValues(nonce); }
  var cipher = chacha20(key, nonce, 1, plain);
  var tag = aeadTag(key, nonce, aad, cipher);
  var out = new Uint8Array(12 + cipher.length + 16);
  out.set(nonce, 0); out.set(cipher, 12); out.set(tag, 12 + cipher.length);
  return out;
}

/** Opens a sealed message, or returns null if it isn't genuine. */
function open(key, sealed, aad) {
  if (sealed.length < 28) return null;
  var nonce = sealed.subarray(0, 12);
  var cipher = sealed.subarray(12, sealed.length - 16);
  var tag = sealed.subarray(sealed.length - 16);
  var expect = aeadTag(key, nonce, aad, cipher);
  var differ = 0;
  for (var i = 0; i < 16; i++) differ |= expect[i] ^ tag[i];
  if (differ !== 0) return null;
  return chacha20(key, nonce, 1, cipher);
}

function fromBase64Url(text) {
  if (!/^[A-Za-z0-9_-]*$/.test(text) || text.length % 4 === 1) return null;
  var base = text.replace(/-/g, '+').replace(/_/g, '/');
  while (base.length % 4) base += '=';
  var raw;
  try { raw = atob(base); } catch (e) { return null; }
  var out = new Uint8Array(raw.length);
  for (var i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

function toBase64Url(bytes) {
  var raw = '';
  for (var i = 0; i < bytes.length; i++) raw += String.fromCharCode(bytes[i]);
  return btoa(raw).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function newId() {
  var b = new Uint8Array(16);
  crypto.getRandomValues(b);
  b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128;
  var hex = '';
  for (var i = 0; i < 16; i++) hex += (b[i] + 256).toString(16).slice(1);
  return hex.slice(0, 8) + '-' + hex.slice(8, 12) + '-' + hex.slice(12, 16) + '-' + hex.slice(16, 20) + '-' + hex.slice(20);
}

/** Reads "#ld1.<device>.<key>" from a pairing link. */
function readPairing(fragment) {
  var match = /^#?ld1\.([0-9a-f-]{8,64})\.([A-Za-z0-9_-]{43})$/.exec(fragment || '');
  if (!match) return null;
  var key = fromBase64Url(match[2]);
  if (!key || key.length !== 32) return null;
  return { device: match[1], key: key };
}
/*CRYPTO-END*/

var utf8 = new TextEncoder(), text8 = new TextDecoder();
function $(id) { return document.getElementById(id); }

// ---------------------------------------------------------------- Pairing kept in this browser

var STORE = 'lifedashboard.remote';
var pairing = null;        // { device, key (bytes), name }
var canStore = true;

function loadStored() {
  try {
    var raw = localStorage.getItem(STORE);
    if (!raw) return null;
    var saved = JSON.parse(raw);
    var key = fromBase64Url(String(saved.key || ''));
    if (!saved.device || !key || key.length !== 32) return null;
    return { device: String(saved.device), key: key, name: String(saved.name || '') };
  } catch (e) { return null; }
}

function store() {
  try {
    if (pairing) {
      localStorage.setItem(STORE, JSON.stringify({ device: pairing.device, key: toBase64Url(pairing.key), name: pairing.name || '' }));
    } else {
      localStorage.removeItem(STORE);
    }
    canStore = true;
  } catch (e) { canStore = false; }
  $('private').hidden = canStore;
}

function loadSetting(name, fallback) {
  try { return localStorage.getItem(STORE + '.' + name) || fallback; } catch (e) { return fallback; }
}
function saveSetting(name, value) {
  try { localStorage.setItem(STORE + '.' + name, value); } catch (e) { /* not remembered, still works */ }
}

// ---------------------------------------------------------------- Talking to the Mac

function LinkProblem(kind, message) { this.kind = kind; this.message = message; }

function sleep(ms) { return new Promise(function (done) { setTimeout(done, ms); }); }

function post(body, device, timeout) {
  var stop = new AbortController();
  var timer = setTimeout(function () { stop.abort(); }, timeout);
  return fetch('/rpc', {
    method: 'POST',
    headers: { 'X-LD-Device': device, 'Content-Type': 'application/octet-stream' },
    body: body, cache: 'no-store', credentials: 'omit', redirect: 'error', signal: stop.signal
  }).then(function (reply) { clearTimeout(timer); return reply; },
          function (error) { clearTimeout(timer); throw error; });
}

/** One sealed request to the Mac. Resolves with its result, or rejects with a LinkProblem. */
async function call(method, params, timeout) {
  var who = pairing;
  if (!who) throw new LinkProblem('unpaired', 'This browser isn’t paired.');
  var id = newId();
  var request = { id: id, ts: Date.now() / 1000, method: method, params: params || {} };
  // Sealed once: a retry sends the very same bytes, so the Mac can't carry it out twice.
  var body = seal(who.key, utf8.encode(JSON.stringify(request)), utf8.encode('ld1|req|' + who.device));
  var reply = null;
  for (var attempt = 0; attempt < 2 && !reply; attempt++) {
    try {
      reply = await post(body, who.device, timeout || 15000);
    } catch (e) {
      if (attempt === 1) throw new LinkProblem('unreachable', 'Can’t reach your Mac.');
      await sleep(350);
    }
  }
  if (reply.status === 401) throw new LinkProblem('refused', 'The Mac no longer accepts this browser.');
  if (!reply.ok) throw new LinkProblem('garbled', 'The Mac gave an answer this page didn’t understand.');
  var plain = open(who.key, new Uint8Array(await reply.arrayBuffer()), utf8.encode('ld1|res|' + who.device));
  if (!plain) throw new LinkProblem('garbled', 'The answer didn’t come from your Mac.');
  var answer;
  try { answer = JSON.parse(text8.decode(plain)); } catch (e) { answer = null; }
  if (!answer || answer.id !== id) throw new LinkProblem('garbled', 'The answer was for a different request.');
  if (answer.ok) return answer.result;
  if (answer.code === 'duplicate') return null;      // it arrived the first time
  throw new LinkProblem('rejected', answer.error || 'The Mac said no.');
}

// ---------------------------------------------------------------- What's on screen

var stage = $('stage'), pic = $('pic'), shot = $('shot'), cover = $('cover');
var shotW = 0, shotH = 0, zoom = 1, lastTag = '';
var paused = false, running = false, wantNow = false, coverKind = '';
var lastActivity = Date.now();
var IDLE_MS = 5 * 60 * 1000;

var QUALITY = {
  low:   { edge: 960,  quality: 0.5,  every: 1500, note: 'Smallest picture. Best on mobile data.' },
  std:   { edge: 1440, quality: 0.62, every: 900,  note: 'A balance of clarity and data.' },
  sharp: { edge: 2240, quality: 0.75, every: 900,  note: 'Easiest to read. Uses the most data.' }
};
var quality = QUALITY[loadSetting('quality', 'std')] ? loadSetting('quality', 'std') : 'std';

function setStatus(kind, words) {
  $('dot').className = kind;
  $('state').textContent = words;
}

function showCover(kind, title, words, options) {
  options = options || {};
  coverKind = kind;
  $('coverTitle').textContent = title;
  $('coverText').textContent = words;
  var steps = $('coverSteps');
  steps.textContent = '';
  (options.steps || []).forEach(function (step) {
    var item = document.createElement('li');
    item.textContent = step;
    steps.appendChild(item);
  });
  steps.hidden = !(options.steps && options.steps.length);
  var go = $('coverGo'), alt = $('coverAlt');
  go.hidden = !options.go; go.textContent = options.go || ''; go.onclick = options.onGo || null;
  alt.hidden = !options.alt; alt.textContent = options.alt || ''; alt.onclick = options.onAlt || null;
  cover.hidden = false;
}

function hideCover(kind) {
  if (kind && coverKind !== kind) return;
  coverKind = '';
  cover.hidden = true;
}

var toastTimer = null;
function toast(words) {
  var box = $('toast');
  box.textContent = words;
  box.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(function () { box.hidden = true; }, 4200);
}

function layout(anchor) {
  if (!shotW || !shotH) return;
  var wide = stage.clientWidth, high = stage.clientHeight;
  if (!wide || !high) return;
  var fit = Math.min(wide / shotW, high / shotH);
  var w = Math.max(1, Math.round(shotW * fit * zoom)), h = Math.max(1, Math.round(shotH * fit * zoom));
  pic.style.width = w + 'px';
  pic.style.height = h + 'px';
  if (anchor) {
    // Keep the same spot of the Mac's screen under the same spot of this window.
    var box = stage.getBoundingClientRect();
    stage.scrollLeft = pic.offsetLeft + anchor.fx * w - (anchor.x - box.left);
    stage.scrollTop = pic.offsetTop + anchor.fy * h - (anchor.y - box.top);
  }
  $('zoomOut').disabled = zoom <= 1.001;
  $('zoomIn').disabled = zoom >= 5.999;
}

function setZoom(next, anchor) {
  next = Math.min(6, Math.max(1, next));
  if (!anchor) {
    var box = stage.getBoundingClientRect();
    var mid = { x: box.left + box.width / 2, y: box.top + box.height / 2 };
    var at = fraction(mid.x, mid.y, true);
    anchor = { fx: at.fx, fy: at.fy, x: mid.x, y: mid.y };
  }
  zoom = next;
  layout(anchor);
}

/** Where a point of this window falls on the Mac's screen, as fractions of its width and height. */
function fraction(clientX, clientY, loose) {
  var box = pic.getBoundingClientRect();
  if (!box.width || !box.height) return null;
  var fx = (clientX - box.left) / box.width, fy = (clientY - box.top) / box.height;
  if (!loose && (fx < 0 || fx > 1 || fy < 0 || fy > 1)) return null;
  return { fx: Math.min(1, Math.max(0, fx)), fy: Math.min(1, Math.max(0, fy)) };
}

function showMark(at) {
  var mark = $('mark');
  mark.style.left = (at.fx * 100) + '%';
  mark.style.top = (at.fy * 100) + '%';
  mark.classList.remove('show');
  void mark.offsetWidth;
  mark.classList.add('show');
}

function showTrail(from, to) {
  var trail = $('trail'), line = $('line');
  // An SVG element has no "hidden" property of its own, so the attribute is set directly.
  if (!from || !to) { trail.setAttribute('hidden', ''); return; }
  var box = pic.getBoundingClientRect();
  line.setAttribute('x1', from.fx * box.width); line.setAttribute('y1', from.fy * box.height);
  line.setAttribute('x2', to.fx * box.width); line.setAttribute('y2', to.fy * box.height);
  trail.removeAttribute('hidden');
}

function touchActivity() {
  lastActivity = Date.now();
}

async function frames() {
  if (running) return;
  running = true;
  var misses = 0;
  while (pairing) {
    if (document.hidden || paused) { await sleep(300); continue; }
    if (Date.now() - lastActivity > IDLE_MS) {
      paused = true;
      setStatus('', 'Paused');
      showCover('paused', 'Paused', 'The picture stops after five minutes without a tap, so it doesn’t use data in your pocket.',
                { go: 'Carry on', onGo: resume });
      continue;
    }
    var q = QUALITY[quality];
    var wait = q.every;
    var who = pairing;
    try {
      var view = await call('screen.view', { edge: q.edge, quality: q.quality, tag: lastTag }, 25000);
      if (pairing !== who) break;
      misses = 0;
      if (view && view.jpeg) {
        shot.src = 'data:image/jpeg;base64,' + view.jpeg;
        lastTag = view.tag || '';
        if (view.width !== shotW || view.height !== shotH) {
          shotW = view.width; shotH = view.height;
          pic.hidden = false;
          layout();
        }
      } else if (view && view.same) {
        wait = Math.max(wait, 1200);        // nothing moved: ease off a little
      }
      stage.classList.remove('stale');
      hideCover('problem'); hideCover('unreachable');
      if (!hinted && window.innerWidth < 500 && window.innerHeight > window.innerWidth && loadSetting('hint', '') !== 'seen') {
        hinted = true;
        saveSetting('hint', 'seen');
        toast('Turn the phone sideways, or pinch, for a bigger picture.');
      }
      setStatus('live', view && view.canControl === false ? 'Live, view only' : 'Live');
      if (view && view.canControl === false && !warnedControl) {
        warnedControl = true;
        toast('You can watch, but clicks and typing need Accessibility allowed for Life Dashboard on the Mac.');
      }
    } catch (problem) {
      if (pairing !== who) break;           // forgotten or re-paired while this was in the air
      misses++;
      if (problem.kind === 'refused' || problem.kind === 'unpaired') { unpaired(true); break; }
      stage.classList.add('stale');
      if (problem.kind === 'unreachable') {
        setStatus('bad', 'Can’t reach your Mac. Trying again');
        if (misses >= 2) {
          showCover('unreachable', 'Can’t reach your Mac',
            'It may be asleep, Life Dashboard may be closed, or this device isn’t on a network that can see it. Away from home, turn on your VPN (such as Tailscale) first.',
            { go: 'Try now', onGo: function () { wantNow = true; } });
        }
        wait = Math.min(8000, 1500 * misses);
      } else {
        setStatus('bad', 'The Mac can’t show its screen');
        showCover('problem', 'Can’t show the screen', problem.message, { go: 'Try again', onGo: function () { wantNow = true; } });
        wait = 4000;
      }
    }
    var slept = 0;
    while (slept < wait && !wantNow && pairing) { await sleep(60); slept += 60; }
    wantNow = false;
  }
  running = false;
}
var warnedControl = false, hinted = false;

function resume() {
  touchActivity();
  paused = false;
  hideCover('paused');
  setStatus('', 'Connecting');
  wantNow = true;
  $('pause').textContent = 'Pause the picture';
}

function unpaired(wasRefused) {
  pairing = null;
  due = null;
  $('dueBtn').hidden = true;
  setDue(false);
  $('nightBtn').hidden = true;
  if (wasRefused) store();
  shotW = shotH = 0; lastTag = '';
  pic.hidden = true;
  shot.removeAttribute('src');
  stage.classList.remove('stale');
  $('name').textContent = 'Mac screen';
  setStatus(wasRefused ? 'bad' : '', wasRefused ? 'Not paired any more' : 'Not paired');
  showCover('unpaired',
    wasRefused ? 'This browser is no longer paired' : 'Pair this browser with your Mac',
    wasRefused ? 'The Mac stopped accepting it. To use this page again:' : 'This page shows your Mac’s screen and lets you click and type on it. To start:',
    { steps: [
        'On your Mac, open Life Dashboard.',
        'Go to Settings, iPhone, and choose Pair a browser.',
        'Scan the code it shows with this device’s camera, or open the link it copies.'
      ] });
}

// ---------------------------------------------------------------- Doing things on the Mac

var chain = Promise.resolve();

/** Sends one action. Actions go one at a time, in the order they were made. */
function act(params) {
  touchActivity();
  if (!pairing) return chain;
  if (paused) resume();
  chain = chain.then(async function () {
    var who = pairing;
    if (!who) return;
    try {
      await call('screen.do', params, 30000);
    } catch (problem) {
      if (pairing !== who) return;
      if (problem.kind === 'refused') { unpaired(true); return; }
      toast(problem.kind === 'unreachable' ? 'That didn’t reach your Mac.' : problem.message);
    }
    wantNow = true;
  });
  return chain;
}

var mode = 'click';
var mods = { cmd: false, alt: false, ctrl: false, shift: false };

function anyMod() { return mods.cmd || mods.alt || mods.ctrl || mods.shift; }

function chord(key) {
  var parts = [];
  ['cmd', 'ctrl', 'alt', 'shift'].forEach(function (name) { if (mods[name]) parts.push(name); });
  parts.push(key);
  return parts.join('+');
}

function clearMods() {
  Object.keys(mods).forEach(function (name) { mods[name] = false; });
  document.querySelectorAll('.mod').forEach(function (button) { button.setAttribute('aria-pressed', 'false'); });
}

function pressKey(key) {
  act({ action: 'key', text: chord(key) });
  clearMods();
}

var lastSpot = { fx: 0.5, fy: 0.5 };

function point(at, how) {
  lastSpot = at;
  showMark(at);
  var action = how === 'double' ? 'doubleClick' : (how === 'right' ? 'rightClick' : 'click');
  act({ action: action, fx: at.fx, fy: at.fy });
}

function dragBetween(from, to) {
  lastSpot = to;
  showMark(to);
  act({ action: 'drag', fx: from.fx, fy: from.fy, tx: to.fx, ty: to.fy });
}

// Scrolling is gathered up and sent a few times a second, however fast the finger or wheel moves.
var scrollOwed = { x: 0, y: 0 }, scrollBusy = false, scrollAt = null;

function owe(dx, dy, at) {
  scrollOwed.x += dx; scrollOwed.y += dy;
  if (at) scrollAt = at;
  if (!scrollBusy) pumpScroll();
}

async function pumpScroll() {
  scrollBusy = true;
  while (Math.abs(scrollOwed.x) >= 1 || Math.abs(scrollOwed.y) >= 1) {
    var vertical = Math.abs(scrollOwed.y) >= Math.abs(scrollOwed.x);
    var owed = vertical ? scrollOwed.y : scrollOwed.x;
    var amount = Math.min(10, Math.max(1, Math.round(Math.abs(owed))));
    if (vertical) scrollOwed.y = 0; else scrollOwed.x = 0;
    var params = { action: 'scroll', amount: amount,
                   direction: vertical ? (owed > 0 ? 'down' : 'up') : (owed > 0 ? 'right' : 'left') };
    var at = scrollAt || lastSpot;
    params.fx = at.fx; params.fy = at.fy;
    await act(params);
  }
  scrollBusy = false;
}

// ---------------------------------------------------------------- Fingers

var finger = null, pinch = null, longTimer = null, lastTouchAt = 0;

function spread(touches) {
  var dx = touches[0].clientX - touches[1].clientX, dy = touches[0].clientY - touches[1].clientY;
  return Math.sqrt(dx * dx + dy * dy);
}

function endFinger() {
  clearTimeout(longTimer);
  finger = null;
  showTrail(null);
}

stage.addEventListener('touchstart', function (event) {
  lastTouchAt = Date.now();
  touchActivity();
  if (!cover.hidden || pic.hidden) return;
  if (event.touches.length === 2) {
    endFinger();
    var a = event.touches[0], b = event.touches[1];
    var mid = { x: (a.clientX + b.clientX) / 2, y: (a.clientY + b.clientY) / 2 };
    var at = fraction(mid.x, mid.y, true);
    pinch = { from: spread(event.touches) || 1, zoom: zoom, fx: at.fx, fy: at.fy };
    event.preventDefault();
    return;
  }
  if (event.touches.length !== 1) { endFinger(); return; }
  var touch = event.touches[0];
  var start = fraction(touch.clientX, touch.clientY, false);
  if (!start) return;
  finger = { x0: touch.clientX, y0: touch.clientY, x: touch.clientX, y: touch.clientY, at: start,
             began: Date.now(), moved: false, held: false, mode: mode, lastY: touch.clientY, lastX: touch.clientX };
  if (mode === 'drag' || mode === 'scroll') {
    event.preventDefault();
  } else {
    longTimer = setTimeout(function () {
      if (finger && !finger.moved) {
        finger.held = true;
        if (navigator.vibrate) { try { navigator.vibrate(12); } catch (e) { /* no buzz */ } }
        point(finger.at, 'right');
      }
    }, 600);
  }
}, { passive: false });

stage.addEventListener('touchmove', function (event) {
  lastTouchAt = Date.now();
  if (pinch && event.touches.length === 2) {
    event.preventDefault();
    var a = event.touches[0], b = event.touches[1];
    zoom = Math.min(6, Math.max(1, pinch.zoom * spread(event.touches) / pinch.from));
    layout({ fx: pinch.fx, fy: pinch.fy, x: (a.clientX + b.clientX) / 2, y: (a.clientY + b.clientY) / 2 });
    return;
  }
  if (!finger || event.touches.length !== 1) return;
  var touch = event.touches[0];
  finger.x = touch.clientX; finger.y = touch.clientY;
  if (!finger.moved && Math.abs(finger.x - finger.x0) + Math.abs(finger.y - finger.y0) > 10) {
    finger.moved = true;
    clearTimeout(longTimer);
  }
  if (finger.mode === 'drag') {
    event.preventDefault();
    if (finger.moved) showTrail(finger.at, fraction(finger.x, finger.y, true));
  } else if (finger.mode === 'scroll') {
    event.preventDefault();
    // A finger moving up the glass moves the page up, as it does on the phone itself.
    owe((finger.lastX - finger.x) / 28, (finger.lastY - finger.y) / 28, finger.at);
    finger.lastX = finger.x; finger.lastY = finger.y;
  }
}, { passive: false });

stage.addEventListener('touchend', function (event) {
  lastTouchAt = Date.now();
  if (pinch) {
    if (event.touches.length < 2) pinch = null;
    event.preventDefault();
    return;
  }
  if (!finger) return;
  var done = finger;
  endFinger();
  if (event.touches.length) return;
  if (done.held) { event.preventDefault(); return; }
  if (done.mode === 'drag') {
    event.preventDefault();
    if (done.moved) dragBetween(done.at, fraction(done.x, done.y, true));
    else point(done.at, 'click');
  } else if (done.mode === 'scroll') {
    event.preventDefault();
  } else if (!done.moved && Date.now() - done.began < 600) {
    event.preventDefault();          // stops the browser inventing a mouse click as well
    point(done.at, done.mode);
  }
}, { passive: false });

stage.addEventListener('touchcancel', function () { pinch = null; endFinger(); });
// Safari's own pinch would zoom the whole page, controls and all.
document.addEventListener('gesturestart', function (event) { event.preventDefault(); });

// ---------------------------------------------------------------- Mouse and trackpad

var mouse = null;
function fromTouch() { return Date.now() - lastTouchAt < 900; }

stage.addEventListener('mousedown', function (event) {
  if (fromTouch() || event.button !== 0 || !cover.hidden || pic.hidden) return;
  var start = fraction(event.clientX, event.clientY, false);
  if (!start) return;
  touchActivity();
  mouse = { x0: event.clientX, y0: event.clientY, at: start, moved: false, clicks: event.detail };
  event.preventDefault();
  stage.focus({ preventScroll: true });
});

window.addEventListener('mousemove', function (event) {
  if (!mouse) return;
  if (!mouse.moved && Math.abs(event.clientX - mouse.x0) + Math.abs(event.clientY - mouse.y0) > 6) mouse.moved = true;
  if (mouse.moved) showTrail(mouse.at, fraction(event.clientX, event.clientY, true));
});

window.addEventListener('mouseup', function (event) {
  if (!mouse) return;
  var done = mouse;
  mouse = null;
  showTrail(null);
  if (done.moved) { dragBetween(done.at, fraction(event.clientX, event.clientY, true)); return; }
  if (mode === 'click' || mode === 'drag' || mode === 'scroll') point(done.at, done.clicks >= 2 ? 'double' : 'click');
  else point(done.at, mode);
});

stage.addEventListener('contextmenu', function (event) {
  if (pic.hidden || !cover.hidden) return;
  event.preventDefault();
  if (fromTouch()) return;
  var at = fraction(event.clientX, event.clientY, false);
  if (at) point(at, 'right');
});

stage.addEventListener('wheel', function (event) {
  if (pic.hidden || !cover.hidden) return;
  var at = fraction(event.clientX, event.clientY, false);
  if (!at) return;
  event.preventDefault();
  touchActivity();
  if (event.ctrlKey) {              // a pinch on a trackpad
    setZoom(zoom * Math.exp(-event.deltaY / 120), { fx: at.fx, fy: at.fy, x: event.clientX, y: event.clientY });
    return;
  }
  var unit = event.deltaMode === 1 ? 1 : 1 / 40;
  owe(event.deltaX * unit, event.deltaY * unit, at);
}, { passive: false });

// ---------------------------------------------------------------- A real keyboard

var typed = '', typedTimer = null;

function flushTyped() {
  clearTimeout(typedTimer);
  if (!typed) return;
  var text = typed;
  typed = '';
  act({ action: 'type', text: text });
}

var NAMED = {
  Enter: 'Return', Backspace: 'BackSpace', Delete: 'Delete', Escape: 'Escape', Tab: 'Tab',
  ArrowLeft: 'Left', ArrowRight: 'Right', ArrowUp: 'Up', ArrowDown: 'Down',
  Home: 'Home', End: 'End', PageUp: 'Page_Up', PageDown: 'Page_Down'
};
var CODES = {
  Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Backslash: '\\', Semicolon: ';',
  Quote: '\'', Comma: ',', Period: '.', Slash: '/', Backquote: '`', Space: 'space'
};

function keyName(event) {
  if (NAMED[event.key]) return NAMED[event.key];
  if (/^F([1-9]|1[0-2])$/.test(event.key)) return event.key;
  var code = event.code || '';
  if (/^Key[A-Z]$/.test(code)) return code.slice(3).toLowerCase();
  if (/^Digit[0-9]$/.test(code)) return code.slice(5);
  if (CODES[code]) return CODES[code];
  return null;
}

stage.addEventListener('keydown', function (event) {
  if (event.isComposing || !pairing || !cover.hidden || pic.hidden || !$('menu').hidden) return;
  if (['Shift', 'Control', 'Alt', 'Meta', 'CapsLock', 'Dead', 'Unidentified', 'Process'].indexOf(event.key) >= 0) return;
  var command = event.metaKey || event.ctrlKey;
  if (!command && event.key.length === 1) {
    // An ordinary character, including ones made with Option or Shift.
    event.preventDefault();
    typed += event.key;
    clearTimeout(typedTimer);
    typedTimer = setTimeout(flushTyped, 90);
    return;
  }
  var name = keyName(event);
  if (!name) return;
  event.preventDefault();
  flushTyped();
  var parts = [];
  if (event.metaKey) parts.push('cmd');
  if (event.ctrlKey) parts.push('ctrl');
  if (event.altKey) parts.push('alt');
  if (event.shiftKey) parts.push('shift');
  parts.push(name);
  act({ action: 'key', text: parts.join('+') });
});

// ---------------------------------------------------------------- The controls underneath

document.querySelectorAll('#modes button').forEach(function (button) {
  button.addEventListener('click', function () {
    mode = button.getAttribute('data-mode');
    document.querySelectorAll('#modes button').forEach(function (other) {
      other.setAttribute('aria-pressed', other === button ? 'true' : 'false');
    });
    stage.classList.toggle('grab', mode === 'drag' || mode === 'scroll');
  });
});

var field = $('text');
field.addEventListener('input', function () { $('send').disabled = !field.value; touchActivity(); });

$('typing').addEventListener('submit', function (event) {
  event.preventDefault();
  var text = field.value;
  if (!text) return;
  field.value = '';
  $('send').disabled = true;
  if (anyMod() && Array.from(text).length === 1) {
    pressKey(text === ' ' ? 'space' : text.toLowerCase());
  } else {
    clearMods();
    act({ action: 'type', text: text });
  }
});

document.querySelectorAll('#keys button').forEach(function (button) {
  // Keeps the on-screen keyboard up while keys are pressed.
  button.addEventListener('mousedown', function (event) { event.preventDefault(); });
  button.addEventListener('click', function () {
    var mod = button.getAttribute('data-mod'), key = button.getAttribute('data-key'), way = button.getAttribute('data-scroll');
    if (mod) {
      mods[mod] = !mods[mod];
      button.setAttribute('aria-pressed', mods[mod] ? 'true' : 'false');
      touchActivity();
    } else if (key) {
      pressKey(key);
    } else if (way) {
      owe(0, way === 'down' ? 4 : -4, null);
    }
  });
});

function showDeck(shown) {
  $('deck').hidden = !shown;
  $('hide').setAttribute('aria-pressed', shown ? 'true' : 'false');
  saveSetting('keys', shown ? 'shown' : 'hidden');
  fitWindow();
}
$('hide').addEventListener('click', function () { touchActivity(); showDeck($('deck').hidden); });

$('zoomIn').addEventListener('click', function () { touchActivity(); setZoom(zoom * 1.6); });
$('zoomOut').addEventListener('click', function () { touchActivity(); setZoom(zoom / 1.6 < 1.05 ? 1 : zoom / 1.6); });

function showQuality() {
  document.querySelectorAll('#quality button').forEach(function (button) {
    button.setAttribute('aria-pressed', button.getAttribute('data-q') === quality ? 'true' : 'false');
  });
  $('weight').textContent = QUALITY[quality].note;
}

document.querySelectorAll('#quality button').forEach(function (button) {
  button.addEventListener('click', function () {
    quality = button.getAttribute('data-q');
    saveSetting('quality', quality);
    lastTag = '';
    wantNow = true;
    showQuality();
  });
});

function setMenu(open) {
  $('menu').hidden = !open;
  $('more').setAttribute('aria-expanded', open ? 'true' : 'false');
}
$('more').addEventListener('click', function (event) { event.stopPropagation(); setDue(false); setMenu($('menu').hidden); });
document.addEventListener('click', function (event) {
  if (!$('menu').hidden && !$('menu').contains(event.target)) setMenu(false);
});
document.addEventListener('keydown', function (event) { if (event.key === 'Escape' && !$('menu').hidden) setMenu(false); });

$('pause').addEventListener('click', function () {
  setMenu(false);
  if (!pairing) return;
  if (paused) { resume(); return; }
  paused = true;
  setStatus('', 'Paused');
  $('pause').textContent = 'Carry on';
  showCover('paused', 'Paused', 'The picture has stopped. Nothing is being sent or received.', { go: 'Carry on', onGo: resume });
});

$('fresh').addEventListener('click', function () {
  setMenu(false);
  touchActivity();
  lastTag = '';
  if (paused) resume(); else wantNow = true;
});

var forgetArmed = false;
$('forget').addEventListener('click', function () {
  if (!forgetArmed) {
    forgetArmed = true;
    $('forget').textContent = 'Tap again to forget this Mac';
    setTimeout(function () { forgetArmed = false; $('forget').textContent = 'Forget this Mac in this browser'; }, 4000);
    return;
  }
  forgetArmed = false;
  $('forget').textContent = 'Forget this Mac in this browser';
  setMenu(false);
  var leaving = pairing;
  if (leaving) {
    // Tells the Mac to stop accepting this browser too. If it can't be reached, remove it there.
    call('pair.forget', {}, 5000).catch(function () { /* removed here regardless */ });
  }
  setTimeout(function () {
    pairing = null;
    store();
    unpaired(false);
  }, leaving ? 250 : 0);
});

// ---------------------------------------------------------------- Due today (only when the Mac allows it)

// The Mac's "Due today" list: a count in the top bar, and the top three with a tick. The Mac
// answers on = false (and the button stays hidden) unless "Due today on the Mac screen web page"
// is switched on there. It's read when the page starts, every two minutes while it's in use,
// and each time the list is opened. Pausing the picture pauses this too.
var DUE_EVERY = 2 * 60 * 1000;
var due = null;            // the Mac's last answer
var dueTicked = {};        // lines ticked here since the list was opened, so they can be taken back
var dueMoved = {};         // lines moved to tomorrow here since the list was opened, so they can be put back
var dueAdded = {};         // lines added here since the list was opened, so they stay in sight
var dueTomorrow = false;   // the add box puts things on tomorrow's list (the Today / Tomorrow choice)
var dueForTomorrow = [];   // titles added for tomorrow since the list was opened
var dueGone = false;       // the Mac doesn't offer it (an older Life Dashboard)
var dueBusy = false;

function dueSay(answer) {
  due = answer;
  var button = $('dueBtn');
  if (!answer || !answer.on) {
    button.hidden = true;
    setDue(false);
    return;
  }
  button.hidden = false;
  button.className = 'tool' + (answer.overdue > 0 ? ' over' : answer.left === 0 ? ' clear' : '');
  button.textContent = answer.left > 0 ? '✓ ' + answer.left : '✓';
  button.setAttribute('aria-label', 'Due today: ' + answer.summary);
  if (!$('duePanel').hidden) dueDraw();
}

function dueDraw() {
  var answer = due;
  if (!answer) return;
  var sum = $('dueSum');
  sum.textContent = answer.left === 0 ? 'All done' : answer.summary;
  sum.className = answer.overdue > 0 ? 'over' : answer.left === 0 ? 'clear' : '';
  var list = $('dueList');
  list.textContent = '';
  var shown = answer.lines.slice();
  [dueAdded, dueTicked, dueMoved].forEach(function (kept) {
    Object.keys(kept).forEach(function (id) {
      if (!shown.some(function (line) { return line.id === id; })) shown.push(kept[id]);
    });
  });
  shown.forEach(function (line, index) {
    var done = !!dueTicked[line.id];
    var moved = !!dueMoved[line.id];
    var item = document.createElement('li');
    if (done) item.className = 'done';
    if (moved) item.className = 'moved';
    if (dueAdded[line.id] && !done && !moved) item.className = 'added';
    var number = document.createElement('span');
    number.className = 'dueNum';
    number.textContent = String(index + 1);
    var tick = document.createElement('button');
    tick.className = 'dueTick';
    tick.textContent = '✓';
    tick.disabled = !answer.canTick || dueBusy || moved;
    tick.setAttribute('aria-label', (done ? 'Take back the tick on ' : 'Tick off ') + line.title);
    tick.setAttribute('aria-pressed', done ? 'true' : 'false');
    tick.addEventListener('click', function (event) { event.stopPropagation(); dueToggle(line); });
    var words = document.createElement('div');
    words.className = 'dueText';
    var title = document.createElement('div');
    title.className = 'dueTitle';
    title.textContent = line.title;
    var sub = document.createElement('div');
    sub.className = 'dueSub' + (line.overdue && !done && !moved ? ' over' : '');
    sub.textContent = done ? 'Done' : moved ? 'Moved to tomorrow'
      : (dueAdded[line.id] ? 'Just added · ' : '') + line.place + ' · ' + line.when;
    words.appendChild(title);
    words.appendChild(sub);
    item.appendChild(number);
    item.appendChild(tick);
    item.appendChild(words);
    if (answer.canMove) {
      var later = document.createElement('button');
      later.className = 'dueLater';
      later.textContent = moved ? '↺' : '→';
      later.disabled = dueBusy || done;
      later.setAttribute('aria-label', (moved ? 'Put back on its old date: ' : 'Move to tomorrow: ') + line.title);
      later.title = moved ? 'Put it back' : 'Tomorrow';
      later.addEventListener('click', function (event) { event.stopPropagation(); dueLater(line); });
      item.appendChild(later);
    }
    list.appendChild(item);
  });
  list.hidden = shown.length === 0;
  // The add box: only when the Mac sends canAdd (newer Life Dashboard) and has it switched on.
  $('dueAdd').hidden = !answer.canAdd;
  $('dueAddBtn').disabled = dueBusy || !$('dueText').value.trim();
  dueDrawDay();
  // Lines added here that are past the top three are shown already, so they aren't "more".
  var extra = Object.keys(dueAdded).filter(function (id) {
    return !dueTicked[id] && !dueMoved[id] && !answer.lines.some(function (line) { return line.id === id; });
  }).length;
  var more = Math.max(0, (answer.more || 0) - extra);
  $('dueMore').hidden = !(more > 0);
  $('dueMore').textContent = more > 0 ? 'And ' + more + ' more on the Mac.' : '';
  var note = $('dueNote');
  note.hidden = answer.canTick;
  note.textContent = answer.canTick ? '' : 'Ticking from here is switched off on the Mac.';
  if (answer.canTick && answer.canMove === false && answer.lines.length > 0) {
    // Only said when the Mac sends canMove (newer Life Dashboard) and has it switched off.
    note.hidden = false;
    note.textContent = 'Moving to tomorrow from here is switched off on the Mac.';
  }
}

async function dueRefresh(force) {
  if (!pairing || dueGone || dueBusy) return;
  if (!force && (paused || document.hidden || Date.now() - lastActivity > IDLE_MS)) return;
  try {
    var answer = await call('due.get', {}, 15000);
    if (answer) dueSay(answer);
  } catch (problem) {
    if (problem.kind === 'rejected') { dueGone = true; dueSay(null); }
    // Can't reach the Mac: keep the last count; the screen's own status already says so.
  }
}

async function dueToggle(line) {
  if (dueBusy || !due || !due.canTick) return;
  touchActivity();
  var wasDone = !!dueTicked[line.id];
  dueBusy = true;
  dueDraw();
  try {
    var answer = await call(wasDone ? 'due.untick' : 'due.tick', { id: line.id }, 15000);
    if (wasDone) delete dueTicked[line.id]; else dueTicked[line.id] = line;
    dueBusy = false;
    if (answer) dueSay(answer); else dueDraw();
  } catch (problem) {
    dueBusy = false;
    dueDraw();
    toast(problem.message || 'Couldn’t change that on the Mac.');
    dueRefresh(true);
  }
}

// Moves a line to tomorrow on the Mac, or puts it back when it was moved here.
async function dueLater(line) {
  if (dueBusy || !due || !due.canMove) return;
  touchActivity();
  var wasMoved = !!dueMoved[line.id];
  dueBusy = true;
  dueDraw();
  try {
    var answer = await call(wasMoved ? 'due.unlater' : 'due.later', { id: line.id }, 15000);
    if (wasMoved) delete dueMoved[line.id]; else dueMoved[line.id] = line;
    dueBusy = false;
    if (answer) dueSay(answer); else dueDraw();
  } catch (problem) {
    dueBusy = false;
    dueDraw();
    toast(problem.message || 'Couldn’t move that on the Mac.');
    dueRefresh(true);
  }
}

// The Today / Tomorrow choice beside Add: only when the Mac sends canAddTomorrow (newer Life
// Dashboard, switched on). When it's gone the box goes back to today.
function dueDrawDay() {
  var answer = due;
  var allowed = !!(answer && answer.canAdd && answer.canAddTomorrow);
  if (!allowed) dueTomorrow = false;
  var button = $('dueDay');
  button.hidden = !allowed;
  button.disabled = dueBusy;
  button.textContent = dueTomorrow ? 'Tomorrow' : 'Today';
  button.setAttribute('aria-pressed', dueTomorrow ? 'true' : 'false');
  button.setAttribute('aria-label', dueTomorrow
    ? 'Add for tomorrow. Tap to add for today instead'
    : 'Add for today. Tap to add for tomorrow instead');
  var box = $('dueText');
  // The button already says the day, so the box keeps its hint short enough for a phone.
  box.placeholder = allowed ? 'Add something' : 'Add for today';
  box.setAttribute('aria-label', dueTomorrow ? 'Add something for tomorrow' : 'Add something for today');
  // What was put on tomorrow's list from here, so it isn't a mystery that it's not in the list above.
  var soon = $('dueSoon');
  soon.hidden = dueForTomorrow.length === 0;
  soon.textContent = dueForTomorrow.length ? 'For tomorrow: ' + dueForTomorrow.join(', ') : '';
}

$('dueDay').addEventListener('click', function (event) {
  event.stopPropagation();
  if (dueBusy) return;
  touchActivity();
  dueTomorrow = !dueTomorrow;
  dueDrawDay();
  $('dueText').focus();
});

// Adds something for today on the Mac (Tasks, or Reminders if the Mac is set to), from the box at the bottom.
async function dueAdd() {
  var box = $('dueText');
  var title = box.value.trim();
  if (dueBusy || !due || !due.canAdd || !title) return;
  touchActivity();
  dueBusy = true;
  dueDraw();
  try {
    var tomorrow = dueTomorrow && !!due.canAddTomorrow;
    var answer = await call('due.add', tomorrow ? { title: title, day: 'tomorrow' } : { title: title }, 15000);
    box.value = '';
    dueBusy = false;
    if (tomorrow) dueForTomorrow.push(title);
    if (answer && answer.added) dueAdded[answer.added.id] = answer.added;
    if (answer) dueSay(answer); else dueDraw();
    $('dueAddBtn').disabled = true;
    toast((answer && answer.addedNote) || (tomorrow ? 'Added on the Mac for tomorrow.' : 'Added on the Mac.'));
  } catch (problem) {
    dueBusy = false;
    dueDraw();
    toast(problem.message || 'Couldn’t add that on the Mac.');
    dueRefresh(true);
  }
}

$('dueText').addEventListener('input', function () {
  $('dueAddBtn').disabled = dueBusy || !$('dueText').value.trim();
  touchActivity();
});
$('dueAdd').addEventListener('submit', function (event) {
  event.preventDefault();
  event.stopPropagation();
  dueAdd();
});

function setDue(open) {
  var panel = $('duePanel');
  if (!open) {
    if (!panel.hidden) { dueTicked = {}; dueMoved = {}; dueAdded = {}; dueForTomorrow = []; dueTomorrow = false; }
    panel.hidden = true;
    $('dueBtn').setAttribute('aria-expanded', 'false');
    return;
  }
  setMenu(false);
  dueTicked = {};
  dueMoved = {};
  dueAdded = {};
  dueForTomorrow = [];
  dueTomorrow = false;
  panel.hidden = false;
  $('dueBtn').setAttribute('aria-expanded', 'true');
  dueDraw();
  dueRefresh(true);
}

$('dueBtn').addEventListener('click', function (event) {
  event.stopPropagation();
  touchActivity();
  setDue($('duePanel').hidden);
});
document.addEventListener('click', function (event) {
  if (!$('duePanel').hidden && !$('duePanel').contains(event.target)) setDue(false);
});
document.addEventListener('keydown', function (event) { if (event.key === 'Escape' && !$('duePanel').hidden) setDue(false); });
setInterval(function () { dueRefresh(false); }, DUE_EVERY);

// ---------------------------------------------------------------- Goodnight (only when the Mac allows it)

// A moon in the top bar in the evening that does the same as "Hey Joey, goodnight" on the Mac:
// tomorrow at the top of the Mac's screen, then tonight's bedtime countdown if that's on there.
// The Mac answers on = false unless "Goodnight on the Mac screen web page" is switched on, and
// says when to show the moon (the evening, tapped in, and it would do something). It's asked
// along with Due today: when the page starts, every two minutes while in use, and on coming back.
// It can only start the lock on the Mac, never unlock it.
var nightGone = false;     // the Mac doesn't offer it (an older Life Dashboard)
var nightBusy = false;

function nightSay(answer) {
  var button = $('nightBtn');
  var show = !!(answer && answer.on && answer.show);
  button.hidden = !show;
  if (show) {
    button.title = answer.hint || 'Goodnight';
    button.setAttribute('aria-label', answer.hint || 'Goodnight');
  }
}

async function nightRefresh(force) {
  if (!pairing || nightGone || nightBusy) return;
  if (!force && (paused || document.hidden || Date.now() - lastActivity > IDLE_MS)) return;
  try {
    var answer = await call('goodnight.get', {}, 15000);
    if (answer) nightSay(answer);
  } catch (problem) {
    if (problem.kind === 'rejected') { nightGone = true; nightSay(null); }
  }
}

async function nightGo() {
  if (nightBusy) return;
  touchActivity();
  nightBusy = true;
  $('nightBtn').disabled = true;
  try {
    var answer = await call('goodnight.do', {}, 15000);
    if (answer) {
      nightSay(answer);
      toast(answer.on ? (answer.note || 'Goodnight') : 'Goodnight from this page is switched off on the Mac.');
    } else {
      toast('Goodnight');
    }
  } catch (problem) {
    toast(problem.message || 'Couldn’t say goodnight on the Mac.');
  }
  nightBusy = false;
  $('nightBtn').disabled = false;
  nightRefresh(true);
}

$('nightBtn').addEventListener('click', function (event) {
  event.stopPropagation();
  setDue(false);
  setMenu(false);
  nightGo();
});
setInterval(function () { nightRefresh(false); }, DUE_EVERY);

// ---------------------------------------------------------------- Fitting the window, and the phone's keyboard

function fitWindow() {
  var view = window.visualViewport;
  var app = $('app');
  if (view) {
    app.style.height = view.height + 'px';
    app.style.transform = 'translateY(' + view.offsetTop + 'px)';
  }
  layout();
}
if (window.visualViewport) {
  window.visualViewport.addEventListener('resize', fitWindow);
  window.visualViewport.addEventListener('scroll', fitWindow);
}
window.addEventListener('resize', fitWindow);
window.addEventListener('orientationchange', function () { setTimeout(fitWindow, 250); });
document.addEventListener('visibilitychange', function () {
  if (!document.hidden) { touchActivity(); wantNow = true; dueRefresh(false); nightRefresh(false); }
});

// ---------------------------------------------------------------- Starting up

function browserName() {
  var agent = navigator.userAgent || '';
  var device = /iPhone/.test(agent) ? 'iPhone' : /iPad/.test(agent) ? 'iPad' : /Android/.test(agent) ? 'Android'
    : /Macintosh/.test(agent) ? 'Mac' : /Windows/.test(agent) ? 'Windows PC' : /Linux/.test(agent) ? 'Linux' : 'device';
  var browser = /Edg\//.test(agent) ? 'Edge' : /CriOS|Chrome\//.test(agent) ? 'Chrome' : /FxiOS|Firefox\//.test(agent) ? 'Firefox'
    : /Safari\//.test(agent) ? 'Safari' : 'Browser';
  return browser + ' on ' + device;
}

async function start() {
  showQuality();
  showDeck(loadSetting('keys', 'shown') !== 'hidden');
  var offered = readPairing(location.hash);
  if (location.hash) {
    // The key in the link shouldn't stay in the address bar or the history.
    try { history.replaceState(null, '', location.pathname); } catch (e) { location.hash = ''; }
  }
  var stored = loadStored();
  $('private').hidden = true;

  if (offered) {
    pairing = { device: offered.device, key: offered.key, name: '' };
    setStatus('', 'Pairing with your Mac');
    try {
      var hello = await call('pair.confirm', { name: browserName() }, 12000);
      pairing.name = (hello && hello.name) || 'Your Mac';
      store();
    } catch (problem) {
      pairing = null;
      if (problem.kind === 'refused' && stored) {
        // An old link was opened in a browser that is already paired: carry on with that.
        pairing = stored;
      } else if (problem.kind === 'refused') {
        setStatus('bad', 'That link has expired');
        showCover('unpaired', 'That link has expired',
          'A pairing link only works while its window is open on the Mac. To get a new one:',
          { steps: ['On your Mac, open Life Dashboard.', 'Go to Settings, iPhone, and choose Pair a browser.',
                    'Scan the new code, or open the new link, before closing that window.'] });
        return;
      } else {
        setStatus('bad', 'Couldn’t pair');
        showCover('unpaired', 'Couldn’t pair',
          (problem.kind === 'unreachable' ? 'This device couldn’t reach your Mac. Check it’s on the same network (or VPN), then open the link again.' : problem.message),
          {});
        return;
      }
    }
  } else if (stored) {
    pairing = stored;
  }

  if (!pairing) { unpaired(false); return; }
  $('name').textContent = pairing.name || 'Your Mac';
  document.title = (pairing.name || 'Mac') + ' screen';
  setStatus('', 'Connecting');
  frames();
  dueRefresh(true);
  nightRefresh(true);
}

start();

})();
</script>
</body>
</html>
"""##
}
