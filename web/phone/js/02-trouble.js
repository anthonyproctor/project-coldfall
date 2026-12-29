// --- trouble: what this page sees go wrong, kept on the phone (so it lasts
// through a reload) and sent to the Mac, where `coldfall-cli phone-log` reads
// it. Only the page's own words go: an error, a route, a status, never what a
// desk said.
const PAGE = "__PAGE_VERSION__";
const loud = new Set(["error", "rejection", "net", "timeout", "http", "stall", "reload", "unsent"]);
const diag = (() => { try { const a = JSON.parse(localStorage.getItem("cf.diag") || "[]"); return Array.isArray(a) ? a.slice(-80) : []; } catch (e) { return []; } })();
let diagSent = +(store.get("cf.diagSent") || 0), diagTimer = 0, diagLast = 0;
function where() { try { return {desk: current || "", tab: typeof tab === "string" ? tab : ""}; } catch (e) { return {desk: "", tab: ""}; } }
function trouble(kind, msg) {
  const w = where(), now = Date.now();
  const m = String(msg || "").replace(/([?&#]t=)[^&#\s]*/g, "$1…").slice(0, 400);
  const last = diag[diag.length - 1];
  if (last && last.kind === kind && last.msg === m && last.t > diagSent && now - last.t < 120000) { last.n = (last.n || 1) + 1; }
  else { diag.push({t: now, kind, msg: m, desk: w.desk, tab: w.tab, page: PAGE}); if (diag.length > 80) diag.splice(0, diag.length - 80); }
  store.set("cf.diag", JSON.stringify(diag));
  if (loud.has(kind)) sendTroubleSoon();
}
function device() {
  let app = false; try { app = !!navigator.standalone || matchMedia("(display-mode: standalone)").matches; } catch (e) {}
  return {device: String(navigator.userAgent || "").slice(0, 200), size: innerWidth + "x" + innerHeight + (app ? " Home Screen app" : " browser")};
}
// At most every 20 seconds, so a page that keeps failing doesn't flood the Mac.
function sendTroubleSoon() {
  if (diagTimer) return;
  diagTimer = setTimeout(() => { diagTimer = 0; sendTrouble(); }, Math.max(3000, 20000 - (Date.now() - diagLast)));
}
function sendTrouble(extra) {
  const fresh = diag.filter(e => e.t > diagSent);
  if (!extra && !fresh.some(e => loud.has(e.kind))) return Promise.resolve({ok: true});
  diagLast = Date.now();
  const upTo = fresh.length ? fresh[fresh.length - 1].t : diagSent;
  const events = fresh.map(e => Object.assign({}, e, {msg: e.n > 1 ? e.msg + " (" + e.n + " times)" : e.msg}));
  const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), 30000);
  return fetch("/api/report", {method: "POST", signal: ctl.signal, headers: {"Content-Type": "application/json", "X-Coldfall": "1"},
      body: JSON.stringify(Object.assign({events}, device(), extra || {}))})
    .then(r => r.json())
    .then(r => { clearTimeout(t); diagSent = Math.max(diagSent, upTo); store.set("cf.diagSent", String(diagSent)); return r; })
    .catch(() => { clearTimeout(t); return {ok: false, message: "Couldn't reach your Mac. Try again when it's awake and Tailscale is on."}; });
}
window.addEventListener("error", e => trouble("error", (e.message || "Script error") + (e.lineno ? " (line " + e.lineno + ":" + (e.colno || 0) + ")" : "")));
window.addEventListener("unhandledrejection", e => { const r = e.reason; trouble("rejection", (r && (r.stack || r.message)) || String(r)); });
window.addEventListener("online", () => trouble("online", ""));
window.addEventListener("offline", () => trouble("offline", ""));
// A page that stops running (a long render, a stuck loop) shows up as a gap
// in a once-a-second beat while it's on screen.
let beat = 0;
setInterval(() => { const now = Date.now(); if (beat && !document.hidden && now - beat > 4000) trouble("stall", "The page didn't run for " + ((now - beat) / 1000).toFixed(1) + "s"); beat = document.hidden ? 0 : now; }, 1000);
document.addEventListener("visibilitychange", () => { beat = 0; if (!document.hidden) trouble("visible", ""); });
trouble("load", PAGE + " " + device().size);
if (diag.some(e => e.t > diagSent && loud.has(e.kind))) sendTroubleSoon();

function reportSheet() {
  let shot = null;
  sheet("Report a problem", "Your Mac gets what you write, a screenshot if you add one, and what the page noticed itself (below). Nothing a desk said is sent.",
    [{label: "Send to my Mac", cls: "primary", keep: true, run: async () => {
      const b = $("sheetacts").querySelector("button.primary"), note = ta.value.trim();
      if (!note && !shot) { $("sheetsay").textContent = "Write a line about what went wrong first."; ta.focus(); return; }
      b.disabled = true; b.textContent = "Sending…";
      const w = where();
      const r = await sendTrouble({note: note || "(a screenshot only)", desk: w.desk, tab: w.tab, page: PAGE, shot: shot ? await base64(shot) : undefined});
      if (r && r.ok) { closeSheet(); say("Sent to your Mac."); }
      else { b.disabled = false; b.textContent = "Send to my Mac"; $("sheetsay").textContent = (r && r.message) || "Couldn't send it. Try again in a moment."; }
    }}]);
  const ta = el("textarea", "report"); ta.placeholder = "What were you doing, and what went wrong?";
  const file = document.createElement("input"); file.type = "file"; file.accept = "image/*"; file.hidden = true;
  const pick = el("button", "", "Add a screenshot");
  pick.onclick = () => file.click();
  file.onchange = async () => {
    const f = file.files && file.files[0]; if (!f) return;
    const s = await shrink(f); URL.revokeObjectURL(s.url);
    shot = s.blob; pick.textContent = "Screenshot added ✓";
  };
  const seen = diag.filter(e => !["visible", "online"].includes(e.kind)).slice(-14);
  const log = el("div", "diag", seen.length ? seen.map(e => new Date(e.t).toTimeString().slice(0, 8) + "  " + e.kind + "  " + e.msg + (e.n > 1 ? " (" + e.n + " times)" : "")).join("\n") : "Nothing has gone wrong that the page could see.");
  $("sheetacts").prepend(ta, pick, file, log);
}

