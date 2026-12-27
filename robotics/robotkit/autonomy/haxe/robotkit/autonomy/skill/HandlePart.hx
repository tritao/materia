package robotkit.autonomy.skill;

import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import robotkit.spatial.SpatialOps;
import spatialkit.Quat;
import spatialkit.Vec3;

/**
 * Picks a part up with a tool, or sets the held part down. `contact` gives, in the map frame,
 * where the tool meets: the part's grasp point to pick, or where its contact must be for the held part
 * to rest on its seat to place. Optional `orientation` gives the tool rotation in the same map frame;
 * omission leaves spin free. Both are read when the skill starts, so they follow the part wherever it
 * is; the robot's place comes from `localization`, and its base must stand still meanwhile. The arm's
 * program switches the tool's channel on the robot, as it would a real ejector valve. With the tool's
 * grasp sensor the skill tells the outcome as a real cell does: picking succeeds when the sensor reads
 * at least `holdThreshold` afterwards, placing when it reads less; without one it trusts the program.
 */
class HandlePart implements Skill {
  public final runner:HandlingRunner;
  public final hold:Bool;
  public final graspSensor:Null<String>;
  public final holdThreshold:Float;

  final localization:Localization;
  final contact:() -> Vec3;
  final orientation:Null<() -> Quat>;
  final approach:Null<() -> Vec3>;
  final lifecycle = new SkillLifecycle();
  /** The pick finished its motion but the tool never confirmed holding the part. */
  public private(set) var missedGrasp:Bool = false;

  public static function pick(runner:HandlingRunner,
      localization:Localization,
      grasp:() -> Vec3,
      ?graspSensor:String,
      holdThreshold:Float = 40.0,
      ?orientation:() -> Quat,
      ?approach:() -> Vec3):HandlePart return new HandlePart(runner,
    localization,
    grasp,
    true,
    graspSensor,
    holdThreshold,
    orientation,
    approach);

  public static function place(runner:HandlingRunner,
      localization:Localization,
      contact:() -> Vec3,
      ?graspSensor:String,
      holdThreshold:Float = 40.0,
      ?orientation:() -> Quat,
      ?approach:() -> Vec3):HandlePart return new HandlePart(runner,
    localization,
    contact,
    false,
    graspSensor,
    holdThreshold,
    orientation,
    approach);

  public function new(runner:HandlingRunner,
      localization:Localization,
      contact:() -> Vec3,
      hold:Bool,
      ?graspSensor:String,
      holdThreshold:Float = 40.0,
      ?orientation:() -> Quat,
      ?approach:() -> Vec3) {
    if (runner == null || localization == null || contact == null || !(holdThreshold
      > 0)) {
      throw "HandlePart needs a runner, localization, contact point and a positive hold threshold";
    }
    this.runner = runner;
    this.localization = localization;
    this.contact = contact;
    this.orientation = orientation;
    this.approach = approach;
    this.hold = hold;
    this.graspSensor = graspSensor;
    this.holdThreshold = holdThreshold;
  }

  public function start():Void {
    missedGrasp = false;
    lifecycle.begin();
    try {
      var state = localization.state();
      if (state == null) throw "HandlePart has no robot pose";
      var base_T_map = SpatialOps.fromPose2(state.pose).inverse();
      var requested = orientation;
      runner.run(base_T_map.transformPointVec(contact()),
        hold,
        requested == null ? null : base_T_map.rotation().multiply(requested()),
        approach == null ? null : base_T_map.rotation().rotate(approach()).normalized());
    } catch (error:Exception) {
      lifecycle.fail('$error');
    }
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    try {
      // The program's channel events act on the robot's tool itself; nothing here consumes them.
      runner.update(durationSeconds);
      var failure = runner.failure();
      if (failure != null) fail(failure);
      else if (runner.completed()) {
        var sensed = holding(snapshot);
        if (sensed == null || sensed == hold) {
          lifecycle.succeed(hold ? "part picked" : "part placed");
        }
        else {
          missedGrasp = hold;
          lifecycle.fail(hold ? "the tool did not confirm a grasp" : "the tool still reports a grasp");
        }
      }
    } catch (error:Exception) {
      fail('$error');
    }
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    runner.abort();
    lifecycle.cancel();
  }

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();

  /** Whether the vacuum sensor reads a seal, or null without a sensor. */
  function holding(snapshot:RobotSnapshot):Null<Bool> {
    var sensor = graspSensor;
    if (sensor == null) return null;
    for (index in 0...snapshot.sensors.length) {
      var frame = snapshot.sensors.get(index);
      if (frame.sensorId == sensor) return frame.values.get(0) >= holdThreshold;
    }
    throw 'Grasp sensor "$sensor" has not reported';
  }

  function fail(message:String):Void {
    try runner.abort() catch (_:Exception) {}
    lifecycle.fail(message);
  }
}
