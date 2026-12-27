"use strict";
// Shared handlers, available on every page. Content scripts run isolated from the page; DOM elements are reachable
// directly (play(), pause(), currentTime, playbackRate work through the DOM), and page-defined JavaScript objects (a site's
// player API) through window.wrappedJSObject. Every handler returns JSON-able data (or a Promise of it).
var RideHandlers = window.RideHandlers || (window.RideHandlers = {});

/** The page's main media element: the playing one, else the largest visible video, else any audio. */
function rideMainMedia() {
  const media = Array.from(document.querySelectorAll("video, audio"));
  const playing = media.find(m => !m.paused && !m.ended);
  if (playing) return playing;
  const videos = media.filter(m => m.tagName === "VIDEO").sort((a, b) => (b.clientWidth * b.clientHeight) - (a.clientWidth * a.clientHeight));
  return videos[0] || media[0] || null;
}

RideHandlers["page.info"] = () => ({ url: location.href, title: document.title, ready: document.readyState });

RideHandlers["media.state"] = () => {
  const m = rideMainMedia();
  if (!m) return null;
  return { paused: m.paused, ended: m.ended, time: m.currentTime, duration: isFinite(m.duration) ? m.duration : null,
           rate: m.playbackRate, muted: m.muted, volume: m.volume, video: m.tagName === "VIDEO", src: m.currentSrc || "" };
};
