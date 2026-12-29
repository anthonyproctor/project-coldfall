// --- the desk list --------------------------------------------------------
function row(d, showGroup) {
  const k = kind(d);
  const b = el("div", "row " + k + (d.name === current ? " cur" : ""));
  b.setAttribute("role", "button");
  const mid = el("div", "mid");
  const n = el("div", "name");
  n.append(document.createTextNode(d.name));
  if (d.pinned) n.append(el("span", "pin", "📌"));
  // Served by the hub: which machine each desk runs on.
  if (d.machine) n.append(el("span", "machine", d.machine));
  if (k === "asleep") n.append(el("span", "moon", "☾"));
  const note = notices.find(x => x.desk === d.name);
  const what = note ? "Asked for you: " + note.text : (d.detail || labels[k] || k);
  mid.append(n, el("div", "sub", showGroup && d.group ? d.group + " · " + what : what));
  const end = el("div", "end");
  end.append(el("div", "", ago(d.lastOutput)));
  if (d.memory) end.append(el("div", "", d.memory));
  const more = el("button", "more", "···");
  more.setAttribute("aria-label", "Actions for " + d.name);
  // The row may outlast this reading of the desk: act on the newest.
  more.onclick = e => { e.stopPropagation(); deskSheet(desks.find(x => x.name === d.name) || d); };
  b.append(avatar(d), mid, end, more);
  b.onclick = () => go(d.name);
  return b;
}
function waiting(d) { return (d.running && (d.activity === "blocked" || d.activity === "ready")) || notices.some(n => n.desk === d.name) || decisions.some(n => n.desk === d.name); }
function matches(d) {
  const q = $("q").value.trim().toLowerCase();
  if (q && !(d.name.toLowerCase().includes(q) || (d.group || "").toLowerCase().includes(q) || (d.detail || "").toLowerCase().includes(q))) return false;
  if (filter === "active") return d.running;
  if (filter === "waiting") return waiting(d);
  return true;
}
// How the list is ordered, as on the Mac: by group (running on top), what
// needs you first, most recent, or by name. Pinned desks always lead.
const sorts = {groups: "By group", needs: "Needs me first", recent: "Most recent", name: "By name"};
let sortBy = store.get("cf.sort") || "groups";
let runningTop = store.get("cf.runningTop") !== "0";
const byName = (a, b) => a.name.localeCompare(b.name);
const byRecent = (a, b) => (b.lastOutput || 0) - (a.lastOutput || 0) || byName(a, b);
const byNeed = (a, b) => rank[kind(a)] - rank[kind(b)] || byRecent(a, b);
const pinFirst = f => (a, b) => (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0) || f(a, b);
// Drawn aside and put in place only when something shows differently, and never
// while a finger is on it.
function renderList(now) {
  if (now === true) { drawList(); return; }
  whenFree("list", drawList);
}
function drawList() {
  const list = el("div");
  $("nactive").textContent = desks.filter(d => d.running).length || "";
  $("nwaiting").textContent = desks.filter(waiting).length || "";
  const shown = desks.filter(matches);
  const section = (title, items, showGroup) => {
    if (!items.length) return;
    if (title) list.append(el("h2", "", title));
    for (const d of items) list.append(row(d, showGroup));
  };
  if (sortBy === "groups") {
    const top = runningTop ? shown.filter(d => d.running).sort(pinFirst(byNeed)) : [];
    const rest = runningTop ? shown.filter(d => !d.running) : shown.slice();
    section(top.length ? "Running" : "", top, true);
    const pinned = rest.filter(d => d.pinned).sort(byName);
    if (rest.length && top.length) list.append(el("h2", "", "Not running"));
    for (const d of pinned) list.append(row(d, true));
    const groups = [];
    for (const d of rest.filter(d => !d.pinned)) {
      const g = d.group || "";
      let e = groups.find(x => x.name === g);
      if (!e) { e = {name: g, desks: []}; groups.push(e); }
      e.desks.push(d);
    }
    groups.sort((a, b) => (a.name ? 0 : 1) - (b.name ? 0 : 1) || a.name.localeCompare(b.name));
    const searching = !!$("q").value.trim();
    for (const g of groups) {
      g.desks.sort(runningTop ? byName : pinFirst(byNeed));
      if (groups.length === 1 && !g.name) { for (const d of g.desks) list.append(row(d, false)); continue; }
      const key = "cf.fold." + (g.name || "-");
      const folded = !searching && store.get(key) === "1";
      const h = el("button", "group" + (folded ? " folded" : ""));
      h.append(el("span", "chev", "▼"), document.createTextNode(g.name || "No group"), el("span", "n", " " + g.desks.length));
      h.onclick = () => { store.set(key, folded ? null : "1"); renderList(true); };
      list.append(h);
      if (!folded) for (const d of g.desks) list.append(row(d, false));
    }
  } else {
    const f = sortBy === "needs" ? byNeed : sortBy === "recent" ? byRecent : byName;
    if (runningTop && sortBy !== "needs") {
      section("Running", shown.filter(d => d.running).sort(pinFirst(f)), true);
      section("Not running", shown.filter(d => !d.running).sort(pinFirst(f)), true);
    } else section("", shown.sort(pinFirst(f)), true);
  }
  if (!shown.length) list.append(el("div", "empty", desks.length ? "No desk matches." : "No desks."));
  swap($("list"), list);
}
$("sortbtn").onclick = () => {
  const acts = Object.entries(sorts).map(([k, label]) => ({label, cls: k === sortBy ? "on" : "", keep: true,
    run: () => { sortBy = k; store.set("cf.sort", k); renderList(true); $("sortbtn").onclick(); }}));
  acts.push({label: "Running desks on top", cls: runningTop ? "on" : "", keep: true,
    run: () => { runningTop = !runningTop; store.set("cf.runningTop", runningTop ? "1" : "0"); renderList(true); $("sortbtn").onclick(); }});
  sheet("Sort desks", "Pinned desks always come first.", acts, "Done");
};

