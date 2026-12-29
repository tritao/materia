import SheetRouterSizing.RouterAxisSizing;
import materia.machine.motion.LinearDriveSizing;
import materia.machine.motion.LinearDriveSizing.LinearDriveInput;
import materia.machine.motion.RackDriveSizing;
import materia.machine.motion.PlanetaryReducer;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.transmission.HelicalPinion;
import materia.machine.motion.transmission.HelicalRack;
import materia.machine.motion.transmission.PreloadedPinionMount;
import materia.machine.component.ComponentValues;
import materia.robot.model.Actuator;
import materia.robot.model.DriveLoads;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.model.Transmission;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.motion.robot.PlanCheck;
import materia.motion.robot.PlanCheck.PlanCheckOptions;
import materia.motion.robot.TrajectoryStream.StreamSegments;
import materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind;
import std.Int64;

class SheetRouterSizingChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw "SR4 sizing: " + label;
  }
  static function near(a:Float, b:Float,
      label:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-9 * Math.max(1, Math.abs(b)),
    label + ": " + a + " vs " + b);
  static function reject(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function analytical():Void {
    final motor = ServoMotor.model("GENERIC-HV-SERVO-750W").rating;
    var input:LinearDriveInput = {
      massKg: 100,
      motors: 2,
      metresPerRadian: 0.015 / 5,
      efficiency: 0.9,
      rotaryInertiaKgM2: 0.00002,
      acceleration: 3,
      velocity: 0.5,
      strokeM: 0.1,
      cuttingForceN: 300,
      dragForceN: 30,
      gravityForceN: 0,
      rotaryDragNm: 0,
      reserve: 1.5
    };
    final result = LinearDriveSizing.demand(input, motor);
    near(result.reflectedLinearInertiaKgM2, 0.00045, "100 kg / two motors, 15 mm radius, 5:1 inertia hand calculation");
    near(result.externalInertiaKgM2, 0.00047, "gearbox input inertia is external, not rotor inertia");
    near(result.inertiaRatio, 0.00047 / 0.00012, "load/rotor inertia ratio");
    near(result.peakNm,
      315 * 0.003 / 0.9 + (0.00002 / 0.9 + 0.00012) * 1000,
      "load, loss and rotor acceleration torque hand calculation");
    var seconds = 0.0;
    var squares = 0.0;
    for (phase in result.phases) {
      seconds += phase.seconds;
      squares += phase.seconds * phase.torqueNm * phase.torqueNm;
    }
    near(result.rmsNm, Math.sqrt(squares / seconds), "time-weighted RMS");
    near(RackDriveSizing.beltCompliance(0.02, 0.1, 0.3, 100000), 6e-8, "two-span reduction belt hand calculation");
    final pinion = HelicalPinion();
    final rack = HelicalRack();
    final gear = PlanetaryReducer();
    final spring = PreloadedPinionMount();
    final compliance = RackDriveSizing.compliance(pinion, rack, gear, spring);
    final radius = pinion.pitchDiameter() / 2000;
    near(compliance.reducerMPerN, radius * radius / 12000, "output torsion reflected by pitch radius squared");
    near(compliance.hingeMPerN,
      Math.pow(Math.tan(pinion.transversePressureAngle()), 2) / (40000 * 0.49),
      "hinge lever and pressure angle projection");
    near(compliance.backlashM, 0.00004 + radius * 5 * Math.PI / (180 * 60), "rack plus gearbox reversal allowance");
    final first = RackDriveSizing.strength(pinion, 100);
    final four = RackDriveSizing.strength(pinion, 400);
    near(four.bendingMPa, 4 * first.bendingMPa, "Lewis load scaling");
    near(four.contactMPa, 2 * first.contactMPa, "Hertz square-root load scaling");
    final loaded = RackDriveSizing.strength(pinion, 100, 1.5, 400);
    check(loaded.contactMPa > first.contactMPa && loaded.bendingMPa > first.bendingMPa,
      "radial preload also loads opposing tooth flanks");
    check(RackDriveSizing.strength(pinion, 10000).failures.length > 0, "overloaded teeth fail the screen");
    reject(() -> {
      RackDriveSizing.strength(pinion, -1);
    }, "negative tooth force rejected");
    reject(() -> {
      RackDriveSizing.beltCompliance(0.02, 0.1, 0, 100000);
    }, "zero belt span rejected");
    input = input with {efficiency: 0};
    reject(() -> {
      LinearDriveSizing.demand(input, motor);
    }, "invalid efficiency rejected");
  }
  /** Independent one-axis reduction of the CAD sizing row, with actual assembled rack couplings.
   * It preserves translating mass, output rotary inertia, gearbox and rotor coordinates.
   */
  static function model(machine:SheetRouter, row:RouterAxisSizing, weak:Bool):RobotModel {
    final model = RobotModel("sheet-router-Y-sizing");
    final base = model.addLink(Link("base"));
    final table = model.addLink(Link("moving"));
    table.mass = row.movingMassKg;
    final slide = model.addJoint(Joint("y", JointType.Prismatic, base, table));
    slide.axis = [0, 1, 0];
    slide.limits = JointLimits(-1, 4, 1, 10000, 3);
    final definition = machine.definition();
    final rating = ServoMotor.model(weak ? "GENERIC-HV-SERVO-400W" : "GENERIC-HV-SERVO-750W").rating;
    for (side in ["Left", "Right"]) {
      final id = "pinionY" + side;
      final rotor = model.addLink(Link(id));
      rotor.mass = 0.1;
      rotor.inertiaTensor = [0.0, 0, 0, 0, 0.0, 0, 0, 0, row.rotatingOutputInertiaKgM2];
      final shaft = model.addJoint(Joint(id + "-turn", JointType.Continuous, base, rotor));
      shaft.limits = JointLimits(-1e9, 1e9);
      shaft.armature = (rating.rotorInertia + 0.00002) * 25;
      final defCouplings = definition.couplings;
      if (defCouplings == null) throw "Missing couplings";
      for (source in defCouplings) {
        if (source.target == shaft.id) {
          final coupling = JointCoupling(source.id, "y", shaft.id, source.ratio * 1000, 0);
          final stiffness = source.stiffness;
          final backlash = source.backlash;
          final efficiency = source.efficiency;
          if (stiffness == null || backlash == null || efficiency == null) throw "Missing assembled rack allowances";
          coupling.stiffness = stiffness * 1000;
          coupling.backlash = backlash / 1000;
          coupling.efficiency = efficiency;
          if (source.assumptions != null) {
            coupling.assumptions = [for (value in source.assumptions) {
              quantity: value.quantity, label: value.label
            }];
          }
          model.addCoupling(coupling);
        }
      }
      final actuator = Actuator(rating.designation + "-" + side,
        null,
        null,
        Transmission.SimpleTransmission(shaft.id, 5, 0)) {
          drive = ServoDrive(rating.ratedTorque,
            rating.peakTorque,
            rating.ratedSpeed,
            rating.maxSpeed,
            rating.rotorInertia,
            131072),
          efficiency = 0.95
        };
      model.addActuator(actuator);
    }
    return model;
  }
  static function planner(machine:SheetRouter, row:RouterAxisSizing):Void {
    final options = PlanCheckOptions {
      margin = 1 / SheetRouterSizing.RESERVE,
      steady = SteadyLoads(SheetRouterSizing.DRAG_N),
      cuttingForce = SheetRouterSizing.CUTTING_N,
      cuttingFeedLimit = 1,
      tolerance = 0.0002
    };
    final selected = model(machine,
      row, false);
    final checker = PlanCheck(selected, ["y"], options);
    final loads = checker.axisLoads();
    check(loads.length == 1 && loads[0].motors.length == 2,
      "PlanCheck recognizes two geared rack motors on one leader");
    final expectedRotor = (0.00012 + 0.00002) + row.rotatingOutputInertiaKgM2 / 25;
    near(loads[0].motors[0].rotorInertia, expectedRotor, "PlanCheck reflects joint armature to motor once");
    near(loads[0].motors[0].ratio, 5 * selected.couplings[0].ratio, "rack/reducer speed Jacobian");
    final result = checker.checkSegments(SizingCycle(), 4, 0.3);
    for (diagnostic in result.diagnostics) {
      check(diagnostic.kind != ServoPeakTorque
        && diagnostic.kind != ServoRatedTorque,
        "selected Y passes PlanCheck full-cycle torque screen at 3 m/s²");
    }
    options.cuttingForce = 600; // Explicit overload: reject both weak motors by name.
    final weak = PlanCheck(model(machine,
      row, true), ["y"], options).checkSegments(SizingCycle(), 4, 0.3);
    var named = 0;
    for (diagnostic in weak.diagnostics) {
      if (diagnostic.kind == ServoRatedTorque
        && diagnostic.subject.contains("400W")) {
        named++;
      }
    }
    check(named == 2, "both 400 W Y motors are rejected by name for the 600 N overloaded duty");
    options.cuttingForce = SheetRouterSizing.CUTTING_N;
    // A follower's drag is torque at that shaft, and must be divided by its motor reduction.
    selected.couplings[0].drag = 0.02;
    final withDrag = DriveLoads.forAxis(selected, "y");
    if (withDrag == null) throw "Missing Y drive load";
    near(withDrag.motors[0].drag, 0.02 / (5 * 0.95), "output drag reflected to the motor");
    options.tolerance = 1e-6;
    final inaccurate = PlanCheck(selected,
      ["y"], options).checkSegments(SizingCycle(), 4, 0.3);
    var accuracy = false;
    var assumed = false;
    for (diagnostic in inaccurate.diagnostics) {
      if (diagnostic.kind == Accuracy) {
        accuracy = true;
        for (label in diagnostic.assumed) {
          if (label.contains("hinge")) assumed = true;
        }
      }
    }
    check(accuracy && assumed, "PlanCheck accuracy includes named assumed mesh/reducer/hinge allowances");
  }
  public static function run():Void {
    analytical();
    for (length in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(length));
      final rows:Array<RouterAxisSizing> = [];
      var stated = 0;
      final rowsByAxis = Map<String, RouterAxisSizing>();
      for (axis in ["x", "y", "z"]) rowsByAxis.set(axis, SheetRouterSizing.report(machine, axis));
      for (joint in machine.definition().joints) {
        final spec = switch joint.id {
          case "pinionX-turn":
            {axis: "x", ratio: 7.5};
          case "pinionYLeft-turn", "pinionYRight-turn":
            {axis: "y", ratio: 5.0};
          case "screwZ-turn":
            {axis: "z", ratio: 1.0};
          case _:
            null;
        };
        if (spec == null) continue;
        final row = rowsByAxis.get(spec.axis);
        if (row == null) throw 'Missing sizing row for ${spec.axis}';
        final input:LinearDriveInput = row.input;
        final rated:Float = row.motorRatings.ratedNm;
        final peak:Float = row.motorRatings.peakNm;
        final statedRotor:Float = row.motorRatings.rotorInertiaKgM2;
        final rotor = Math.max(statedRotor, 1.5e-4);
        final q = input.metresPerRadian;
        final reflected = input.massKg / input.motors * q * q;
        final effective = rotor + (reflected + input.rotaryInertiaKgM2) / input.efficiency;
        final sustained = (input.cuttingForceN
          + input.dragForceN + input.gravityForceN) / input.motors * q / input.efficiency + input.rotaryDragNm;
        final headroom = peak - sustained - effective * input.acceleration / q;
        final slew = 2 * Math.PI * 1000 * Math.min(0.1 * rated, headroom);
        final expected = (slew / effective) / spec.ratio;
        final jerk = joint.limits.jerk;
        if (jerk == null) throw "Router position drive lost its stated jerk ceiling";
        near(jerk.maximum, expected, "SR4/current-loop jerk in output joint units, reducer counted once");
        check(jerk.source.contains("current loop 1 kHz") && jerk.source.contains("unselected/unmeasured"),
          "drive jerk retains its explicit commissioning assumption provenance");
        stated++;
      }
      check(stated == 4, "both Y drives, X and Z each carry sourced jerk");
      for (axis in ["x", "y", "z"]) {
        final row = SheetRouterSizing.report(machine, axis);
        rows.push(row);
        final failures = row.failures;
        check(failures.length == 0, axis + " selected sizing passes with 1.5 reserve: " + failures.join(", "));
        final input:LinearDriveInput = row.input;
        near(input.acceleration, 3, "screen at requested acceleration");
        check(row.demand.inertiaRatio > 0 && row.demand.rmsNm <= row.demand.peakNm, "finite inertia and RMS bounds");
        if (axis != "z") {
          final compliance = row.compliance;
          final accuracy = row.driveAccuracy;
          if (compliance == null || accuracy == null) throw axis + " sizing report missing its rack drive";
          check(compliance.stiffnessNPerM > 2e6,
            "drive stiffness exceeds the whole-machine target before structure is added");
          check(compliance.backlashM < 0.0001, "reported reversal allowance is below 0.1 mm");
          check(accuracy.cuttingAndReversalM <= 0.0001
            && accuracy.reservedAccelerationAndReversalM <= 0.0002,
            "static and accelerating drive budgets include reversal");
          final radius = cast(machine.component(axis == "x" ? "pinionX" : "pinionYLeft"),
            HelicalPinion).pitchDiameter() / 2000;
          near(input.metresPerRadian, radius / (axis == "x" ? 7.5 : 5), "selected axis ratio");
        } else {
          final screw = row.screw ?? throw "Z sizing report missing its screw";
          check(screw.criticalRpm >= row.demand.motorRpm, "selected Z rapid below fixed/free critical speed");
          check(screw.alternative20CriticalRpm > screw.criticalRpm,
            "larger root increases critical speed at the same support span");
        }
      }
      final x = rows[0];
      final y = rows[1];
      final z = rows[2];
      final xCompliance = x.compliance ?? throw "x sizing report missing its rack compliance";
      check(y.movingMassKg > x.movingMassKg && x.movingMassKg > z.movingMassKg, "moving masses include nested slides");
      final weak = LinearDriveSizing.demand(y.input,
        ServoMotor.model("GENERIC-HV-SERVO-400W").rating);
      var named = false;
      for (failure in weak.failures) {
        if (failure.contains("400W")) named = true;
      }
      check(named, "400 W Y fails CAD-mass duty screen by name");
      planner(machine, y);
      final definition = machine.definition();
      final old = machine.component("pinionXPreload");
      var before = 0.0;
      final defCouplings = definition.couplings;
      if (defCouplings == null) throw "Missing couplings";
      for (coupling in defCouplings) {
        if (coupling.id == "pinionX-rack") {
          final stiffness = coupling.stiffness;
          final backlash = coupling.backlash;
          if (stiffness == null || backlash == null) throw "Missing assembled rack allowances";
          before = stiffness;
          near(before * 1000, xCompliance.stiffnessNPerM, "assembled compliance reaches the planner in SI");
          near(backlash / 1000, xCompliance.backlashM, "assembled backlash reaches the planner in SI");
        }
      }
      // The router's radial preloads are carriers that hold the motor: a spring edit swaps in the same carrier on another spring.
      function respring(member:String, spring:PreloadedPinionMount):Void {
        final carrier = cast(machine.component(member), materia.machine.motion.transmission.RadialPinionCarrier);
        machine.replaceComponent(member,
          materia.machine.motion.transmission.RadialPinionCarrier(carrier.purchaseNumber, carrier.motor, spring,
          carrier.axialCentre));
      }
      respring("pinionXPreload", PreloadedPinionMount());
      final updatedCouplings = machine.definition().couplings;
      if (updatedCouplings == null) throw "Missing couplings";
      for (coupling in updatedCouplings) {
        if (coupling.id == "pinionX-rack") {
          check(coupling.stiffness
            != null && coupling.stiffness < before / 50,
            "part edit rebuilds hinge stiffness");
        }
      }
      machine.replaceComponent("pinionXPreload", old);
      respring("pinionYLeftPreload", PreloadedPinionMount(ComponentValues().setNumber("springForce", 10)));
      final inadequate = SheetRouterSizing.report(machine,
        "y");
      var preloadRejected = false;
      final failures = inadequate.failures;
      for (failure in failures) {
        if (failure.indexOf("preload:") == 0) preloadRejected = true;
      }
      check(preloadRejected, "preload below reserved peak separating force is rejected");
      for (record in machine.describe().machine.transmissions) {
        if (record.coupling == "pinionX-rack") {
          final saved:materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord =
            std.wire.JsonWire
            .decode<materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord>(std.wire.JsonWire
            .encode(record)).unwrap();
          check(saved.rackReducer == record.rackReducer && saved.rackPreload == record.rackPreload,
            "rack allowance owners survive wire roundtrip");
          final copy = materia.machine.assembly.DriveSystem.copyTransmission(record, id -> "nested/" + id);
          check(copy.rackReducer == "nested/pinionXReducer" && copy.rackPreload == "nested/pinionXPreload",
            "rack allowance owners survive namespace copying");
        }
      }
    }
    println("Sheet router SR4: " + assertions + " assertions passed");
  }
  public static function main():Void {
    run();
    if (!std.process.Environment.arguments().contains("--checks-only")) SheetRouterSizing.main();
  }
}

