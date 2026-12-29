pragma ComponentBehavior: Bound
import QtQuick

// One card of the Home panel. Compact: a Control Center–style tile (48px; a click runs the card's main
// action, › opens the full card as a page). Large: every control of the appliance.
// While editing, the panel draws the grip and the badges around it; a large card also lets its buttons be
// moved (‹), pinned as their own card (pin) or hidden (−).
Item {
  id: card
  required property var t
  required property var st
  required property var c          // the card (State.cardOf)
  property bool large: false
  property bool editing: false
  property bool page: false        // shown alone as a page (no header of its own)
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }

  readonly property var a: c?.app ?? null
  readonly property var d: c ? st.info(c) : ({})
  readonly property bool lit: !!d.on && !editing
  readonly property bool failed: !!st.failed[c?.id ?? ""]
  readonly property bool blocked: st.limited
  width: parent?.width ?? 300
  implicitHeight: large ? body.implicitHeight + (page ? 0 : 22) : 48
  height: implicitHeight

  // ---- Compact ----
  Rectangle {
    visible: !card.large
    anchors.fill: parent
    radius: card.t.radiusMd ?? 10
    color: card.lit ? card.t.accent : (card.t.subtle ?? card.ink(0.06))
    border.width: card.editing ? 1 : 0
    border.color: card.ink(0.18)
    readonly property bool chevron: !card.editing && card.st.hasPage(card.c)
    Icon { t: card.t; x: card.editing ? 22 : 12; anchors.verticalCenter: parent.verticalCenter; code: card.d.code ?? 0xF0454; size: "lg"
      color: card.lit ? (card.t.onAccent ?? "white") : card.d.on ? card.t.accent : card.t.fg }
    Column {
      x: card.editing ? 46 : 38
      width: parent.width - x - (parent.chevron ? 34 : 10)
      anchors.verticalCenter: parent.verticalCenter
      spacing: 1
      Txt { t: card.t; width: parent.width; elide: Text.ElideRight; text: card.c?.name ?? ""; bold: true
        color: card.lit ? (card.t.onAccent ?? "white") : card.t.fg }
      Txt { t: card.t; width: parent.width; elide: Text.ElideRight; size: "sm"
        text: card.failed ? "Couldn't send" : (card.d.sub ?? "")
        color: card.failed ? (card.t.danger ?? "#B03A2E") : card.lit ? (card.t.onInk ? card.t.onInk(0.8) : "white") : card.t.fgDim }
    }
    MouseArea {
      width: parent.width - (parent.chevron ? 28 : 0); height: parent.height
      enabled: !card.editing
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        if (card.d.act && !card.blocked) card.d.act();
        else if (card.st.hasPage(card.c)) card.st.page = "card:" + card.c.id;
      }
      Fb { accent: () => card.lit }
    }
    Item {
      visible: parent.chevron
      x: parent.width - 28; width: 28; height: parent.height
      Rectangle { width: 1; height: parent.height - 16; y: 8; color: card.lit ? (card.t.onInk ? card.t.onInk(0.25) : "white") : card.ink(0.1) }
      Icon { t: card.t; anchors.centerIn: parent; code: 0xF0142; size: "lg"; color: card.lit ? (card.t.onAccent ?? "white") : card.t.fg }
      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: card.st.page = "card:" + card.c.id
        Fb { tip: "More"; accent: () => card.lit } }
    }
  }

  // ---- Large ----
  Rectangle {
    visible: card.large
    anchors.fill: parent
    radius: card.t.radiusLg ?? 12
    color: card.page ? "transparent" : card.ink(0.04)
    border.width: card.editing ? 1 : 0
    border.color: card.ink(0.18)
  }
  Column {
    id: body
    visible: card.large
    x: card.page ? 0 : 12
    y: card.page ? 0 : 11
    width: parent.width - 2 * x
    spacing: 8

    // Header: name, state, the power switch where there is one.
    Item {
      visible: !card.page
      width: parent.width
      height: 26
      Txt { t: card.t; x: card.editing ? 14 : 0; anchors.verticalCenter: parent.verticalCenter; width: parent.width - x - 110
        elide: Text.ElideRight; text: card.c?.name ?? ""; bold: true }
      Row {
        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        Txt { t: card.t; anchors.verticalCenter: parent.verticalCenter; size: "sm"
          text: card.failed ? "Couldn't send" : (["ac", "floor", "evcc", "el", "sensor"].includes(card.c?.kind) ? "" : (card.d.sub ?? ""))
          color: card.failed ? (card.t.danger ?? "#B03A2E") : card.t.fgDim }
        Sw { t: card.t; anchors.verticalCenter: parent.verticalCenter
          visible: ["ac", "floor", "evcc"].includes(card.c?.kind) || (card.c?.kind === "el" && card.st.elProp(card.c.el, "80") !== "")
          on: !!card.d.on; enabled_: !card.editing && !card.blocked
          onToggled: card.d.act && card.d.act() }
      }
    }

    // Air conditioner / floor heater: mode, temperature, fan, swing.
    Loader {
      active: card.large && (card.c?.kind === "ac" || card.c?.kind === "floor")
      visible: active
      width: parent.width
      sourceComponent: Column {
        id: acBox
        spacing: 8
        readonly property var set_: card.a?.settings ?? {}
        readonly property var range: (card.c.kind === "floor" ? card.a?.floor_heater?.range : card.a?.aircon?.range) ?? {}
        readonly property var modes: Object.keys(range.modes ?? {})
        readonly property string mode: set_.mode || modes[0] || ""
        readonly property var r: range.modes?.[mode] ?? {}
        readonly property var temps: (r.temp ?? []).filter(x => x !== "")
        readonly property bool on: card.st.acOn(card.a)
        function send(p) { card.st.aircon(card.a, p); }
        function next(list, cur) { const i = list.indexOf(cur); return list[(i + 1) % list.length]; }
        Seg {
          t: card.t
          visible: acBox.modes.length > 1
          width: parent.width
          fill: true
          enabled_: !card.editing && !card.blocked
          options: acBox.modes.map(m => ({ v: m, l: card.st.modeNames[m] ?? m }))
          value: acBox.mode
          onPicked: v => acBox.send({ operation_mode: v })
        }
        Row {
          spacing: 8
          visible: acBox.temps.length > 0
          IconBtn { t: card.t; round: true; code: 0xF0374; tip: "Temperature down"; enabled_: !card.editing && !card.blocked
            anchors.verticalCenter: parent.verticalCenter
            onClicked: card.st.nudgeTemp(card.a, acBox.temps, -1) }
          Txt { t: card.t; anchors.verticalCenter: parent.verticalCenter; width: 64; horizontalAlignment: Text.AlignHCenter
            size: "xl"; font.family: card.t.mono; text: (acBox.set_.temp || "–") + "°"; color: acBox.on ? card.t.fg : card.t.fgDim }
          IconBtn { t: card.t; round: true; code: 0xF0415; tip: "Temperature up"; enabled_: !card.editing && !card.blocked
            anchors.verticalCenter: parent.verticalCenter
            onClicked: card.st.nudgeTemp(card.a, acBox.temps, 1) }
        }
        Txt { visible: acBox.temps.length === 0 && acBox.modes.length > 0; t: card.t; dim: true; size: "sm"
          text: "No temperature in this mode" }
        // Fan and swing: each a button that steps to the next value the unit offers.
        Flow {
          width: parent.width
          spacing: 6
          Btn { t: card.t; visible: (acBox.r.vol ?? []).length > 1; enabled_: !card.editing && !card.blocked
            text: "Fan " + (acBox.set_.vol || "auto")
            onClicked: acBox.send({ air_volume: acBox.next(acBox.r.vol, acBox.set_.vol) }) }
          Btn { t: card.t; visible: (acBox.r.dir ?? []).length > 1; enabled_: !card.editing && !card.blocked
            text: "Swing ↕ " + (acBox.set_.dir || "auto")
            onClicked: acBox.send({ air_direction: acBox.next(acBox.r.dir, acBox.set_.dir) }) }
          Btn { t: card.t; visible: (acBox.r.dirh ?? []).length > 1; enabled_: !card.editing && !card.blocked
            text: "Swing ↔ " + (acBox.set_.dirh || "auto")
            onClicked: acBox.send({ air_direction_h: acBox.next(acBox.r.dirh, acBox.set_.dirh) }) }
        }
        Txt { t: card.t; width: parent.width; wrapMode: Text.Wrap; size: "xs"; dim: true
          text: "The last settings sent from Remo. The unit may differ if its own remote was used." }
      }
    }

    // Buttons: light, TV, projector, learned signals, BLE macros, SESAME.
    Flow {
      id: btnFlow
      readonly property var shown: card.large && card.c && card.c.kind !== "button" ? card.st.buttonsOf(card.c) : []
      visible: shown.length > 0 || (card.editing && hiddenBtns.length > 0)
      readonly property var hiddenBtns: card.editing && card.c ? card.st.hiddenButtons(card.c) : []
      width: parent.width
      spacing: 6
      Repeater {
        model: btnFlow.shown
        Row {
          id: br
          required property var modelData
          required property int index
          spacing: 2
          Btn {
            t: card.t
            text: br.modelData.label
            lit: card.c.kind === "light" && card.a?.light?.state?.last_button === br.modelData.key
            enabled_: !card.blocked
            onClicked: if (!card.editing) br.modelData.send()
          }
          // Edit: move earlier, pin as its own card, hide.
          Repeater {
            model: card.editing ? [{ c: 0xF0141, f: "left" }, { c: 0xF0403, f: "pin" }, { c: 0xF0374, f: "hide" }] : []
            IconBtn {
              required property var modelData
              t: card.t; size: 20; code: modelData.c
              tip: modelData.f === "left" ? "Move earlier" : modelData.f === "pin" ? "Pin as its own card" : "Hide"
              visible: modelData.f !== "left" || br.index > 0
              anchors.verticalCenter: parent?.verticalCenter
              onClicked: {
                const keys = btnFlow.shown.map(b => b.key);
                if (modelData.f === "left") { const k = keys.splice(br.index, 1)[0]; keys.splice(br.index - 1, 0, k); card.st.setButtons(card.c, keys); }
                else if (modelData.f === "hide") card.st.setButtons(card.c, keys.filter(k => k !== br.modelData.key));
                else {
                  const appId = card.a.id;
                  const id = "btn:" + appId + ":" + br.modelData.key;
                  if (!card.st.layout.some(it => it.id === id)) card.st.setLayout(card.st.layout.concat([{ id, size: "C" }]));
                }
              }
            }
          }
        }
      }
      Repeater {
        model: btnFlow.hiddenBtns
        Rectangle {
          id: hb
          required property var modelData
          width: hbl.implicitWidth + 18; height: 28; radius: card.t.radiusSm ?? 8
          color: "transparent"; border.color: card.ink(0.25)
          Txt { id: hbl; t: card.t; anchors.centerIn: parent; text: "+ " + hb.modelData.label; dim: true; size: "sm" }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
            onClicked: card.st.setButtons(card.c, btnFlow.shown.map(b => b.key).concat([hb.modelData.key]))
            Fb {} }
        }
      }
    }
    Txt { t: card.t; visible: card.c?.kind === "ble" && btnFlow.shown.length === 0 && !card.editing; dim: true; size: "sm"
      text: "No macros. Add them in the Nature app." }

    // A pinned button shown large: just the button.
    Btn { t: card.t; visible: card.c?.kind === "button"; text: card.c?.name ?? ""; enabled_: !card.blocked && !card.editing
      onClicked: card.c.button.send() }

    // Remo's sensors.
    Row {
      visible: card.c?.kind === "sensor"
      spacing: 16
      Repeater {
        model: [
          { k: "te", code: 0xF050F, f: v => v.toFixed(1) + "°" },
          { k: "hu", code: 0xF058C, f: v => Math.round(v) + "%" },
          { k: "il", code: 0xF00DF, f: v => Math.round(v) + " lx" }
        ]
        Row {
          id: sr
          required property var modelData
          readonly property real v: card.st.sensor(card.c?.device ?? null, modelData.k)
          visible: !isNaN(v)
          spacing: 4
          Icon { t: card.t; code: sr.modelData.code; anchors.verticalCenter: parent.verticalCenter; color: card.t.fgDim }
          Txt { t: card.t; text: isNaN(sr.v) ? "" : sr.modelData.f(sr.v); size: "lg"; font.family: card.t.mono }
        }
      }
    }
    Txt {
      t: card.t; size: "sm"; dim: true
      readonly property string mo: card.c?.device?.newest_events?.mo?.created_at ?? ""
      visible: card.c?.kind === "sensor"
      text: (mo ? "Motion " + Qt.formatDateTime(new Date(mo), "H:mm") + " · " : "")
        + "as of " + Qt.formatDateTime(new Date(card.c?.device?.newest_events?.te?.created_at ?? card.st.updatedAt), "H:mm")
    }

    // Smart meter: now, total, today by hour.
    Loader {
      active: card.large && card.c?.kind === "meter"
      visible: active
      width: parent.width
      sourceComponent: Column {
        id: mb
        spacing: 6
        readonly property var props: card.a?.smart_meter?.echonetlite_properties ?? []
        function p(epc) { const x = props.find(y => y.epc === epc); return x ? x.val : ""; }
        // Cumulative kWh = E0 × coefficient (D3) × unit (E1: 0x00 = 1, 0x01 = 0.1 … 0x0A = 10 …).
        readonly property real kwh: {
          const e0 = parseInt(p(224)), k = parseInt(p(211)) || 1, u = parseInt(p(225));
          const unit = { 0: 1, 1: 0.1, 2: 0.01, 3: 0.001, 4: 0.0001, 10: 10, 11: 100, 12: 1000, 13: 10000 }[u] ?? 1;
          return isNaN(e0) ? NaN : e0 * k * unit;
        }
        readonly property string devId: card.a?.device?.id ?? ""
        readonly property var rows: card.st.energy[devId] ?? []
        readonly property real maxRow: Math.max(0.01, ...rows.map(r => r[1]))
        Component.onCompleted: card.st.fetchEnergy(devId)
        Row {
          spacing: 12
          Txt { t: card.t; size: "display"; font.family: card.t.mono; text: isNaN(card.st.meterWatts(card.a)) ? "–" : card.st.meterWatts(card.a) + " W" }
          Txt { t: card.t; anchors.bottom: parent.bottom; anchors.bottomMargin: 4; dim: true; size: "sm"
            text: isNaN(mb.kwh) ? "" : "Total " + mb.kwh.toFixed(1) + " kWh" }
        }
        Row {
          visible: mb.rows.length > 0
          width: parent.width; height: 40
          spacing: 3
          Repeater {
            model: 24
            Rectangle {
              required property int index
              readonly property var row: mb.rows.find(r => new Date(r[0] * 1000).getHours() === index)
              anchors.bottom: parent.bottom
              width: (mb.width - 23 * 3) / 24
              height: row ? Math.max(2, 40 * row[1] / mb.maxRow) : 2
              radius: 2
              color: row ? card.t.accent : card.ink(0.12)
            }
          }
        }
        Txt { t: card.t; visible: mb.rows.length > 0; dim: true; size: "xs"
          text: "Today by hour · " + mb.rows.reduce((n, r) => n + r[1], 0).toFixed(1) + " kWh so far" }
      }
    }

    // Distribution board: one line per circuit.
    Column {
      visible: card.c?.kind === "pdb"
      width: parent.width
      spacing: 4
      Repeater {
        model: card.c?.kind === "pdb" ? (card.st.pdb[card.a.id]?.power_dist_board?.channels ?? []) : []
        Item {
          id: chr
          required property var modelData
          width: parent.width; height: 20
          Txt { t: card.t; size: "sm"; width: parent.width - 70; elide: Text.ElideRight
            text: chr.modelData.number + "  " + [chr.modelData.room_name, chr.modelData.appliance_name].filter(x => x).join(" · ") }
          Txt { t: card.t; size: "sm"; anchors.right: parent.right; font.family: card.t.mono
            text: (chr.modelData.power ?? chr.modelData.watt ?? "–") + " W" }
        }
      }
    }

    // EV switch.
    Txt {
      t: card.t; visible: card.c?.kind === "evcc"; size: "sm"; dim: true; width: parent.width; wrapMode: Text.Wrap
      readonly property var e: card.a?.evcc ?? {}
      text: [card.d.sub, e.current_charging_amount !== undefined ? "Charged " + e.current_charging_amount + " kWh" : "",
        e.vehicle?.name ?? ""].filter(x => x).join(" · ")
    }

    // ECHONET Lite: known properties by name, the rest as EPC = value.
    Loader {
      active: card.large && card.c?.kind === "el"
      visible: active
      width: parent.width
      sourceComponent: Column {
        id: elb
        spacing: 6
        readonly property var e: card.c.el
        readonly property var names: ({ "80": "Power", "b0": "Mode", "b3": "Set temperature", "bb": "Room temperature",
          "be": "Outdoor temperature", "e0": "Energy", "e7": "Power use", "a0": "Fan", "b1": "Auto set", "e1": "Unit" })
        readonly property var modesEl: [{ v: "41", l: "Auto" }, { v: "42", l: "Cool" }, { v: "43", l: "Heat" }, { v: "44", l: "Dry" }, { v: "45", l: "Fan" }]
        readonly property bool isAc: card.st.elProp(e, "b0") !== ""
        Seg {
          t: card.t; visible: elb.isAc; width: parent.width; fill: true
          enabled_: !card.editing && !card.blocked
          options: elb.modesEl; value: card.st.elProp(elb.e, "b0")
          onPicked: v => card.st.elSet(elb.e.id, "b0", v)
        }
        Row {
          visible: card.st.elProp(elb.e, "b3") !== ""
          spacing: 8
          readonly property int temp: parseInt(card.st.elProp(elb.e, "b3"), 16)
          function hex(n) { return (n < 16 ? "0" : "") + n.toString(16); }
          IconBtn { t: card.t; round: true; code: 0xF0374; tip: "Temperature down"; enabled_: !card.blocked && !card.editing
            onClicked: card.st.elSet(elb.e.id, "b3", parent.hex(parent.temp - 1)) }
          Txt { t: card.t; anchors.verticalCenter: parent.verticalCenter; size: "xl"; font.family: card.t.mono; text: parent.temp + "°" }
          IconBtn { t: card.t; round: true; code: 0xF0415; tip: "Temperature up"; enabled_: !card.blocked && !card.editing
            onClicked: card.st.elSet(elb.e.id, "b3", parent.hex(parent.temp + 1)) }
        }
        Repeater {
          model: (elb.e.properties ?? []).filter(p => !["80", "b0", "b3"].includes(p.epc.toLowerCase()))
          Item {
            id: pr
            required property var modelData
            width: elb.width; height: 18
            readonly property string k: modelData.epc.toLowerCase()
            Txt { t: card.t; size: "sm"; dim: true; text: elb.names[pr.k] ?? ("EPC 0x" + pr.k.toUpperCase()) }
            Txt { t: card.t; size: "sm"; anchors.right: parent.right; font.family: card.t.mono
              text: ["bb", "be"].includes(pr.k) ? parseInt(pr.modelData.val, 16) + "°" : pr.modelData.val }
          }
        }
        Btn { t: card.t; flat: true; text: "Read again"; enabled_: !card.blocked
          onClicked: card.st.elRefresh(elb.e.id, (elb.e.properties ?? []).map(p => p.epc).join(",")) }
      }
    }
  }
}
