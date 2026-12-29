// --- a desk: state, screen, question ----------------------------------------
// The screen comes back only when it changed; scrolling up asks for more of
// what Coldfall keeps, up to 5000 lines.
let tab = "chat", want = 400, have = "", lines = 0, fetching = false, growing = false, deskState = null;
function setTab(t, quiet) {
  tab = t;
  for (const b of $("tabs").querySelectorAll("button")) b.classList.toggle("on", b.dataset.t === t);
  $("chatbody").classList.toggle("hidden", t !== "chat");
  $("screenbody").classList.toggle("hidden", t !== "screen");
  $("jump").classList.add("hidden");
  if (!quiet && current) store.set("cf.tab." + current, t);
  have = "";
  refreshDesk(); refreshChat();
  setTimeout(() => { const b = t === "chat" ? $("chatbody") : $("screenbody"); b.scrollTop = b.scrollHeight; }, 50);
}
for (const b of $("tabs").querySelectorAll("button")) b.onclick = () => setTab(b.dataset.t);
let padded = -1;
function pad() {
  // Room above the first message for the floating header and tabs.
  const top = $("head").offsetHeight - 6;
  if (top === padded) return;
  padded = top;
  $("chat").style.paddingTop = top + "px";
  $("screen").style.paddingTop = top + "px";
}
function refreshDesk() {
  if (!current || fetching) return;
  const asked = current;
  fetching = true;
  const n = tab === "screen" ? want : 1;
  api("/api/read?desk=" + encodeURIComponent(asked) + "&lines=" + n + "&have=" + encodeURIComponent(tab === "screen" ? have : "")).then(r => {
    fetching = false;
    if (asked !== current) return;
    deskState = r;
    const k = r.running ? r.activity : "off";
    if (tab === "screen" && typeof r.text === "string") {
      have = r.hash || ""; lines = r.lines || 0;
      const grew = growing; growing = false;
      whenFree("screen", () => {
        if (asked !== current) return;
        const sc = $("screenbody");
        const fromBottom = sc.scrollHeight - sc.scrollTop, top = sc.scrollTop, atBottom = fromBottom - sc.clientHeight < 40;
        const st = $("screentext"); st.textContent = ""; if (r.running) linkify(st, r.text);
        sc.scrollTop = atBottom ? sc.scrollHeight : grew ? sc.scrollHeight - fromBottom : top;
      });
      const more = lines >= want && want < 5000;
      $("top").textContent = !r.running ? current + " isn't running. Start it and it picks up its conversation where it left off."
        : more ? "Scroll up for earlier lines" : "Start of what Coldfall keeps for this desk";
      $("top").classList.toggle("hidden", r.running && lines < 30);
    }
    $("place").textContent = [labels[k] || k, r.place].filter(Boolean).join(" · ");
    ring(r.context);
    const model = r.model ? r.model.replace(/^claude-/i, "") : "";
    const tag = el("div"); if (model) { tag.append(document.createTextNode(model + " ")); if (r.effort) tag.append(el("span", "ef", r.effort)); }
    swap($("model"), tag);
    $("model").classList.toggle("hidden", !model);
    // Working: the agent's own spark, and how long since you last asked.
    const working = k === "working";
    $("working").classList.toggle("hidden", !working || tab !== "chat");
    if (working) {
      const s = lastUserAt ? Math.max(0, Math.round(Date.now() / 1000 - lastUserAt)) : 0;
      $("worktext").textContent = s ? "Working · " + (s >= 60 ? Math.floor(s / 60) + "m " + (s % 60) + "s" : s + "s") : "Working";
    }
    // A question: its own choices as buttons, or the plain keys when they couldn't be read.
    const opts = (k === "blocked" && r.options) || [];
    $("question").classList.toggle("hidden", k !== "blocked");
    $("qtext").textContent = r.question || current + " is asking you something";
    const sig = JSON.stringify(opts);
    if ($("opts").dataset.sig !== sig) {
      $("opts").dataset.sig = sig;
      $("opts").textContent = "";
      for (const o of opts) {
        const b = el("button"); b.append(el("b", "", o.key), document.createTextNode(o.label));
        b.onclick = () => { const desk = current; act("/api/keys", {desk, key: o.key}).then(a => { if (current === desk) { say(a.message); setTimeout(refreshDesk, 400); } }); };
        $("opts").append(b);
      }
    }
    $("opts").classList.toggle("hidden", !opts.length);
    $("keys").classList.toggle("hidden", !!opts.length);
    const unread = (k === "blocked" && !opts.length && r.unread) || "";
    $("unread").textContent = unread ? "Its choices couldn't be read, so these are the plain keys. " + unread : "";
    $("unread").classList.toggle("hidden", !unread);
    $("noticetext").textContent = r.notice || "";
    $("notice").classList.toggle("hidden", !r.notice);
    $("open").classList.toggle("hidden", r.running);
    $("open").textContent = "Start " + current;
    // The box goes away when there's nobody to write to, but never from under
    // someone writing: hiding it drops the keyboard, and what's typed next.
    // The Mac refuses what can't be sent and says why; the words stay here.
    const canSend = r.running && k !== "blocked" && r.agent;
    const writing = document.activeElement === $("msg") || $("msg").value.trim() !== "" || photos.length > 0;
    $("composer").classList.toggle("hidden", !canSend && !writing);
    $("msg").placeholder = "Reply to " + current + "…";
    sendState();
  }).catch(() => { fetching = false; });
}
$("screenbody").addEventListener("scroll", () => {
  const sc = $("screenbody");
  if (sc.scrollTop < 80 && lines >= want && want < 5000 && !growing) { growing = true; want = Math.min(5000, want * 2); have = ""; refreshDesk(); }
});
for (const [label, key] of [["1","1"],["2","2"],["3","3"],["↑","up"],["↓","down"],["Return","enter"],["Esc","esc"]]) {
  const b = el("button", "", label);
  b.onclick = () => { const desk = current; act("/api/keys", {desk, key}).then(r => { if (current === desk) { say(r.message); setTimeout(refreshDesk, 400); } }); };
  $("keys").append(b);
}

