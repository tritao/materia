package materia.cnc.controller;

/** The stable alarm a robot-tended cell shows its operator when a mission step fails. */
enum abstract RobotCellAlarm(Int) from Int to Int {
  var EmptyInfeed = 2001;
  var MissedGrasp = 2002;
  var PartDropped = 2003;
  var ClampWithoutPart = 2004;
  var DoorJam = 2005;
  var CncAlarm = 2006;
  var EmergencyStop = 2007;
  var RecoveryTimeout = 2008;
  var MotionFailure = 2009;
  var ViseFailure = 2010;
  var OutfeedOccupied = 2011;
  /** A mission wait whose author named no alarm timed out. */
  var WaitTimeout = 2012;
  /** The machine's air supply fell below its pressure switch setpoint. */
  var AirPressureLow = 2013;
  /** A camera step could not see, register its target or calibrate. */
  var VisionFailure = 2014;
  /** A required fastening exhausted its qualified recovery attempts. */
  var FasteningFailure = 2015;
}
