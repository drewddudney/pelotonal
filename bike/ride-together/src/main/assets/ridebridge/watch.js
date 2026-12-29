"use strict";
// Watch handlers: RideHandlers["watch.name"] = (args) => result. Registered into the shared RideHandlers (common.js).
// Watch mode (WatchActivity) calls these through PageBridge: the effort gate's hold and release, the page's media reading,
// putting a reopened show back where the rider left it, the video box (pinning the show's video to fill it, its play
// button and seeking), the mixer's Video level and YouTube's quality when memory runs short. Content scripts are isolated
// from the page: media elements are used through the DOM; YouTube's own player API through wrappedJSObject.
var RideHandlers = window.RideHandlers || (window.RideHandlers = {});

// ---------------------------------------------------------------- finding the page's media
// Shadow roots (open or closed: a content script sees both) found by the last full walk of the page. The walk touches every
// element, so it runs at most every 2 s; between walks, the page's own media plus whatever those shadow roots hold now.
var rideWatchShadow = { at: 0, roots: [] };
function rideWatchRoots() {
  const now = Date.now();
  if (now - rideWatchShadow.at > 2000) {
    const roots = [];
    const walk = (root) => {
      root.querySelectorAll("*").forEach(e => {
        let s = null;
        try { s = e.openOrClosedShadowRoot || e.shadowRoot; } catch (x) {}
        if (s) { roots.push(s); walk(s); }
      });
    };
    try { walk(document); } catch (x) {}
    rideWatchShadow = { at: now, roots };
  }
  return rideWatchShadow.roots;
}
/** Every <video>/<audio> (or just {@code selector}) on the page, including inside web components' shadow roots. */
function rideWatchAll(selector) {
  const sel = selector || "video,audio";
  const out = Array.from(document.querySelectorAll(sel));
  for (const root of rideWatchRoots()) {
    try { root.querySelectorAll(sel).forEach(m => { if (m.isConnected) out.push(m); }); } catch (x) {}
  }
  return out;
}
function rideWatchVideos() { return rideWatchAll("video"); }
/** The show's own video: the largest one longer than {@code min} seconds. */
function rideWatchMain(all, min) {
  let best = null, area = -1;
  for (const v of all) {
    const d = v.duration;
    if (v.tagName !== "VIDEO" || !(d > min) || !isFinite(d)) continue;
    const r = v.getBoundingClientRect(), s = r.width * r.height;
    if (s > area) { area = s; best = v; }
  }
  return best;
}
/** The largest video, whatever its length. */
function rideWatchLargest(videos) {
  let best = null, area = -1;
  for (const v of videos) { const r = v.getBoundingClientRect(), s = r.width * r.height; if (s > area) { area = s; best = v; } }
  return best;
}
function rideWatchPlay(m) { try { const p = m.play(); if (p && p.catch) p.catch(() => {}); } catch (x) {} }
/** YouTube's own player object (page JavaScript), or null. */
function rideWatchYoutube() {
  const p = document.getElementById("movie_player");
  try { return p ? p.wrappedJSObject : null; } catch (x) { return null; }
}
/**
 * Starts a YouTube video page's player that hasn't started (unstarted or cued): YouTube's mobile site doesn't autoplay in this
 * engine as it did in Chrome's. Never a video the rider paused or that ended. Returns whether it asked.
 */
function rideWatchStartYoutube(mute) {
  if (!/(^|\.)youtube\.com$/.test(location.hostname) || !/^\/(watch|embed\/|shorts\/|live\/)/.test(location.pathname)) return false;
  const p = rideWatchYoutube();
  try {
    if (!p || typeof p.getPlayerState !== "function" || typeof p.playVideo !== "function") return false;
    const state = p.getPlayerState();
    if (state !== -1 && state !== 5) return false;
    if (mute && typeof p.mute === "function") p.mute();
    p.playVideo();
    return true;
  } catch (x) { return false; }
}

// ---------------------------------------------------------------- the effort gate
/** Pauses everything playing and marks it, so release resumes only what the gate held. Returns how many it paused. */
RideHandlers["watch.hold"] = () => {
  let n = 0;
  for (const m of rideWatchAll()) if (!m.paused) { m.setAttribute("data-rt-gate", "1"); m.pause(); n++; }
  return n;
};
/** Plays what the gate held. Returns how many. */
RideHandlers["watch.release"] = () => {
  let n = 0;
  for (const m of rideWatchAll()) if (m.getAttribute("data-rt-gate") === "1") { m.removeAttribute("data-rt-gate"); rideWatchPlay(m); n++; }
  return n;
};
/**
 * The page's media: how many videos, how many play, how many the gate holds, how many play with sound; then the show's own
 * video (the largest longer than {@code min} s): its position (-1 when there's none) and length, whether it has started, and
 * whether someone else moved it while a reopened show waited to be put back.
 */
