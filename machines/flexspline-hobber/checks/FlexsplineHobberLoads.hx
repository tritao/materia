import materia.cam.HobbingJob;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.stock.hobbing.forces.HobbingForces;

/** HB10 load adapter. Uses installed continuous ratings, with a declared reserve.
    Forces are overlapping window means, so passing is not a tooth-peak certification. */
class FlexsplineHobberLoads {
  public static function fits(machine:FlexsplineHobber, job:HobbingJob, loads:HobbingForces,
      reserve:Float = 0.2):Bool {
    if (!Math.isFinite(reserve) || reserve < 0 || reserve >= 1) throw "invalid hobber load reserve";
    final b = machine.spindle.motor.rating;
    final c = machine.tableSpec;
    final bSpeed = job.rpm * 2 * Math.PI / 60;
    final cSpeed = job.tableRpm * 2 * Math.PI / 60;
    return bSpeed <= machine.spindle.maxSpeed() && cSpeed <= c.maxSpeed
      && loads.maxHobTorque <= machine.spindle.jointTorque(b.ratedTorque) * (1 - reserve)
      && loads.maxPower <= b.ratedTorque * b.ratedSpeed * (1 - reserve)
      && loads.maxTableTorqueBound + c.number("sealDrag") + c.number("sealDragRipple") + c.number("coggingTorque")
      <= c.continuousTorque * (1 - reserve);
  }
  /** Conservative magnitudes for planned X/C. The process-owned B spindle is
      checked by fits(), because it is absent from the position polynomial. */
  public static function planOptions(loads:HobbingForces, ?base:PlanCheckOptions):PlanCheckOptions {
    final options = base?.copy() ?? PlanCheckOptions();
    options.resistingEfforts.set("X", loads.maxRadial);
    options.resistingEfforts.set(FlexsplineHobber.C, loads.maxTableTorqueBound);
    return options;
  }
}
