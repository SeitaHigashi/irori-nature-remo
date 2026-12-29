import QtQuick

// irori's hover / press layer (and tooltip) on the MouseArea this sits in, where this irori has it. The api is
// taken from the part above (Panel, Manage): the small widgets only get the theme.
Item {
  id: fb
  property var tip
  property var accent
  property bool done: false
  function hook() {
    if (done || !parent) return;
    for (let p = parent; p; p = p.parent) if (p.api?.feedback) { done = true; p.api.feedback(parent, { tip, accent }); return; }
  }
  Component.onCompleted: Qt.callLater(hook)
}
