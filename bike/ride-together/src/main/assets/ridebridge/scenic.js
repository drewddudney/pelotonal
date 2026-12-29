"use strict";
// Scenic handlers: RideHandlers["scenic.name"] = (args) => result. Registered into the shared RideHandlers (common.js).
// Scenic (ScenicActivity) calls scenic.tick four times a second: the video's speed follows the rider's cadence, its sound,
// pinning it to fill the page, and YouTube's quality. Media finding (rideWatchAll) is watch.js's, loaded before this file.
var RideHandlers = window.RideHandlers || (window.RideHandlers = {});

// The video Scenic follows (kept between ticks), and when the page was last searched for one.
var rideScenic = { video: null, searchedAt: 0 };
function rideScenicOk(v, min) { return !!v && v.tagName === "VIDEO" && v.duration > min && isFinite(v.duration); }
function rideScenicPlayer() {
  const p = document.getElementById("movie_player");
  try { return p ? p.wrappedJSObject : null; } catch (x) { return null; }
}

/**
 * One tick: finds the video (YouTube's own player first, else the largest video longer than {@code min} seconds), sets its
 * speed ({@code rate} 0 holds it paused), its sound ({@code muted}; {@code volume} 0..1, or -1 to leave it), and with
 * {@code pin} pins it to fill the window with the rest of the page unpainted (not during an ad, so YouTube's own Skip shows).
 * Off a video page ({@code pin} false) nothing is touched and it reports no video. With {@code quality}, asks YouTube's
 * player for at most that quality. Returns {videos, playing, rate, at, length, muted, ad, pinned, quality}.
 */
RideHandlers["scenic.tick"] = (a) => {
  const r = Math.max(0, Number(a.rate) || 0), mute = !!a.muted, vol = a.volume == null ? -1 : Number(a.volume), pin = !!a.pin;
  const min = Math.max(0, Number(a.min) || 0), q = String(a.quality || "").replace(/[^a-z0-9]/g, "");
  let v = rideScenic.video;
  const now = Date.now();
  if (!v || !v.isConnected || !rideScenicOk(v, min)) {
    v = document.querySelector("#movie_player video, video.html5-main-video");
    if (!rideScenicOk(v, min)) {
      v = null;
      if (!rideScenic.searchedAt || now - rideScenic.searchedAt > 1500) {
        rideScenic.searchedAt = now;
        let area = -1;
        for (const x of rideWatchAll("video")) {
          if (!rideScenicOk(x, min)) continue;
          const b = x.getBoundingClientRect(), s = b.width * b.height;
          if (s > area) { area = s; v = x; }
        }
      }
    }
    rideScenic.video = v;
  }
  const p = document.getElementById("movie_player"), player = rideScenicPlayer();
  const ad = !!(p && p.classList && p.classList.contains("ad-showing")) || !!document.querySelector(".ad-showing");
  let st = document.getElementById("rt-scenic-style"), cq = "";
  try {
    if (player && typeof player.getPlaybackQuality === "function") cq = String(player.getPlaybackQuality() || "");
    if (q && player) {
      if (typeof player.setPlaybackQualityRange === "function") player.setPlaybackQualityRange(q, q);
      if (typeof player.setPlaybackQuality === "function") player.setPlaybackQuality(q);
    }
  } catch (x) {}
  if (!v || ad || !pin) {
    if (st) { st.remove(); st = null; }
    document.querySelectorAll("video[data-rt-scenic]").forEach(x => x.removeAttribute("data-rt-scenic"));
  }
  // A video page whose player hasn't started yet (YouTube's mobile site doesn't autoplay in this engine): pedaling starts it,
  // muted first when the rider keeps the video's sound off. At most every 3 s.
  if (!v && pin && r > 0 && now - (rideScenic.startedAt || 0) > 3000 && rideWatchStartYoutube(mute)) rideScenic.startedAt = now;
  // Browsing YouTube (search results and the like): its videos are left alone.
  if (!v || !pin) return { videos: 0, playing: false, rate: 0, at: -1, length: 0, muted: true, ad, pinned: false, quality: cq };
  if (r <= 0) { if (!v.paused) { v.setAttribute("data-rt-scenic", "1"); v.pause(); } }
  else {
    if (Math.abs(v.playbackRate - r) > 0.004) v.playbackRate = r;
    if (v.paused && !v.ended) { try { const pr = v.play(); if (pr && pr.catch) pr.catch(() => {}); } catch (x) {} }
  }
  if (v.muted !== mute) {
    v.muted = mute;
    try {
      if (player && mute && typeof player.mute === "function") player.mute();
      if (player && !mute && typeof player.unMute === "function") player.unMute();
    } catch (x) {}
  }
  if (!mute && vol >= 0 && Math.abs(v.volume - vol) > 0.001) v.volume = Math.min(1, vol);
  let pinned = false;
  if (pin && !ad) {
    pinned = true;
    if (v.getAttribute("data-rt-scenic") !== "1") {
      document.querySelectorAll("video[data-rt-scenic]").forEach(x => x.removeAttribute("data-rt-scenic"));
      v.setAttribute("data-rt-scenic", "1");
    }
    if (!st) {
      st = document.createElement("style");
      st.id = "rt-scenic-style";
      st.textContent = "html,body{overflow:hidden!important;background:#000!important}body *{visibility:hidden!important;animation-play-state:paused!important}"
        + "video[data-rt-scenic]{visibility:visible!important;position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;"
        + "max-width:none!important;max-height:none!important;margin:0!important;transform:none!important;z-index:2147483647!important;object-fit:contain!important;background:#000!important}";
      (document.head || document.documentElement).appendChild(st);
    }
  }
  return { videos: 1, playing: !(v.paused || v.ended), rate: v.playbackRate, at: v.currentTime, length: v.duration,
           muted: v.muted, ad, pinned, quality: cq };
};
/** Back or forward on the video Scenic follows; never the ride (seeking adds no ride time). Returns its new position. */
RideHandlers["scenic.seekBy"] = (a) => {
  const v = rideScenic.video;
  if (!v || !v.isConnected) return -1;
  const d = isFinite(v.duration) ? v.duration : 1e9;
  v.currentTime = Math.max(0, Math.min(d - 0.5, v.currentTime + (Number(a.seconds) || 0)));
  return v.currentTime;
};
/** Moves the video to a position once (the QA video, which has no YouTube t=). */
RideHandlers["scenic.seekTo"] = (a) => {
  const v = rideScenic.video;
  if (!v || !v.isConnected) return -1;
  v.currentTime = Math.max(0, Number(a.at) || 0);
  return 1;
};
/** Leaving (or the screen going off under the box): every video on the page pauses. */
RideHandlers["scenic.hold"] = () => {
  const v = rideScenic.video;
  if (v && !v.paused) { v.setAttribute("data-rt-scenic", "1"); v.pause(); }
  document.querySelectorAll("video").forEach(x => { if (!x.paused) x.pause(); });
  return true;
};
rideSafeHandlers("scenic."); // answers as plain JSON (watch.js)
