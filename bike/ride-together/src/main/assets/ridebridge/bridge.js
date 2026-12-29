"use strict";
// Connects this page to Ride Together (loaded last, after every handler file). Ride Together sends
// {id, fn, args}; the handler's result comes back as {id, result} (or {id, error}). RideBridge.send(name, data) pushes an
// event to the app. One connection per page load.
(function () {
  var handlers = window.RideHandlers || {};
  var port = null;
  // Everything sent to the app is plain JSON first: GeckoView's native messaging can't carry NaN, Infinity, undefined,
  // functions or DOM objects, and a bad value there can take the whole app down.
  function plain(v) {
    try {
      var s = JSON.stringify(v === undefined ? null : v, function (k, x) {
        if (typeof x === "number" && !isFinite(x)) return null;
        if (typeof x === "function" || typeof x === "symbol") return undefined;
        return x;
      });
      return s === undefined ? null : JSON.parse(s);
    } catch (e) { return null; }
  }
  function send(o) { if (port) { try { port.postMessage(o); } catch (e) {} } }
  try { port = browser.runtime.connectNative("ride"); } catch (e) { return; }
  port.onMessage.addListener(function (msg) {
    if (!msg || typeof msg.fn !== "string") return;
    var fn = handlers[msg.fn];
    Promise.resolve().then(function () {
      if (!fn) throw new Error("No handler " + msg.fn);
      return fn(msg.args || {});
    }).then(function (result) {
      if (msg.id != null) send({ id: msg.id, result: plain(result) });
    }, function (e) {
      if (msg.id != null) send({ id: msg.id, result: null, error: String((e && e.message) || e) });
    });
  });
  port.onDisconnect.addListener(function () { port = null; });
  window.RideBridge = { send: function (name, data) { send({ event: String(name), data: plain(data) }); } };
  send({ hello: String(location.href) });
})();
