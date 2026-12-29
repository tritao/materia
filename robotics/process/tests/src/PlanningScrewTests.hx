import materia.collision.native.NativeCollisionWorld;
import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.simulation.KinematicScrewdrivingMotion;
import materia.process.screwdriving.simulation.PlanningScrewdriver;
import materia.process.screwdriving.simulation.PlanningScrewdriver.PlanningScrewdriverSetup;
import materia.robot.planning.KinematicCell;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Shared runner and actual canonical attachments; no physics session. */
class PlanningScrewTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }

  static function pose(x:Float, z:Float):Transform3 return Transform3.from(Vec3(x, 0, z), Quat.identity());

  public static function run():Void {
    for (mode in ["nominal", "missing-presence", "damaged", "angle", "stripped", "unseated", "invalid-sample"])
      trial(mode);
    println("Planning screwdriver: canonical pickup/feed/retention, rated capacity and fault gates passed without physics.");
  }

  static function trial(mode:String):Void {
    final cell = KinematicCell(NativeCollisionWorld(), 0.001);
    defer cell.dispose();
    final pickup = pose(0, 0.1);
    final entry = pose(0.2, 0.12);
    cell.add("driver", pose(0, 0.2));
    cell.add("screw", pickup);
    cell.add("support", pose(0.2, 0.1));
    final program = TighteningProgram({
      runDownSpeed: 10,
      finalSpeed: 1,
      targetTorque: 0.1,
      minimumAngle: 0,
      maximumAngle: mode == "angle" ? 0.01 : 2,
      runDownTorqueLimit: 0.05,
      finalTorqueLimit: 0.2,
      maximumRunDownAngle: 40,
      minimumStroke: 1,
      maximumStroke: 3
    });
    final device = PlanningScrewdriver({strokeMm: 14, maxSpeed: 20, maxTorque: 1, springRate: 1});
    var pickups = 0;
    var prepared = 0;
    var engaged = 0;
    var retained = 0;
    final binding:PlanningScrewdriverSetup = {slot: 1,
      program: program,
      joint: {
        leadMm: 1,
        runDownMm: 2,
        leadInMm: 0.1,
        maximumAxisAngle: 0.05,
        springRate: 1,
        prevailingTorque: 0.01,
        stiffnessNmPerRad: 1,
        stripTorque: mode == "stripped" ? 0.03 : 1
      },
      present: () -> mode != "missing-presence",
      pickup: () -> {
        check(cell.pose("driver").translation().sub(pickup.translation()).norm() < 1e-9,
          "Pickup must use its actual canonical socket");
        cell.attach("screw", "driver", Transform3.identity(), Transform3.identity(), 1e-9, 1e-9);
        pickups++;
      },
        geometry: () -> {
      check(prepared == 1 && cell.parent("screw") == "driver",
        "Geometry must follow the retained pickup and prepared entry");
      check(cell.pose("driver").translation().sub(entry.translation()).norm() < 1e-9,
        "Planning entry must not add physical preload penetration");
      return TighteningInput(screwPresent: true,
        vacuum: true,
        start: false,
        angle: 0,
        strokeMm: mode == "unseated" ? 0.0 : 2.0,
        radialErrorMm: mode == "invalid-sample" ? Math.NaN : 0.0,
        axialErrorMm: 0.0,
        axisAngle: 0.0,
        damagedLeadIn: mode == "damaged");
    },
      engage: () -> {
      engaged++;
    },
      advance: (advance, dt) -> {
      check(cell.parent("screw") == "driver", "Modeled feed must retain its canonical pickup");
      cell.observe("driver", ScrewPlan.along(entry, advance / 1000));
      cell.wait(dt);
    },
      retain: () -> {
      final active = device.process;
      check(active != null && active.reading().result == ScrewdriverContract.OK,
        "Only an accepted process may retain its screw");
      cell.attach("screw", "support", Transform3.identity(),
        cell.pose("support").inverse().compose(cell.pose("screw")), 1e-9, 1e-9);
      retained++;
    }
    };
    final invalid = PlanningScrewdriver({strokeMm: 14, maxSpeed: 5, maxTorque: 1, springRate: 1});
    rejects(() -> invalid.configure(binding), "A program above the actual rated speed must be refused");
    check(cell.timeSeconds == 0 && cell.parent("screw") == null,
      "Capacity refusal must not touch the scene or clock");
    device.configure(binding);
    final motion = KinematicScrewdrivingMotion(() -> cell.pose("driver"), (at, dt) -> {
      cell.observe("driver", at);
      cell.wait(dt);
    }, 1, 0.5);
    final runner = ScrewdrivingRunner(motion, device, binding.present, null, null, plan -> {
      check(cell.pose("driver").translation().sub(ScrewPlan.along(plan.entry, -plan.approach).translation()).norm()
        < 1e-9,
        "Entry qualification must occur after the actual work approach");
      prepared++;
    });
    runner.run(ScrewPlan({
      fastening: "joint",
      slot: 1,
      program: program,
      pickup: pickup,
      entry: entry,
      leadMm: 1,
      runDownMm: 2,
      approach: 0.01
    }));
    for (_ in 0...10000) {
      if (!runner.running()) break;
      final before = cell.timeSeconds;
      runner.update(0.01, device.reading());
      if (cell.timeSeconds == before) {
        device.update(0.01);
        if (cell.timeSeconds == before) cell.wait(0.01);
      }
    }
    if (mode == "nominal") {
      final result = runner.tighteningResult;
      check(runner.completed() && result != null && result.outcome == ScrewdriverContract.OK,
        'Nominal planning runner must finish: ${runner.failure()}');
      check(pickups == 1 && prepared == 1 && engaged == 1 && retained == 1 && cell.parent("screw") == "support",
        "Exactly one accepted screw must leave the driver for its identified support");
      final expected = ScrewPlan.along(entry, 0.002);
      check(cell.pose("screw").translation().sub(expected.translation()).norm() < 1e-9,
        "Canonical feed must follow modeled advancement to the seat");
      final relative = cell.pose("support").inverse().compose(cell.pose("screw"));
      cell.observe("support", pose(0.25, 0.15));
      check(cell.pose("screw").translation().sub(cell.pose("support").compose(relative).translation()).norm() < 1e-9,
        "The accepted attachment must follow the support after driver withdrawal");
    } else {
      check(!runner.completed() && runner.failure() != null && retained == 0,
        "A fault must not produce an accepted support attachment");
      if (mode == "missing-presence") {
        check(pickups == 0 && prepared == 0 && cell.parent("screw") == null,
          "Missing presence must refuse before pickup");
      }
      else {
        check(pickups == 1 && cell.parent("screw") == "driver",
          "Failed processes must preserve explicit retained ownership for rework");
        rejects(() -> device.configure(binding), "A failed held screw cannot silently start another job");
      }
      if (mode == "invalid-sample") check(engaged == 0, "Malformed geometry must refuse before the engagement event");
    }
  }
}
