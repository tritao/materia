package processkit.session;

import materia.project.SceneContactRegistration.SceneContactWork;
import processkit.ProbeMotionPlanner;
import processkit.perception.ContactRegistrationSequence;
import robotkit.power.BatteryState;
import robotkit.spatial.Transform3;

/**
 * What a mission needs from the kits that model the cell: its collision capture and the contact
 * registration sequence of a weld-seam work frame. The application supplies both.
 */
typedef MissionCellServices = {
  /** A new collision capture for `controller`, rooted at `root` and leaving out `ignored`. */
  var cellCollision:(controller:String, root:Transform3, ignored:Array<String>) -> CellCollisionCapture;

  /** The registration sequence that measures `job`'s work frame around `nominalRootWork`. */
  var contactSequence:(job:SceneContactWork, planner:ProbeMotionPlanner, positions:() -> Array<Float>,
    toolOccurrence:Null<String>, toolMember:Null<String>, nominalRootWork:Transform3) -> ContactRegistrationSequence;
}

/** A mobile robot's battery as a mission reads and charges it. */
interface MissionPower {
  /** The latest battery reading, or null before the first. */
  function batteryState():Null<BatteryState>;

  /** Whether the robot stands at its charging dock. */
  function atDock():Bool;

  /** Starts or stops charging; the mission asks only during its dock-and-charge transfer. */
  function requestCharging(value:Bool):Void;
}

/** The contact registration of one work frame, built through `MissionCellServices.contactSequence`. */
class MissionContactSelection {
  final services:MissionCellServices;
  final job:SceneContactWork;
  final planner:ProbeMotionPlanner;
  final positions:() -> Array<Float>;
  final toolOccurrence:Null<String>;
  final toolMember:Null<String>;

  public function new(services:MissionCellServices, job:SceneContactWork, planner:ProbeMotionPlanner,
      positions:() -> Array<Float>, ?toolOccurrence:String, ?toolMember:String) {
    this.services = services;
    this.job = job;
    this.planner = planner;
    this.positions = positions;
    this.toolOccurrence = toolOccurrence;
    this.toolMember = toolMember;
  }

  /** The registration sequence around the nominal root-to-work frame. */
  public function sequence(nominalRootWork:Transform3):ContactRegistrationSequence
    return services.contactSequence(job, planner, positions, toolOccurrence, toolMember, nominalRootWork);
}
