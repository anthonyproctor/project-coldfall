// --- sending ------------------------------------------------------------------
// Measured only when the words might no longer fit, or there are fewer of
// them: measuring lays out the page, and this runs on every letter.
let grownFor = 0;
function grow() {
  const t = $("msg"), n = t.value.length;
  if (n < grownFor || t.scrollHeight > t.clientHeight + 1 || !t.style.height) { t.style.height = "auto"; t.style.height = Math.min(t.scrollHeight, window.innerHeight * .34) + "px"; }
  grownFor = n;
  sendState();
}
// Send when there's something to send; stop (Esc) when the agent is working
// and the box is empty, as in Claude. Stop waits a few seconds after a send,
// so a second tap on the same spot can't end the turn it just started, and a
// tap goes by what's in the box then: dictation can fill it without telling
// the page, and words in the box are never thrown away by a stop.
const arrow = $("send").querySelector("svg").cloneNode(true);
// Half a message outlives the phone putting the app away. Yours, on your phone only.
let draftTimer = 0;
function keepDraft() {
  clearTimeout(draftTimer);
  const desk = current, text = $("msg").value;
  if (!text) { if (desk) store.set("cf.draft." + desk, null); return; }
  draftTimer = setTimeout(() => { if (desk) store.set("cf.draft." + desk, text); }, 400);
}
let sentAt = 0, stopShown = 0, stopWake = 0;
const stopHold = 4000;
function sendState() {
  const empty = !$("msg").value.trim() && !photos.length;
  const working = deskState && deskState.running && deskState.activity === "working";
  const held = Date.now() - sentAt < stopHold;
  if (held && !stopWake) stopWake = setTimeout(() => { stopWake = 0; sendState(); }, stopHold - (Date.now() - sentAt) + 50);
  const stop = empty && working && !held;
  if (stop && !$("send").classList.contains("stop")) stopShown = Date.now();
  const b = $("send");
  // Redrawn only when it turns into the other one, never under a finger's tap.
  if (stop !== b.classList.contains("stop") || !b.firstChild) {
    b.classList.toggle("stop", stop);
    b.replaceChildren(stop ? el("i") : arrow.cloneNode(true));
    b.setAttribute("aria-label", stop ? "Stop this turn" : "Send");
  }
  // Dimmed, never disabled: a disabled button ignores the tap, and the box
  // may hold dictated words the page hasn't been told about yet.
  b.classList.toggle("idle", empty && !stop);
}
$("msg").addEventListener("input", () => { typedAt = Date.now(); grow(); keepDraft(); });
for (const ev of ["change", "keyup", "compositionend", "blur", "focus"]) $("msg").addEventListener(ev, sendState);
// "Sent" is the Mac saying it typed the message. The desk having it is its
// conversation showing it; when that doesn't happen and it isn't busy, say so
// instead of leaving "Sent" up (2026-12-29: one sat unsent in Claude's box).
// A slash command never shows up as written, so nothing is said about those.
function lookLater(p, ms) {
  if (p.text[0] === "/") return;
  setTimeout(() => {
    if (pending !== p) return;
    if (current !== p.desk || document.hidden || !deskState) return lookLater(p, 5000);
    const label = deskState.activity === "working" ? "Queued until it finishes this turn" : p.desk + " hasn't picked this up. Look at Screen.";
    if (label !== p.label) {
      p.label = label;
      if (deskState.activity !== "working") trouble("unsent", "typed " + Math.round(Date.now() / 1000 - p.at) + "s ago and not in the conversation");
      whenFree("chat", () => { if (current === p.desk) renderChat(false); });
    }
    lookLater(p, 5000);
  }, ms);
}
$("send").onclick = () => {
  const desk = current;
  if (!desk) return;
  const typed = $("msg").value.trim() !== "" || photos.length > 0;
  if (!typed) {
    sendState();
    // Only a stop button that has been on screen a moment stops: never the
    // tap that lands as the send arrow turns into it.
    if ($("send").classList.contains("stop") && Date.now() - stopShown > 700) {
      trouble("stop", "stop pressed while it was working");
      act("/api/interrupt", {desk}).then(r => { say(r.message); setTimeout(refreshDesk, 600); });
    }
    return;
  }
  if (photos.some(p => !p.path)) { say("Wait for the photos to finish uploading."); return; }
  let text = $("msg").value.trim();
  const typedText = text;
  if (photos.length) text = (text || "Have a look at " + (photos.length === 1 ? "this photo" : "these photos") + ".") + "\n\n" + photos.map(p => p.path).join("\n");
  if (!text) return;
  pending = {desk, text, at: Date.now() / 1000, label: "Sending…"};
  sentAt = Date.now();
  trouble("send", text.length + " characters" + (photos.length ? ", " + photos.length + " photos" : ""));
  renderChat(false); $("chatbody").scrollTop = $("chatbody").scrollHeight;
  $("msg").value = ""; const sentPhotos = photos; photos = []; renderPhotos(); grow(); keepDraft();
  act("/api/send", {desk, text}).then(r => {
    if (r.outcome === "sent") {
      if (pending && pending.desk === desk) { pending.label = deskState && deskState.activity === "working" ? "Queued until it finishes this turn" : "Sent"; renderChat(false); lookLater(pending, 15000); }
    } else {
      // Not sent: back in the box, ahead of anything written since, or kept
      // for that desk if you've moved to another.
      const back = now => now.trim() ? typedText + "\n" + now : typedText;
      if (pending && pending.desk === desk) pending = null;
      if (current === desk) { renderChat(false); $("msg").value = back($("msg").value); photos = sentPhotos.concat(photos); renderPhotos(); grow(); keepDraft(); }
      else { drafts[desk] = back(drafts[desk] || ""); photoDrafts[desk] = sentPhotos.concat(photoDrafts[desk] || []); store.set("cf.draft." + desk, drafts[desk] || null); }
    }
    if (current === desk) { if (r.outcome !== "sent") say(r.message); chatRev = ""; setTimeout(refreshChat, 900); setTimeout(refreshDesk, 600); }
  }).catch(e => say(e.message));
};

