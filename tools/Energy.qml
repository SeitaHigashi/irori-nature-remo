import QtQuick

// AI tool nature-remo.energy: today's electricity from the smart meter (Remo E / E lite).
QtObject {
  required property var api
  function run(args, reply) {
    const s = api.state;
    s.aiLoad(err => {
      if (err) { reply({ error: err }); return; }
      s.aiEnergy(args, (e, data) => reply(e ? { error: e } : { data }));
    });
  }
}