RideHandlers["watch.state"] = (a) => {
  const min = Number(a.min) || 0;
  const all = rideWatchAll(), videos = all.filter(v => v.tagName === "VIDEO");
  let playing = 0, held = 0, audible = 0;
  for (const v of videos) if (!v.paused && !v.ended) playing++;
  for (const m of all) {
    if (m.getAttribute("data-rt-gate") === "1") held++;
    if (!m.paused && !m.ended && !m.muted && m.volume > 0) audible++;
  }
  const m = rideWatchMain(videos, min);
  return {
    videos: videos.length, playing, held, audible,
    at: m ? m.currentTime : -1, length: m ? m.duration : 0,
    started: !!(m && m.readyState >= 2 && (!m.paused || m.played.length > 0)),
    seeked: !!(m && m.getAttribute("data-rt-seeked") === "1"),
  };
};
/** The show may play: a YouTube video page that hasn't started is started (as Chrome's autoplay did). Returns whether it asked. */
RideHandlers["watch.autoplay"] = () => rideWatchStartYoutube(false);
/** The page's HTTP status (0 when unknown), so an error page from the service shows Ride Together's recovery card. */
RideHandlers["watch.status"] = () => {
  try { const e = performance.getEntriesByType("navigation")[0]; return e && e.responseStatus ? e.responseStatus : 0; } catch (x) { return 0; }
};

// ---------------------------------------------------------------- putting a reopened show back
var rideWatchResume = { done: false, watching: false };
/** Once, after a reopened page loads: any seek of 10 s or more by someone else (the rider, or the service resuming on its own) cancels ours. */
RideHandlers["watch.seekWatch"] = () => {
  if (rideWatchResume.watching) return false;
  rideWatchResume.watching = true;
  let n = 0;
  const t = setInterval(() => {
    if (rideWatchResume.done || ++n > 1800) { clearInterval(t); return; }
    for (const v of rideWatchVideos()) {
      if (v.getAttribute("data-rt-seek-watch")) continue;
      v.setAttribute("data-rt-seek-watch", "1");
      v.addEventListener("seeking", () => { if (!rideWatchResume.done && v.currentTime >= 10) v.setAttribute("data-rt-seeked", "1"); });
    }
  }, 1000);
  return true;
};
/** Moves the show's own video to {@code at} s, unless someone already moved it. Returns 1 when it did. */
RideHandlers["watch.resumeSeek"] = (a) => {
  rideWatchResume.done = true;
  const m = rideWatchMain(rideWatchAll(), Number(a.min) || 0);
  if (!m || m.getAttribute("data-rt-seeked") === "1") return 0;
  m.currentTime = Math.max(0, Number(a.at) || 0);
  return 1;
};
/** The reopened show needs no move (or the rider left it): stop watching for other seeks. */
RideHandlers["watch.resumeDone"] = () => { rideWatchResume.done = true; return true; };