// Photos: made smaller on the phone (a desk doesn't need 12 megapixels),
// saved on the Mac beside the desk, and sent as their paths with the message.
function renderPhotos() {
  const box = $("photos"); box.textContent = "";
  for (const p of photos) {
    const c = el("div", "photo" + (p.path ? "" : " busy"));
    const img = el("img"); img.src = p.url; img.alt = "";
    const x = el("button", "", "✕"); x.setAttribute("aria-label", "Remove photo");
    x.onclick = () => { photos = photos.filter(q => q !== p); URL.revokeObjectURL(p.url); renderPhotos(); sendState(); };
    c.append(img, x); box.append(c);
  }
  box.classList.toggle("hidden", !photos.length);
}
function shrink(file) {
  return new Promise(resolve => {
    const url = URL.createObjectURL(file), img = new Image();
    img.onload = () => {
      const scale = Math.min(1, 2048 / Math.max(img.naturalWidth, img.naturalHeight));
      const c = document.createElement("canvas");
      c.width = Math.round(img.naturalWidth * scale); c.height = Math.round(img.naturalHeight * scale);
      c.getContext("2d").drawImage(img, 0, 0, c.width, c.height);
      c.toBlob(b => resolve({blob: b || file, url}), "image/jpeg", .85);
    };
    img.onerror = () => resolve({blob: file, url});
    img.src = url;
  });
}
function base64(blob) {
  return new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(String(r.result).split(",")[1] || ""); r.onerror = no; r.readAsDataURL(blob); });
}
$("attach").onclick = () => $("file").click();
$("file").onchange = async () => {
  const desk = current, files = Array.from($("file").files || []);
  $("file").value = "";
  for (const f of files) {
    const s = await shrink(f);
    const p = {url: s.url, path: ""};
    photos.push(p); renderPhotos(); sendState();
    const r = await act("/api/upload", {desk, data: await base64(s.blob)});
    if (r.ok && r.path) p.path = r.path;
    else { photos = photos.filter(q => q !== p); if (current === desk) say(r.message || "Couldn't attach that photo."); }
    if (current === desk) { renderPhotos(); sendState(); } else photoDrafts[desk] = (photoDrafts[desk] || []).filter(q => q.path);
  }
};
$("noticeclear").onclick = () => {
  const desk = current;
  api("/api/notice/clear", {desk}).then(r => { if (current === desk) { say(r.message); refreshDesk(); refreshList(); } }).catch(e => say(e.message));
};
$("open").onclick = () => start(current);

