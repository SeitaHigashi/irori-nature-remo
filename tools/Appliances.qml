import QtQuick

// AI tool nature-remo.appliances: every appliance with its state, and the room sensors.
QtObject {
  required property var api
  function run(args, reply) {
    const s = api.state;
    s.aiLoad(err => {
      if (err) { reply({ error: err }); return; }
      const rooms = s.devices.filter(d => s.inHome(d.id) && d.newest_events && Object.keys(d.newest_events).length).map(d => s.aiSensors(d));
      const apps = s.appliances.filter(a => !a.device || s.inHome(a.device.id)).map(a => s.aiBrief(a));
      reply({ data: { rooms, appliances: apps, updated_s_ago: Math.round((Date.now() - s.updatedAt) / 1000), requests_left: s.remaining } });
    });
  }
}
