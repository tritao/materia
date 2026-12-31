package materia.machine.process.pressbrake;

import RobotKitRuntime;
import materia.process.pressbrake.BendRunner;
import materia.process.pressbrake.PressBrakeDevice;
import materia.machine.process.pressbrake.MissionBending.BendOperation;
import materia.robot.core.RobotSnapshot;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;

/** Sheet contact and measured-depth physics are updated before the robot's streamed follow tick. */
class BendMissionSkill implements BendOperation {

  public function new(public final runner:BendRunner,
      public final stroke:SimulatedSheetStroke,
      final press:PressBrakeDevice,
      final toolContact:() -> Bool) {
    if (runner == null || stroke == null || press == null || toolContact == null)
      throw "A bend mission needs its process runner, physical stroke, wired press and contact observer";
  }

  public function bendRunner():BendRunner return runner;

  public function start():Void runner.start();

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    switch runner.status() {
      case Running:
        final loading = runner.loading();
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
