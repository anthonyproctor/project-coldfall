// Every request gives up after 12 seconds, so a Mac that stopped answering
// never freezes the page; a note says so, and it tries again on its own.
// The page this is, and what to do when the Mac serves a newer one (an
// update while you were away): reload by itself, unless you're writing.
let newer = false;
function checkPage(v) {
  if (!v || v === PAGE || newer) return;
  newer = true;
  tryUpdate();
}
function tryUpdate() {
  if (!newer || document.hidden) return;
  const writing = ($("msg").value.trim() !== "") || photos.length > 0;
  // Once a minute at most, so a page that somehow can't get the new one never loops.
  let last = 0; try { last = +sessionStorage.getItem("cf.reloaded") || 0; } catch (e) {}
  if (writing || Date.now() - last < 60000) {
    $("conn").textContent = "Coldfall was updated. ";
    const b = el("button", "", "Reload");
    b.style.cssText = "background:none;border:0;color:inherit;font:inherit;font-weight:600;text-decoration:underline;padding:0";
    b.onclick = () => { if (current) { drafts[current] = $("msg").value; } location.reload(); };
    $("conn").append(b);
    $("conn").classList.remove("hidden");
    return;
  }
  try { sessionStorage.setItem("cf.reloaded", String(Date.now())); } catch (e) {}
  trouble("reload", "Coldfall was updated: loading the new page");
  location.reload();
}

let failures = 0;
function conn(ok, why) {
  failures = ok ? 0 : failures + 1;
  $("conn").textContent = why || "Can't reach your Mac. Trying again…";
  $("conn").classList.toggle("hidden", failures < 2);
}
function api(path, body) {
  const ctl = new AbortController(), t = setTimeout(() => ctl.abort(), path === "/api/upload" ? 60000 : 12000);
  const o = body === undefined ? {signal: ctl.signal} : {method:"POST", signal: ctl.signal, headers:{"Content-Type":"application/json","X-Coldfall":"1"}, body:JSON.stringify(body)};
  const route = path.split("?")[0], started = Date.now();
  return fetch(path, o).catch(() => {
      clearTimeout(t);
      trouble(ctl.signal.aborted ? "timeout" : "net", route + (ctl.signal.aborted ? ": no answer in 12s" : ": couldn't connect") + (navigator.onLine === false ? " (offline)" : ""));
      conn(false); throw new Error("Can't reach your Mac. Is it awake, and is Tailscale on here?");
    })
    .then(r => {
      clearTimeout(t);
      const ms = Date.now() - started;
      if (ms > 5000) trouble("slow", route + " took " + (ms / 1000).toFixed(1) + "s");
      if (r.status === 401) { trouble("reload", route + " was refused: asking for the link again"); if (!asking) { asking = true; location.reload(); } throw new Error("Coldfall needs its link again."); }
      if (r.status >= 500) trouble("http", route + " answered " + r.status);
      checkPage(r.headers.get("X-Coldfall-Page"));
      if (!newer) conn(true);
      return r.json().catch(() => { trouble("http", route + " answered " + r.status + " with something that isn't JSON"); throw new Error("Coldfall's answer didn't make sense. Try again."); });
    });
}
// A 401 means the secret changed or was never here: load the page that asks for it.
let asking = false;
function ago(t) {
  if (!t) return "";
  const s = Math.max(0, Date.now()/1000 - t);
  return s < 60 ? "now" : s < 3600 ? Math.floor(s/60) + "m" : s < 86400 ? Math.floor(s/3600) + "h" : Math.floor(s/86400) + "d";
}
function kind(d) { return d.running ? d.activity : (d.asleep ? "asleep" : "off"); }
const rank = {blocked:0, ready:1, working:2, quiet:3, asleep:4, off:5};
// The same letters and colours as the desk list in the app (VendorBadge).
const badges = {claude:["C","#c96442"], codex:["X","#10a37f"], antigravity:["A","#4285f4"], copilot:["G","#8957e5"], grok:["K","#3a3a3a"], ollama:["O","#5a5a5a"], shell:["›","#55534e"]};
function avatar(d) {
  const a = el("span", "av");
  const [letter, colour] = badges[d.runtime] || [(d.runtime || "?").slice(0,1).toUpperCase(), "#6b6b6b"];
  a.textContent = letter; a.style.background = colour;
  a.append(el("span", "st"));
  return a;
}
function go(name) { closeDrawer(); location.hash = "desk=" + encodeURIComponent(name); }

