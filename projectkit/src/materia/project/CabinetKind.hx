package materia.project;

/** The process a controller cabinet hosts, which selects the program that runs on it. */
enum abstract CabinetKind(String) from String to String {
  /** A robot arm or mobile robot running a mission. */
  var Robot = "robot";
  /** A machine tool running a CNC job or an axis program. */
  var Cnc = "cnc";
  /** A press brake running its bend program. */
  var PressBrake = "pressBrake";
}
