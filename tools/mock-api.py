#!/usr/bin/env python3
"""A fake Nature Remo Cloud API (and Local API /messages) for testing the plugin without real appliances.

    python3 tools/mock-api.py [port]          # default 8787

Point the plugin at it: in settings.json, "pluginSettings": { "nature-remo": { "apiBase": "http://HOST:8787" } },
and any token (e.g. echo test > ~/.config/irori/nature-remo-token). The Remo address for learning is HOST:8787.
State changes (aircon settings, light state, …) are kept in memory; every reply carries X-Rate-Limit headers.
"""
import json, sys, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

NOW = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
DEV = {"id": "dev-1", "name": "Living Remo", "firmware_version": "Remo/2.0.0", "temperature_offset": 0, "humidity_offset": 0,
       "mac_address": "00:00:00:00:00:01", "serial_number": "1W000000000001",
       "newest_events": {"te": {"val": 23.4, "created_at": NOW}, "hu": {"val": 45, "created_at": NOW},
                         "il": {"val": 120, "created_at": NOW}, "mo": {"val": 1, "created_at": NOW}}}
DEV2 = {"id": "dev-2", "name": "Remo E", "firmware_version": "Remo-E/1.0", "temperature_offset": 0, "humidity_offset": 0,
        "mac_address": "00:00:00:00:00:02", "serial_number": "4W000000000001", "newest_events": {}}
DEVREF = {"id": "dev-1", "name": "Living Remo"}
TEMPS = [str(t) for t in range(16, 31)]
AC_RANGE = {"modes": {
    "cool": {"temp": TEMPS, "vol": ["1", "2", "3", "auto"], "dir": ["1", "2", "3", "swing", "auto"], "dirh": ["left", "center", "right", "auto"]},
    "warm": {"temp": TEMPS, "vol": ["1", "2", "3", "auto"], "dir": ["1", "2", "3", "swing", "auto"], "dirh": []},
    "dry": {"temp": [""], "vol": ["auto"], "dir": ["auto"], "dirh": []},
    "blow": {"temp": [""], "vol": ["1", "2", "3"], "dir": ["auto"], "dirh": []}}, "fixedButtons": ["power-off"], "extras": []}

def btn(name, label): return {"name": name, "image": "ico_" + name, "label": label}

