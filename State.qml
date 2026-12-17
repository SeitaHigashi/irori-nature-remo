import QtQuick
import Quickshell
import Quickshell.Io

// Shared by every part of the plugin: the Nature Remo Cloud API, the token, the cache and the
// layout of the Home panel.
//
// API: https://api.nature.global/1/ (Bearer token from home.nature.global). 30 requests per 5 min;
// X-Rate-Limit-Remaining / X-Rate-Limit-Reset come back on every reply.
// Token: the Secret Service (`secret-tool … service irori-nature-remo`), else ~/.config/irori/nature-remo-token
// (machines without a keyring, the dev VM). Read once, then kept in memory; never in settings.json or argv.
// Power: nothing here runs on its own. fetch() is called when the panel opens (if older than 60 s) and
// when the element comes on screen (if older than 10 min); actions update the card from their reply.
QtObject {
  id: s
  required property var api

  readonly property string apiBase: (api.settings.apiBase || "https://api.nature.global").replace(/\/$/, "")
  readonly property string tokenFile: Quickshell.env("HOME") + "/.config/irori/nature-remo-token"
  readonly property string cacheFile: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache")
    + "/irori/nature-remo.json"

  // ---- Settings (pluginSettings.nature-remo) ----
  readonly property string island: api.settings.island ?? "temp"   // temp / humidity / power / ac / icon
  readonly property string islandAc: api.settings.islandAc ?? ""   // appliance id for "ac"
  readonly property int panelWidth: api.settings.width ?? 380
  readonly property var layoutSaved: api.settings.layout ?? null   // [{ id, size: "C"|"L", name? }]
  readonly property var known: api.settings.known ?? []            // ids seen before (new ones are appended)
  readonly property var cc: api.settings.cc ?? []                  // card ids shown as Control Center tiles (≤ 4)
  readonly property var btnOrder: api.settings.buttons ?? ({})     // card id → visible button keys, in order
  readonly property string homeId: api.settings.home ?? ""         // "" = every home
  readonly property string remoIp: api.settings.remoIp ?? ""

  // ---- Data ----
  property var appliances: []     // GET /1/appliances
  property var devices: []        // GET /1/devices
  property var elAppliances: []   // GET /1/echonetlite/appliances (.appliances)
  property var homes: []          // GET /1/homes
  property var homeDevices: []    // device ids of the chosen home
  property var macros: ({})       // appliance id → [{ id, url }] (BLE private macros)
  property var pdb: ({})          // appliance id → power_dist_board dashboard
  property var energy: ({})       // device id → [[unix s, kWh], …] home_consumed, today
  property double energyAt: 0
  property double updatedAt: 0
  property double triedAt: 0
  property double sensorsAt: 0
  property int busyCount: 0
  readonly property bool busy: busyCount > 0
  property string error: ""       // "" | "token" | "rejected" | "limit" | "offline"
  property double limitUntil: 0   // ms: controls wait until then (429)
  property int remaining: 30
  property var failed: ({})       // card id → true when its last send failed
  property string notice: ""      // a short line for the manage / settings pages

  // ---- Panel view state (kept here so the element, tiles and panel agree) ----
  property string page: ""        // "" | "card:<id>" | "settings" | "manage"
  property bool editing: false
  property double now: Date.now()

  readonly property bool limited: limitUntil > now
  readonly property bool hasData: appliances.length > 0 || devices.length > 0

  // ---- Token ----
  property string token: ""
  property bool tokenRead: false
  property var waiting: []        // calls queued until the token is read

  property Process tokenLookup: Process {
    // Through sh, so a missing secret-tool still ends in onExited (then the token file is read).
    command: ["sh", "-c", "secret-tool lookup service irori-nature-remo 2>/dev/null"]
    property string out: ""
    stdout: StdioCollector { onStreamFinished: s.tokenLookup.out = text.trim() }
    onExited: {
      let t = s.tokenLookup.out;
      if (!t) { s.tokenFileView.reload(); t = (s.tokenFileView.text() || "").trim(); }
      s.token = t;
      s.tokenRead = true;
      const q = s.waiting; s.waiting = [];
      if (!t) { s.error = "token"; return; }
      for (const f of q) f();
    }
  }
  property FileView tokenFileView: FileView { path: s.tokenFile; blockLoading: true; printErrors: false }

  function withToken(f) {
    if (tokenRead) { if (token) f(); else error = "token"; return; }
    waiting = waiting.concat([f]);
    if (!tokenLookup.running) tokenLookup.running = true;
  }

  // The token goes over stdin, never on a command line.
  function saveToken(t) {
    t = (t || "").trim();
    if (!t) return;
    tokenSave.pending = t;
    tokenSave.running = true;
  }
  property Process tokenSave: Process {
    property string pending: ""
    command: ["sh", "-c", "secret-tool store --label='irori Nature Remo' service irori-nature-remo"]
    stdinEnabled: true
    onStarted: { write(pending); stdinEnabled = false; }
    onExited: code => {
      stdinEnabled = true;
      if (code === 0) {
        s.token = pending; s.tokenRead = true; s.error = ""; s.notice = "Saved the token in the keyring.";
        s.fetch();
      } else {
        s.notice = "No keyring (Secret Service). Put the token in ~/.config/irori/nature-remo-token instead.";
      }
      pending = "";
    }
  }
  function forgetToken() {
    Quickshell.execDetached(["secret-tool", "clear", "service", "irori-nature-remo"]);
    token = ""; tokenRead = false; error = "token";
    appliances = []; devices = []; elAppliances = [];
  }

  // ---- HTTP ----
  // cb(status, json, x). Form bodies are objects → x-www-form-urlencoded (what the API takes).
  function call(method, path, body, cb) {
    if (limited && method === "POST") { cb && cb(429, null, null); return; }
    withToken(() => {
      busyCount++;
      const x = new XMLHttpRequest();
      x.open(method, apiBase + path);
      x.setRequestHeader("Authorization", "Bearer " + token);
      x.setRequestHeader("Accept", "application/json");
      let data = null;
      if (body) {
        x.setRequestHeader("Content-Type", "application/x-www-form-urlencoded");
        data = Object.keys(body).filter(k => body[k] !== undefined && body[k] !== null)
          .map(k => encodeURIComponent(k) + "=" + encodeURIComponent(body[k])).join("&");
      }
      x.onreadystatechange = () => {
        if (x.readyState !== XMLHttpRequest.DONE) return;
        s.busyCount = Math.max(0, s.busyCount - 1);
        const rem = parseInt(x.getResponseHeader("X-Rate-Limit-Remaining"));
        if (!isNaN(rem)) s.remaining = rem;
        if (x.status === 429) {
          const reset = parseInt(x.getResponseHeader("X-Rate-Limit-Reset"));
          s.limitUntil = !isNaN(reset) ? reset * 1000 : Date.now() + 5 * 60 * 1000;
          s.now = Date.now();
          s.error = "limit";
        } else if (x.status === 401) {
          s.error = "rejected";
        } else if (x.status === 0) {
          s.error = "offline";
        } else if (x.status >= 200 && x.status < 300 && (s.error === "offline" || s.error === "limit")) {
          s.error = "";
        }
        let j = null;
        try { j = x.responseText ? JSON.parse(x.responseText) : {}; } catch (e) {}
        if (x.status >= 400 && x.status !== 429 && x.status !== 401)
          console.warn("nature-remo: " + method + " " + path + " → " + x.status + " " + String(x.responseText).slice(0, 200));
        cb && cb(x.status, j, x);
      };
      x.send(data);
    });
  }
  function ok(st) { return st >= 200 && st < 300; }

  // ---- Fetch (on open / on screen; never on a timer) ----
  // maxAge (ms): skip when the last try is younger. No argument: always.
  function fetch(maxAge) {
    now = Date.now();
    if (maxAge !== undefined && now - triedAt < maxAge) return;
    if (maxAge !== undefined && (api.pauseSync || remaining <= 3)) return;   // automatic fetches only
    triedAt = now;
    call("GET", "/1/appliances", null, (st, j) => {
      if (!ok(st) || !Array.isArray(j)) return;
      s.appliances = j;
      s.updatedAt = Date.now();
      s.error = "";
      s.adopt();
      s.extras();
      s.saveCache();
    });
    fetchDevices();
    call("GET", "/1/echonetlite/appliances", null, (st, j) => {
      if (ok(st) && Array.isArray(j?.appliances)) { s.elAppliances = j.appliances; s.adopt(); s.saveCache(); }
    });
    call("GET", "/1/homes", null, (st, j) => { if (ok(st) && Array.isArray(j)) s.homes = j; });
  }
  function fetchDevices(maxAge) {
    now = Date.now();
    if (maxAge !== undefined && now - sensorsAt < maxAge) return;
    if (maxAge !== undefined && (api.pauseSync || remaining <= 3)) return;
    sensorsAt = now;
    call("GET", "/1/devices", null, (st, j) => {
      if (!ok(st) || !Array.isArray(j)) return;
      s.devices = j;
      s.adopt();
      s.saveCache();
    });
  }
  // Per-appliance extras the list doesn't carry: BLE macros and distribution boards (once per fetch).
  function extras() {
    for (const a of appliances) {
      if (a.ble || /BLE|QRIO|MORNIN/i.test(a.type)) {
        call("GET", "/1/ble/appliances/" + a.id + "/private_macros", null, (st, j) => {
          if (ok(st) && Array.isArray(j)) s.macros = Object.assign({}, s.macros, { [a.id]: j });
        });
      }
      if (/PDB|POWER_DIST|DIST_BOARD/i.test(a.type)) {
        call("GET", "/1/appliances/" + a.id + "/power_dist_board", null, (st, j) => {
          if (ok(st) && j) s.pdb = Object.assign({}, s.pdb, { [a.id]: j });
        });
      }
    }
  }
  // Today's hourly use, only while a large smart meter card is on screen, at most hourly.
  function fetchEnergy(deviceId) {
    if (!deviceId || Date.now() - energyAt < 60 * 60 * 1000 || api.pauseSync) return;
    energyAt = Date.now();
    call("GET", "/1/devices/" + deviceId + "/electricity/time_series/hourly", null, (st, j) => {
      if (!ok(st) || !j) return;
      const rows = (j.home_consumed ?? j.from_grid ?? []);
      const start = new Date(); start.setHours(0, 0, 0, 0);
      s.energy = Object.assign({}, s.energy, { [deviceId]: rows.filter(r => r[0] * 1000 >= start.getTime()) });
    });
  }
  function fetchHome(id) {
    if (!id) { homeDevices = []; return; }
    call("GET", "/1/homes/" + id + "/devices", null, (st, j) => {
      if (ok(st) && Array.isArray(j)) s.homeDevices = j.map(d => d.id);
    });
  }

  // ---- Cache ----
  property FileView cache: FileView {
    path: s.cacheFile
    blockLoading: true
    printErrors: false
    atomicWrites: true
  }
  function saveCache() {
    cache.setText(JSON.stringify({ appliances, devices, elAppliances, updatedAt }));
  }
  Component.onCompleted: {
    let j = null;
    try { j = JSON.parse(cache.text()); } catch (e) {}
    if (j) {
      appliances = j.appliances ?? []; devices = j.devices ?? []; elAppliances = j.elAppliances ?? [];
      updatedAt = j.updatedAt ?? 0;
    }
    if (homeId) fetchHome(homeId);
  }

  // ---- Cards ----
  // Every card the data offers, in the API's order. id: "dev:<id>" (a Remo's sensors), "app:<id>",
  // "el:<id>" (ECHONET Lite), "btn:<appliance>:<button>" (a pinned button), "head:<n>" (a heading).
  function inHome(deviceId) { return !homeId || homeDevices.length === 0 || homeDevices.includes(deviceId); }
  function kindOf(a) {
    const t = String(a.type || "");
    if (t === "AC" || a.aircon && t !== "FLOOR_HEATER") return a.aircon ? "ac" : "ir";
    if (a.floor_heater || /FLOOR/i.test(t)) return "floor";
    if (a.light_projector || /PROJECTOR/i.test(t)) return "projector";
    if (t === "LIGHT" || a.light) return "light";
    if (t === "TV" || a.tv) return "tv";
    if (a.smart_meter || /SMART_METER/i.test(t)) return "meter";
    if (/PDB|POWER_DIST|DIST_BOARD/i.test(t)) return "pdb";
    if (a.evcc || /EVCC/i.test(t)) return "evcc";
    if (a.ble?.sesame || /SESAME/i.test(t)) return "sesame";
    if (a.ble || a.qrio_lock || a.mornin_plus || /BLE|QRIO|MORNIN/i.test(t)) return "ble";
    return "ir";
  }
  readonly property var catalog: {
    const o = {};
    for (const d of devices) {
      if (!inHome(d.id) || !d.newest_events || Object.keys(d.newest_events).length === 0) continue;
      o["dev:" + d.id] = { id: "dev:" + d.id, kind: "sensor", name: d.name || "Remo", device: d };
    }
    for (const a of appliances) {
      if (a.device && !inHome(a.device.id)) continue;
      o["app:" + a.id] = { id: "app:" + a.id, kind: kindOf(a), name: a.nickname || a.type, app: a };
    }
    for (const e of elAppliances) {
      if (o["app:" + e.id]) continue;
      o["el:" + e.id] = { id: "el:" + e.id, kind: "el", name: e.nickname || e.type, el: e };
    }
    return o;
  }
  readonly property var defaultLayout: Object.keys(catalog).map(id => ({ id, size: "L" }))
  // The saved layout with dead ids dropped (pinned buttons and headings stay while their parent does).
  readonly property var layout: {
    const base = layoutSaved ?? defaultLayout;
    return base.filter(it => it.id.startsWith("head:") || cardOf(it.id));
  }
  readonly property var hiddenCards: Object.keys(catalog).filter(id => !layout.some(it => it.id === id))
  function cardOf(id) {
    if (catalog[id]) return catalog[id];
    if (id.startsWith("btn:")) {
      const [, appId, ...rest] = id.split(":");
      const parent = catalog["app:" + appId];
      if (!parent) return null;
      const key = rest.join(":");
      const b = buttonsOf(parent, true).find(x => x.key === key);
      return b ? { id, kind: "button", name: b.label, parent, button: b } : null;
    }
    return null;
  }
  // New appliances join the end of a saved layout once; ones the user hid stay hidden.
  function adopt() {
    if (!layoutSaved) return;
    const ids = Object.keys(catalog);
    const fresh = ids.filter(id => !known.includes(id) && !layoutSaved.some(it => it.id === id));
    if (fresh.length === 0 && ids.every(id => known.includes(id))) return;
    api.set("known", Array.from(new Set(known.concat(ids))));
    if (fresh.length) api.set("layout", layoutSaved.concat(fresh.map(id => ({ id, size: "L" }))));
  }
  function setLayout(l) {
    api.set("layout", l);
    api.set("known", Array.from(new Set(known.concat(Object.keys(catalog)))));
  }
  function resetLayout() {
    api.set("layout", null); api.set("buttons", ({}));
  }

  // Buttons of a card: [{ key, label, send() }]. all: ignore the user's order / hidden list.
  function buttonsOf(c, all) {
    const a = c.app;
    let list = [];
    if (c.kind === "light") list = (a.light?.buttons ?? []).map(b => ({ key: b.name, label: b.label || b.name, send: () => s.light(a.id, b.name) }));
    else if (c.kind === "tv") list = (a.tv?.buttons ?? []).map(b => ({ key: b.name, label: b.label || b.name, send: () => s.tv(a.id, b.name) }));
    else if (c.kind === "projector") list = projectorButtons(a.light_projector?.layout).map(b => ({ key: b.name, label: b.label || b.name, send: () => s.projector(a.id, b.name) }));
    else if (c.kind === "ble") list = (macros[a.id] ?? []).map((m, i) => ({ key: m.id, label: m.name || "Macro " + (i + 1), send: () => s.macro(a.id, m.id) }));
    else if (c.kind === "sesame") list = [{ key: "click", label: "Press", send: () => s.sesame(a.id) }];
    if (c.kind !== "ac" && c.kind !== "floor" && c.kind !== "el")
      list = list.concat((a?.signals ?? []).map(g => ({ key: "sig:" + g.id, label: g.name, send: () => s.signal(c.id, g.id) })));
    if (all) return list;
    const order = btnOrder[c.id];
    if (!order) return list;
    return order.map(k => list.find(b => b.key === k)).filter(b => !!b);
  }
  function hiddenButtons(c) {
    const shown = buttonsOf(c).map(b => b.key);
    return buttonsOf(c, true).filter(b => !shown.includes(b.key));
  }
  function setButtons(c, keys) { api.set("buttons", Object.assign({}, btnOrder, { [c.id]: keys })); }
  function projectorButtons(node) {
    if (!node) return [];
    const kids = (node.templates ?? []).reduce((acc, t) => acc.concat(projectorButtons(t)), []);
    return node.type === "button" || (!node.templates?.length && node.name) ? [node].concat(kids) : kids;
  }

  // ---- What a card shows in its compact form, and its click ----
  function acOn(a) { return !!a?.settings && a.settings.button !== "power-off"; }
  function elProp(e, epc) { return (e?.properties ?? []).find(p => p.epc.toLowerCase() === epc)?.val ?? ""; }
  function meterWatts(a) {
    const p = (a?.smart_meter?.echonetlite_properties ?? []).find(x => x.epc === 231 || x.name === "measured_instantaneous");
    return p ? parseInt(p.val) : NaN;
  }
  function sensor(d, k) { const v = d?.newest_events?.[k]?.val; return v === undefined ? NaN : v; }
  readonly property var modeNames: ({ cool: "Cool", warm: "Heat", dry: "Dry", blow: "Fan", auto: "Auto" })
  function info(c) {
    const a = c.app;
    switch (c.kind) {
    case "ac": case "floor": {
      const on = acOn(a);
      const st = a.settings ?? {};
      return { on, code: c.kind === "ac" ? 0xF001B : 0xF0238,
        sub: !st.mode && !st.temp ? "" : !on ? "Off" : [c.kind === "ac" ? (modeNames[st.mode] ?? st.mode) : "", st.temp ? st.temp + "°" : ""].filter(x => x).join(" "),
        act: () => s.aircon(a, { button: on ? "power-off" : "" }) };
    }
    case "light": {
      const on = a.light?.state?.power === "on";
      const names = (a.light?.buttons ?? []).map(b => b.name);
      const btn = on ? (names.includes("off") ? "off" : "onoff") : (names.includes("on") ? "on" : "onoff");
      return { on, code: 0xF0335, sub: on ? "On" : a.light?.state ? "Off" : "", act: () => s.light(a.id, btn) };
    }
    case "tv": return { on: false, code: 0xF0502, sub: a.tv?.state?.input ? "Input " + a.tv.state.input : "", act: () => s.tv(a.id, "power") };
    case "projector": return { on: false, code: 0xF0335, sub: "", act: null };
    case "meter": { const w = meterWatts(a); return { on: false, code: 0xF140B, sub: isNaN(w) ? "" : w + " W", act: null }; }
    case "pdb": {
      const ch = pdb[a.id]?.power_dist_board?.channels ?? [];
      const w = ch.reduce((n, x) => n + (x.power ?? x.watt ?? 0), 0);
      return { on: false, code: 0xF140B, sub: w ? w + " W" : ch.length + " circuits", act: null };
    }
    case "evcc": {
      const on = a.evcc?.relay_state === "close";
      return { on, code: 0xF06A5, sub: a.evcc?.online === false ? "Offline" : on ? "Charging allowed" : "Stopped",
        act: () => s.evcc(a.id, on ? "open" : "close") };
    }
    case "sesame": return { on: false, code: 0xF0741, sub: "Press", act: () => s.sesame(a.id) };
    case "ble": {
      const m = macros[a.id]?.[0];
      return { on: false, code: a.qrio_lock ? 0xF033E : 0xF00AF, sub: m ? (m.name || "Macro 1") : "", act: m ? () => s.macro(a.id, m.id) : null };
    }
    case "el": {
      const p = elProp(c.el, "80");
      const on = p === "30";
      return { on, code: 0xF07D0, sub: p ? (on ? "On" : "Off") : (c.el.type || ""), act: p ? () => s.elSet(c.el.id, "80", on ? "31" : "30") : null };
    }
    case "sensor": {
      const d = c.device;
      const te = sensor(d, "te"), hu = sensor(d, "hu");
      return { on: false, code: 0xF050F, sub: [isNaN(te) ? "" : te.toFixed(1) + "°", isNaN(hu) ? "" : Math.round(hu) + "%"].filter(x => x).join(" · "), act: null };
    }
    case "button": return { on: false, code: 0xF0741, sub: c.parent.name, act: () => c.button.send() };
    default: {
      const g = a?.signals?.[0];
      return { on: false, code: 0xF0454, sub: g ? g.name : "", act: g ? () => s.signal(c.id, g.id) : null };
    }
    }
  }
  // Whether the card has more than its compact form shows (the › to its page).
  function hasPage(c) { return !!c && ["ac", "floor", "light", "tv", "projector", "meter", "pdb", "ble", "el", "sensor", "ir", "evcc"].includes(c.kind); }

  // ---- Actions (replies update the card; no refetch) ----
  function patchApp(id, f) {
    appliances = appliances.map(a => a.id === id ? f(Object.assign({}, a)) : a);
  }
  function mark(cardId, okSend) {
    const f = Object.assign({}, failed);
    if (okSend) delete f[cardId]; else f[cardId] = true;
    failed = f;
  }
  function aircon(a, params) {
    const kind = kindOf(a);
    const path = "/1/appliances/" + a.id + (kind === "floor" ? "/floor_heater_settings" : "/aircon_settings");
    call("POST", path, params, (st, j) => {
      s.mark("app:" + a.id, s.ok(st));
      if (s.ok(st) && j) s.patchApp(a.id, x => { x.settings = Object.assign({}, x.settings, j); return x; });
    });
  }
  // The temperature ± waits for the last press (0.7 s), then sends once.
  property var tempPending: null
  property Timer tempTimer: Timer {
    interval: 700
    onTriggered: { const p = s.tempPending; s.tempPending = null; if (p) s.aircon(p.a, { temperature: p.t }); }
  }
  function nudgeTemp(a, temps, dir) {
    const cur = String(tempPending?.a.id === a.id ? tempPending.t : a.settings?.temp ?? "");
    let i = temps.indexOf(cur);
    if (i < 0) i = Math.floor(temps.length / 2);
    const t = temps[Math.max(0, Math.min(temps.length - 1, i + dir))];
    tempPending = { a, t };
    patchApp(a.id, x => { x.settings = Object.assign({}, x.settings, { temp: t }); return x; });
    tempTimer.restart();
  }
  function light(id, button) {
    call("POST", "/1/appliances/" + id + "/light", { button }, (st, j) => {
      s.mark("app:" + id, s.ok(st));
      if (s.ok(st) && j) s.patchApp(id, x => { x.light = Object.assign({}, x.light, { state: j }); return x; });
    });
  }
  function tv(id, button) {
    call("POST", "/1/appliances/" + id + "/tv", { button }, (st, j) => {
      s.mark("app:" + id, s.ok(st));
      if (s.ok(st) && j) s.patchApp(id, x => { x.tv = Object.assign({}, x.tv, { state: j }); return x; });
    });
  }
  function projector(id, button) {
    call("POST", "/1/appliances/" + id + "/light_projector", { button }, st => s.mark("app:" + id, s.ok(st)));
  }
  function signal(cardId, sigId) {
    call("POST", "/1/signals/" + sigId + "/send", {}, st => s.mark(cardId, s.ok(st)));
  }
  function sesame(id) { call("POST", "/1/appliances/" + id + "/sesame_bot/click", {}, st => s.mark("app:" + id, s.ok(st))); }
  function macro(id, macroId) { call("POST", "/1/ble/private_macros/" + macroId + "/exec", {}, st => s.mark("app:" + id, s.ok(st))); }
  function evcc(id, state) {
    call("POST", "/1/evcc/appliances/" + id + "/state", { relay_state: state }, (st, j) => {
      s.mark("app:" + id, s.ok(st));
      if (s.ok(st)) s.patchApp(id, x => { x.evcc = Object.assign({}, x.evcc, j?.relay_state ? j : { relay_state: state }); return x; });
    });
  }
  function elSet(id, epc, val) {
    call("POST", "/1/echonetlite/appliances/" + id + "/set", { epc, val }, st => {
      s.mark("el:" + id, s.ok(st));
      if (!s.ok(st)) return;
      s.elAppliances = s.elAppliances.map(e => e.id !== id ? e : Object.assign({}, e, {
        properties: (e.properties ?? []).filter(p => p.epc.toLowerCase() !== epc).concat([{ epc, val, updated_at: new Date().toISOString() }]) }));
    });
  }
  function elRefresh(id, epcs) {
    call("POST", "/1/echonetlite/appliances/" + id + "/refresh", { epc: epcs }, (st, j) => {
      if (s.ok(st) && j?.properties) s.elAppliances = s.elAppliances.map(e => e.id === id ? Object.assign({}, e, { properties: j.properties }) : e);
    });
  }

  // ---- Manage ----
  function renameAppliance(a, name) {
    call("POST", "/1/appliances/" + a.id, { nickname: name, image: a.image }, (st, j) => {
      if (s.ok(st)) { s.patchApp(a.id, x => { x.nickname = name; return x; }); s.notice = "Renamed."; }
      else s.notice = "Couldn't rename (" + st + ").";
    });
  }
  function deleteAppliance(a) {
    call("POST", "/1/appliances/" + a.id + "/delete", {}, st => {
      if (s.ok(st)) { s.appliances = s.appliances.filter(x => x.id !== a.id); s.notice = "Deleted " + a.nickname + "."; s.saveCache(); }
      else s.notice = "Couldn't delete (" + st + ").";
    });
  }
  function renameSignal(a, g, name) {
    call("POST", "/1/signals/" + g.id, { name, image: g.image }, st => {
      if (s.ok(st)) s.patchApp(a.id, x => { x.signals = x.signals.map(y => y.id === g.id ? Object.assign({}, y, { name }) : y); return x; });
      s.notice = s.ok(st) ? "Renamed." : "Couldn't rename (" + st + ").";
    });
  }
  function deleteSignal(a, g) {
    call("POST", "/1/signals/" + g.id + "/delete", {}, st => {
      if (s.ok(st)) s.patchApp(a.id, x => { x.signals = x.signals.filter(y => y.id !== g.id); return x; });
      s.notice = s.ok(st) ? "Deleted " + g.name + "." : "Couldn't delete (" + st + ").";
    });
  }
  function renameDevice(d, name) {
    call("POST", "/1/devices/" + d.id, { name }, st => {
      if (s.ok(st)) s.devices = s.devices.map(x => x.id === d.id ? Object.assign({}, x, { name }) : x);
      s.notice = s.ok(st) ? "Renamed." : "Couldn't rename (" + st + ").";
    });
  }
  function setOffset(d, which, v) {
    call("POST", "/1/devices/" + d.id + "/" + which + "_offset", { offset: v }, st => {
      if (s.ok(st)) s.devices = s.devices.map(x => x.id === d.id ? Object.assign({}, x, { [which + "_offset"]: v }) : x);
      s.notice = s.ok(st) ? "Saved." : "Couldn't save (" + st + ").";
    });
  }
  function renameChannel(a, ch, room, name) {
    call("POST", "/1/appliances/" + a.id + "/power_dist_board/channel", { number: ch.number, room_name: room, appliance_name: name }, st => {
      s.notice = s.ok(st) ? "Saved." : "Couldn't save (" + st + ").";
      if (s.ok(st)) s.extras();
    });
  }

  // Learning: the Remo's Local API (same network, not Remo nano) returns the last IR it received.
  property var learned: null      // { format, freq, data }
  function receive() {
    if (!remoIp) { notice = "Set the Remo's address first."; return; }
    learned = null;
    notice = "Waiting for the Remo…";
    const x = new XMLHttpRequest();
    x.open("GET", "http://" + remoIp + "/messages");
    x.setRequestHeader("X-Requested-With", "XMLHttpRequest");
    x.onreadystatechange = () => {
      if (x.readyState !== XMLHttpRequest.DONE) return;
      let j = null;
      try { j = JSON.parse(x.responseText); } catch (e) {}
      if (x.status !== 200 || !j?.data) { s.notice = x.status === 0 ? "Can't reach the Remo at " + s.remoIp + "." : "The Remo has no signal yet. Press the remote again."; return; }
      s.learned = j;
      s.notice = "Got a signal (" + j.data.length + " pulses).";
    };
    x.send();
  }
  // avahi-browse, if installed, finds Remos (_remo._tcp) on the network.
  property var found: []
  property Process browse: Process {
    command: ["avahi-browse", "-rpt", "_remo._tcp"]
    stdout: StdioCollector {
      onStreamFinished: {
        const rows = text.split("\n").filter(l => l.startsWith("=")).map(l => l.split(";"))
          .filter(f => f[2] === "IPv4").map(f => ({ name: f[3], ip: f[7] }));
        s.found = rows;
        s.notice = rows.length ? "" : "No Remo found. Type its address.";
      }
    }
    onExited: code => { if (code !== 0 && s.found.length === 0) s.notice = "avahi-browse is not available. Type the Remo's address."; }
  }
  function findRemo() { found = []; notice = "Looking…"; browse.running = true; }
  function addSignal(a, name) {
    if (!learned) return;
    call("POST", "/1/appliances/" + a.id + "/signals", { name, image: "ico_io", message: JSON.stringify(learned) }, (st, j) => {
      if (s.ok(st) && j?.id) { s.patchApp(a.id, x => { x.signals = (x.signals ?? []).concat([j]); return x; }); s.notice = "Added " + name + "."; s.learned = null; }
      else s.notice = "Couldn't add the signal (" + st + ").";
    });
  }
  property var detected: []       // air conditioner models matching the learned signal
  function detectAircon() {
    if (!learned) return;
    call("POST", "/1/detectappliance", { message: JSON.stringify(learned) }, (st, j) => {
      s.detected = s.ok(st) && Array.isArray(j) ? j : [];
      s.notice = s.detected.length ? "" : "No air conditioner model matches this signal.";
    });
  }
  function addAircon(m, deviceId, name) {
    call("POST", "/1/appliances", { nickname: name, model: m.model?.id ?? m.id, model_type: m.model_type ?? "AC", device: deviceId, image: "ico_ac_1" }, (st, j) => {
      if (s.ok(st)) { s.notice = "Added " + name + "."; s.detected = []; s.learned = null; s.fetch(); }
      else s.notice = "Couldn't add it (" + st + ").";
    });
  }
}
