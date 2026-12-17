pragma ComponentBehavior: Bound
import QtQuick

// Management (Settings › Manage): learn an IR signal through the Remo's Local API and add it to an
// appliance, add an air conditioner from a learned signal, rename / delete appliances and signals, rename a
// Remo and set its sensor offsets, name distribution board circuits. Delete asks once more in place.
// Home membership (invite, leave, transfer) stays in the Nature app.
Flickable {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  height: Math.min(contentHeight, 640)
  contentHeight: col.height
  clip: true
  interactive: contentHeight > height
  boundsBehavior: Flickable.StopAtBounds

  property string armed: ""   // id whose delete waits for a second press
  readonly property var irApps: st.appliances.filter(a => !a.smart_meter && !a.evcc && !a.ble)

  component Section: Txt { t: root.t; topPadding: 8; size: "xs"; bold: true; dim: true; font.letterSpacing: 0.6 }
  component Del: Btn {
    property string key
    signal confirmed()
    t: root.t; flat: root.armed !== key; primary: root.armed === key
    text: root.armed === key ? "Delete?" : "Delete"
    onClicked: { if (root.armed === key) { root.armed = ""; confirmed(); } else root.armed = key; }
  }

  Column {
    id: col
    width: root.width
    spacing: 8

    Txt { t: root.t; visible: !!root.st.notice; width: parent.width; wrapMode: Text.Wrap; size: "sm"; text: root.st.notice }

    // ---- Learn ----
    Section { text: "LEARN AN IR SIGNAL" }
    Txt { t: root.t; width: parent.width; wrapMode: Text.Wrap; size: "xs"; dim: true
      text: "Point the remote at the Remo and press its button, then Receive. Needs the Remo on this network (not Remo nano)." }
    Row {
      spacing: 6
      Fld { t: root.t; width: root.width - 170; mono: true; placeholder: "Remo address (192.168.…)"; value: root.st.remoIp
        onSaved: v => root.api.set("remoIp", v.trim()) }
      Btn { t: root.t; h: 30; text: "Find"; onClicked: root.st.findRemo() }
      Btn { t: root.t; h: 30; primary: true; text: "Receive"; enabled_: !!root.st.remoIp; onClicked: root.st.receive() }
    }
    Flow {
      visible: root.st.found.length > 0
      width: parent.width; spacing: 6
      Repeater {
        model: root.st.found
        Btn { required property var modelData; t: root.t; text: modelData.name + " · " + modelData.ip
          lit: root.st.remoIp === modelData.ip; onClicked: root.api.set("remoIp", modelData.ip) }
      }
    }
    Column {
      visible: !!root.st.learned
      width: parent.width
      spacing: 6
      Txt { t: root.t; text: "Add it to"; size: "sm" }
      Flow {
        width: parent.width; spacing: 6
        Repeater {
          model: root.irApps
          Btn { required property var modelData; t: root.t; text: modelData.nickname
            lit: target.appId === modelData.id; onClicked: target.appId = modelData.id }
        }
      }
      Row {
        id: target
        property string appId: ""
        spacing: 6
        Fld { id: sigName; t: root.t; width: root.width - 70; placeholder: "Button name" }
        Btn { t: root.t; h: 30; primary: true; text: "Add"; enabled_: !!target.appId && !!sigName.text
          onClicked: root.st.addSignal(root.st.appliances.find(a => a.id === target.appId), sigName.text) }
      }
      Btn { t: root.t; flat: true; text: "Or: it is an air conditioner's remote"; onClicked: root.st.detectAircon() }
      Column {
        visible: root.st.detected.length > 0
        width: parent.width
        spacing: 6
        Txt { t: root.t; text: "Matching models"; size: "sm" }
        Flow {
          width: parent.width; spacing: 6
          Repeater {
            model: root.st.detected
            Btn { required property var modelData; required property int index; t: root.t
              text: (modelData.model?.manufacturer ?? "") + " " + (modelData.model?.name ?? modelData.name ?? ("Model " + (index + 1)))
              lit: acPick.model === index; onClicked: acPick.model = index }
          }
        }
        Flow {
          width: parent.width; spacing: 6
          Repeater {
            model: root.st.devices
            Btn { required property var modelData; t: root.t; text: "on " + modelData.name
              lit: acPick.device === modelData.id; onClicked: acPick.device = modelData.id }
          }
        }
        Row {
          id: acPick
          property int model: -1
          property string device: root.st.devices[0]?.id ?? ""
          spacing: 6
          Fld { id: acName; t: root.t; width: root.width - 70; placeholder: "Name"; value: "Air conditioner" }
          Btn { t: root.t; h: 30; primary: true; text: "Add"; enabled_: acPick.model >= 0 && !!acPick.device
            onClicked: root.st.addAircon(root.st.detected[acPick.model], acPick.device, acName.text || "Air conditioner") }
        }
      }
    }

    // ---- Appliances ----
    Section { text: "APPLIANCES" }
    Repeater {
      model: root.st.appliances
      Column {
        id: ap
        required property var modelData
        width: col.width
        spacing: 4
        Row {
          spacing: 6
          Fld { t: root.t; width: root.width - 76; value: ap.modelData.nickname ?? ""
            onSaved: v => { if (v.trim()) root.st.renameAppliance(ap.modelData, v.trim()); } }
          Del { key: "app:" + ap.modelData.id; onConfirmed: root.st.deleteAppliance(ap.modelData) }
        }
        Repeater {
          model: ap.modelData.signals ?? []
          Row {
            id: sg
            required property var modelData
            x: 16
            spacing: 6
            Fld { t: root.t; width: root.width - 92; value: sg.modelData.name
              onSaved: v => { if (v.trim()) root.st.renameSignal(ap.modelData, sg.modelData, v.trim()); } }
            Del { key: "sig:" + sg.modelData.id; onConfirmed: root.st.deleteSignal(ap.modelData, sg.modelData) }
          }
        }
        // Distribution board circuits: room and appliance names.
        Repeater {
          model: root.st.pdb[ap.modelData.id]?.power_dist_board?.channels ?? []
          Row {
            id: chn
            required property var modelData
            x: 16
            spacing: 6
            Txt { t: root.t; width: 22; anchors.verticalCenter: parent.verticalCenter; text: chn.modelData.number; size: "sm"; dim: true }
            Fld { id: roomF; t: root.t; width: (root.width - 50) / 2 - 3; value: chn.modelData.room_name ?? ""; placeholder: "Room"
              onSaved: v => root.st.renameChannel(ap.modelData, chn.modelData, v, applF.text) }
            Fld { id: applF; t: root.t; width: (root.width - 50) / 2 - 3; value: chn.modelData.appliance_name ?? ""; placeholder: "Appliance"
              onSaved: v => root.st.renameChannel(ap.modelData, chn.modelData, roomF.text, v) }
          }
        }
      }
    }

    // ---- Remos ----
    Section { text: "REMO" }
    Repeater {
      model: root.st.devices
      Column {
        id: dv
        required property var modelData
        width: col.width
        spacing: 4
        Fld { t: root.t; width: root.width; value: dv.modelData.name ?? ""
          onSaved: v => { if (v.trim()) root.st.renameDevice(dv.modelData, v.trim()); } }
        Row {
          spacing: 6
          Txt { t: root.t; anchors.verticalCenter: parent.verticalCenter; text: "Temp offset"; size: "sm"; dim: true }
          Fld { t: root.t; width: 56; mono: true; value: String(dv.modelData.temperature_offset ?? 0)
            onSaved: v => { const n = parseFloat(v); if (!isNaN(n)) root.st.setOffset(dv.modelData, "temperature", n); } }
          Txt { t: root.t; anchors.verticalCenter: parent.verticalCenter; text: "Humidity offset"; size: "sm"; dim: true }
          Fld { t: root.t; width: 56; mono: true; value: String(dv.modelData.humidity_offset ?? 0)
            onSaved: v => { const n = parseFloat(v); if (!isNaN(n)) root.st.setOffset(dv.modelData, "humidity", n); } }
        }
      }
    }
    Txt { t: root.t; width: parent.width; wrapMode: Text.Wrap; size: "xs"; dim: true; topPadding: 6
      text: "Home members (invite, leave, transfer) are managed in the Nature app." }
  }
}
