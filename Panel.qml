pragma ComponentBehavior: Bound
import QtQuick

// The Home panel under the right island (widget grid 1x7): a two-column grid of cards in the user's layout. The
// pencil turns on edit mode (as in the Control Center): drag a card by its grip, − hides it, 1 / 2 switches
// compact / large, CC shows it as a Control Center tile, + Heading adds a heading. A compact card's › opens it as a
// page; the gear opens its page in irori Settings, the wrench the management page.
// It exists only while open. The host gives it the widget's width and height; the grid and pages scroll inside.
// Opening it fetches if the last fetch is older than 60 s.
Column {
  id: root
  required property var api
  readonly property var st: api.state
  readonly property var t: api.theme
  function ink(a) { return t.ink ? t.ink(a) : Qt.rgba(0, 0, 0, a); }
  spacing: 10
  // Height of the other visible children plus the spacing before `skip`.
  function restHeight(skip) {
    let h = 0;
    for (let i = 0; i < children.length; i++) {
      const c = children[i];
      if (c !== skip && c.visible && c.height > 0) h += c.height + spacing;
    }
    return h;
  }

  Component.onCompleted: if (api.active) st?.fetch(60 * 1000)
  Component.onDestruction: if (st) { st.editing = false; st.page = ""; }
  Connections {
    target: root.api
    function onActiveChanged() { if (root.api.active) root.st?.fetch(60 * 1000); }
  }
  // While the API limit holds, wake once when it ends (only while the panel is open).
  Timer {
    running: root.api.active && (root.st?.limited ?? false)
    interval: Math.max(1000, (root.st?.limitUntil ?? 0) - Date.now() + 500)
    onTriggered: root.st.now = Date.now()
  }
  // Esc: leave edit mode, then the page, then close.
  Keys.onEscapePressed: e => {
    if (st.editing) st.editing = false;
    else if (st.page) st.page = "";
    else { e.accepted = false; return; }
    e.accepted = true;
  }
  onVisibleChanged: if (visible) forceActiveFocus()

  readonly property bool home: (st?.page ?? "") === ""
  readonly property var pageCard: st?.page?.startsWith("card:") ? st.cardOf(st.page.slice(5)) : null

  // ---- Header ----
  Item {
    width: parent.width
    height: 28
    Row {
      anchors.verticalCenter: parent.verticalCenter
      spacing: 6
      IconBtn { t: root.t; visible: !root.home; code: 0xF0141; tip: "Back"
        onClicked: root.st.page = "" }
      Txt {
        t: root.t; anchors.verticalCenter: parent.verticalCenter; size: "lg"; bold: true
        width: root.width - 150; elide: Text.ElideRight
        text: root.home ? "Home" : root.st.page === "manage" ? "Manage" : (root.pageCard?.name ?? "")
      }
    }
    Row {
      anchors.right: parent.right
      spacing: 6
      Btn { t: root.t; visible: root.home && root.st.editing; flat: true; text: "+ Heading"
        onClicked: root.st.setLayout(root.st.layout.concat([{ id: "head:" + Date.now(), size: "L", name: "Room" }])) }
      Btn { t: root.t; visible: root.home && root.st.editing; flat: true; text: "Reset"; onClicked: root.st.resetLayout() }
      Btn { t: root.t; visible: root.home && root.st.editing; primary: true; text: "Done"; onClicked: root.st.editing = false }
      IconBtn { t: root.t; visible: !root.st.editing && root.st.page !== "manage"; code: 0xF0450; tip: "Refresh"
        enabled_: !root.st.busy; onClicked: root.st.fetch() }
      IconBtn { t: root.t; visible: root.home && !root.st.editing && root.st.hasData; code: 0xF03EB; tip: "Edit cards"; onClicked: root.st.editing = true }
      IconBtn { t: root.t; visible: root.home && !root.st.editing; code: 0xF05B7; tip: "Manage"; onClicked: { root.st.notice = ""; root.st.page = "manage"; } }   // wrench
      IconBtn { t: root.t; visible: root.home && !root.st.editing; code: 0xF0493; tip: "Settings"; onClicked: root.api.openSettings() }
    }
  }

  // ---- Messages ----
  Txt {
    t: root.t
    width: parent.width
    wrapMode: Text.Wrap
    size: "sm"
    visible: text !== "" && root.st.page !== "manage"
    color: root.st.error === "token" ? root.t.fg : (root.t.danger ?? "#B03A2E")
    text: {
      const e = root.st.error;
      if (e === "token") return "Paste a Nature Remo access token (home.nature.global › Access tokens).";
      if (e === "rejected") return "Token rejected. Issue a new one at home.nature.global.";
      if (e === "limit" && root.st.limited) return "Request limit reached (30 per 5 min). Controls come back at "
        + Qt.formatDateTime(new Date(root.st.limitUntil), "H:mm") + ".";
      if (e === "offline") return root.st.hasData ? "Couldn't reach Nature Remo. Values from " + Qt.formatDateTime(new Date(root.st.updatedAt), "H:mm") + "."
        : "Couldn't reach Nature Remo.";
      if (!root.st.hasData && root.st.busy) return "Loading…";
      return "";
    }
  }
  Row {
    visible: root.st.error === "token" && root.home
    spacing: 6
    Fld { id: tokenField; t: root.t; width: root.width - 70; secret: true; mono: true; placeholder: "Access token"
      onSaved: v => root.st.saveToken(v) }
    Btn { t: root.t; primary: true; text: "Save"; h: 30; onClicked: root.st.saveToken(tokenField.text) }
  }

  // ---- Home: the grid ----
  Flickable {
    id: scroll
    visible: root.home
    // 8px wider on each side, so the edit badges that stick out of the cards aren't clipped.
    x: -8
    width: parent.width + 16
    height: Math.min(contentHeight, Math.max(0, root.height - root.restHeight(scroll)))
    contentHeight: grid.height + (hiddenBox.visible ? hiddenBox.height + 10 : 0) + 8
    clip: true
    interactive: contentHeight > height && dragId === ""
    boundsBehavior: Flickable.StopAtBounds
    opacity: root.st.error === "offline" ? 0.45 : root.st.limited ? 0.7 : 1

    property string dragId: ""
    // The cells as a ListModel, so a drag can move() them: replacing a JS array model would rebuild
    // every delegate, destroying the grip's MouseArea mid-drag (its release never came).
    ListModel { id: cells }
    function sync() {
      if (dragId) return;
      const l = root.st.layout;
      const same = cells.count === l.length && l.every((it, i) => cells.get(i).cid === it.id);
      if (!same) cells.clear();
      l.forEach((it, i) => {
        const row = { cid: it.id, span: it.size === "L" ? "L" : "C", title: String(it.name ?? "") };
        if (same) cells.set(i, row); else cells.append(row);
      });
    }
    Component.onCompleted: sync()
    // Ends a drag: the cells' order becomes the saved layout (sizes and names from the layout itself).
    function drop() {
      if (!dragId) return;
      dragId = "";
      const byId = {};
      root.st.layout.forEach(it => byId[it.id] = it);
      const l = [];
      for (let i = 0; i < cells.count; i++) if (byId[cells.get(i).cid]) l.push(byId[cells.get(i).cid]);
      if (l.some((it, i) => it.id !== root.st.layout[i]?.id)) root.st.setLayout(l);
    }
    Connections { target: root.st; function onLayoutChanged() { scroll.sync(); } }
    readonly property real colW: (grid.width - grid.spacing) / 2

    Flow {
      id: grid
      x: 8; y: 8
      width: parent.width - 16
      spacing: root.st.editing ? 14 : 8
      Repeater {
        model: cells
        Item {
          id: cell
          required property string cid
          required property string span
          required property string title
          required property int index
          readonly property bool heading: cid.startsWith("head:")
          readonly property var c: heading ? null : root.st.cardOf(cid)
          readonly property bool large: heading || span === "L"
          readonly property bool inCc: root.st.cc.includes(cid)
          width: large ? grid.width : scroll.colW
          height: heading ? 24 : cardItem.height
          opacity: scroll.dragId === cid ? 0.45 : 1

          // Heading: renamed in place while editing.
          Txt { t: root.t; visible: cell.heading && !root.st.editing; y: 6; size: "xs"; bold: true; dim: true
            text: cell.title.toUpperCase(); font.letterSpacing: 0.6 }
          Fld {
            t: root.t; visible: cell.heading && root.st.editing; x: 14; width: parent.width - 46; height: 24
            value: cell.title
            onSaved: v => root.st.setLayout(root.st.layout.map(it => it.id === cell.cid ? Object.assign({}, it, { name: v }) : it))
          }

          Card {
            id: cardItem
            visible: !cell.heading
            width: parent.width
            t: root.t; st: root.st; c: cell.c
            large: cell.large
            editing: root.st.editing
          }

          // Edit mode: grip (drag), − badge, size and CC chips.
          Icon { t: root.t; visible: root.st.editing; x: 6; y: cell.heading ? 4 : (cell.large ? 15 : 15); code: 0xF01DD; color: root.t.fgDim }
          MouseArea {
            visible: root.st.editing
            width: cell.large && !cell.heading ? 26 : (cell.heading ? 14 : parent.width); height: cell.large ? 44 : parent.height
            cursorShape: scroll.dragId ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            preventStealing: true
            onPressed: scroll.dragId = cell.cid
            onPositionChanged: mouse => {
              if (!scroll.dragId) return;
              const p = mapToItem(grid, mouse.x, mouse.y);
              const over = grid.childAt(p.x, p.y);
              if (!over || over.cid === undefined || over.cid === scroll.dragId) return;
              let from = -1, to = -1;
              for (let i = 0; i < cells.count; i++) {
                const id = cells.get(i).cid;
                if (id === scroll.dragId) from = i;
                if (id === over.cid) to = i;
              }
              if (from >= 0 && to >= 0) cells.move(from, to, 1);
            }
            onReleased: scroll.drop()
            onCanceled: scroll.drop()
          }
          Rectangle {
            visible: root.st.editing
            x: parent.width - width + 6; y: -6; z: 3
            width: 20; height: 20; radius: 10
            color: root.t.card ?? "white"; border.color: root.ink(0.14)
            Icon { t: root.t; anchors.centerIn: parent; code: cell.heading ? 0xF0156 : 0xF0374; size: "sm" }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
              Fb {}
              onClicked: {
                root.st.setLayout(root.st.layout.filter(it => it.id !== cell.cid));
                if (cell.inCc) root.api.set("cc", root.st.cc.filter(x => x !== cell.cid));
              }
            }
          }
          Row {
            visible: root.st.editing && !cell.heading
            anchors.right: parent.right; anchors.rightMargin: 8
            anchors.bottom: parent.bottom; anchors.bottomMargin: -8
            z: 3
            spacing: 4
            Repeater {
              model: [{ l: cell.large ? "1" : "2", f: "size" }, { l: "CC", f: "cc" }]
              Rectangle {
                id: chip
                required property var modelData
                readonly property bool lit: modelData.f === "cc" && cell.inCc
                width: Math.max(18, chipText.implicitWidth + 10); height: 18; radius: 9
                color: lit ? root.t.accent : (root.t.card ?? "white")
                border.color: lit ? root.t.accent : root.ink(0.15)
                Txt { id: chipText; t: root.t; anchors.centerIn: parent; text: chip.modelData.l; size: "xs"; bold: true
                  color: chip.lit ? (root.t.onAccent ?? "white") : root.t.fg }
                MouseArea {
                  anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                  Fb { accent: () => chip.lit }
                  onClicked: {
                    if (chip.modelData.f === "size")
                      root.st.setLayout(root.st.layout.map(it => it.id === cell.cid ? Object.assign({}, it, { size: it.size === "L" ? "C" : "L" }) : it));
                    else if (cell.inCc) root.api.set("cc", root.st.cc.filter(x => x !== cell.cid));
                    else if (root.st.cc.length < 4) root.api.set("cc", root.st.cc.concat([cell.cid]));
                  }
                }
              }
            }
          }
        }
      }
    }

    // Edit mode: hidden cards, each a chip that brings it back at the end.
    Column {
      id: hiddenBox
      visible: root.st.editing && root.st.hiddenCards.length > 0
      x: 8
      y: grid.y + grid.height + 14
      width: grid.width
      spacing: 6
      Txt { t: root.t; text: "HIDDEN"; size: "xs"; bold: true; dim: true; font.letterSpacing: 0.6 }
      Flow {
        width: parent.width
        spacing: 6
        Repeater {
          model: root.st.hiddenCards
          Rectangle {
            id: hc
            required property string modelData
            width: hcl.implicitWidth + 18; height: 30; radius: root.t.radiusSm ?? 9
            color: "transparent"; border.color: root.ink(0.25)
            Txt { id: hcl; t: root.t; anchors.centerIn: parent; dim: true; text: "+ " + (root.st.cardOf(hc.modelData)?.name ?? "") }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
              onClicked: root.st.setLayout(root.st.layout.concat([{ id: hc.modelData, size: "C" }]))
              Fb {} }
          }
        }
      }
    }
  }
  Txt { t: root.t; visible: root.home && root.st.hasData && root.st.layout.length === 0 && !root.st.editing; dim: true
    text: "Every card is hidden. Use the pencil to bring them back." }

  // ---- A card's page ----
  Flickable {
    id: pageScroll
    visible: !!root.pageCard
    width: parent.width
    height: Math.min(contentHeight, Math.max(0, root.height - root.restHeight(pageScroll)))
    contentHeight: pageItem.height
    clip: true
    interactive: contentHeight > height
    Card {
      id: pageItem
      width: parent.width
      t: root.t; st: root.st; c: root.pageCard
      large: true; page: true
    }
  }

  // ---- Manage ----
  Loader {
    id: manage
    active: root.st?.page === "manage"
    visible: active
    width: parent.width
    height: Math.max(0, root.height - root.restHeight(manage))
    sourceComponent: Manage { api: root.api; width: manage.width; height: manage.height }
  }

  // ---- Footer ----
  Txt {
    t: root.t; visible: root.home && root.st.updatedAt > 0; size: "xs"; dim: true
    text: "Updated " + Qt.formatDateTime(new Date(root.st.updatedAt), "H:mm") + (root.st.busy ? " · updating…" : "")
  }
}
