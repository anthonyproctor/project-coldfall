// The app is exactly what the screen shows, so the message box rides on the
// keyboard rather than hiding behind it or floating halfway up.
// The keyboard sliding in reports a new height every frame: one fit per frame,
// and only what changed, since each one lays the whole page out again.
let fitted = "", fitting = 0;
function fit() {
  const v = window.visualViewport, h = v ? v.height : window.innerHeight, top = v && v.offsetTop || 0;
  if (fitted !== h + ":" + top) {
    fitted = h + ":" + top;
    document.documentElement.style.setProperty("--vh", h + "px");
    $("app").style.transform = top ? "translateY(" + top + "px)" : "";
  }
  pad();
}
function fitSoon() { if (!fitting) fitting = requestAnimationFrame(() => { fitting = 0; fit(); }); }
if (window.visualViewport) { visualViewport.addEventListener("resize", fitSoon); visualViewport.addEventListener("scroll", fitSoon); }
window.addEventListener("resize", fitSoon);

// The Mac's theme, when it isn't the default: its colours, light and dark,
// following this device's own setting.
let look = null, painted = "";
const darkQuery = window.matchMedia("(prefers-color-scheme: dark)");
function paintLook() {
  // Looked at again on every return to the app; repainted only when it changed.
  const want = JSON.stringify(look && (darkQuery.matches ? look.dark : look.light));
  if (want === painted) return;
  painted = want;
  const root = document.documentElement.style;
  const vars = look && (darkQuery.matches ? look.dark : look.light);
  for (const k of ["bg","side","surface","raised","bubble","text","dim","faint","line","accent","onaccent","term","green","amber","red","sel","glass"]) root.removeProperty("--" + k);
  if (!vars) return;
  for (const [k, v] of Object.entries(vars)) if (/^[0-9a-f]{6}$/i.test(v)) root.setProperty("--" + k, "#" + v);
  const b = vars.bg || "000000", n = parseInt(b, 16);
  root.setProperty("--glass", "rgba(" + (n >> 16 & 255) + "," + (n >> 8 & 255) + "," + (n & 255) + ",.88)");
  for (const m of document.querySelectorAll('meta[name="theme-color"]')) m.content = "#" + vars.bg;
}
function loadLook() { api("/api/look").then(r => { look = r && !r.default ? r : null; paintLook(); }).catch(() => {}); }
if (darkQuery.addEventListener) darkQuery.addEventListener("change", paintLook);

