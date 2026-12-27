package machinekit.process.pressbrake;

import RobotKitRuntime;
import processkit.session.MissionBending.BendOperation;
import processkit.pressbrake.BendRunner;
import processkit.pressbrake.PressBrakeDevice;
import robotkit.core.RobotSnapshot;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;

/** Sheet contact and measured-depth physics are updated before the robot's streamed follow tick. */
class BendMissionSkill implements BendOperation {
  public final runner:BendRunner;
  public final stroke:SimulatedSheetStroke;
  final press:PressBrakeDevice;
  final toolContact:() -> Bool;

  public function new(runner:BendRunner,
      stroke:SimulatedSheetStroke,
      press:PressBrakeDevice,
      toolContact:() -> Bool) {
    if (runner == null || stroke == null || press == null || toolContact == null)
      throw "A bend mission needs its process runner, physical stroke, wired press and contact observer";
    this.runner = runner;
    this.stroke = stroke;
    this.press = press;
    this.toolContact = toolContact;
  }

  public function bendRunner():BendRunner return runner;

  public function start():Void runner.start();

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    switch runner.status() {
      case Running:
        var loading = runner.loading();
        // The application skill runner cancels on any physical diagnosis, retaining the press-owned stock.
        if (snapshot.faultCode == 0 && snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY)
          stroke.update(press.feedback(), loading, loading && toolContact());
        return runner.update(snapshot, durationSeconds);
      case _:
        return runner.status();
    }
  }

  public function cancel():Void runner.cancel();
  public function status():SkillStatus return runner.status();
  public function result():Null<SkillResult> return runner.result();
}
