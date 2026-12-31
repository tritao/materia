package app;

import BendingPartPlan;
import NativeKitSim;
import materia.cad.modeling.Location;
import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.process.AirBending;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.process.pressbrake.PressBendFollowTarget;
import materia.machine.process.pressbrake.PressCarrier;
import materia.machine.process.pressbrake.SimulatedSheet;
import materia.machine.process.pressbrake.SimulatedSheetStroke;
import materia.process.pressbrake.PressBrakeDevice.PressBrakeFeedback;
import materia.scene.Scene;
import materia.sim.MotionType;
import materia.sim.MujocoSimWorld;
import materia.sim.SimSession;
import materia.sim.SimShape;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** A scripted contact image isolates stroke ownership and sheet physics from the cell's real registration test. */
class BendingStrokeTests {
  public static function main():Void {
    app.desktop.BuiltinWorkbenches.install();
    run();
  }

  public static function run():Void {
    final reference = BendingPartPlan(1);
    final source = reference.sheet;
    final bend = source.bends()[0];
    final press = PressGeometry.of(reference.press);
    final station = press.stations()[0];
    final tooling = press.installedStation(station.id).processTooling();
    final orientation = BendOrientation(true, false, 0);
    final setup = switch reference.plan() {
      case Planned(program): program.steps()[0].setup;
      case _: throw "Contact-frame check needs the reference part's geometric bend program";
    };
    final plannedContact = setup.stroke()[0];
    final physicalContact = PressSheetPose.manufactured(source, source.flat(), bend.id, tooling,
      press.station(setup.station), setup.orientation);
    for (wall in source.walls()) {
      final planned = transform(plannedContact.wall(wall.id));
      final physical = transform(physicalContact.wall(wall.id));
      near(planned.translation().sub(physical.translation()).norm(), 0, 0.00005,
        "Planned preparation and physical contact must use the same initial wall pose");
      near(planned.rotation().angularDistance(physical.rotation()), 0, 0.0001,
        "Planned preparation and physical contact must use the same wall rotation");
    }
    final process = AirBending().predict(source.material, tooling, bend.angle, bend.edgeA.span.length());
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 0.001, physicsSubsteps: 5});
    final session = SimSession(scene, world.nativeHandle());
    final carrier = session.createObject(MotionType.Static, SimShape.box(3, 3, 0.1), Transform3(0, 0, -0.1));
    final carrierBody = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), carrier.handle);
    if (carrierBody.status != 0) throw "Stroke fixture carrier has no native body";
    final stock = SimulatedSheet.atContact(session, source, source.flat(), {
      bend: bend.id,
      tooling: tooling,
      station: station,
      orientation: orientation,
      pressFrame: Transform3.identity()
    }, {
      density: 7850
    });
    final grip = SheetGrip(source.walls()[0].id, Vec2(9, 9), true);
    final gripFromTcp = Transform3.from(Vec3(0.003, -0.007, 0.0001),
      Quat.fromAxisAngle(Vec3(0, 0, 1), 0.2));
    final stroke = SimulatedSheetStroke(source, stock, {
      bend: bend.id,
      tooling: tooling,
      station: station,
      orientation: orientation,
      worldFromPress: Transform3.identity(),
      baseFromWorld: Transform3.identity(),
      carrier: PressCarrier.ofObject(session, carrier)
    }, {
      grip: grip,
      gripFromTcp: gripFromTcp
    }, {
      distance: 0.00005,
      angle: 0.0001
    });
    final initial = PressSheetPose.manufactured(source, stock.state(), bend.id, tooling, station, orientation);
    final gap = station.openTipHeight - station.dieTopHeight;
    final waiting = stroke.atRamPosition(gap + initial.depth - 0.05);
    final contactTcp = stroke.contactGripPose().compose(gripFromTcp);
    near(waiting.translation().sub(contactTcp.translation()).norm(), 0, 0.00005,
      "Clamp acknowledgement before physical contact keeps the free flat grip target");
    stroke.update(feedback(gap + initial.depth, false), true, false);
    if (stroke.heldByPress() || session.objectCarrier(stock.root).rawValue != 0)
      throw "Ram travel alone must not transfer the stock without a tool-contact observation";
    stroke.update(feedback(gap + initial.depth, false), false, true);
    if (stroke.heldByPress()) throw "Tool contact without an active loading request must not start a stroke";
    stroke.update(feedback(gap + initial.depth, false), true, true);
    session.step();
    // The measured clamp can settle just above contact while the backgauge withdraws.
    // Neither the physical sheet nor the shared follow target may extrapolate a negative bend.
    stroke.update(feedback(gap + initial.depth - 0.05, false), true, true);
    session.step();
    if (!stroke.heldByPress() || session.objectCarrier(stock.root).rawValue != carrierBody.out_body.rawValue)
      throw "Pre-contact ram settling must preserve the press's stroke ownership";
    near(stock.measuredAngle(bend.id), 0, Math.PI / 1800, "An unloaded punch cannot bend the sheet backwards");
    final settled = stroke.atRamPosition(gap + initial.depth - 0.05);
    near(settled.translation().sub(contactTcp.translation()).norm(), 0, 0.00005,
      "Ram settling above contact keeps the registered follow target");
    near(settled.rotation().angularDistance(contactTcp.rotation()), 0, 0.0001,
      "Ram settling above contact keeps the registered tool rotation");
    var worst = 0.0;
    for (i in 0...101) {
      final angle = process.loadedAngle * i / 100;
      final actual = source.flat().set(bend.id, angle);
      final pose = PressSheetPose.manufactured(source, actual, bend.id, tooling, station, orientation);
      stroke.update(feedback(gap + pose.depth, false), true, true);
      session.step();
      if (!stroke.heldByPress() || session.objectCarrier(stock.root).rawValue != carrierBody.out_body.rawValue)
        throw "A registered contact stroke must retain motion ownership on its press carrier";
      near(stock.measuredAngle(bend.id), angle, Math.PI / 1800,
        "Measured depth drives the physical bend within 0.1 degrees");
      final predicted = stroke.atRamPosition(gap + pose.depth);
      final measuredTcp = stock.wallFrame(grip.wall).compose(transform(grip.localFrame(source))).compose(gripFromTcp);
      worst = Math.max(worst, predicted.translation().sub(measuredTcp.translation()).norm());
      near(predicted.rotation().angularDistance(measuredTcp.rotation()), 0, 0.0001,
        "Measured held-tool rotation follows the same physical stock");
    }
    if (worst > 0.00005) throw 'Physical stroke and its follow target disagree by $worst m';
    final loaded = stock.measuredAngle(bend.id);
    stroke.update(feedback(gap + initial.depth, false), false, true);
    session.step();
    near(stock.measuredAngle(bend.id), loaded, Math.PI / 1800,
      "Opening holds the loaded shape until measured decompression");
    stroke.update(feedback(gap + initial.depth, true), false, true);
    final released = stroke.releasedAngle;
    if (released == null || !stroke.released() || stroke.heldByPress())
      throw "Measured decompression must release exactly one stroke";
    final releasedPose = stroke.releasedGripPose();
    session.step();
    final loadedState = source.flat();
    loadedState.set(bend.id, loaded);
    final unloadedState = source.flat();
    unloadedState.set(bend.id, released);
    final loadedPose = PressSheetPose.manufactured(source, loadedState, bend.id, tooling, station, orientation);
    final unloadedPose = loadedPose.withStateAtRoot(source, unloadedState);
    final predictedRelease = PressBendFollowTarget.atPose(source, unloadedPose, grip, Transform3.identity(),
      gripFromTcp);
    near(predictedRelease.translation().sub(releasedPose.translation()).norm(), 0, 0.00005,
      "Opening preflight uses the native release's fixed root placement");
    near(predictedRelease.rotation().angularDistance(releasedPose.rotation()), 0, 0.0001,
      "Opening preflight uses the native release's material orientation");
    final releasedTcp = stock.wallFrame(grip.wall).compose(transform(grip.localFrame(source))).compose(gripFromTcp);
    near(releasedPose.translation().sub(releasedTcp.translation()).norm(), 0, 0.00005,
      "Released target follows the actual root and rebuilt stock state");
    near(stock.measuredAngle(bend.id), released, Math.PI / 1800, "Native stock carries its actual released angle");
    near(released, bend.angle, Math.PI / 1800, "Nominal unloading agrees with the actual stock's process");
    stroke.update(feedback(0, true), false, false);
    if (stroke.releasedAngle != released)
      throw "A repeated decompression image must not release or rebuild the stock again";

    final displaced = SimulatedSheet.atContact(session, source, source.flat(), {
      bend: bend.id,
      tooling: tooling,
      station: station,
      orientation: orientation,
      pressFrame: Transform3.from(Vec3(0.001, 0, 0), Quat.identity())
    }, {
      density: 7850
    });
    final unregistered = SimulatedSheetStroke(source, displaced, {
      bend: bend.id,
      tooling: tooling,
      station: station,
      orientation: orientation,
      worldFromPress: Transform3.identity(),
      baseFromWorld: Transform3.identity(),
      carrier: PressCarrier.ofObject(session, carrier)
    }, {
      grip: grip,
      gripFromTcp: Transform3.identity()
    }, {
      distance: 0.00005,
      angle: 0.0001
    });
    var rejected = false;
    try unregistered.update(feedback(gap + initial.depth, false), true, true)
    catch (error:SheetDiagnosis) {
      if (error.code != "press.sheet-registration") throw error;
      rejected = true;
    }
    if (!rejected || session.objectCarrier(displaced.root).rawValue != 0)
      throw "Misregistered stock must fail without snapping to the press or transferring ownership";
    displaced.dispose();
    stock.dispose();
    // A picked blank reaches the press far from its creation frame. Repartitioned
    // bend patches must start there, without a one-tick flight from the source table.
    final destination = Transform3.from(Vec3(1, 1, 0.5), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.4));
    final origin = Transform3.from(Vec3(-1, -1, 0.5), Quat.identity());
    final moved = SimulatedSheet.atContact(session, source, source.flat(), {
      bend: bend.id,
      tooling: tooling,
      station: station,
      orientation: orientation,
      pressFrame: origin
    }, {
      density: 7850
    });
    final flat = source.evaluate(source.flat());
    final pressContact = PressSheetPose.manufactured(source, source.flat(), bend.id, tooling, station, orientation);
    final rootTarget = destination.compose(transform(pressContact.placement))
      .compose(transform(moved.physicalParts()[0].geometry.frame(flat)));
    final binding = PressCarrier.ofObject(session, carrier);
    binding.hold(moved.root, binding.pose().inverse().compose(rootTarget));
    session.step();
    moved.beginStroke(bend.id, tooling, station, orientation, destination, binding);
    var patches = 0;
    for (part in moved.physicalParts()) {
      if (part.geometry.bend != 0) {
        final expected = destination.compose(transform(pressContact.placement))
          .compose(transform(part.geometry.frame(flat)));
        final measured = session.objectPose(part.object);
        near(measured.translation().sub(expected.translation()).norm(), 0, 0.00005,
          "New bend patches must be created at the measured stock placement before physics");
        near(measured.rotation().angularDistance(expected.rotation()), 0, 0.0001,
          "New bend patches must retain the moved stock rotation");
        patches++;
      }
    }
    if (patches == 0) throw "Moved-stock regression needs newly partitioned bend patches";
    session.step();
    near(moved.measuredAngle(bend.id), 0, Math.PI / 1800, "Starting a moved blank must retain its flat material state");
    moved.release();
    session.step();
    for (part in moved.physicalParts()) {
      final expected = destination.compose(transform(pressContact.placement))
        .compose(transform(part.geometry.frame(flat)));
      final measured = session.objectPose(part.object);
      near(measured.translation().sub(expected.translation()).norm(), 0, 0.00005,
        "Releasing moved stock must preserve its rigid child offsets");
    }
    session.reset();
    moved.reset();
    for (part in moved.physicalParts()) {
      final expected = origin.compose(transform(pressContact.placement))
        .compose(transform(part.geometry.frame(flat)));
      final measured = session.objectPose(part.object);
      near(measured.translation().sub(expected.translation()).norm(), 0, 0.00005,
        "Resetting moved stock must restore its original creation placement");
    }
    moved.dispose();
    session.dispose();
    world.dispose();
    scene.dispose();
    println('Physical sheet stroke ownership and shared follow target passed: $worst m');
  }

  static function feedback(ram:Float, decompressed:Bool):PressBrakeFeedback
    return PressBrakeFeedback({
      ready: false,
      backgaugeInPosition: true,
      atTop: false,
      clamping: !decompressed,
      atBottom: false,
      decompressed: decompressed,
      alarm: false,
      alarmCode: 0,
      ramPositionMm: ram,
      fingerLeft: true,
      fingerRight: true
    });

  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void {
    if (Math.abs(actual - expected) > tolerance) throw '$message: $actual / $expected';
  }

  static function transform(location:Location):Transform3 {
    final plane = location.plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
