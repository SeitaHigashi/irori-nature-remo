# irori-nature-remo

A plugin for [irori](https://github.com/SeitaHigashi/irori) that controls the appliances behind your
[Nature Remo](https://nature.global) devices through the Nature Remo Cloud API.

- **Right island:** a home icon with the room temperature (or humidity, the smart meter's power, or
  one air conditioner's state). A click opens the Home panel.
- **Home panel:** a two-column grid of cards, one per Remo device and appliance. A card is either
  compact (a Control Center style tile, › opens its page) or large (all its controls in place).
- **Launcher:** type an appliance's name (`living`, `テレビ`): its actions are listed and Enter sends one. Needs an
  irori with launcher plugins; switch it off with **Show in launcher** on the plugin's settings page. Locks are left out.
- **Control Center:** up to four cards can be put on the Control Center as tiles (`Remo 1` to
  `Remo 4`); empty slots stay hidden.

Needs irori 0.41 or later (panel sizes on the widget grid).

## What it can control

Everything the Cloud API exposes:

| Kind | Controls |
|---|---|
| Remo devices | temperature, humidity, illuminance, motion; rename, temperature / humidity offsets |
| Air conditioner (IR) | power, mode, temperature, fan, vertical and horizontal swing, extra buttons |
| Floor heater | power, mode, temperature |
| Light, TV, projector | every button of the preset, plus learned signals |
| Learned IR (any appliance) | send any signal |
| Smart meter (Remo E / E lite) | instantaneous W, cumulative kWh, last 24 hours by hour |
| Power distribution board | per-circuit power, rename circuits |
| ECHONET Lite appliances | on/off, mode, temperature, every readable property, read again |
| SESAME Bot / Qrio Lock / BLE | click, private macros |
| EV charger (EVCC) | relay open / close |

The state shown for IR appliances is the last command sent from Remo: if the appliance's own remote
was used, it can be wrong. ECHONET Lite appliances report real values.

**Manage** (the panel's wrench) learns new IR signals through a Remo on your LAN (Local API, not Remo
nano), adds air conditioners by detecting their model, and renames or deletes appliances and
signals. Home membership (inviting or removing people) stays in the Nature app.

## Arranging the panel

The pencil turns on edit mode, like the Control Center's:

- drag a card by its grip to move it; − hides it (hidden cards come back from the tray at the bottom)
- `1` / `2` switches a card between one and two columns, `CC` puts it on the Control Center
- **+ Heading** adds a named section; headings can be renamed and removed
- on a large card, each button can be moved, hidden, or pinned as its own card
- **Reset** brings back the default layout; new appliances are added at the end

The layout is stored in `~/.config/irori/settings.json` with the rest of irori's settings.

## Token

Create a personal access token at [home.nature.global](https://home.nature.global) and paste it in
its page in irori Settings (the panel's gear, or Settings › Plugins) › Access token; needs irori 0.20 or later. It is saved in your keyring through the Secret Service
(`secret-tool`, attribute `service irori-nature-remo`), never in settings.json. You can also store
it yourself:

```sh
secret-tool store --label "Nature Remo" service irori-nature-remo
```

Without a Secret Service (for example a bare VM), the plugin reads
`~/.config/irori/nature-remo-token` instead (keep it `chmod 600`).

## Power and the API limit

Nothing polls. The API is called when the island element comes on screen (sensors, at most every 10
minutes), when the panel opens (at most every 60 seconds), when you press refresh and when you press
a control. Temperature ± presses are sent once, 0.7 s after the last one. The last result is cached
in `~/.cache/irori/nature-remo.json`, so the panel opens instantly.

The Cloud API allows 30 requests per 5 minutes. The plugin reads the `X-Rate-Limit-*` headers and,
when they run out, waits for the reset and says so in the panel.

## AI tools

With irori's AI tool registry (irori 0.7+), the plugin offers these to an AI (irori-agent, or any MCP client when
irori's MCP server is on). Reading is automatic, the rest asks first (Settings › AI tools). Names are `nature-remo.*`.

| Tool | Does | Reads / changes |
|---|---|---|
| `nature-remo.appliances` | Every appliance with its state and what it can send, plus room temperature, humidity and illuminance | reads |
| `nature-remo.energy` | Electricity used today (kWh by hour) and the power now, from a Remo E | reads |
| `nature-remo.aircon_set` | Air conditioner / floor heater: power, mode, temperature, fan | changes |
| `nature-remo.send` | A button of a light, TV or projector, or a learned signal | changes |

The tools share the panel's data and its API budget: state is read again only when it is older than a minute (and
not at all while the 30 requests per 5 minutes limit is used up, then the last known state answers), and a control
costs one request.

## Install

```sh
git clone https://github.com/SeitaHigashi/irori-nature-remo ~/.config/irori/plugins/nature-remo
```

The folder must be named `nature-remo` (the plugin id). Then in irori: **Settings › Plugins ›
Rescan**, and switch **Nature Remo** on. `secret-tool` (libsecret) must be on `PATH` for the keyring;
`avahi-browse` is optional (Manage › Find locates a Remo on the LAN).

The Control Center tiles need an irori with plugin tile `label` / `shown` support.

### With Nix

```nix
{
  inputs.irori.url = "github:SeitaHigashi/irori";
  inputs.irori-nature-remo = {
    url = "github:SeitaHigashi/irori-nature-remo";
    inputs.irori.follows = "irori";
  };
  # in your home-manager configuration:
  imports = [ inputs.irori.homeManagerModules.default ];
  programs.irori.plugins = [ inputs.irori-nature-remo.packages.${pkgs.system}.default ];
}
```

It still starts off: switch it on in Settings › Plugins.

## Testing without a Remo

`tools/mock-api.py` serves a fake Cloud API and Local API on port 8787 with one of every kind of
appliance:

```sh
python3 tools/mock-api.py
```

Point the plugin at it by setting `"apiBase": "http://127.0.0.1:8787"` in
`pluginSettings."nature-remo"` of `~/.config/irori/settings.json`, and put any text in the token file.
Inside the dev VM, use `"http://10.0.2.2:8787"` to reach the mock running on the host.

## Develop

```sh
nix develop
qsdev up                 # VM with this checkout at ~/.config/irori/plugins/nature-remo
qsdev enable nature-remo # first boot / fresh guest disk
qsdev reload             # after editing QML (9p does not forward inotify)
plugin-lint              # irori's plugin components check + qmllint syntax check
```

## License

MIT
