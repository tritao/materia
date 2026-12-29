package tests;

import RobotKitRuntime;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.VirtualHeaters;
import materia.robot.simulation.VirtualHeaters.HeaterExtruder;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.tool.HeaterChannels;
import materia.robot.tool.HeaterSensor;
import std.Int64;

/**
 * The heaters of a virtual RKD6 device through the whole stack: the host sets targets on analog channels, the board's
 * controller (PID, watchdog, safe state) heats an assumed thermal plant, and its reports reach the runtime as
 * `tool_heater` sensor frames. A hotend and a bed on a robot of one joint, with a part fan.
 */
class HeaterDeviceTests {
  static var assertions = 0;
  static inline final HOTEND = "heater.hotend.target";
  static inline final BED = "heater.bed.target";
  static inline final FAN = "fan.part";
  /** Seconds per simulation step. */
  static inline final STEP = 0.01;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  public static function run():Int {
    assertions = 0;
    testHeatUpAndHold();
    testWatchdogFaults();
    testStopsAndPauses();
    testColdExtrusion();
    println('RobotKit heater device tests passed ($assertions assertions)');
    return assertions;
  }

  static function setups(feed:Int):Array<HeaterSetup> {
    // A 100 k NTC of beta 3950 on a 4.7 k pull-up to 3.3 V, as the printer's controller wires it.
    final hotend = HeaterSetup("hotend",
      "hotend",
      0,
      HOTEND,
      {
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.08,
        ki: 0.004,
        kd: 0.5,
        maxDuty: 1.0,
        maxTemperature: 275.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 20.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 15.0,
        hysteresisWindowSeconds: 10.0,
        heatCapacity: 10.0,
        power: 40.0,
        loss: 0.06,
        fanLoss: 0.05,
        ambient: 22.0
      }) {
        fanChannel = FAN,
        extruder = HeaterExtruder(0, feed),
        minExtrusionTemperature = 170.0
      };
    final bed = HeaterSetup("bed",
      "bed",
      1,
      BED,
      {
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.2,
        ki: 0.0008,
        kd: 2.0,
        maxDuty: 1.0,
        maxTemperature: 120.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 120.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 10.0,
        hysteresisWindowSeconds: 20.0,
        heatCapacity: 500.0,
        power: 250.0,
        loss: 0.7,
        fanLoss: 0.0,
        ambient: 22.0
      });
    return [hotend, bed];
  }

