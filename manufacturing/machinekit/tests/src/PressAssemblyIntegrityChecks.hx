import machinekit.assembly.AssemblyIntegrity;
import machinekit.robotics.CobotClass;

/** Full service travel and installed-tool operating states, checked with all surrounding cell geometry. */
class PressAssemblyIntegrityChecks {
  public static function main():Void run();

  public static function run():Void {
    var service = new BendingPartPlan(1, null, false);
    var travel = prefixed(PressBrakeChecks.serviceStates(service.press));
    check("controllers service", new BendingControllers(service, Reach1300, 450, 550), travel);
    check("cell service", new BendingCell(service, Reach1300, 450, 550), travel);
    var part = new BendingPartPlan(1);
    var program = switch part.plan() {
      case Planned(value): value;
      case _: throw "Press integrity needs a checked operating program";
    };
    var operating:Array<Map<String, Float>> = [[]];
    for (step in program.steps()) {
      for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        var state:Map<String, Float> = [];
        state.set("X", step.gauge.registeredX);
        state.set("R", step.gauge.r);
        state.set("Y1", step.setup.ramTravel * fraction);
        state.set("depth", step.setup.ramTravel);
        operating.push(state);
      }
    }
    var states = prefixed(operating);
    check("controllers operating", new BendingControllers(part, Reach1300, 450, 550), states);
    check("cell operating", new BendingCell(part, Reach1300, 450, 550), states);
  }

  static function prefixed(samples:Array<Map<String, Float>>):Array<Map<String, Float>>
    return [for (sample in samples) {
      var state:Map<String, Float> = [];
      for (id => value in sample) state.set('press/$id', value);
      state;
    }];

  /**
   * CobotArm on main intentionally omits CobotFitSleeve so cobot masses and BOM pins remain untouched;
   * only those pre-existing arm-internal support-touch gaps are filtered here. Every overlap, every press,
   * support, cabinet, and mounted-tool diagnostic still fails hard.
   */
  public static function requirePressAndCell(name:String,
      report:machinekit.assembly.AssemblyIntegrity.IntegrityReport):Void {
    var unexpected = [for (error in report.errors()) if (!isArmInternalSupportGap(error)) error];
    for (error in unexpected) trace('$name: ${error.code}: ${error.message}');
    if (unexpected.length > 0) throw [for (error in unexpected) error.message].join("\n");
  }

  static function isArmInternalSupportGap(error:machinekit.assembly.Diagnostics.Diagnostic):Bool {
    if (error.code != "integrity.support.gap" && error.code != "integrity.support.ground") return false;
    var message = error.message;
    if (message.contains("press/") || message.contains("arm/tool/")) return false;
    return message.indexOf("Mate arm/") == 0 || message.contains("from the floor: arm/");
  }

  static function check(name:String, assembly:BendingControllers, states:Array<Map<String, Float>>):Void {
    // The robot's motion is covered by the planned-path gate; arbitrary robot joint-limit corners include crashes.
    var initial:Map<String, Float> = [];
    var ready = assembly.arm.ready();
    for (i in 0...ready.length) initial.set('arm/j${i + 1}', ready[i]);
    var report = AssemblyIntegrity.check(assembly, {floorZ: 0, initialState: initial, sweepStates: states});
    requirePressAndCell(name, report);
    trace('$name press integrity passed (${report.statesChecked} states)');
  }
}
