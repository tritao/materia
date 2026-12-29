import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.robot.model.Actuator;
import materia.robot.model.DriveLoads.AxisLoad;
import materia.robot.model.DriveLoads.MotorLoad;
import materia.robot.model.Transmission;
import materia.spatial.Vec3;
import materia.toolpath.setup.TravelEnvelope;

/** A homed start cell must not become a tolerance on G-code destinations. */
class CncStartAdmissionTests {
  public static function main():Int {
    final load = AxisLoad("z", true, 1.0, 0.0, false, 0.0);
    final motor = Actuator("motor", 1.0, 1.0, SimpleTransmission("z", 1.0, 0.0)) {
      fullStepsPerRevolution = 200.0,
      microsteps = 16
    };
    load.motors.push(MotorLoad(motor, "z", 2.0 * Math.PI / 0.002, 1.0, 0.0, 0.0));
    final travel = TravelEnvelope(Vec3(-1.0, -1.0, -0.08), Vec3(1.0, 1.0, 0.0));
    function rejected(start:Float, target:String):Bool {
      final initial = load.planningStartAtStop(start, -0.08, 0.0);
      final result = CncCompiler.compileDetailed("G21 G90\nG0 Z" + target + "\n",
        CncController(),
        Vec3(0.0, 0.0, initial),
        travel);
      for (diagnostic in result.diagnostics) {
        if (diagnostic.severity == CncSeverity.Error) return true;
      }
      return false;
    }
    if (rejected(1.9082687162925707e-7, "-10")) throw "Homed start within the emitted half-step must compile";
    if (!rejected(1e-6, "-10")) throw "Start beyond the emitted half-step must retain its travel error";
    if (!rejected(1.9082687162925707e-7, "0.001")) throw "An out-of-travel target must still fail";
    if (!rejected(0.0, "-80.001")) throw "The opposite target limit must stay strict";
    println("CNC start admission preserves target travel: PASS");
    return 0;
  }
}