  /** A robot of one joint (the extruder's) with a hotend and a bed, a part fan, and a plan that holds still for `seconds`. */
  static function rig(seconds:Float,
      hotendTarget:Float, bedTarget:Float, fan:Float, ?joint:Array<Float>, feed:Int = 1):{
        harness:SimulationHarness,
        runtime:RobotRuntime,
        heaters:VirtualHeaters,
        ticks:Int
      } {
    final model = RobotModel("heaters");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final axis = model.addJoint(Joint("extruder", JointType.Revolute, base, tool));
    axis.limits = JointLimits(-100.0, 100.0, 50.0, 100.0, 100.0);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    blueprint.addTool(HeaterChannels(HOTEND, FAN));
    blueprint.addTool(HeaterChannels(BED));
    for (name in ["hotend", "bed"]) {
      blueprint.sensors.push(RobotRuntimeSensorBlueprint(name,
        HeaterSensor.KIND,
        {
          frameId: "tip",
          linkId: "tool",
          link: 1,
          position: [0.0, 0.0, 0.0],
          rotation: [0.0, 0.0, 0.0, 1.0]
        }));
    }
    final options = VirtualDeviceOptions();
    options.stepsPerUnit = [1000.0];
    VirtualHeaters.configure(options, blueprint, setups(feed));
    final harness = SimulationHarness(STEP);
    final runtime = harness.simulation.addRobot(blueprint, null, options);
    final heaters = VirtualHeaters(harness.simulation, runtime, 0, setups(feed));
    var tick = 0;
    for (_ in 1...21) harness.step(Int64.ofInt(++tick));
    final segment = TrajectorySegment(Int64.ofInt(0),
      Int64.fromFloat(seconds * 1e9), [joint ?? [0.0]]);
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(900), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
      | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {position: [0.0], velocity: [0.0], acceleration: [0.0]},
      [segment], {
        endsAtRest: true,
        events: [
          ProcessTimedEvent(Int64.ofInt(0), HOTEND, ProcessEventValue.Analog(hotendTarget)),
          ProcessTimedEvent(Int64.ofInt(0), BED, ProcessEventValue.Analog(bedTarget)),
          ProcessTimedEvent(Int64.ofInt(0), FAN, ProcessEventValue.Analog(fan))
        ]
      }),
      1);
    return {harness: harness, runtime: runtime, heaters: heaters, ticks: tick};
  }

  /** Steps `seconds`; returns the tick count reached. */
  static function advance(rig:{harness:SimulationHarness, runtime:RobotRuntime, heaters:VirtualHeaters, ticks:Int},
      seconds:Float):Int {
    var tick = rig.ticks;
    for (_ in 0...Math.round(seconds / STEP)) {
      rig.harness.step(Int64.ofInt(++tick));
      rig.heaters.observe();
    }
    return tick;
  }

  static function testHeatUpAndHold():Void {
    final r = rig(400.0, 210.0, 60.0, 0.0);
    var hotendAt = -1.0;
    var bedAt = -1.0;
    var tick = r.ticks;
    var peak = 0.0;
    for (step in 0...Math.round(200.0 / STEP)) {
      r.harness.step(Int64.ofInt(++tick));
      r.heaters.observe();
      final seconds = (step + 1) * STEP;
      if (hotendAt < 0 && r.heaters.reading("hotend").atTarget) hotendAt = seconds;
      if (bedAt < 0 && r.heaters.reading("bed").atTarget) bedAt = seconds;
      peak = Math.max(peak, r.heaters.reading("hotend").celsius);
    }
    println('heaters: hotend at 210 C after ${hotendAt.roundTo(1)} s (peak ${peak.roundTo(1)} C), bed at 60 C after ${bedAt.roundTo(1)} s');
    check(hotendAt > 40 && hotendAt < 100, 'the hotend reaches 210 C in about a minute, took $hotendAt s');
    check(bedAt > 50 && bedAt < 160, 'the bed reaches 60 C in a minute or two, took $bedAt s');
    final hotend = r.heaters.reading("hotend");
    check(hotend.fault == 0 && Math.abs(hotend.celsius - 210.0) < 2.0
      && hotend.targetCelsius == 210.0 && hotend.duty > 0.0 && hotend.duty < 1.0,
      "the hotend holds its target with a duty between off and full");
    // The sensors in the runtime carry the same frame, in the order the contract fixes.
    var frame:Null<materia.robot.core.SensorFrame> = null;
    for (candidate in r.runtime.snapshot().sensors.toArray()) {
      if (candidate.sensorId == "hotend") frame = candidate;
    }
    check(frame != null && frame.kind == HeaterSensor.KIND && frame.values.length == HeaterSensor.COUNT
      && Math.abs(frame.values.get(HeaterSensor.TEMPERATURE) - hotend.celsius) < 1.0,
      "the runtime's tool_heater sensor holds the reading");
    check(peak < 216.0, "the hotend overshoots by a few degrees at most");
    r.harness.dispose();
  }

  static function testWatchdogFaults():Void {
    // A fault in each of the ways a heater runs away; each switches the target channels off and stops the robot.
    for (case_ in [
      {label: "a dead element", kind: VirtualHeaters.ELEMENT, value: 0.0, code: HeaterSensor.NOT_HEATING},
      {label: "a fallen thermistor", kind: VirtualHeaters.SENSOR_ATTACHED, value: 0.0, code: HeaterSensor.NOT_HEATING},
      {label: "a draught", kind: VirtualHeaters.BLAST, value: 3.0, code: HeaterSensor.NOT_HEATING},
      {label: "a broken thermistor wire", kind: VirtualHeaters.SENSOR_OPEN, value: 1.0, code: HeaterSensor.SENSOR_OPEN},
      {label: "a shorted thermistor", kind: VirtualHeaters.SENSOR_SHORT, value: 1.0, code: HeaterSensor.SENSOR_SHORT}
    ]) {
      final r = rig(400.0, 210.0, 60.0, 0.0);
      r.heaters.setInput("hotend", case_.kind, case_.value);
      advance(r, 60.0);
      final hotend = r.heaters.reading("hotend");
      check(hotend.fault == case_.code,
        '${case_.label} is reported as fault ${case_.code}, got ${hotend.fault}: ${HeaterSensor.faultMessage(hotend.fault)}');
      check(hotend.duty == 0.0, '${case_.label} switches the hotend off');
      check(r.runtime.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
        || r.runtime.snapshot().faultCode != 0,
        '${case_.label} stops the robot');
      check(r.heaters.reading("bed").targetCelsius == 0.0 && r.heaters.reading("bed").duty == 0.0,
        '${case_.label} takes the bed off too');
      r.harness.dispose();
    }
  }

  static function testStopsAndPauses():Void {
    // A commanded stop (a pause) keeps both targets; an emergency stop lets go of them and the heaters cool.
    final held = rig(400.0, 210.0, 60.0, 0.0);
    advance(held, 80.0);
    held.runtime.submitStop(2, false);
    advance(held, 20.0);
    check(held.heaters.reading("hotend").targetCelsius == 210.0 && held.heaters.reading("hotend").celsius > 200.0,
      "a pause keeps the hotend hot");
    held.harness.dispose();
    final cut = rig(400.0, 210.0, 60.0, 0.0);
    advance(cut, 80.0);
    cut.runtime.submitStop(2, true);
    advance(cut, 5.0);
    check(cut.heaters.reading("hotend").targetCelsius == 0.0 && cut.heaters.reading("hotend").duty == 0.0,
      "an emergency stop switches the hotend off");
    check(cut.heaters.reading("bed").targetCelsius == 0.0, "an emergency stop switches the bed off");
    cut.harness.dispose();
  }

  static function testColdExtrusion():Void {
    // The extruder's joint moves forward while the hotend is cold: the board faults.
    final r = rig(60.0, 210.0, 0.0, 0.0, [0.0, 0.05]);
    advance(r, 10.0);
    final hotend = r.heaters.reading("hotend");
    check(hotend.fault == HeaterSensor.COLD_EXTRUSION, 'a cold hotend may not extrude: fault ${hotend.fault}');
    final faultMessage = HeaterSensor.faultMessage(hotend.fault);
    check(faultMessage != null && faultMessage.contains("cold extrusion"), "and says so");
    r.harness.dispose();
    // A motor geared the other way round (the printer's, through one gear mesh) pushes filament as its steps count
    // down: the joint turning back is pushing, and turning forward is a retraction.
    final pushing = rig(60.0, 210.0, 0.0, 0.0, [0.0, -0.05], -1);
    advance(pushing, 10.0);
    check(pushing.heaters.reading("hotend").fault == HeaterSensor.COLD_EXTRUSION,
      'a reversed extruder pushing into a cold hotend faults: ${pushing.heaters.reading("hotend").fault}');
    pushing.harness.dispose();
    final retracting = rig(60.0, 210.0, 0.0, 0.0, [0.0, 0.05], -1);
    advance(retracting, 10.0);
    check(retracting.heaters.reading("hotend").fault == 0,
      'a reversed extruder retracting from a cold hotend does not: ${retracting.heaters.reading("hotend").fault}');
    retracting.harness.dispose();
  }
}
