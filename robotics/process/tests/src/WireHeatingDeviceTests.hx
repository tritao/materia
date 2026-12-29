import RobotKitRuntime;
import materia.process.foam.WireFoamThermalModel;
import materia.process.foam.WireHeating;
import materia.process.foam.WireSupplyPlant;
import materia.process.foam.WireThermalSpec;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.VirtualHeaters;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.simulation.VirtualHeaters.HeaterTuning;
import materia.robot.tool.HeaterChannels;
import materia.robot.tool.HeaterSensor;
import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockLattice;
import materia.stock.WireSweep;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import std.Int64;

class WireHeatingDeviceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function nominalTuning():HeaterTuning return {
    r0Ohm: 100000.0,
    t0Celsius: 25.0,
    beta: 3950.0,
    pullupOhm: 4700.0,
    vRef: 3.3,
    kp: 0.08,
    ki: 0.004,
    kd: 0.5,
    maxDuty: 1.0,
    maxTemperature: 300.0,
    bandCelsius: 3.0,
    pidRangeCelsius: 10.0,
    gainWindowSeconds: 20.0,
    gainMinCelsius: 2.0,
    hysteresisCelsius: 15.0,
    hysteresisWindowSeconds: 10.0,
    heatCapacity: 10.0,
    power: 40.0,
    loss: 0.06,
    fanLoss: 0.0,
    ambient: 20.0
  };

  public static function run():Void {
    for (emergency in [false, true]) {
      final model = RobotModel("wire-heat");
      final base = model.addLink(Link("base"));
      final carriage = model.addLink(Link("carriage"));
      final joint = model.addJoint(Joint("axis", Revolute, base, carriage));
      joint.limits = JointLimits(-100, 100, 50, 100, 100);
      final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());
      final channel = "heater.wire.target";
      blueprint.addTool(HeaterChannels(channel, null, 20));
      blueprint.sensors.push(RobotRuntimeSensorBlueprint("supply", HeaterSensor.KIND, {
        frameId: "tip",
        linkId: "carriage",
        link: 1,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0]
      }));
      final setup = HeaterSetup("wire", "supply", 0, channel, nominalTuning());
      setup.openLoopFullScale = 20;
      final options = VirtualDeviceOptions();
      options.stepsPerUnit = [1000.0];
      VirtualHeaters.configure(options, blueprint, [setup]);
      final harness = SimulationHarness(0.01);
      final runtime = harness.simulation.addRobot(blueprint, null, options);
      final outputs = VirtualHeaters(harness.simulation, runtime, 0, [setup]);
      final plant = WireSupplyPlant([for (i in 0...2) WireThermalSpec('wire-$i', 10, 0, 1, 0.2)], 20, 100);
      final heat = WireHeating(plant, outputs);
      final wrong = HeaterSetup("wire", "supply", 0, channel, nominalTuning());
      var refused = false;
      try WireHeating(plant, VirtualHeaters(harness.simulation, runtime, 0, [wrong])) catch (_:Exception)
        refused = true;
      check(refused, "a wire plant refuses temperature-controlled output");
      wrong.openLoopFullScale = 40;
      refused = false;
      try WireHeating(plant, VirtualHeaters(harness.simulation, runtime, 0, [wrong])) catch (_:Exception)
        refused = true;
      check(refused, "a wire plant refuses mismatched voltage units");
      var tick = 0;
      for (_ in 0...20) harness.step(Int64.ofInt(++tick));
      runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(900), Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
        | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {position: [0.0], velocity: [0.0], acceleration: [0.0]},
        [TrajectorySegment(Int64.ofInt(0), Int64.fromFloat(30e9), [[
          0.0,
          0.05
        ]])], {
          endsAtRest: true,
          events: [ProcessTimedEvent(Int64.ofInt(0), channel, Analog(10.0))]
        }), 1);
      for (_ in 0...200) {
        harness.step(Int64.ofInt(++tick));
        heat.step(0.01);
      }
      check(plant.volts == 10 && plant.temperature(0) > 20, "board output drives wire heating");
      plant.setConnected(1, false);
      final before = runtime.snapshot().q.get(0);
      for (_ in 0...100) {
        harness.step(Int64.ofInt(++tick));
        heat.step(0.01);
      }
      check(runtime.snapshot().q.get(0) > before + 0.01 && runtime.snapshot().faultCode == 0,
        "broken wire does not interrupt motion");
      check(heat.report().brokenWires.join(",") == "wire-1", "run report names the broken wire");
      final stock = Stock.box(StockLattice.covering(0, 0, 0, 0.01, 0.01, 0.01, 0.001), 0, 0, 0, 0.01, 0.01, 0.01);
      final tool = Tool.shaped(1, 0, CutterProfile.flat(0.001, 0.01));
      final sweep = WireSweep(Vec3(-0.001, -0.001, 0.005), Vec3(0.011, -0.001, 0.005),
        Vec3(-0.001, 0.011, 0.005), Vec3(0.011, 0.011, 0.005), 0.00025);
      final move = CutMove(tool, Wire(sweep), Cut, 0, Provenance(1, 1, 0));
      final volume = stock.volume();
      heat.cut(stock, 1, [move]);
      check(stock.volume() == volume, "broken wire leaves its slab uncut");
      final boundary = WireFoamThermalModel(0.2, 30);
      final coldPlant = WireSupplyPlant([WireThermalSpec("cold", 10, 0, 1, 0.2)], 20, 100);
      coldPlant.setFoamContact(0, boundary, 1, 0.1);
      final coldHeat = WireHeating(coldPlant, outputs);
      coldHeat.step(0);
      check(coldPlant.power(0) > 0 && coldPlant.temperature(0) == 20, "native output powers the cold modeled wire");
      coldHeat.cut(stock, 0, [move]);
      check(stock.volume() == volume, "a powered cold wire cannot remove a native stock slab");
      check(heat.cut(stock, 0, [move]).removedVolume() > 0, "intact powered wire cuts its slab");
      plant.setFoamContact(0, boundary, 1, 0.1);
      runtime.submitStop(2, emergency);
      for (_ in 0...100) {
        harness.step(Int64.ofInt(++tick));
        heat.step(0.01);
      }
      check(plant.volts == 0 && outputs.reading("wire").duty == 0, "every stop switches wire heat off");
      final residual = Stock.box(stock.lattice, 0, 0, 0, 0.01, 0.01, 0.01);
      check(plant.temperature(0) > 30 && heat.cut(residual, 0, [move]).removedVolume() > 0,
        "stored wire heat still removes a native slab after normal/emergency supply-off");
      for (_ in 0...1000) {
        harness.step(Int64.ofInt(++tick));
        heat.step(0.01);
      }
      final cooled = Stock.box(stock.lattice, 0, 0, 0, 0.01, 0.01, 0.01);
      final remaining = cooled.volume();
      heat.cut(cooled, 0, [move]);
      check(plant.temperature(0) < 30 && cooled.volume() == remaining, "a cooled wire stops removing native stock");
      residual.dispose();
      cooled.dispose();
      stock.dispose();
      harness.dispose();
    }
    println("Wire heating device: broken, powered-cold, hot, residual-heat and cooled native slab checks passed");
  }
}