APPS = [
    {"id": "ac-1", "type": "AC", "nickname": "Living AC", "image": "ico_ac_1", "device": DEVREF, "model": {}, "signals": [],
     "aircon": {"range": AC_RANGE, "tempUnit": "c"},
     "settings": {"temp": "26", "temp_unit": "c", "mode": "cool", "vol": "auto", "dir": "auto", "dirh": "auto", "button": "", "updated_at": NOW}},
    {"id": "ac-2", "type": "AC", "nickname": "Bedroom AC", "image": "ico_ac_1", "device": DEVREF, "model": {}, "signals": [],
     "aircon": {"range": AC_RANGE, "tempUnit": "c"},
     "settings": {"temp": "22", "temp_unit": "c", "mode": "warm", "vol": "2", "dir": "auto", "dirh": "", "button": "power-off", "updated_at": NOW}},
    {"id": "light-1", "type": "LIGHT", "nickname": "Ceiling light", "image": "ico_light", "device": DEVREF, "model": {}, "signals": [],
     "light": {"buttons": [btn("on", "On"), btn("off", "Off"), btn("night", "Night"), btn("bright-up", "Brighter"), btn("bright-down", "Dimmer")],
               "state": {"brightness": "100", "power": "on", "last_button": "on"}}},
    {"id": "tv-1", "type": "TV", "nickname": "TV", "image": "ico_tv", "device": DEVREF, "model": {}, "signals": [],
     "tv": {"buttons": [btn("power", "Power"), btn("vol-down", "Vol −"), btn("vol-up", "Vol +"), btn("ch-up", "Ch ▴"), btn("ch-down", "Ch ▾"), btn("input-terrestrial", "Input")],
            "state": {"input": "t"}}},
    {"id": "fan-1", "type": "IR", "nickname": "Fan", "image": "ico_fan", "device": DEVREF, "model": None,
     "signals": [{"id": "sig-1", "name": "Power", "image": "ico_on"}, {"id": "sig-2", "name": "Speed", "image": "ico_io"}, {"id": "sig-3", "name": "Swing", "image": "ico_io"}]},
    {"id": "floor-1", "type": "FLOOR_HEATER", "nickname": "Floor heater", "image": "ico_floor", "device": DEVREF, "model": {}, "signals": [],
     "floor_heater": {"range": {"modes": {"warm": {"temp": [str(t) for t in range(1, 10)], "vol": [], "dir": [], "dirh": []}}, "fixedButtons": ["power-off"]}, "tempUnit": ""},
     "settings": {"temp": "5", "temp_unit": "", "mode": "warm", "vol": "", "dir": "", "dirh": "", "button": "power-off", "updated_at": NOW}},
    {"id": "meter-1", "type": "EL_SMART_METER", "nickname": "Smart meter", "image": "ico_smartmeter", "device": {"id": "dev-2", "name": "Remo E"}, "model": {}, "signals": [],
     "smart_meter": {"echonetlite_properties": [
         {"name": "coefficient", "epc": 211, "val": "1", "updated_at": NOW},
         {"name": "cumulative_electric_energy_effective_digits", "epc": 215, "val": "6", "updated_at": NOW},
         {"name": "normal_direction_cumulative_electric_energy", "epc": 224, "val": "123456", "updated_at": NOW},
         {"name": "cumulative_electric_energy_unit", "epc": 225, "val": "1", "updated_at": NOW},
         {"name": "measured_instantaneous", "epc": 231, "val": "420", "updated_at": NOW}]}},
    {"id": "sesame-1", "type": "SESAME_BOT", "nickname": "SESAME bot", "image": "ico_sesame", "device": DEVREF, "model": {}, "signals": [],
     "ble": {"addr": "aa", "addr_type": "random", "bonded": True, "sesame": {"uuid": "x", "device_type": "bot", "key_level": 0, "user_index": 0}}},
    {"id": "qrio-1", "type": "QRIO_LOCK", "nickname": "Front door", "image": "ico_lock", "device": DEVREF, "model": {}, "signals": [],
     "qrio_lock": {"device": {"id": "q", "image": "", "name": "Qrio Lock"}, "bd_address": "bb", "sub_bd_address": "", "is_available": True},
     "ble": {"addr": "bb", "addr_type": "random", "bonded": True}},
    {"id": "evcc-1", "type": "EVCC", "nickname": "EV charger", "image": "ico_evcc", "device": DEVREF, "model": {}, "signals": [],
     "evcc": {"online": True, "relay_state": "open", "last_operated_remotely": NOW, "vehicle": {"name": "Leaf"}, "current_charging_amount": 3.2}},
]
EL = {"appliances": [{"id": "el-1", "nickname": "Kitchen AC (ECHONET Lite)", "type": "EL_AIRCON",
      "properties": [{"epc": "80", "val": "31", "updated_at": NOW}, {"epc": "b0", "val": "42", "updated_at": NOW},
                     {"epc": "b3", "val": "1a", "updated_at": NOW}, {"epc": "bb", "val": "18", "updated_at": NOW}, {"epc": "be", "val": "0c", "updated_at": NOW}]}]}
MACROS = {"qrio-1": [{"id": "m-1", "url": "x", "name": "Lock"}, {"id": "m-2", "url": "y", "name": "Unlock"}], "sesame-1": []}
HOMES = [{"id": "home-1", "name": "Home", "users": []}]
calls = []

def find(aid): return next((a for a in APPS if a["id"] == aid), None)

