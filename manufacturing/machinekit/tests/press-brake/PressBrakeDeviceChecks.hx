/** Checked cabinet images preserve measurements and reject missing or mistyped wires. */
class PressBrakeDeviceChecks {
  public static function run():Void {
    final values = Map<String, materia.motion.event.EventValue>();
    for (channel in materia.process.pressbrake.PressBrakeChannels.declarations()) {
      final safe = switch channel.safeValue {
        case Digital(on): materia.motion.event.EventValue.Digital(on);
        case Analog(number): materia.motion.event.EventValue.Analog(number);
        case _: throw "Press output declaration is not scalar";
      };
      values.set(channel.id, safe);
    }
    values.set(materia.process.pressbrake.PressBrakeChannels.RAM_POSITION_MM, Analog(182.25));
    values.set(materia.process.pressbrake.PressBrakeChannels.CONFIGURED_STEP, Analog(3));
    values.set(materia.process.pressbrake.PressBrakeChannels.FINGER_LEFT, Digital(true));
    values.set(materia.process.pressbrake.PressBrakeChannels.FINGER_RIGHT, Digital(false));
    final requests = Map<String, materia.motion.event.EventValue>();
    final device = materia.process.pressbrake.PressBrakeDevice(channel -> values.get(channel),
      (channel, value) -> requests.set(channel, value));
    final feedback = device.feedback();
    if (feedback.ramPositionMm != 182.25 || feedback.configuredStep != 3 || !feedback.alarm || feedback.alarmCode != 19
      || !feedback.fingerLeft || feedback.fingerRight) {
      throw "Press device did not preserve measured travel and safe runtime alarm";
    }
    device.request(materia.process.pressbrake.PressBrakeRobotRequest({
      requestStroke: true,
      programStep: 3,
      holding: true
    }));
    final stepOk = switch requests.get(materia.process.pressbrake.PressBrakeChannels.PROGRAM_STEP) {
      case Analog(v): v == 3;
      case _: false;
    };
    final strokeOk = switch requests.get(materia.process.pressbrake.PressBrakeChannels.REQUEST_STROKE) {
      case Digital(v): v;
      case _: false;
    };
    final holdingOk = switch requests.get(materia.process.pressbrake.PressBrakeChannels.HOLDING) {
      case Digital(v): v;
      case _: false;
    };
    if (!stepOk || !strokeOk || !holdingOk) throw "Press device lost the selected bend or robot hold request";
    final sampled = materia.process.pressbrake.PressBrakeDevice.requestFromInputs(channel -> requests.get(channel));
    if (!sampled.requestStroke || !sampled.holding || sampled.clear || sampled.programStep != 3)
      throw "Press request wire round-trip changed the robot image";
    requests.set(materia.process.pressbrake.PressBrakeChannels.PROGRAM_STEP, Analog(1.5));
    var invalidStep = false;
    try materia.process.pressbrake.PressBrakeDevice.requestFromInputs(channel -> requests.get(channel))
    catch (_:Exception) invalidStep = true;
    if (!invalidStep) throw "Press accepted a fractional program index";

    values.remove(materia.process.pressbrake.PressBrakeChannels.RAM_POSITION_MM);
    var rejected = false;
    try device.feedback() catch (_:Exception) rejected = true;
    if (!rejected) throw "Press device fabricated missing ram feedback";
    values.set(materia.process.pressbrake.PressBrakeChannels.RAM_POSITION_MM, Digital(true));
    rejected = false;
    try device.feedback() catch (_:Exception) rejected = true;
    if (!rejected) throw "Press device accepted a digital ram-position wire";
  }
}