// A desk's decision (coldfall-cli decide): its question, facts and answers,
// the recommended one first. `dstate` is how far answering each has got, kept
// apart from the card because the list is drawn again every few seconds.
const dstate = Object.create(null);
function drawDecisions() { renderAsks(true); deskDecision(true); }
function tell(d, o) {
  const s = dstate[d.id] = {at: "sending", o};
  s.timer = setTimeout(() => {
    s.at = "sent"; drawDecisions();
    const body = {desk: d.desk, id: d.id, option: String(o.n)};
    if (o.confirm) body.confirmed = o.confirm;
    act("/api/decide", body).then(r => { delete dstate[d.id]; say(r.message); refreshList(); });
  }, 4000);
  drawDecisions();
}
function back(d) { const s = dstate[d.id]; if (s && s.timer) clearTimeout(s.timer); delete dstate[d.id]; drawDecisions(); }
function decisionCard(d, inDesk) {
  const c = el("div", "ask"), s = dstate[d.id];
  const who = el("div", "who");
  who.append(el("b", "", d.desk), el("span", "muted", (d.keep ? "wants to keep a rule · " : "needs a decision · ") + ago(d.time)));
  c.append(who, el("div", "dq", d.question));
  if (d.facts.length) { const u = el("ul", "df"); for (const f of d.facts) u.append(el("li", "", f)); c.append(u); }
  if (d.keep) c.append(el("div", "muted", "The rule it would keep:"), el("div", "dwill", d.keep));
  const opts = el("div", "dopts"), foot = el("div", "act");
  const b = (box, cls, text, f) => { const x = el("button", cls, text); x.onclick = f; box.append(x); return x; };
  if (!s) {
    for (const o of d.options) {
      const x = b(opts, o.best ? "best" : "", o.label + (o.confirm ? "…" : ""), () => { if (o.confirm) { dstate[d.id] = {at: "confirm", o}; drawDecisions(); } else tell(d, o); });
      const why = [o.best ? "Recommended" : "", o.why || ""].filter(Boolean).join(". ");
      if (why) x.append(el("small", "", why));
    }
    if (!inDesk) b(foot, "", "Open desk", () => go(d.desk));
    b(foot, "", "Dismiss", () => { api("/api/decide/clear", {desk: d.desk, id: d.id}).then(refreshList).catch(e => say(e.message)); });
  } else if (s.at === "confirm") {
    c.append(el("div", "", s.o.label + ". This is exactly what will happen:"), el("div", "dwill", s.o.confirm));
    b(opts, "best", "Yes, " + s.o.label, () => tell(d, s.o));
    b(opts, "", "Back", () => back(d));
  } else {
    c.append(el("div", "", "Telling " + d.desk + ": " + s.o.label));
    if (s.at === "sending") b(foot, "", "Undo", () => back(d));
  }
  c.append(opts, foot);
  return c;
}
function deskDecision(now) {
  if (now === true) { drawDeskDecision(); return; }
  whenFree("card", drawDeskDecision);
}
function drawDeskDecision() {
  const box = el("div");
  for (const d of decisions) if (d.desk === current) box.append(decisionCard(d, true));
  swap($("deskdecision"), box);
}

