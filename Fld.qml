import QtQuick

// A one-line text field: Enter or leaving it saves (saved(text)), Esc reverts. `secret` hides the text
// and clears it after saving. (irori's Field is not exported to plugins.)
Rectangle {
  id: f
  required property var t
  property string value
  property string placeholder
  property bool secret: false
  property bool mono: false
  readonly property alias text: ti.text
  signal saved(string text)
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  height: 30
  radius: t.radiusSm ?? 8
  color: t.card ?? "white"
  border.color: ti.activeFocus ? t.accent : t.control ?? ink(0.12)
  TextInput {   // allow-raw: text field inside a plugin (irori's Field is not exported to plugins)
    id: ti
    x: 10; width: parent.width - 20
    anchors.verticalCenter: parent.verticalCenter
    clip: true
    text: f.value
    echoMode: f.secret ? TextInput.Password : TextInput.Normal
    font.family: f.mono ? f.t.mono : f.t.font
    font.pixelSize: f.t.textSm
    color: f.t.fg
    selectByMouse: true
    onAccepted: commit()
    onActiveFocusChanged: if (!activeFocus) commit()
    Keys.onEscapePressed: e => { text = f.value; focus = false; e.accepted = true; }
    function commit() {
      if (f.secret) { if (text) { f.saved(text); text = ""; } return; }
      if (text !== f.value) f.saved(text);
    }
    Txt { t: f.t; visible: !ti.text && !ti.activeFocus; text: f.placeholder; dim: true; size: "sm"
      anchors.verticalCenter: parent.verticalCenter }
  }
}
