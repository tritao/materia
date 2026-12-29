package materia.cnc.controller;

/**
 * The interlock role of a field sensor a robot-tended CNC machine wires to its controller. The door and
 * vise drives are the cylinders on the joints their switches observe.
 */
enum abstract RobotInterfaceRole(String) to String {
  var DoorOpen = "door-open";
  var DoorClosed = "door-closed";
  var ViseOpen = "vise-open";
  var ViseClamped = "vise-clamped";
  var PartPresent = "part-present";
  var RobotZone = "robot-zone";
  var AirPressureOk = "air-pressure-ok";
}
