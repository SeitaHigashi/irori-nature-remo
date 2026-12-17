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
  color: on ? t.accent : ink(0.2)
  Rectangle {
    x: sw.on ? parent.width - width - 3 : 3
    y: 3
    width: 20; height: 20; radius: 10
    color: "white"
    Behavior on x { NumberAnimation { duration: sw.t.animMs; easing.type: Easing.OutCubic } }
  }
  MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (sw.enabled_) sw.toggled() }
}
