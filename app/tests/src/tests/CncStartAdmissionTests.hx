package tests;

import cnckit.CncCompiler;
import cnckit.CncController;
import cnckit.CncDiagnostic.CncSeverity;
import robotkit.model.Actuator;
import robotkit.model.DriveLoads.AxisLoad;
import robotkit.model.DriveLoads.MotorLoad;
import robotkit.model.Transmission;
import spatialkit.Vec3;
import toolpathkit.setup.TravelEnvelope;

/** A homed start cell must not become a tolerance on G-code destinations. */
class CncStartAdmissionTests {
  public static function main():Int {
    var load = new AxisLoad("z", true, 1.0, 0.0, false, 0.0);
    var motor = new Actuator("motor", 1.0, 1.0, SimpleTransmission("z", 1.0, 0.0)) {
      fullStepsPerRevolution = 200.0,
      microsteps = 16
    };
    load.motors.push(new MotorLoad(motor, "z", 2.0 * Math.PI / 0.002, 1.0, 0.0, 0.0));
    var travel = new TravelEnvelope(new Vec3(-1.0, -1.0, -0.08), new Vec3(1.0, 1.0, 0.0));
    function rejected(start:Float, target:String):Bool {
      var initial = load.planningStartAtStop(start, -0.08, 0.0);
      var result = CncCompiler.compileDetailed("G21 G90\nG0 Z" + target + "\n",
        new CncController(),
        new Vec3(0.0, 0.0, initial),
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
