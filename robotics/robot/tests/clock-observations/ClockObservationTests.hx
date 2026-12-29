import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.time.SourceClock;
import std.Int64;

class ClockObservationTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function exerciseTripSwitch():Void {
    final model = RobotModel("switch-clock-test");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tool));
    joint.limits = JointLimits(-2, 2, 3, 10, 10);
    final frame = model.addFrame(materia.robot.model.Frame("home-frame", base));
    final sensor = materia.robot.model.Sensor("home", "trip_switch");
    sensor.frame = frame;
    model.addSensor(sensor);
    model.addSwitch(materia.robot.model.JointSwitch("home", "axis", "home-frame", "home", {
      side: -1,
      trip: -0.01,
      hysteresis: 0,
      repeatability: 0
    }));
    final harness = SimulationHarness(0.01);
    defer harness.dispose();
    final runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(model,
      materia.robot.profile.RobotProfile()));
    final robot = SimulatedRobot("switch-clock-test", runtime, "switch-clock-test", ["base", "tool"], ["axis"]);
    var previousClock = "";
    for (epoch in 0...3) {
      for (_ in 0...30) harness.step();
      final snapshot = robot.snapshot();
      check(snapshot.sourceClockId != previousClock, "Trip switch reset creates a fresh joint clock epoch");
      var observed:Null<materia.robot.core.SensorFrame> = null;
      for (index in 0...snapshot.sensors.length) {
        if (snapshot.sensors.get(index).sensorId
          == "home") {
          observed = snapshot.sensors.get(index);
        }
      }
      check(observed != null, "The physical trip switch publishes an observation");
      if (observed == null) throw "Missing physical trip switch observation";
      check(observed.sourceClockId == snapshot.sourceClockId, "Trip switch follows its endpoint clock after reset");
      check(observed.sourceTimestampNs == snapshot.sourceTimestampNs,
        "Trip switch and joint observations share source time");
      previousClock = snapshot.sourceClockId;
      if (epoch == 0) harness.reset();
      else if (epoch == 1) harness.resetRobot(0);
    }
    robot.close();
  }

  static function exercise(device:Bool):Void {
    final model = RobotModel("clock-test");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tool));
    joint.limits = JointLimits(-2, 2, 3, 10, 10);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    blueprint.sensors.truncate(0);
    if (!device) {
      blueprint.sensors.push(RobotRuntimeSensorBlueprint("encoder",
        "joint_encoder",
        {
          frameId: "base",
          linkId: "base",
          link: 0,
          position: [0.0, 0.0, 0.0],
          rotation: [0.0, 0.0, 0.0, 1.0]
        }));
    }
    blueprint.sensors.push(RobotRuntimeSensorBlueprint("external",
      "tool_contact",
      {
        frameId: "tool",
        linkId: "tool",
        link: 1,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0]
      }));
    var options:Null<VirtualDeviceOptions> = null;
    if (device) {
      options = VirtualDeviceOptions();
      options.offsetTicks = Int64.ofInt(70000);
      options.driftPpm = 125;
    }
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(blueprint, null, options);
    final robot = SimulatedRobot("clock-test", runtime, "clock-test", ["base", "tool"], ["axis"]);
    try {
      for (_ in 0...30) harness.step();
      final first = robot.snapshot();
      check(first.sourceClockId.startsWith(device ? "robotkit.device." : "robotkit.simulation."),
        "The endpoint factory declares the actual joint clock");
      check(first.sourceClockId == runtime.endpoint.sourceClockId(), "Robot adapter retains endpoint clock identity");
      if (device) {
        check(Int64.toFloat(first.sourceTimestampNs) > 340000000.0,
          "Board time retains its configured offset instead of being relabelled as simulation time");
      }
      else {
        check(first.sensors.length == 1, "The measured encoder is published");
        check(first.sensors.get(0).sourceClockId == first.sourceClockId, "Native encoder shares the endpoint clock");
      }
      runtime.publishSensorFrame("external", [0.0], Int64.ofInt(1), first.sourceTimestampNs, "unspecified");
      final unknown = robot.snapshot();
      final external = unknown.sensors.get(unknown.sensors.length - 1);
      check(external.sourceClockId == "unspecified", "Unknown external clocks remain unresolved");
      runtime.publishSensorFrame("external", [0.0], Int64.ofInt(2), first.sourceTimestampNs, "independent.device.0");
      final explicit = robot.snapshot();
      check(explicit.sensors.get(explicit.sensors.length - 1).sourceClockId == "independent.device.0",
        "External device clocks are preserved rather than reassigned");
      for (_ in 0...100) harness.step();
      final later = robot.snapshot();
      final elapsed = Int64.toFloat(later.sourceTimestampNs - first.sourceTimestampNs);
      check(Math.abs(elapsed - (device ? 1000125000.0 : 1000000000.0)) < (device ? 11000000.0 : 10.0),
        "Joint timestamps follow their endpoint oscillator including board drift");
      harness.reset();
      check(runtime.endpoint.sourceClockId() != later.sourceClockId,
        "Shared-session reset invalidates the old epoch immediately");
      final resetClock = runtime.endpoint.sourceClockId();
      for (_ in 0...30) harness.step();
      final after = robot.snapshot();
      check(after.sourceClockId == resetClock, "New observations use the reset epoch");
      check(after.sourceClockId != first.sourceClockId, "Repeating a prior timestamp cannot reuse its epoch");
      if (!device) {
        check(after.sourceTimestampNs == first.sourceTimestampNs,
          "Regression test repeats the old numeric timestamp");
      }
      harness.resetRobot(0);
      check(runtime.endpoint.sourceClockId() != resetClock, "Individual robot reset also invalidates its epoch");
    } catch (error:Exception) {
      harness.dispose();
      throw error;
    }
    robot.close();
    harness.dispose();
  }

  public static function run():Void {
    checks = 0;
    final a = SourceClock("device");
    final b = SourceClock("device");
    check(a.id() != b.id(), "Independent owners never infer a shared clock from its domain name");
    final old = a.id();
    a.observe(Int64.ofInt(10));
    a.observe(Int64.ofInt(9));
    check(a.id() != old, "Unexpected clock regression creates a distinct epoch");
    exercise(false);
    exercise(true);
    exerciseTripSwitch();
    println('Clock observations: $checks assertions passed');
  }

  public static function main():Void {
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "--identity") {
      println(SourceClock("device").id());
      return;
    }
    run();
  }
}
