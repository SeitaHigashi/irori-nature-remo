pragma ComponentBehavior: Bound
import QtQuick

// The Home panel's settings (the gear): token, what the island shows, panel width, which home, and
// the way to the management page.
Column {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  spacing: 12

  component Row_: Column {
    property string title
    property string note
    width: root.width
    spacing: 6
    Txt { t: root.t; text: parent.title; bold: true }
    Txt { t: root.t; visible: !!parent.note; width: parent.width; wrapMode: Text.Wrap; text: parent.note; size: "xs"; dim: true }
  }

  Row_ {
    title: "Access token"
    note: root.st.token ? "Saved in the keyring. Paste a new one to replace it." : "Issue one at home.nature.global › Access tokens. It is kept in the keyring (Secret Service)."
    Row {
      spacing: 6
      Fld { id: tok; t: root.t; width: root.width - 130; secret: true; mono: true; placeholder: root.st.token ? "••••••••••••" : "Access token"
        onSaved: v => root.st.saveToken(v) }
      Btn { t: root.t; primary: true; h: 30; text: "Save"; onClicked: root.st.saveToken(tok.text) }
      Btn { t: root.t; flat: true; h: 30; text: "Forget"; visible: !!root.st.token; onClicked: root.st.forgetToken() }
    }
  }

  Row_ {
    title: "On the island"
    Seg {
      t: root.t
      options: [{ v: "temp", l: "Temp" }, { v: "humidity", l: "Humidity" }, { v: "power", l: "Power" }, { v: "ac", l: "AC" }, { v: "icon", l: "Icon" }]
      value: root.st.island
      onPicked: v => root.api.set("island", v)
    }
    Flow {
      visible: root.st.island === "ac"
      width: root.width
      spacing: 6
      Repeater {
        model: Object.values(root.st.catalog).filter(c => c.kind === "ac" || c.kind === "floor")
        Btn { required property var modelData; t: root.t; text: modelData.name
          lit: (root.st.islandAc || "") === modelData.app.id; onClicked: root.api.set("islandAc", modelData.app.id) }
      }
    }
  }

  Row_ {
    title: "Panel width"
    Seg {
      t: root.t
      options: [{ v: 380, l: "380" }, { v: 480, l: "480" }, { v: 560, l: "560" }]
      value: root.st.panelWidth
      onPicked: v => root.api.set("width", v)
    }
  }

  Row_ {
    visible: root.st.homes.length > 1
    title: "Home"
    Seg {
      t: root.t
      options: [{ v: "", l: "All" }].concat(root.st.homes.map(h => ({ v: h.id, l: h.name })))
      value: root.st.homeId
      onPicked: v => { root.api.set("home", v); root.st.fetchHome(v); }
    }
  }

  Rectangle { width: root.width; height: 1; color: root.ink(0.06) }
  Item {
    width: root.width; height: 40
    Column {
      anchors.verticalCenter: parent.verticalCenter
      spacing: 2
      Txt { t: root.t; text: "Manage"; bold: true }
      Txt { t: root.t; text: "Learn IR, add an AC, rename / delete, sensor offsets, circuits"; size: "xs"; dim: true }
    }
    Icon { t: root.t; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; code: 0xF0142; size: "lg" }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.st.notice = ""; root.st.page = "manage"; } }
  }

  Txt { t: root.t; visible: !!root.st.notice; width: root.width; wrapMode: Text.Wrap; size: "sm"; text: root.st.notice }
}
