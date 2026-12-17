import QtQuick

// AI tool nature-remo.send: sends a button of a light / TV / projector, or a learned signal.
QtObject {
  required property var api
  function run(args, reply) {
    const s = api.state;
    s.aiLoad(err => {
      if (err) { reply({ error: err }); return; }
      s.aiSend(args, (e, data) => reply(e ? { error: e } : { data, text: "Sent " + data.sent + " to " + data.name }));
    });
  }
}
