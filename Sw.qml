import QtQuick

// On/off switch, like irori's Switch (44×26, accent).
Rectangle {
  id: sw
  required property var t
  property bool on: false
  property bool enabled_: true
  signal toggled()
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  width: 44; height: 26; radius: 13
  opacity: enabled_ ? 1 : 0.4
  color: on ? t.accent : ink(0.06)
  border.width: on ? 0 : 1.5
  border.color: t.control ?? ink(0.3)
  Rectangle {
    x: sw.on ? parent.width - width - 3 : 6
    anchors.verticalCenter: parent.verticalCenter
    width: sw.on ? 20 : 14; height: width; radius: width / 2
    color: sw.on ? (sw.t.onAccent ?? "white") : (sw.t.control ?? sw.ink(0.3))
    Behavior on x { NumberAnimation { duration: sw.t.motionBase ?? sw.t.animMs; easing.type: Easing.OutCubic } }
  }
  MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (sw.enabled_) sw.toggled()
    Fb { accent: () => sw.on } }
}