/** Loaded 100 mm out-and-back at 3 m/s² / 0.5 m/s, followed by a 1 s dwell.
 * Thermal RMS must include the declared duty, rather than treating a single
 * acceleration chunk as the entire repeating cycle. */
private class SizingCycle implements StreamSegments {
  final durations:Array<Float> = [1 / 6, 1 / 30, 1 / 6, 1 / 6, 1 / 30, 1 / 6, 1];
  final positions:Array<Float> = [0, 1 / 24, 7 / 120, 0.1, 7 / 120, 1 / 24, 0];
  final velocities:Array<Float> = [0, 0.5, 0.5, 0, -0.5, -0.5, 0];
  final accelerations:Array<Float> = [3, 0, -3, -3, 0, 3, 0];
  public function new() {}
  public function count():Int return durations.length;
  public function jointCount():Int return 1;
  public function startNs(index:Int):Int64 {
    var seconds = 0.0;
    for (i in 0...index) seconds += durations[i];
    return (seconds * 1e9).round().toInt64();
  }
  public function durationNs(index:Int):Int64 return (durations[index] * 1e9).round().toInt64();
  public function degree(index:Int):Int return 2;
  public function coefficient(index:Int, joint:Int, power:Int):Float return switch (power) {
    case 0:
      positions[index];
    case 1:
      velocities[index];
    case 2:
      accelerations[index] / 2;
    default:
      0;
  };
}