class H(BaseHTTPRequestHandler):
    def reply(self, code, obj):
        body = json.dumps(obj).encode()
        calls.append(time.time())
        while calls and calls[0] < time.time() - 300: calls.pop(0)
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("X-Rate-Limit-Limit", "30")
        self.send_header("X-Rate-Limit-Remaining", str(max(0, 30 - len(calls))))
        self.send_header("X-Rate-Limit-Reset", str(int(time.time()) + 300))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def form(self):
        n = int(self.headers.get("Content-Length") or 0)
        q = parse_qs(self.rfile.read(n).decode(), keep_blank_values=True)
        return {k: v[0] for k, v in q.items()}

    def do_GET(self):
        p = self.path.split("?")[0]
        if p == "/messages":  # Local API
            return self.reply(200, {"format": "us", "freq": 38, "data": [3400, 1700, 450, 450, 450, 1300, 450, 450]})
        if not self.headers.get("Authorization", "").startswith("Bearer "): return self.reply(401, {"code": 401001, "message": "Unauthorized"})
        if p == "/1/appliances": return self.reply(200, APPS)
        if p == "/1/devices": return self.reply(200, [DEV, DEV2])
        if p == "/1/echonetlite/appliances": return self.reply(200, EL)
        if p == "/1/homes": return self.reply(200, HOMES)
        if p.startswith("/1/homes/") and p.endswith("/devices"): return self.reply(200, [DEV, DEV2])
        if p.startswith("/1/ble/appliances/"): return self.reply(200, MACROS.get(p.split("/")[4], []))
        if p.endswith("/electricity/time_series/hourly"):
            start = int(time.mktime(time.localtime()[:3] + (0, 0, 0, 0, 0, -1)))
            hours = time.localtime().tm_hour + 1
            use = [0.3, 0.2, 0.2, 0.2, 0.2, 0.3, 0.6, 0.9, 0.7, 0.5, 0.4, 0.4, 0.5, 0.6, 0.5, 0.4, 0.4, 0.6, 0.8, 0.9, 0.7, 0.5, 0.4, 0.3]
            return self.reply(200, {"home_consumed": [[start + 3600 * h, use[h]] for h in range(hours)]})
        return self.reply(404, {"message": "not found"})

    def do_POST(self):
        p = self.path.split("?")[0]
        f = self.form()
        print("POST", p, f, flush=True)
        if not self.headers.get("Authorization", "").startswith("Bearer "): return self.reply(401, {})
        parts = p.strip("/").split("/")
        if len(parts) >= 4 and parts[1] == "appliances":
            a = find(parts[2])
            if not a: return self.reply(404, {})
            act = parts[3]
            if act in ("aircon_settings", "floor_heater_settings"):
                st = a["settings"]
                if "button" in f: st["button"] = f["button"]
                if "operation_mode" in f: st["mode"] = f["operation_mode"]; st["button"] = ""
                if "temperature" in f: st["temp"] = f["temperature"]; st["button"] = ""
                if "air_volume" in f: st["vol"] = f["air_volume"]
                if "air_direction" in f: st["dir"] = f["air_direction"]
                if "air_direction_h" in f: st["dirh"] = f["air_direction_h"]
                return self.reply(200, st)
            if act == "light":
                s = a["light"]["state"]; b = f.get("button", "")
                s["last_button"] = b
                if b in ("on", "night", "bright-up", "bright-down"): s["power"] = "on"
                if b == "off": s["power"] = "off"
                return self.reply(200, s)
            if act == "tv": return self.reply(200, a["tv"]["state"])
            if act == "signals":
                g = {"id": "sig-" + uuid.uuid4().hex[:6], "name": f.get("name", ""), "image": f.get("image", "ico_io")}
                a["signals"].append(g); return self.reply(201, g)
            if act == "delete": APPS.remove(a); return self.reply(200, {})
            if act == "sesame_bot": return self.reply(200, {})
            return self.reply(200, {})
        if len(parts) == 3 and parts[1] == "appliances":
            a = find(parts[2])
            if a and "nickname" in f: a["nickname"] = f["nickname"]
            return self.reply(200, a or {})
        if parts[:2] == ["1", "evcc"]:
            a = find(parts[3]); a["evcc"]["relay_state"] = f.get("relay_state", "open"); return self.reply(200, a["evcc"])
        if parts[:2] == ["1", "echonetlite"] and parts[-1] == "set":
            e = EL["appliances"][0]
            e["properties"] = [x for x in e["properties"] if x["epc"] != f["epc"]] + [{"epc": f["epc"], "val": f["val"], "updated_at": NOW}]
            return self.reply(200, {})
        if parts[:2] == ["1", "signals"]: return self.reply(200, {})
        if parts[:2] == ["1", "ble"]: return self.reply(200, {})
        if parts[:2] == ["1", "devices"]: return self.reply(200, {})
        if p == "/1/detectappliance": return self.reply(200, [{"model": {"id": "m-ac", "manufacturer": "Daikin", "name": "AN-1"}, "model_type": "AC"}])
        return self.reply(200, {})

    def log_message(self, *a): pass

port = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
print("mock Nature Remo API on :%d" % port, flush=True)
ThreadingHTTPServer(("0.0.0.0", port), H).serve_forever()
