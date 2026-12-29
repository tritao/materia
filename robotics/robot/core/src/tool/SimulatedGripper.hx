package materia.robot.tool;

/**
 * In-memory `Gripper` with separate commands and contact observations.
 * Closing does not imply a grasp; a simulation sensor calls observeContact.
 */
class SimulatedGripper implements Gripper {
  public final history:Array<GripperEvent> = [];
  public final observations:Array<GripperObservation> = [];

  var openState = true;
  var graspedState = false;

  public function new() {}

  public function open(timestampNs:Int64):Void {
    openState = true;
    graspedState = false;
    record(timestampNs);
  }

  public function close(timestampNs:Int64):Void {
    openState = false;
    graspedState = false;
    record(timestampNs);
  }

  /** Report measured contact; only a closed gripper can hold an object. */
  public function observeContact(detected:Bool, timestampNs:Int64):Void {
    graspedState = !openState && detected;
    observations.push(GripperObservation(detected, graspedState, timestampNs));
  }

  public function isOpen():Bool return openState;

  public function isGrasped():Bool return graspedState;

  function record(timestampNs:Int64):Void history.push(GripperEvent(openState, graspedState, timestampNs));
}

/** One contact observation and the resulting grasp state. */
class GripperObservation {

  public function new(public final contact:Bool, public final grasped:Bool, public final timestampNs:Int64) {}
}

/** One recorded `SimulatedGripper` state change. */
class GripperEvent {

  public function new(public final open:Bool, public final grasped:Bool, public final timestampNs:Int64) {}
}
