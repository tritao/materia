import std.Int64;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.TrajectoryStream.ArrayStreamSegments;
import materia.motion.event.TimedEvent;
import materia.motion.event.EventValue;
import materia.motion.trajectory.PlanDiagnostic;
import materia.robot.execution.GearEvents;
import materia.robot.execution.GearTerm;
import materia.robot.model.Actuator;
import materia.robot.model.Encoder;
import materia.robot.model.EncoderKind;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.ProcessVelocityDrive;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.model.Transmission;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.toolpath.motion.GearBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathLowering;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.Provenance;

class GearChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, tolerance:Float, label:String):Void check(Math.abs(a - b) <= tolerance,
    '$label: $a vs $b');
  static function model():RobotModel {
    final m = RobotModel("geared table");
    final base = m.addLink(Link("bed"));
    final hob = m.addLink(Link("hob"));
    final table = m.addLink(Link("table"));
    table.mass = 1;
    table.inertiaTensor = [0.01, 0.0, 0.0, 0.0, 0.01, 0.0, 0.0, 0.0, 0.01];
    final b = m.addJoint(Joint("spindle/B", JointType.Continuous, base, hob));
    b.limits = JointLimits(-1e9, 1e9, 1000, 100, 1000);
    final c = m.addJoint(Joint("table/C", JointType.Continuous, base, table));
    c.limits = JointLimits(-1e9, 1e9, 4, 30, 100);
    final drive = Actuator("table motor", 30, 4, Transmission.SimpleTransmission("table/C", 1, 0)) {
      drive = ServoDrive(10, 30, 3, 4, 0.003, 8388608),
      positionLoopRate = 4000,
      encoder = "table encoder"
    };
    m.addActuator(drive);
    final spindle = Actuator("hob motor", 10, 1000, Transmission.SimpleTransmission("spindle/B", 1, 0)) {
      processVelocity = ProcessVelocityDrive("hob.speed", "hob.direction", 2 * Math.PI / 60),
      positionLoopRate = 4000,
      encoder = "hob encoder"
    };
    m.addActuator(spindle);
    m.addEncoder(Encoder.perRevolution("table encoder", "table/C", EncoderKind.Absolute, 8388608));
    m.addEncoder(Encoder.perRevolution("hob encoder", "spindle/B", EncoderKind.Absolute, 8388608));
    return m;
  }
  static function events(ratio:Float, rpm:Float = 3000):Array<TimedEvent> {
    final result = [
      TimedEvent(Int64.ofInt(0), "hob.speed", Analog(rpm)),
      TimedEvent(Int64.ofInt(0), "hob.direction", Analog(1))
    ];
    for (value in GearEvents.engage(1, [GearTerm(0, ratio, 1000000, 2 * Math.PI / 8388608)], 4000)) {
      switch value {
        case Process(command, argument):
          result.push(TimedEvent(Int64.ofInt(0), GearEvents.channel(1), Process(command, argument)));
        case _:
          throw "bad event";
      }
    }
    return result;
  }
  public static function main():Void {
    final m = model();
    final options = PlanCheckOptions();
    options.steady = SteadyLoads(0, 0);
    options.processAccelerations.set("spindle/B", 0);
    final checker = PlanCheck(m, ["table/C"], options);
    final still = ArrayStreamSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Int64.ofInt(1000000000),
      coefficients: [[0.0, 0.0]]
    }]);
    final good = checker.checkSegments(still, 0, 0, events(1 / 200));
    check(good.diagnostics.length == 0, "15 rpm geared table passes");
    options.resistingEfforts.set("table/C", 100);
    final loadedChecker = PlanCheck(m, ["table/C"], options);
    options.resistingEfforts.set("table/C", 0);
    final loaded = loadedChecker.checkSegments(still, 0, 0, events(1 / 200));
    check(loaded.diagnostics.any(d -> d.kind == PlanDiagnosticKind.ServoPeakTorque),
      "explicit cutting reaction overloads geared C; checker owns copied effort map");
    check(PlanCheck(m, ["table/C"], options).checkSegments(still, 0, 0, events(1 / 200)).diagnostics.length == 0,
      "zero reaction retains existing geared behavior");
    options.resistingEfforts.set("missing", 1);
    var badEffort = false;
    try {
      PlanCheck(m, ["table/C"], options);
    } catch (_:Exception) {
      badEffort = true;
    }
    check(badEffort, "unknown effort joint rejected");
    options.resistingEfforts.remove("missing");
    final fast = checker.checkSegments(still, 1, 0, events(1 / 20));
    final speed = fast.diagnostics.filter(d -> d.kind == PlanDiagnosticKind.GearSpeed);
    check(speed.length == 1 && speed[0].axis == "table/C", "overspeed names the table joint");
    near(speed[0].value, 3000 * 2 * Math.PI / 60 / 20, 1e-9, "master rpm contributes to C speed");
    final same = checker.checkSegments(still, 2, 0, events(1 / 100));
    check(same.diagnostics.length == 0, "new tooth count needs no model rebuild");
    final additive = ArrayStreamSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Int64.ofInt(1000000000),
      coefficients: [[0.0, 1.0]]
    }]);
    final sum = checker.checkSegments(additive, 3, 0, events(1 / 100));
    check(sum.diagnostics.count(d -> d.kind == PlanDiagnosticKind.GearSpeed) == 1,
      "combined additive and geared speed is checked");
    options.processAccelerations.set("spindle/B", 1000000);
    final torque = PlanCheck(m, ["table/C"], options).checkSegments(still, 4, 0, events(1 / 200));
    check(torque.diagnostics.any(d -> d.kind == PlanDiagnosticKind.ServoPeakTorque),
      "geared master acceleration contributes to table torque");
    final released = checker.checkSegments(still,
      5,
      0,
      [TimedEvent(Int64.ofInt(0), GearEvents.channel(1), Process("gear.release", 0))]);
    check(released.diagnostics.length == 0, "release clears geared speed");
    // A one-nanosecond overspeed interval between the ordinary sampling grid still gets checked.
    final shortEvents = events(1 / 200);
    for (event in events(1 / 20)) shortEvents.push(TimedEvent(Int64.ofInt(123450001), event.channel, event.value));
    shortEvents.push(TimedEvent(Int64.ofInt(123450002), GearEvents.channel(1), Process("gear.release", 0)));
    final brief = checker.checkSegments(still, 6, 0, shortEvents);
    check(brief.diagnostics.count(d -> d.kind == PlanDiagnosticKind.GearSpeed) == 1,
      "gear event boundaries are checked between grid samples");
    final ordinary = model();
    ordinary.actuators[1].processVelocity = null;
    final masterPlan = ArrayStreamSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: Int64.ofInt(1000000000),
      coefficients: [[0.0, 100 * Math.PI], [0.0, 0.0]]
    }]);
    final ordinaryEvents = events(1 / 200);
    check(PlanCheck(ordinary,
      ["spindle/B", "table/C"], options).checkSegments(masterPlan, 7, 0, ordinaryEvents).diagnostics.length == 0,
      "trajectory master derives geared velocity from its polynomial");
    var missing = false;
    try {
      PlanCheck(m, ["table/C"]).checkSegments(still, 8, 0, events(1 / 200));
    } catch (e:Exception) {
      missing = '$e'.contains("spindle/B") && '$e'.contains("acceleration");
    }
    check(missing, "missing process acceleration cannot silently omit geared torque");
    final binding = MachineBinding("work", "X", "Y", "Z", 0.1, ToolpathChannels(""));
    final delays:Map<String, Int> = ["spindle/B" => 1000000, "table/C" => 1000000];
    final declarations = GearBinding.install(binding, m, 4000, delays, ["table/C"]);
    check(declarations.length == 1 && declarations[0].id == GearEvents.channel(1),
      "follower has safe-release process declaration");
    final timing = binding.gearEncoders.get("spindle/B");
    if (timing == null) throw "Missing encoder timing";
    near(timing.loopHz, 4000, 1e-9, "driver and owner provide loop rate");
    final span = Provenance.cam(0);
    final lowered = ToolpathLowering(binding).lower([
      ToolpathOp.ElectronicGear("table/C", [materia.toolpath.path.GearTerm("spindle/B", 1 / 200)], span),
      ToolpathOp.ReleaseGear("table/C", span)
    ]);
    final program = lowered.program;
    if (program == null) throw "missing gear program";
    check(program.ops.length == 6, "lowering emits atomic begin/loop/term/quantum/engage then release");
    switch program.ops[2] {
      case SetOutput(channel, Process(command, argument)):
        check(channel == "motion.gear/1" && command == "gear.term/0/1000000/1",
          "encoder latency reaches native protocol");
        near(argument, 1 / 200, 1e-12, "program ratio survives lowering");
      case _:
        throw "missing term";
    }
    check(m.couplings.length == 0, "runtime gearing leaves mechanical model unchanged");
    println('GearChecks: $assertions assertions passed');
  }
}
