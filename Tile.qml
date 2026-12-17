import QtQuick

// A Control Center tile slot ("Remo 1" … "Remo 4"): shows the card put on the Control Center from the
// Home panel's edit mode (CC chip), in that order. An empty slot hides itself (shown: false).
// A click runs the card's main action (power for an AC, on / off for a light, …).
Item {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property int slot: parseInt(String(api.partName).replace(/\D/g, "")) - 1
  readonly property string cid: st?.cc[slot] ?? ""
  readonly property var c: cid ? st.cardOf(cid) : null
  readonly property var d: c ? st.info(c) : ({})

  Component.onCompleted: if (c && api.active) st.fetch(60 * 1000)

  readonly property bool shown: !!c
  readonly property string label: c?.name ?? ""
  readonly property int code: d.code ?? 0xF02DC
  readonly property bool on: !!d.on
  readonly property string sub: st?.failed[cid] ? "Couldn't send" : st?.limited ? "Limit reached" : (d.sub ?? "")
  function toggle() { if (d.act && !st.limited) d.act(); }
}
