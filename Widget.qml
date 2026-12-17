import QtQuick

// Right island: a home icon and one value (Settings › On the island: room temperature, humidity,
// power use, one air conditioner's state, or the icon only). A click opens the Home panel.
// Coming on screen reads the value again if it is older than 10 minutes (sensors / meter only).
Item {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }

  readonly property var dev: st?.devices.find(d => d.newest_events?.te) ?? null
  readonly property var ac: st ? (st.appliances.find(a => a.id === st.islandAc) ?? st.appliances.find(a => a.aircon)) : null
  readonly property var meter: st?.appliances.find(a => a.smart_meter) ?? null
  readonly property string label: {
    if (!st || !st.token && st.tokenRead) return "";
    switch (st.island) {
    case "temp": { const v = st.sensor(dev, "te"); return isNaN(v) ? "" : v.toFixed(1) + "°"; }
    case "humidity": { const v = st.sensor(dev, "hu"); return isNaN(v) ? "" : Math.round(v) + "%"; }
    case "power": { const w = st.meterWatts(meter); return isNaN(w) ? "" : w + " W"; }
    case "ac": return !ac?.settings ? "" : !st.acOn(ac) ? "Off" : (ac.settings.temp ? ac.settings.temp + "°" : (st.modeNames[ac.settings.mode] ?? ""));
    default: return "";
    }
  }

  implicitWidth: api.vertical ? 32 : row.implicitWidth + 16
  implicitHeight: api.vertical ? (label ? 40 : 28) : 28

  Connections {
    target: root.api
    function onActiveChanged() { root.check(); }
  }
  Component.onCompleted: check()
  function check() {
    if (!api?.active || !st) return;
    if (st.island === "temp" || st.island === "humidity") st.fetchDevices(10 * 60 * 1000);
    else if (st.island === "power" || st.island === "ac") st.fetch(10 * 60 * 1000);
  }

  Rectangle {
    anchors.fill: parent
    radius: 9
    color: root.api.panelOpen ? root.ink(0.07) : "transparent"
  }
  Row {
    id: row
    visible: !root.api.vertical
    anchors.centerIn: parent
    spacing: 6
    Icon { t: root.t; anchors.verticalCenter: parent.verticalCenter; code: root.st?.island === "ac" ? 0xF001B : 0xF02DC }
    Txt { t: root.t; visible: root.label !== ""; anchors.verticalCenter: parent.verticalCenter; text: root.label; font.weight: Font.Medium }
  }
  Column {
    visible: root.api.vertical
    anchors.centerIn: parent
    spacing: 2
    Icon { t: root.t; anchors.horizontalCenter: parent.horizontalCenter; code: root.st?.island === "ac" ? 0xF001B : 0xF02DC }
    Txt { t: root.t; visible: root.label !== ""; anchors.horizontalCenter: parent.horizontalCenter; size: "xs"; text: root.label.replace(/ W$/, "") }
  }
}
