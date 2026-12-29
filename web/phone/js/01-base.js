"use strict";
const $ = id => document.getElementById(id);
const labels = {blocked:"Needs you", ready:"Done", working:"Working", quiet:"Idle", off:"Not running", asleep:"Asleep"};
let current = null, listTimer = null, deskTimer = null, chatTimer = null, desks = [], notices = [], decisions = [], filter = "all";
const drafts = {}, photoDrafts = {};
let photos = [];
const store = {get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
               set(k, v) { try { if (v === null) localStorage.removeItem(k); else localStorage.setItem(k, v); } catch (e) {} }};
const wide = () => window.matchMedia("(min-width: 820px)").matches;
// Hands: a finger on the glass, or a key in the last moment. Nothing on the
// page is redrawn under them: a tap whose button is swapped out half way is
// lost, and a redraw between two letters makes the keyboard stutter.
let finger = false, fingerAt = 0, typedAt = 0;
const later = new Map();
document.addEventListener("touchstart", () => { finger = true; fingerAt = Date.now(); }, {capture: true, passive: true});
for (const ev of ["touchend", "touchcancel"]) document.addEventListener(ev, e => { if (!e.touches || !e.touches.length) { finger = false; fingerAt = Date.now(); setTimeout(catchUp, 350); } }, {capture: true, passive: true});
// The tap itself (click) comes a moment after the finger lifts.
function handsOn() { const now = Date.now(); return (finger && now - fingerAt < 5000) || now - fingerAt < 300 || now - typedAt < 600; }
// Do it now, or once the hands are off; at most `most` ms late. The newest wins.
function whenFree(name, f, most) {
  const w = later.get(name), since = w ? w.since : Date.now();
  if (!handsOn() || Date.now() - since > (most || 4000)) { later.delete(name); f(); return; }
  later.set(name, {f, since, most: most || 4000});
}
function catchUp() { for (const [name, w] of [...later]) whenFree(name, w.f, w.most); }
setInterval(catchUp, 250);
// Put `next`'s children in `box`, unless they are what is there already.
function swap(box, next) {
  const same = box.childNodes.length === next.childNodes.length && [...next.childNodes].every((n, i) => n.isEqualNode(box.childNodes[i]));
  if (!same) box.replaceChildren(...next.childNodes);
  return !same;
}
function el(tag, cls, text) { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }

