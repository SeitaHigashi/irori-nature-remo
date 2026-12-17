import QtQuick

// AI tool nature-remo.aircon_set: power, mode, temperature and fan of an air conditioner (or floor heater).
QtObject {
  required property var api
  function run(args, reply) {
    const s = api.state;
    s.aiLoad(err => {
      if (err) { reply({ error: err }); return; }
      s.aiAircon(args, (e, data) => reply(e ? { error: e } : { data }));
    });
  }
}
