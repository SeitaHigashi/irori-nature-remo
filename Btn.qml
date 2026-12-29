import QtQuick

// A labelled button: `primary` = accent fill, `flat` = no fill, `lit` = accent fill without bold
// (the light's last button). Disabled while the API limit is reached.
Rectangle {
  id: b
  required property var t
  property string text
  property bool primary: false
  property bool flat: false
  property bool lit: false
  property bool enabled_: true
  property int h: 28
  signal clicked()
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  readonly property bool filled: primary || lit
  width: lbl.implicitWidth + 20
  height: h
  radius: t.radiusSm ?? 8
  opacity: enabled_ ? 1 : 0.4
  color: filled ? t.accent : flat ? "transparent" : (ma.containsMouse && !t.moveCurve ? ink(0.1) : (t.card ?? "white"))
  Txt {
    id: lbl
    t: b.t
    anchors.centerIn: parent
    text: b.text
    bold: b.primary
    dim: b.flat
    color: b.filled ? (b.t.onAccent ?? "white") : b.flat ? b.t.fgDim : b.t.fg
  }
  MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
    onClicked: if (b.enabled_) b.clicked()
    Fb { accent: () => b.filled } }
}
