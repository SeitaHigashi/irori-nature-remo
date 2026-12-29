import QtQuick

// A 28px square icon button (header actions, − / + for the temperature).
Rectangle {
  id: b
  required property var t
  property int code
  property bool enabled_: true
  property bool round: false
  property int size: 28
  property string tip
  signal clicked()
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  width: size; height: size
  radius: round ? size / 2 : t.radiusSm ?? 8
  opacity: enabled_ ? 1 : 0.4
  color: ma.containsMouse && !t.moveCurve ? ink(0.1) : round ? (t.card ?? "white") : ink(0.05)
  Icon { t: b.t; anchors.centerIn: parent; code: b.code }
  MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
    onClicked: if (b.enabled_) b.clicked()
    Fb { tip: b.tip } }
}
