// --- a desk: header ----------------------------------------------------------
function deskHead() {
  const d = desks.find(x => x.name === current);
  if (d) { $("place").textContent = [labels[kind(d)], d.group].filter(Boolean).join(" · "); }
}
function ring(pct) {
  const has = typeof pct === "number";
  $("ring").classList.toggle("hidden", !has);
  if (!has) return;
  const p = Math.max(0, Math.min(100, pct));
  $("ringfg").style.strokeDashoffset = String(94.25 * (1 - p / 100));
  $("ringtext").textContent = Math.round(p);
  $("ring").title = Math.round(p) + "% of its context used";
}

// --- a desk: chat --------------------------------------------------------------
// Markdown from the agent, built as elements: nothing it wrote is ever markup.
// Only http and https become links; a bare address loses the punctuation after it.
function link(url, label) {
  let u; try { u = new URL(url); } catch (_) { return null; }
  if (u.protocol !== "https:" && u.protocol !== "http:") return null;
  const a = el("a"); a.href = u.href; a.target = "_blank"; a.rel = "noopener noreferrer";
  if (typeof label === "string") a.textContent = label; else a.append(label);
  return a;
}
function bare(t) {
  for (;;) {
    const c = t[t.length - 1];
    if (".,;:!?'\"*_".includes(c)) t = t.slice(0, -1);
    else if (c === ")" && (t.match(/\(/g) || []).length < (t.match(/\)/g) || []).length) t = t.slice(0, -1);
    else if (c === "]" && (t.match(/\[/g) || []).length < (t.match(/\]/g) || []).length) t = t.slice(0, -1);
    else if (c === ">") t = t.slice(0, -1);
    else return t;
  }
}
const urlRe = /https?:\/\/[^\s<>"'`]+/g;
function linkify(parent, text) {
  let at = 0, m; urlRe.lastIndex = 0;
  while ((m = urlRe.exec(text))) {
    const u = bare(m[0]);
    const a = u.length > 8 ? link(u, u) : null;
    if (!a) continue;
    if (m.index > at) parent.append(document.createTextNode(text.slice(at, m.index)));
    parent.append(a);
    at = m.index + u.length; urlRe.lastIndex = at;
  }
  if (at < text.length) parent.append(document.createTextNode(text.slice(at)));
}
function inline(parent, text) {
  const re = /(`[^`\n]+`|\*\*[^*\n]+\*\*|\[[^\]\n]+\]\(https?:\/\/[^)\s]+\))/g;
  let at = 0, m;
  while ((m = re.exec(text))) {
    if (m.index > at) linkify(parent, text.slice(at, m.index));
    const t = m[0];
    if (t[0] === "`") {
      const c = el("code", "", t.slice(1, -1));
      parent.append(/^https?:\/\/\S+$/.test(c.textContent) ? (link(c.textContent, c) || c) : c);
    }
    else if (t[0] === "*") { const b = el("strong"); inline(b, t.slice(2, -2)); parent.append(b); }
    else { const i = t.indexOf("]("); const label = t.slice(1, i); parent.append(link(t.slice(i + 2, -1), label) || document.createTextNode(label)); }
    at = m.index + t.length;
  }
  if (at < text.length) linkify(parent, text.slice(at));
}
function markdown(text) {
  const out = document.createDocumentFragment();
  const lines = text.replace(/\r/g, "").split("\n");
  let i = 0, para = [];
  const flush = () => { if (para.length) { const p = el("p"); para.forEach((l, k) => { if (k) p.append(el("br")); inline(p, l); }); out.append(p); para = []; } };
  while (i < lines.length) {
    const l = lines[i];
    if (/^\s*```/.test(l)) {
      flush();
      const body = []; i++;
      while (i < lines.length && !/^\s*```/.test(lines[i])) body.push(lines[i++]);
      i++;
      const pre = el("pre"); pre.append(el("code", "", body.join("\n"))); out.append(pre); continue;
    }
    if (/^\s*\|.*\|\s*$/.test(l) && i + 1 < lines.length && /^\s*\|[\s:|-]+\|\s*$/.test(lines[i + 1])) {
      flush();
      const cells = s => s.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
      const t = el("table"), hr = el("tr");
      for (const c of cells(l)) { const th = el("th"); inline(th, c); hr.append(th); }
      t.append(hr); i += 2;
      while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) {
        const tr = el("tr"); for (const c of cells(lines[i])) { const td = el("td"); inline(td, c); tr.append(td); } t.append(tr); i++;
      }
      out.append(t); continue;
    }
    let m;
    if ((m = l.match(/^(#{1,6})\s+(.*)$/))) { flush(); const h = el(m[1].length <= 2 ? "h3" : "h4"); inline(h, m[2]); out.append(h); i++; continue; }
    if (/^\s*([-*•]|\d+[.)])\s+/.test(l)) {
      flush();
      const ordered = /^\s*\d+[.)]/.test(l);
      const list = el(ordered ? "ol" : "ul");
      while (i < lines.length && /^\s*([-*•]|\d+[.)])\s+/.test(lines[i])) {
        const li = el("li"); inline(li, lines[i].replace(/^\s*([-*•]|\d+[.)])\s+/, "")); list.append(li); i++;
        while (i < lines.length && /^\s{2,}\S/.test(lines[i]) && !/^\s*([-*•]|\d+[.)])\s+/.test(lines[i])) { li.append(el("br")); inline(li, lines[i].trim()); i++; }
      }
      out.append(list); continue;
    }
    if (/^>\s?/.test(l)) { flush(); const q = el("blockquote"); inline(q, l.replace(/^>\s?/, "")); out.append(q); i++; continue; }
    if (!l.trim()) { flush(); i++; continue; }
    para.push(l); i++;
  }
  flush();
  return out;
}
let chat = [], chatRev = "", chatMore = false, chatBefore = 0, chatLoading = false, chatNone = false, lastUserAt = 0;
// The conversation as pieces: a message, a folded run of tool lines, a time.
// Each has a key, so what is already on screen stays there as it is (an opened
// row stays open) and only what's new is drawn.
function pieces(list) {
  const out = []; let run = null, prevT = 0;
  for (const m of list) {
    if (m.time && prevT && m.time - prevT > 3600) out.push({key: "w" + m.id, make: () => el("div", "when", new Date(m.time * 1000).toLocaleString([], {weekday: "short", hour: "numeric", minute: "2-digit"}))});
    if (m.time) prevT = m.time;
    if (m.role === "tool") {
      if (!run) { run = {key: "t" + m.id, tools: []}; run.make = toolRow.bind(null, run); out.push(run); }
      run.tools.push(m); continue;
    }
    run = null;
    out.push({key: "m" + m.id + ":" + m.role + ":" + m.text.length + ":" + (m.label || ""), make: () => bubble(m)});
  }
  for (const p of out) if (p.tools) p.key += ":" + p.tools.length;
  return out;
}
function toolRow(run) {
  const box = el("details", "toolrow"), t = run.tools;
  box.append(el("summary", "", "⚙ " + (t.length === 1 ? t[0].text.split(" · ")[0] : "Used " + t.length + " tools") + "  ›"), el("div", "", t.map(m => m.text).join("\n")));
  return box;
}
function bubble(m) {
  const d = el("div", "m " + m.role);
  if (m.role === "user") { d.append(el("div", "b", m.text === "[image]" ? "📷 Photo" : m.text)); if (m.label) { d.classList.add("pending"); d.append(el("div", "lbl", m.label)); } }
  else d.append(markdown(m.text));
  return d;
}
let drawn = [];
function drawPieces(list) {
  const box = $("msgs"), next = pieces(list), old = new Map(drawn.map(p => [p.key, p])), open = new Set(drawn.filter(p => p.tools && p.node.open).map(p => p.key.split(":")[0]));
  let same = 0;
  while (same < next.length && same < drawn.length && next[same].key === drawn[same].key) same++;
  for (const p of next) {
    const was = old.get(p.key);
    p.node = was ? was.node : p.make();
    if (!was && p.tools && open.has(p.key.split(":")[0])) p.node.open = true;
  }
  while (box.childNodes.length > same) box.lastChild.remove();
  box.append(...next.slice(same).map(p => p.node));
  drawn = next;
}
function nearBottom(b) { return b.scrollHeight - b.scrollTop - b.clientHeight < 80; }
// What you sent from here, shown until the agent's transcript has it (Claude
// queues a message sent mid-turn, and writes it down only once it takes it).
let pending = null;
function renderChat(keepPlace) {
  const b = $("chatbody"), stick = nearBottom(b), from = b.scrollHeight - b.scrollTop;
  let list = chat.filter(m => m.id >= 0);
  if (pending && pending.desk === current) {
    const head = pending.text.slice(0, 60);
    const landed = list.some(m => m.role === "user" && (!m.time || m.time >= pending.at - 30) && m.text.slice(0, 60) === head);
    if (landed || Date.now() / 1000 - pending.at > 600) pending = null;
    else list = list.concat([{id: -1, role: "user", text: pending.text, time: pending.at, label: pending.label}]);
  }
  drawPieces(list);
  $("earlier").textContent = chatNone ? "" : chatMore ? "Scroll up for earlier messages" : chat.length ? "Start of this conversation" : "";
  const u = [...chat].reverse().find(m => m.role === "user");
  lastUserAt = Math.max(u && u.time || 0, pending && pending.desk === current ? pending.at : 0);
  if (keepPlace) b.scrollTop = b.scrollHeight - from;
  else if (stick) b.scrollTop = b.scrollHeight;
  else $("jump").classList.remove("hidden");
}
// One at a time: on a slow link a second would bring the same messages twice.
let chatAsking = null;
function refreshChat() {
  if (!current || tab !== "chat" || chatAsking === current) return;
  const asked = chatAsking = current;
  const last = chat.filter(m => m.id >= 0).slice(-1)[0];
  api("/api/chat?desk=" + encodeURIComponent(asked) + "&have=" + encodeURIComponent(chatRev) + (last ? "&after=" + last.id : "")).then(r => {
    if (chatAsking === asked) chatAsking = null;
    if (asked !== current) return;
    if (r.loading) { $("earlier").textContent = "Finding the conversation…"; setTimeout(refreshChat, 800); return; }
    if (r.none) { chatNone = true; if (!chat.length) { setTab("screen", true); } return; }
    chatNone = false;
    if (r.same) return;
    const first = !chat.length;
    const got = r.messages || [];
    const known = new Set(chat.map(m => m.id));
    chat = r.append ? chat.filter(m => m.id >= 0).concat(got.filter(m => !known.has(m.id))) : got;
    chatRev = r.rev || ""; chatMore = !!r.more; chatBefore = r.before || 0;
    if (first) { renderChat(false); $("chatbody").scrollTop = $("chatbody").scrollHeight; }
    else whenFree("chat", () => { if (asked === current) renderChat(false); });
  }).catch(() => { if (chatAsking === asked) chatAsking = null; });
}
$("chatbody").addEventListener("scroll", () => {
  const b = $("chatbody");
  if (nearBottom(b)) $("jump").classList.add("hidden");
  if (b.scrollTop < 120 && chatMore && !chatLoading && current) {
    chatLoading = true;
    const asked = current;
    $("earlier").textContent = "Loading earlier messages…";
    api("/api/chat?desk=" + encodeURIComponent(asked) + "&before=" + chatBefore).then(r => {
      chatLoading = false;
      // Read in the background on the Mac: ask again in a moment.
      if (r.loading && asked === current) { setTimeout(() => $("chatbody").dispatchEvent(new Event("scroll")), 700); return; }
      if (asked !== current || !r.messages) return;
      chat = r.messages.concat(chat); chatMore = !!r.more; chatBefore = r.before || 0;
      renderChat(true);
    }).catch(() => { chatLoading = false; });
  }
});
$("jump").onclick = () => { const b = tab === "chat" ? $("chatbody") : $("screenbody"); b.scrollTop = b.scrollHeight; $("jump").classList.add("hidden"); };

