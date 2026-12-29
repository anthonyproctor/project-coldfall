// This device as an app: its notifications. Everything here is optional; the
// list above works without it.
let reg = null, sub = null, senderKey = "";
function keyBytes(s) {
  const b = atob(s.replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from(b, c => c.charCodeAt(0));
}
function pushSay(text, on, test, off) {
  $("pushsay").textContent = text;
  $("pushon").classList.toggle("hidden", !on);
  $("pushtest").classList.toggle("hidden", !test);
  $("pushoff").classList.toggle("hidden", !off);
  $("pushkeys").classList.toggle("hidden", !(on || test || off));
  phoneShow();
}
// An iPhone or iPad in Safari, not yet on the Home Screen.
const inSafariOnly = navigator.standalone === false;
const addFirst = "To get notifications here: tap Share, then Add to Home Screen, and open Coldfall from there.";
async function pushState() {
  try {
    if (!window.isSecureContext) return pushSay("To keep Coldfall on your Home Screen and get notifications, open its https link. It's in Coldfall's Settings on the Mac, under General.");
    if (!("serviceWorker" in navigator)) return pushSay(inSafariOnly ? addFirst : "");
    reg = reg || await navigator.serviceWorker.register("/sw.js");
    if (!("PushManager" in window) || !("Notification" in window)) return pushSay(inSafariOnly ? addFirst : "");
    sub = await reg.pushManager.getSubscription();
    const st = await api("/api/push/state", {endpoint: sub ? sub.endpoint : ""});
    senderKey = st.key || "";
    if (!st.on) return pushSay("Notifications to phones are off. Turn them on in Coldfall's Settings on the Mac, under General.");
    if (sub && st.subscribed) return pushSay("Notifications are on for this device. " + (st.last || ""), false, true, true);
    if (Notification.permission === "denied") return pushSay("Notifications are blocked for Coldfall in this device's settings.");
    if (inSafariOnly) return pushSay(addFirst);
    pushSay("Get a notification here when a desk needs you or finishes while you're away from the Mac. It never shows which desk or why.", true);
  } catch (e) { pushSay("Notifications aren't set up: " + e.message); }
}
$("pushon").onclick = async () => {
  try {
    // Asked for first, straight from the tap: phones insist on that.
    if (await Notification.requestPermission() !== "granted") return pushState();
    // One made against an older key (or forgotten on the Mac) is replaced.
    if (sub) await sub.unsubscribe();
    sub = await reg.pushManager.subscribe({userVisibleOnly: true, applicationServerKey: keyBytes(senderKey)});
    const j = sub.toJSON();
    const r = await api("/api/push/subscribe", {endpoint: j.endpoint, p256dh: j.keys.p256dh, auth: j.keys.auth, origin: location.origin});
    if (!r.ok) { await sub.unsubscribe(); sub = null; return pushSay(r.message, true); }
    pushState();
  } catch (e) { pushSay("Couldn't turn on notifications: " + e.message, true); }
};
$("pushtest").onclick = () => {
  if (!sub) return;
  api("/api/push/test", {endpoint: sub.endpoint}).then(r => { pushSay(r.message || "", false, true, true); setTimeout(pushState, 6000); })
    .catch(e => pushSay(e.message, false, true, true));
};
$("pushoff").onclick = async () => {
  try {
    if (sub) { await api("/api/push/unsubscribe", {endpoint: sub.endpoint}); await sub.unsubscribe(); sub = null; }
  } catch (e) {}
  pushState();
};
function phoneShow() {
  $("phone").classList.toggle("hidden", !$("pushsay").textContent && !$("facesay").textContent);
}

// Face ID: once a phone has a passkey here, acting on a desk asks for it.
// One Face ID covers the next five minutes on this page.
let unlock = "", unlockUntil = 0, face = {required: false, pairing: false, here: false, ids: []};
function b64u(buf) { return btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, ""); }
const cancelled = e => e && e.name === "NotAllowedError";
async function faceUnlock() {
  if (!window.PublicKeyCredential || !window.isSecureContext) throw new Error("Answering needs Face ID, which needs Coldfall's https link. It's in Settings on the Mac, under General.");
  const b = await api("/api/faceid/begin", {});
  if (!b.challenge) throw new Error(b.message || "Face ID isn't available here.");
  const c = await navigator.credentials.get({publicKey: {challenge: keyBytes(b.challenge), rpId: b.rpId, userVerification: "required", timeout: 60000,
    allowCredentials: b.ids.map(id => ({type: "public-key", id: keyBytes(id)}))}});
  const r = await api("/api/faceid/verify", {id: b64u(c.rawId), clientDataJSON: b64u(c.response.clientDataJSON),
    authenticatorData: b64u(c.response.authenticatorData), signature: b64u(c.response.signature)});
  if (!r.ok) throw new Error(r.message);
  unlock = r.unlock; unlockUntil = Date.now() + (r.seconds - 10) * 1000;
}
// Acting on a desk (an answer, a message, a start): Face ID first when asked.
async function act(path, body) {
  try {
    if (face.required && Date.now() >= unlockUntil) await faceUnlock();
    let r = await api(path, Object.assign({}, body, {unlock}));
    if (r.needsFaceID) { unlockUntil = 0; await faceUnlock(); r = await api(path, Object.assign({}, body, {unlock})); }
    return r;
  } catch (e) {
    return {message: cancelled(e) ? "Face ID was cancelled, so nothing was sent." : e.message};
  }
}
async function faceState() {
  try {
    face = await api("/api/faceid/state", {});
    const can = !!window.PublicKeyCredential && window.isSecureContext && face.here;
    let say = "", setUp = false;
    if (face.pairing && can) { say = "Set up Face ID: after this, answering a desk from a phone asks for it."; setUp = true; }
    else if (face.pairing) say = "To set up Face ID, open Coldfall's https link on your phone. It's in Settings on the Mac, under General.";
    else if (face.required && face.ids.length) say = "Answering from here asks for Face ID.";
    else if (face.required) say = "Answering asks for Face ID, which this address can't do. Open Coldfall's https link on the phone you set up.";
    else say = "Want Face ID before answering from your phone? Start it on the Mac: Settings, General, Set Up a Phone.";
    $("facesay").textContent = say;
    $("facekeys").classList.toggle("hidden", !setUp);
    phoneShow();
  } catch (e) {}
}
$("faceset").onclick = async () => {
  try {
    const b = await api("/api/faceid/begin", {});
    if (!b.challenge) throw new Error(b.message);
    const c = await navigator.credentials.create({publicKey: {challenge: keyBytes(b.challenge), rp: {id: b.rpId, name: "Coldfall"},
      user: {id: crypto.getRandomValues(new Uint8Array(16)), name: "Coldfall inbox", displayName: "Coldfall inbox"},
      pubKeyCredParams: [{type: "public-key", alg: -7}], timeout: 60000, attestation: "none",
      authenticatorSelection: {authenticatorAttachment: "platform", userVerification: "required", residentKey: "discouraged"},
      excludeCredentials: b.ids.map(id => ({type: "public-key", id: keyBytes(id)}))}});
    const r = await api("/api/faceid/register", {clientDataJSON: b64u(c.response.clientDataJSON), attestationObject: b64u(c.response.attestationObject)});
    $("facesay").textContent = r.message || "";
    if (r.ok) { $("facekeys").classList.add("hidden"); face.required = true; setTimeout(faceState, 3000); }
  } catch (e) { $("facesay").textContent = cancelled(e) ? "Face ID setup was cancelled." : "Couldn't set up Face ID: " + e.message; }
};

function seen() { if (navigator.clearAppBadge) navigator.clearAppBadge().catch(() => {}); }

window.addEventListener("hashchange", show);
loadLook();
document.addEventListener("visibilitychange", () => { if (!document.hidden) { wake(); faceState(); } });
show();
seen();
pushState();
faceState();
