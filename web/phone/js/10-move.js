// --- moving between desks -----------------------------------------------------
function show() {
  const m = location.hash.match(/^#desk=(.+)$/);
  if (current) { drafts[current] = $("msg").value; photoDrafts[current] = photos; clearTimeout(draftTimer); store.set("cf.draft." + current, $("msg").value || null); }
  current = m ? decodeURIComponent(m[1]) : null;
  closeDrawer();
  $("msg").value = (current && (drafts[current] ?? store.get("cf.draft." + current))) || "";
  later.clear();
  photos = (current && photoDrafts[current]) || [];
  renderPhotos();
  document.body.classList.toggle("indesk", !!current);
  document.body.classList.toggle("nodesk", !current);
  $("title").textContent = current || "";
  $("place").textContent = "";
  $("note").textContent = "";
  $("screentext").textContent = ""; $("top").classList.add("hidden");
  $("msgs").textContent = ""; drawn = []; chatAsking = null; $("earlier").textContent = ""; $("working").classList.add("hidden");
  chat = []; chatRev = ""; chatMore = false; chatNone = false; lastUserAt = 0; deskState = null;
  want = 400; have = ""; lines = 0; growing = false; fetching = false;
  for (const id of ["question", "notice", "open"]) $(id).classList.add("hidden");
  $("opts").dataset.sig = ""; ring(null); $("model").classList.add("hidden");
  phoneShow();
  clearInterval(listTimer); clearInterval(deskTimer); clearInterval(chatTimer);
  refreshList();
  if (current) {
    setTab(store.get("cf.tab." + current) || "chat", true);
    deskTimer = setInterval(refreshDesk, 2000);
    chatTimer = setInterval(refreshChat, 2500);
  }
  // Inside a desk it only brings a new card or reminder: less often.
  let beats = 0;
  listTimer = setInterval(() => { if (!current || wide() || document.body.classList.contains("drawer") || ++beats % 3 === 0) refreshList(); }, 3000);
  renderList(true); grow(); fit();
}
// Back from the background or the network: look again at once.
// The page is told it has the focus several ways at once, and on some phones
// each time the message box is tapped.
let wokeAt = 0;
function wake() { if (document.hidden || Date.now() - wokeAt < 1500) return; wokeAt = Date.now(); if (newer) { tryUpdate(); return; } failures = 0; conn(true); refreshList(); loadLook(); if (current) { fetching = false; refreshDesk(); refreshChat(); } seen(); }
window.addEventListener("pageshow", wake);
window.addEventListener("online", wake);
window.addEventListener("focus", wake);