// ---------------------------------------------------------------- the video box
/** Marks the show's video (else the largest) and pins it over everything; the rest of the page isn't painted. */
RideHandlers["watch.pin"] = (a) => {
  const videos = rideWatchVideos();
  const m = rideWatchMain(videos, Number(a.min) || 0) || rideWatchLargest(videos);
  if (!m) return 0;
  videos.forEach(v => { if (v !== m) v.removeAttribute("data-rt-box"); });
  m.setAttribute("data-rt-box", "1");
  document.querySelectorAll("[data-rt-box-parent]").forEach(p => p.removeAttribute("data-rt-box-parent"));
  for (let p = m.parentElement; p && p !== document.body; p = p.parentElement) p.setAttribute("data-rt-box-parent", "1");
  if (!document.getElementById("rt-box-style")) {
    const st = document.createElement("style");
    st.id = "rt-box-style";
    st.textContent = "html,body{overflow:hidden!important;background:#000!important}"
      + "body *:not([data-rt-box]):not([data-rt-box-parent]){visibility:hidden!important;animation-play-state:paused!important}"
      + "video[data-rt-box]{visibility:visible!important;position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;"
      + "max-width:none!important;max-height:none!important;margin:0!important;transform:none!important;z-index:2147483647!important;object-fit:contain!important;background:#000!important}";
    (document.head || document.documentElement).appendChild(st);
  }
  return 1;
};
/** The page as it was (the box expanded). */
RideHandlers["watch.unpin"] = () => {
  const st = document.getElementById("rt-box-style");
  if (st) st.remove();
  document.querySelectorAll("[data-rt-box],[data-rt-box-parent]").forEach(v => { v.removeAttribute("data-rt-box"); v.removeAttribute("data-rt-box-parent"); });
  return true;
};
function rideWatchBoxVideo(min) {
  const videos = rideWatchVideos();
  return document.querySelector("video[data-rt-box]") || rideWatchMain(videos, min) || rideWatchLargest(videos);
}
/** The box's Play: plays the box's video, including after a pause by the site or a player replacement. Returns 1 when it asked. */
RideHandlers["watch.boxPlay"] = (a) => {
  const m = rideWatchBoxVideo(Number(a.min) || 0);
  if ((!m || m.readyState < 1) && rideWatchStartYoutube(false)) return 1;
  if (!m || !m.paused || m.ended || m.readyState < 1) return 0;
  m.removeAttribute("data-rt-gate");
  // YouTube can immediately re-pause an element while its own player remains paused. Update that state first.
  const player = rideWatchYoutube();
  try {
    if (player && typeof player.playVideo === "function") {
      const state = typeof player.getPlayerState === "function" ? player.getPlayerState() : 2;
      if (state !== 1 && state !== 3) player.playVideo();
    }
  } catch (x) {}
  rideWatchPlay(m);
  return 1;
};
/** Whether the chosen video is really playing (not an ad), so "YouTube in a box" can pop out. */
RideHandlers["watch.boxReady"] = (a) => {
  const m = rideWatchBoxVideo(Number(a.min) || 0);
  return !!(m && m.readyState >= 2 && !m.paused && !m.ended && m.currentTime > 0 && !document.querySelector(".ad-showing"));
};
/** Back or forward on the show's own video. Returns its new position (-1 with no video). */
RideHandlers["watch.seekBy"] = (a) => {
  const videos = rideWatchVideos();
  const m = rideWatchMain(videos, Number(a.min) || 0) || videos[0];
  if (!m) return -1;
  const d = isFinite(m.duration) ? m.duration : 1e9;
  m.currentTime = Math.max(0, Math.min(d - 0.5, m.currentTime + (Number(a.seconds) || 0)));
  return m.currentTime;
};
/** Memory running short: YouTube's player is asked for a lower quality where it offers one. */
RideHandlers["watch.lowQuality"] = () => {
  const p = rideWatchYoutube();
  try {
    if (p && typeof p.setPlaybackQualityRange === "function") p.setPlaybackQualityRange("tiny", "small");
    else if (p && typeof p.setPlaybackQuality === "function") p.setPlaybackQuality("small");
    else return false;
  } catch (x) { return false; }
  return true;
};

// ---------------------------------------------------------------- the mixer's Video level
/** Sets every media element's volume (0..1). Returns how many changed. */
RideHandlers["watch.volume"] = (a) => {
  const x = Math.max(0, Math.min(1, Number(a.volume)));
  if (!isFinite(x)) return 0;
  let n = 0;
  for (const m of rideWatchAll()) if (Math.abs(m.volume - x) > 0.001) { m.volume = x; n++; }
  return n;
};

// ---------------------------------------------------------------- QA
/** Whether the box's video is pinned to fill the page (1) or not (0). */
RideHandlers["watch.qaPinned"] = () => {
  const v = document.querySelector("video[data-rt-box]");
  if (!v) return 0;
  const r = v.getBoundingClientRect();
  return Math.abs(r.width - window.innerWidth) < 2 && Math.abs(r.height - window.innerHeight) < 2 ? 1 : 0;
};
/** The page's first video element's volume ("0.40"), or "none". */
RideHandlers["watch.qaVolume"] = () => { const v = document.querySelector("video"); return v ? v.volume.toFixed(2) : "none"; };

// ---------------------------------------------------------------- answers the engine can always carry
/**
 * A handler's answer as plain JSON: NaN and Infinity (a video with no length yet, a live stream) become null. GeckoView can't
 * convert a non-finite number in a port message, and the failure takes the whole app down, so no answer may carry one.
 */
function rideJsonSafe(v) { return v === undefined ? null : JSON.parse(JSON.stringify(v)); }
/** Wraps every handler whose name starts with {@code prefix} so its answer is rideJsonSafe. */
function rideSafeHandlers(prefix) {
  for (const name of Object.keys(RideHandlers)) {
    if (!name.startsWith(prefix)) continue;
    const fn = RideHandlers[name];
    RideHandlers[name] = async (a) => rideJsonSafe(await fn(a));
  }
}
rideSafeHandlers("watch.");
