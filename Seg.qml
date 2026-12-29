pragma ComponentBehavior: Bound
import QtQuick

// Segmented choice: options [{ v, l }], the picked one on a card fill. `fill` stretches the segments.
Rectangle {
  id: sg
  required property var t
  property var options: []
  property var value
  property bool fill: false
  property bool enabled_: true
  signal picked(var v)
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  implicitWidth: row.implicitWidth + 6
  height: 30
  radius: t.radiusSm ?? 9
  opacity: enabled_ ? 1 : 0.4
  color: ink(0.05)
  Row {
    id: row
    x: 3; y: 3
    spacing: 3
    Repeater {
      model: sg.options
      Rectangle {
        id: opt
        required property var modelData
        readonly property bool on: modelData.v === sg.value
        width: sg.fill ? (sg.width - 6 - 3 * (sg.options.length - 1)) / sg.options.length : ol.implicitWidth + 18
        height: 24; radius: sg.t.radiusSm ?? 7
        color: on ? (sg.t.card ?? "white") : "transparent"
        Txt { id: ol; t: sg.t; anchors.centerIn: parent; text: opt.modelData.l; bold: opt.on; size: "sm" }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (sg.enabled_) sg.picked(opt.modelData.v)
          Fb {} }
      }
    }
  }
}
