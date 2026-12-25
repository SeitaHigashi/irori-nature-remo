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
  readonly property var homeOptions: homes.length > 1 ? [["All", ""]].concat(homes.map(h => [h.name, h.id])) : []
  readonly property var acOptions: Object.values(catalog).filter(c => c.kind === "ac" || c.kind === "floor").map(c => [c.name, c.app.id])
  onHomeIdChanged: if (homeId && token) fetchHome(homeId)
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
  property string page: ""        // "" | "card:<id>" | "manage"
  property bool editing: false
  property double now: Date.now()

  readonly property bool limited: limitUntil > now
  readonly property bool hasData: appliances.length > 0 || devices.length > 0

  // ---- Token ----
  property string token: ""
  property bool tokenRead: false
  property var waiting: []        // calls queued until the token is read
  property var waitingFail: []    // what AI tools run instead when there turns out to be no token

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
      const lost = s.waitingFail; s.waitingFail = [];
      if (!t) { s.error = "token"; for (const f of lost) f(); return; }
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
  // irori Settings saved or forgot the token: read it again.
  function secretChanged() {
    token = ""; tokenRead = false; error = ""; homes = [];
    appliances = []; devices = []; elAppliances = [];
    fetch();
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
    call("GET", "/1/homes", null, (st, j) => { if (ok(st) && Array.isArray(j)) { s.homes = j; s.saveCache(); } });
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

  // ---- For AI tools ----
  // tools/*.qml call these (irori's AI tool registry). Replies are short sentences; nothing here polls.
  // The data is the panel's own: read again only when older than a minute, and not at all while the
  // Cloud API limit is used up (then the cache answers).
  function aiProblem(st) {
    if (st === 401) return "Nature Remo rejected the token (Settings › Plugins › Nature Remo)";
    if (st === 429) return "the Nature Remo API limit (30 requests per 5 minutes) is used up; it resets at " + Qt.formatTime(new Date(limitUntil), "HH:mm");
    if (st === 0) return "could not reach Nature Remo (offline?)";
    return "Nature Remo answered with an error (" + st + ")";
  }
  // done(err, json): err is "" on success.
  function aiCall(method, path, body, done) {
    const noToken = () => done("Nature Remo has no token yet (Settings › Plugins › Nature Remo)", null);
    if (tokenRead && !token) { noToken(); return; }
    if (!tokenRead) waitingFail = waitingFail.concat([noToken]);
    call(method, path, body, (st, j) => ok(st) ? done("", j) : done(aiProblem(st), null));
  }
  // done(err): appliances and sensors no older than a minute.
  function aiLoad(done) {
    if (appliances.length && (Date.now() - updatedAt < 60000 || limited)) { done(""); return; }
    let left = 2, bad = "";
    const one = err => { if (err) bad = err; if (--left === 0) done(appliances.length ? "" : bad); };
    aiCall("GET", "/1/appliances", null, (err, j) => {
      if (!err && Array.isArray(j)) { s.appliances = j; s.updatedAt = Date.now(); s.error = ""; s.adopt(); s.saveCache(); }
      one(err);
    });
    aiCall("GET", "/1/devices", null, (err, j) => {
      if (!err && Array.isArray(j)) { s.devices = j; s.adopt(); s.saveCache(); }
      one(err);
    });
  }
  function aiName(a) { return a.nickname || a.type || a.id; }
  // → { a } or { err }. q: an id or (part of) a name; empty picks the only one of those kinds.
  function aiPick(q, kinds) {
    const all = kinds ? appliances.filter(a => kinds.includes(kindOf(a))) : appliances;
    const w = String(q || "").trim().toLowerCase();
    let hit = !w ? all : all.filter(a => a.id === q || aiName(a).toLowerCase() === w);
    if (!hit.length) hit = all.filter(a => aiName(a).toLowerCase().includes(w));
    if (hit.length === 1) return { a: hit[0] };
    const names = (hit.length ? hit : all).map(aiName).join(", ");
    if (!all.length) return { err: "there is no such appliance" };
    return { err: hit.length ? "several match, say which: " + names : "no appliance is named \"" + q + "\"; the choices are: " + names };
  }
  // The buttons and learned signals an appliance can send: [{ label, alt, path, body }].
  function aiSendables(a) {
    const k = kindOf(a), o = [];
    const preset = ({ light: "/light", tv: "/tv", projector: "/light_projector" })[k];
    if (preset) {
      buttonsOf({ id: "app:" + a.id, kind: k, app: a }, true).filter(b => !b.key.startsWith("sig:"))
        .forEach(b => o.push({ label: b.key, alt: b.label, path: "/1/appliances/" + a.id + preset, body: { button: b.key } }));
    }
    for (const g of a.signals ?? []) o.push({ label: g.name, alt: "", path: "/1/signals/" + g.id + "/send", body: {} });
    return o;
  }
  function aiBrief(a) {
    const k = kindOf(a), st = a.settings ?? {};
    const o = { id: a.id, name: aiName(a), kind: k };
    if (k === "ac" || k === "floor") {
      o.power = acOn(a) ? "on" : "off";
      if (st.mode) o.mode = st.mode;
      if (st.temp) o.temperature = st.temp;
      if (st.vol) o.fan = st.vol;
      const range = (k === "floor" ? a.floor_heater?.range : a.aircon?.range) ?? {};
      o.modes = Object.keys(range.modes ?? {});
    } else if (k === "light") {
      if (a.light?.state?.power) o.power = a.light.state.power;
    } else if (k === "meter") {
      const w = meterWatts(a);
      if (!isNaN(w)) o.watts = w;
    } else if (k === "evcc") {
      if (a.evcc?.relay_state) o.relay = a.evcc.relay_state;
    }
    const names = aiSendables(a).map(e => e.label);
    if (names.length) o.sends = names;
    return o;
  }
  function aiSensors(d) {
    const o = { name: d.name || "Remo" };
    const te = sensor(d, "te"), hu = sensor(d, "hu"), il = sensor(d, "il");
    if (!isNaN(te)) o.temperature = te;
    if (!isNaN(hu)) o.humidity = hu;
    if (!isNaN(il)) o.illuminance = il;
    const mo = d.newest_events?.mo?.created_at;
    if (mo) o.motion_at = mo;
    return o;
  }
  // done(err, { text, data })
  function aiAircon(args, done) {
    const r = aiPick(args.appliance, ["ac", "floor"]);
    if (r.err) { done(r.err); return; }
    const a = r.a, st = a.settings ?? {};
    const range = (kindOf(a) === "floor" ? a.floor_heater?.range : a.aircon?.range) ?? {};
    const modes = Object.keys(range.modes ?? {});
    const p = {};
    if (args.power === false) p.button = "power-off";
    else {
      if (args.power === true) p.button = "";
      if (args.mode !== undefined) {
        if (!modes.includes(args.mode)) { done("mode must be one of: " + modes.join(", ")); return; }
        p.operation_mode = args.mode;
      }
      const m = range.modes?.[args.mode || st.mode || modes[0]] ?? {};
      if (args.temperature !== undefined) {
        const t = String(args.temperature), temps = (m.temp ?? []).filter(x => x !== "");
        if (temps.length && !temps.includes(t)) { done("temperature must be one of " + temps.join(", ") + " in this mode"); return; }
        p.temperature = t;
      }
      if (args.fan !== undefined) {
        const f = String(args.fan), vols = m.vol ?? [];
        if (vols.length && !vols.includes(f)) { done("fan must be one of: " + vols.join(", ")); return; }
        p.air_volume = f;
      }
    }
    if (Object.keys(p).length === 0) { done("nothing to change: give power, mode, temperature or fan"); return; }
    aiCall("POST", airconPath(a), p, (err, j) => {
      s.mark("app:" + a.id, !err);
      if (err) { done(err); return; }
      if (j) s.patchApp(a.id, x => { x.settings = Object.assign({}, x.settings, j); return x; });
      done("", aiBrief(appliances.find(x => x.id === a.id) ?? a));
    });
  }
  function aiSend(args, done) {
    const w = String(args.button || "").trim().toLowerCase();
    if (!w) { done("say which button or learned signal to send"); return; }
    let pool = appliances;
    if (args.appliance) {
      const r = aiPick(args.appliance, null);
      if (r.err) { done(r.err); return; }
      pool = [r.a];
    }
    let hits = [];
    for (const lvl of [0, 1]) {
      for (const a of pool) for (const e of aiSendables(a)) {
        const names = [e.label.toLowerCase(), e.alt.toLowerCase()];
        if (lvl === 0 ? names.includes(w) : names.some(n => n && n.includes(w))) hits.push({ a, e });
      }
      if (hits.length) break;
    }
    if (hits.length !== 1) {
      const list = (hits.length ? hits : pool.map(a => ({ a, e: null }))).map(h => h.e ? aiName(h.a) + ": " + h.e.label
        : aiName(h.a) + ": " + aiSendables(h.a).map(e => e.label).join(", ")).join("; ");
      done(hits.length ? "several match, say which appliance: " + list : "nothing named \"" + args.button + "\" to send. Available: " + list);
      return;
    }
    const h = hits[0];
    aiCall("POST", h.e.path, h.e.body, err => {
      s.mark("app:" + h.a.id, !err);
      done(err, { name: aiName(h.a), sent: h.e.label });
    });
  }
  // done(err, { text, data }): today's use from the first smart meter (or the one named).
  function aiEnergy(args, done) {
    const r = aiPick(args.appliance, ["meter"]);
    if (r.err) { done(r.err === "there is no such appliance" ? "there is no smart meter (Remo E)" : r.err); return; }
    const id = r.a.device?.id;
    if (!id) { done("the smart meter has no device id"); return; }
    aiCall("GET", "/1/devices/" + id + "/electricity/time_series/hourly", null, (err, j) => {
      if (err) { done(err); return; }
      const rows = j?.home_consumed ?? j?.from_grid ?? [];
      const start = new Date(); start.setHours(0, 0, 0, 0);
      const today = rows.filter(x => x[0] * 1000 >= start.getTime());
      s.energy = Object.assign({}, s.energy, { [id]: today });
      s.energyAt = Date.now();
      const kwh = today.reduce((n, x) => n + (x[1] || 0), 0);
      const w = meterWatts(r.a);
      done("", { name: aiName(r.a), today_kwh: Math.round(kwh * 100) / 100, watts: isNaN(w) ? undefined : w,
        hourly: today.map(x => ({ hour: new Date(x[0] * 1000).getHours(), kwh: Math.round((x[1] || 0) * 1000) / 1000 })) });
    });
  }

  // ---- Launcher (plugin.json "launcher") ----
  // One row per thing an appliance can do, from the cached list: nothing is read while the user types,
  // and Enter sends one request. AC power is two rows (not a toggle: the cached state can be stale).
  // Locks and buttons pressed over BLE are left out, so a typo cannot open a door.
  readonly property var launcherKinds: ({
    ac: ["Air conditioner", 0xF001B, "エアコン air conditioner"], floor: ["Floor heater", 0xF0238, "床暖房 ゆかだんぼう floor heater"],
    light: ["Light", 0xF0335, "照明 電気 でんき ライト light"], tv: ["TV", 0xF0502, "テレビ tv"],
    projector: ["Projector", 0xF042E, "プロジェクター projector"], ir: ["Remote signal", 0xF0454, "リモコン remote"]
  })
  readonly property var launcherItems: {
    const out = [];
    for (const c of Object.values(catalog)) {
      const a = c.app;
      if (!a || c.kind === "ble" || c.kind === "sesame") continue;
      const k = launcherKinds[c.kind] ?? launcherKinds.ir;
      const add = (id, what, extra) => out.push(Object.assign({ id: a.id + ":" + id, app: a.id, name: aiName(a) + " · " + what, desc: k[0], icon: k[1], words: k[2] }, extra));
      if (c.kind === "ac" || c.kind === "floor") {
        add("off", "Turn off", { power: false });
        add("on", "Turn on", { power: true });
      }
      for (const e of aiSendables(a)) add(e.path + e.label, e.alt || e.label, { path: e.path, body: e.body });
    }
    return out;
  }
  function launcherRun(item, done) {
    if (limited) { done(aiProblem(429)); return; }
    if (item.power !== undefined) { aiAircon({ appliance: item.app, power: item.power }, done); return; }
    aiCall("POST", item.path, item.body, err => { s.mark("app:" + item.app, !err); done(err); });
  }

  // ---- Cache ----
  property FileView cache: FileView {
    path: s.cacheFile
    blockLoading: true
    printErrors: false
    atomicWrites: true
  }
  function saveCache() {
    cache.setText(JSON.stringify({ appliances, devices, elAppliances, homes, updatedAt }));
  }
  Component.onCompleted: {
    let j = null;
    try { j = JSON.parse(cache.text()); } catch (e) {}
    if (j) {
      appliances = j.appliances ?? []; devices = j.devices ?? []; elAppliances = j.elAppliances ?? [];
      updatedAt = j.updatedAt ?? 0;
      homes = j.homes ?? [];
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
  function airconPath(a) { return "/1/appliances/" + a.id + (kindOf(a) === "floor" ? "/floor_heater_settings" : "/aircon_settings"); }
  function aircon(a, params) {
    call("POST", airconPath(a), params, (st, j) => {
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