// What desks asked for in their own words (coldfall-cli notify), above the list.
function renderAsks(now) {
  if (now === true) { drawAsks(); return; }
  whenFree("asks", drawAsks);
}
function drawAsks() {
  const box = el("div");
  if (filter === "active") { swap($("asks"), box); return; }
  for (const d of decisions) box.append(decisionCard(d, false));
  for (const n of notices) {
    const c = el("div", "ask");
    const who = el("div", "who");
    who.append(el("b", "", n.desk), el("span", "muted", "needs you · " + ago(n.time)));
    const act = el("div", "act");
    const o = el("button", "", "Open desk"); o.onclick = () => go(n.desk);
    const x = el("button", "", "Dismiss");
    x.onclick = () => { api("/api/notice/clear", {desk: n.desk}).then(refreshList).catch(e => say(e.message)); };
    act.append(o, x);
    c.append(who, el("p", "", n.text), act);
    box.append(c);
  }
  swap($("asks"), box);
}
let listAsking = null;
function refreshList() {
  // One at a time; whoever asks meanwhile gets the same answer.
  if (listAsking) return listAsking;
  const done = () => { listAsking = null; };
  return listAsking = api("/api/desks").then(r => {
    done();
    desks = r.desks || []; notices = r.notices || []; decisions = r.decisions || [];
    // Replaced or answered elsewhere: an answer on its way to it goes nowhere.
    for (const id of Object.keys(dstate)) if (dstate[id].at !== "sent" && !decisions.some(d => d.id === id)) { clearTimeout(dstate[id].timer); delete dstate[id]; }
    renderAsks(); renderList(); deskDecision();
    if (current) deskHead();
  }).catch(done);
}
for (const b of $("chips").querySelectorAll("button")) b.onclick = () => {
  filter = b.dataset.f;
  for (const x of $("chips").querySelectorAll("button")) x.classList.toggle("on", x === b);
  renderAsks(true); renderList(true);
};
$("q").addEventListener("input", () => renderList(true));
function openDrawer() { refreshList(); glassesState(); document.body.classList.add("drawer"); }

// Glasses: Face ID here gives a one-time code; the glasses' app types it in
// and can then send to the desks marked for glasses, for an hour at most.
let glTimer = 0;
function hm(t) { return new Date(t * 1000).toLocaleTimeString([], {hour: "numeric", minute: "2-digit"}); }
async function glassesState() {
  try {
    const s = await api("/api/glasses/state");
    const on = s.anyUntil > Date.now() / 1000;
    if (!$("glcode").classList.contains("hidden")) return;
    $("glsay").textContent = on ? "A glasses session runs until " + hm(s.anyUntil) + ". It can send to " + (s.desks || []).join(", ") + "."
      : "Glasses: send to " + ((s.desks || []).length ? (s.desks || []).join(", ") : "desks marked for glasses") + " hands-free, for up to an hour, after Face ID.";
    $("glend").classList.toggle("hidden", !on);
  } catch (e) {}
}
$("glstart").onclick = async () => {
  const r = await act("/api/glasses/begin", {});
  if (!r.ok) { $("glsay").textContent = r.message || "Couldn't start a glasses session."; return; }
  const code = r.code.slice(0, 4) + "-" + r.code.slice(4);
  $("glcode").textContent = code; $("glcode").classList.remove("hidden");
  let left = r.seconds;
  clearInterval(glTimer);
  const tick = () => {
    $("glsay").textContent = "Type this in the glasses' app within " + left + "s. It works once. The session can send to " + r.desks.join(", ") + " for " + r.minutes + " minutes.";
    if (left-- <= 0) { clearInterval(glTimer); $("glcode").classList.add("hidden"); glassesState(); }
  };
  tick(); glTimer = setInterval(tick, 1000);
};
$("glend").onclick = () => { api("/api/glasses/end", {}).then(r => { say(r.message); $("glcode").classList.add("hidden"); glassesState(); }).catch(e => say(e.message)); };
function closeDrawer() { document.body.classList.remove("drawer"); }
$("menu").onclick = openDrawer;
$("reportbtn").onclick = reportSheet;
$("backdrop").onclick = closeDrawer;

