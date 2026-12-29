// --- sheets ----------------------------------------------------------------
function sheet(title, said, acts, cancel) {
  $("sheettitle").textContent = title;
  $("sheetsay").textContent = said || "";
  const box = $("sheetacts"); box.textContent = "";
  for (const a of acts.concat([{label: cancel || "Cancel", cls: "cancel"}])) {
    const b = el("button", a.cls || "", a.label);
    b.onclick = () => { if (!a.keep) closeSheet(); if (a.run) a.run(); };
    box.append(b);
  }
  $("sheet").classList.remove("hidden");
}
function closeSheet() { $("sheet").classList.add("hidden"); }
$("sheet").onclick = e => { if (e.target === $("sheet")) closeSheet(); };
function say(text) { $("note").textContent = text || ""; if (text) setTimeout(() => { if ($("note").textContent === text) $("note").textContent = ""; }, 6000); }
function deskSheet(d) {
  const acts = [];
  if (d.name !== current) acts.push({label: "Open", run: () => go(d.name)});
  if (d.running) acts.push({label: "Stop…", cls: "danger", run: () => stopSheet(d)});
  else acts.push({label: d.asleep ? "Wake and start" : "Start", run: () => start(d.name)});
  acts.push({label: d.pinned ? "Unpin" : "Pin to top", run: () => api("/api/pin", {desk: d.name, on: d.pinned ? "false" : "true"}).then(r => { say(r.message); refreshList(); }).catch(e => say(e.message))});
  if (d.name === current) acts.push({label: tab === "chat" ? "Show its screen" : "Show the chat", run: () => setTab(tab === "chat" ? "screen" : "chat")});
  if (d.name === current) acts.push({label: "Report a problem…", run: reportSheet});
  sheet(d.name, [labels[kind(d)], d.machine ? "on the " + d.machine : null, d.group, d.memory].filter(Boolean).join(" · "), acts);
}
function stopSheet(d) {
  const busy = d.activity === "working";
  sheet("Stop " + d.name + "?",
    (busy ? "It's working right now, and stopping ends that turn. " : "") + "Its agent ends" + (d.memory ? ", freeing about " + d.memory : "") + ". Its conversation picks up when you start it again.",
    [{label: "Stop " + d.name, cls: "danger", run: () => act("/api/stop", {desk: d.name}).then(r => { say(r.message); refreshList(); if (current === d.name) setTimeout(refreshDesk, 800); })}]);
}
function start(name) {
  act("/api/open", {desk: name}).then(r => { say(r.message); setTimeout(refreshList, 1200); if (current === name) setTimeout(refreshDesk, 1500); });
}
$("more").onclick = () => { const d = desks.find(x => x.name === current); if (d) deskSheet(d); };

