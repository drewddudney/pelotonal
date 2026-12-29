"use strict";
// Music handlers: RideHandlers["music.name"] = (args) => result. Registered into the shared RideHandlers (common.js).
// Ride Together's Music player (MusicPlayer.java) calls these on YouTube Music. GeckoView's own media session already says what the page plays and controls
// it; these read and press the site's own player for everything else: what's showing before anything plays, play/pause/skip
// when the media session can't, the mixer's volume, and the page's size. YouTube's movie_player is reached through
// window.wrappedJSObject. On every other page the handlers answer "nothing here".
var RideHandlers = window.RideHandlers || (window.RideHandlers = {});

(function () {
  const page = window.wrappedJSObject;
  const youtubeMusic = location.origin === "https://music.youtube.com";
  let musicVolume = null;

  // ---- Size. The bike's music area is 1920×918 screen pixels at 1.5×, so the page would get 1280×612 CSS pixels and YouTube
  // Music's desktop layout would show little but a giant player. Its viewport is set wider instead (the app's Size: 1280, 1600
  // or 1920 CSS pixels; 1600 until the app says) and Firefox scales the page to fit, as a desktop monitor would show it. The app
  // keeps its session in mobile viewport mode so this meta viewport counts; no pinch zoom, so a stray touch can't zoom it.
  let viewportWidth = 1600;
  function viewport() {
    if (!youtubeMusic || !document.documentElement) return;
    const content = "width=" + viewportWidth + ", user-scalable=no";
    const metas = document.querySelectorAll('meta[name="viewport"]');
    metas.forEach(m => { if (m.getAttribute("content") !== content) m.setAttribute("content", content); });
    if (metas.length) return;
    const m = document.createElement("meta");
    m.setAttribute("name", "viewport");
    m.setAttribute("content", content);
    (document.head || document.documentElement).appendChild(m);
  }
  if (youtubeMusic) {
    viewport();
    // Ours moves into <head> once there is one, and a meta viewport the site adds or changes there is brought into line. Only
    // <head> is watched (the page's body changes many times a second while it plays).
    let watched = null;
    const inHead = new MutationObserver(fix);
    function fix() {
      const head = document.head;
      if (head && watched !== head) {
        watched = head;
        inHead.observe(head, { childList: true, subtree: true, attributes: true, attributeFilter: ["content", "name"] });
      }
      const ours = document.querySelector('meta[name="viewport"]');
      if (head && ours && ours.parentNode !== head) head.appendChild(ours);
      viewport();
    }
    if (document.documentElement) new MutationObserver(fix).observe(document.documentElement, { childList: true }); // until <head> exists
    document.addEventListener("DOMContentLoaded", fix, { once: true });
  }
  /** The page's width in CSS pixels ({w}: 1280–1920); what it is now. */
  RideHandlers["music.size"] = (args) => {
    if (!youtubeMusic) return 0;
    const w = Math.round(Number(args.w));
    if (isFinite(w) && w >= 1280 && w <= 1920) viewportWidth = w;
    viewport();
    return viewportWidth;
  };

  // ---- The page always sees itself as showing. Music plays on under Watch mode, other apps and a dark screen, and YouTube
  // Music pauses without Premium when told it's in the background, as a browser tab would. The old system WebView was always
  // told it was visible; here the page's visibility reads "visible" and its visibilitychange never reaches it. (MusicPlayer
  // also keeps the page active and focused.)
  if (youtubeMusic) {
    try {
      const proto = page.Document.prototype;
      Object.defineProperty(proto, "hidden", { configurable: true, enumerable: true, get: exportFunction(function () { return false; }, page) });
      Object.defineProperty(proto, "visibilityState", { configurable: true, enumerable: true, get: exportFunction(function () { return "visible"; }, page) });
    } catch (e) {}
    window.addEventListener("visibilitychange", e => e.stopImmediatePropagation(), true);
    document.addEventListener("visibilitychange", e => e.stopImmediatePropagation(), true);
  }

  // ---- The player: its bar (title, byline, buttons) and YouTube's player API.
  const mediaSelector = "#movie_player video, ytmusic-player video, ytmusic-player audio";
  function bar() { const b = document.querySelector("ytmusic-player-bar"); return b && (b.shadowRoot || b); }
  function yt() {
    const p = document.getElementById("movie_player"), w = p && p.wrappedJSObject;
    return w && typeof w.getPlayerState === "function" ? w : null;
  }
  function shown(b) { return b && !b.disabled && b.getAttribute("aria-hidden") !== "true" && b.getAttribute("aria-disabled") !== "true"; }
  function quiet(p) { try { if (p && typeof p.catch === "function") p.catch(() => {}); } catch (e) {} }

  function state() {
    const root = bar();
    const track = root && root.querySelector(".title");
    const byline = root && root.querySelector(".byline");
    const metadata = navigator.mediaSession && navigator.mediaSession.metadata;
    const title = track && track.textContent.trim() || metadata && metadata.title || "";
    const artist = byline && byline.querySelector("a");
    const media = document.querySelector(mediaSelector);
    let p = !!(media && !media.paused && !media.ended);
    try {
      const player = yt();
      const s = player && player.getPlayerState();
      if (s === 1) p = true;
      if (s === 2 || s === 0) p = false;
    } catch (e) {}
    return { t: title, a: artist && artist.textContent.trim() || metadata && metadata.artist || "", p, local: true };
  }

  /** What's playing: {t: title, a: artist, p: playing, local: true}. */
  RideHandlers["music.state"] = () => youtubeMusic ? state() : { t: "", a: "", p: false, local: true };

  /** Play or pause ({play}): the player bar's own button first, so the site stays in step; then its player API; then the media. */
  RideHandlers["music.set"] = (args) => {
    if (!youtubeMusic) return "none";
    const want = !!args.play;
    if (state().p === want) return "same";
    const root = bar();
    const b = root && root.querySelector("#play-pause-button");
    if (shown(b)) { b.click(); return "button"; }
    try {
      const y = yt();
      if (y) { if (want) y.playVideo(); else y.pauseVideo(); return "youtube"; }
    } catch (e) {}
    const m = document.querySelector(mediaSelector);
    if (!m) return "none";
    if (want) quiet(m.play()); else m.pause();
    return "media";
  };

  /** Presses the player bar's own previous/next button ({next}). */
  RideHandlers["music.skip"] = (args) => {
    if (!youtubeMusic) return "none";
    const root = bar();
    const b = root && root.querySelector(args.next ? ".next-button" : ".previous-button");
    if (!shown(b)) return "none";
    b.click();
    return "button";
  };

  /** The mixer's Music level ({v}, 0–1) on the player's media; how many changed. */
  RideHandlers["music.volume"] = (args) => {
    if (!youtubeMusic) return 0;
    const x = Math.max(0, Math.min(1, Number(args.v)));
    if (!isFinite(x)) return 0;
    musicVolume = x;
    let n = 0;
    document.querySelectorAll(mediaSelector).forEach(m => { if (Math.abs(m.volume - x) > 0.001) { m.volume = x; n++; } });
    return n;
  };

  // ---- Track changes, as they happen: the player bar's title and byline, and the media's own events.
  if (youtubeMusic) {
    let info, observer, previous;
    function emit() {
      const s = state();
      const key = JSON.stringify(s);
      if (key === previous || !window.RideBridge) return;
      previous = key;
      RideBridge.send("music.track", s);
    }
    function followTrack() {
      const root = bar();
      const next = root && (root.querySelector(".content-info-wrapper") || root);
      if (next && next !== info) {
        if (observer) observer.disconnect();
        info = next;
        observer = new MutationObserver(emit);
        observer.observe(info, { childList: true, characterData: true, subtree: true });
      }
      emit();
    }
    for (const event of ["loadedmetadata", "playing", "pause", "ended"])
      document.addEventListener(event, e => {
        if (!e.target.matches || !e.target.matches(mediaSelector)) return;
        if (event === "playing" && musicVolume !== null) e.target.volume = musicVolume;
        followTrack();
      }, true);
    document.addEventListener("DOMContentLoaded", followTrack, { once: true });
  }
})();
