package app;

import BendingPartPlan;
import NativeKitSim;
import cadkit.modeling.Location;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.process.AirBending;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.process.pressbrake.PressBendFollowTarget;
import machinekit.process.pressbrake.PressCarrier;
import machinekit.process.pressbrake.SimulatedSheet;
import machinekit.process.pressbrake.SimulatedSheetStroke;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import processkit.tool.PressBrakeDevice.PressBrakeFeedback;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;

/** A scripted contact image isolates stroke ownership and sheet physics from the cell's real registration test. */
class BendingStrokeTests {
  public static function main():Void run();

  public static function run():Void {
    var reference = new BendingPartPlan(1), source = reference.sheet, bend = source.bends()[0];
    var press = PressGeometry.of(reference.press), station = press.stations()[0];
    var tooling = press.installedStation(station.id).processTooling(),
      orientation = new BendOrientation(true, false, 0);
    var setup = switch reference.plan() {
      case Planned(program): program.steps()[0].setup;
      case _: throw "Contact-frame check needs the reference part's geometric bend program";
    };
    var plannedContact = setup.stroke()[0];
    var physicalContact = PressSheetPose.manufactured(source, source.flat(), bend.id, tooling,
      press.station(setup.station), setup.orientation);
    for (wall in source.walls()) {
      var planned = transform(plannedContact.wall(wall.id)), physical = transform(physicalContact.wall(wall.id));
      near(planned.translation().sub(physical.translation()).norm(), 0, 0.00005,
        "Planned preparation and physical contact must use the same initial wall pose");
      near(planned.rotation().angularDistance(physical.rotation()), 0, 0.0001,
        "Planned preparation and physical contact must use the same wall rotation");
    }
    var process = new AirBending().predict(source.material, tooling, bend.angle, bend.edgeA.span.length());
    var scene = Scene.create(), world = MujocoSimWorld.create(scene, {timestep: 0.001, physicsSubsteps: 5});
    var session = new SimSession(scene, world.nativeHandle());
    var carrier = session.createObject(MotionType.Static, SimShape.box(3, 3, 0.1), new Transform3(0, 0, -0.1));
    var carrierBody = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), carrier.handle);
    if (carrierBody.status != 0) throw "Stroke fixture carrier has no native body";
    var stock = SimulatedSheet.atContact(session, source, source.flat(), bend.id, tooling, station, orientation,
      Transform3.identity(), 7850);
    var grip = new SheetGrip(source.walls()[0].id, new Vec2(9, 9), true);
    var gripFromTcp = Transform3.from(new Vec3(0.003, -0.007, 0.0001),
      Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.2));
    var stroke = new SimulatedSheetStroke(source, stock, bend.id, tooling, station, orientation, Transform3.identity(),
      Transform3.identity(), PressCarrier.ofObject(session, carrier), grip, gripFromTcp, 0.00005, 0.0001);
    var initial = PressSheetPose.manufactured(source, stock.state(), bend.id, tooling, station, orientation);
    var gap = station.openTipHeight - station.dieTopHeight;
    var waiting = stroke.atRamPosition(gap + initial.depth - 0.05);
    var contactTcp = stroke.contactGripPose().compose(gripFromTcp);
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
    var settled = stroke.atRamPosition(gap + initial.depth - 0.05);
    near(settled.translation().sub(contactTcp.translation()).norm(), 0, 0.00005,
      "Ram settling above contact keeps the registered follow target");
    near(settled.rotation().angularDistance(contactTcp.rotation()), 0, 0.0001,
      "Ram settling above contact keeps the registered tool rotation");
    var worst = 0.0;
    for (i in 0...101) {
      var angle = process.loadedAngle * i / 100;
      var actual = source.flat().set(bend.id, angle);
      var pose = PressSheetPose.manufactured(source, actual, bend.id, tooling, station, orientation);
      stroke.update(feedback(gap + pose.depth, false), true, true);
      var stepped = session.step();
      if (!stroke.heldByPress() || session.objectCarrier(stock.root).rawValue != carrierBody.out_body.rawValue)
        throw "A registered contact stroke must retain motion ownership on its press carrier";
      near(stock.measuredAngle(bend.id), angle, Math.PI / 1800,
        "Measured depth drives the physical bend within 0.1 degrees");
      var predicted = stroke.atRamPosition(gap + pose.depth);
      var measuredTcp = stock.wallFrame(grip.wall).compose(transform(grip.localFrame(source))).compose(gripFromTcp);
      worst = Math.max(worst, predicted.translation().sub(measuredTcp.translation()).norm());
      near(predicted.rotation().angularDistance(measuredTcp.rotation()), 0, 0.0001,
        "Measured held-tool rotation follows the same physical stock");
    }
    if (worst > 0.00005) throw 'Physical stroke and its follow target disagree by $worst m';
    var loaded = stock.measuredAngle(bend.id);
    stroke.update(feedback(gap + initial.depth, false), false, true);
    var held = session.step();
    near(stock.measuredAngle(bend.id), loaded, Math.PI / 1800,
      "Opening holds the loaded shape until measured decompression");
    stroke.update(feedback(gap + initial.depth, true), false, true);
    var released = stroke.releasedAngle;
    if (released == null || !stroke.released() || stroke.heldByPress())
      throw "Measured decompression must release exactly one stroke";
    var releasedPose = stroke.releasedGripPose(), afterRelease = session.step();
    var loadedState = source.flat();
    var retainedLoad = loadedState.set(bend.id, loaded);
    var unloadedState = source.flat();
    var retainedRelease = unloadedState.set(bend.id, released);
    var loadedPose = PressSheetPose.manufactured(source, loadedState, bend.id, tooling, station, orientation);
    var unloadedPose = loadedPose.withStateAtRoot(source, unloadedState);
    var predictedRelease = PressBendFollowTarget.atPose(source, unloadedPose, grip, Transform3.identity(), gripFromTcp);
    near(predictedRelease.translation().sub(releasedPose.translation()).norm(), 0, 0.00005,
      "Opening preflight uses the native release's fixed root placement");
    near(predictedRelease.rotation().angularDistance(releasedPose.rotation()), 0, 0.0001,
      "Opening preflight uses the native release's material orientation");
    var releasedTcp = stock.wallFrame(grip.wall).compose(transform(grip.localFrame(source))).compose(gripFromTcp);
    near(releasedPose.translation().sub(releasedTcp.translation()).norm(), 0, 0.00005,
      "Released target follows the actual root and rebuilt stock state");
    near(stock.measuredAngle(bend.id), released, Math.PI / 1800, "Native stock carries its actual released angle");
    near(released, bend.angle, Math.PI / 1800, "Nominal unloading agrees with the actual stock's process");
    stroke.update(feedback(0, true), false, false);
    if (stroke.releasedAngle != released)
      throw "A repeated decompression image must not release or rebuild the stock again";

    var displaced = SimulatedSheet.atContact(session, source, source.flat(), bend.id, tooling, station, orientation,
      Transform3.from(new Vec3(0.001, 0, 0), Quat.identity()), 7850);
    var unregistered = new SimulatedSheetStroke(source, displaced, bend.id, tooling, station, orientation,
      Transform3.identity(), Transform3.identity(), PressCarrier.ofObject(session, carrier), grip,
      Transform3.identity(), 0.00005, 0.0001);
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
    var destination = Transform3.from(new Vec3(1, 1, 0.5), Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.4));
    var origin = Transform3.from(new Vec3(-1, -1, 0.5), Quat.identity());
    var moved = SimulatedSheet.atContact(session, source, source.flat(), bend.id, tooling, station, orientation, origin,
      7850);
    var flat = source.evaluate(source.flat());
    var pressContact = PressSheetPose.manufactured(source, source.flat(), bend.id, tooling, station, orientation);
    var rootTarget = destination.compose(transform(pressContact.placement))
      .compose(transform(moved.physicalParts()[0].geometry.frame(flat)));
    var binding = PressCarrier.ofObject(session, carrier);
    binding.hold(moved.root, binding.pose().inverse().compose(rootTarget));
    session.step();
    moved.beginStroke(bend.id, tooling, station, orientation, destination, binding);
    var patches = 0;
    for (part in moved.physicalParts()) if (part.geometry.bend != 0) {
      var expected = destination.compose(transform(pressContact.placement))
        .compose(transform(part.geometry.frame(flat)));
      var measured = session.objectPose(part.object);
      near(measured.translation().sub(expected.translation()).norm(), 0, 0.00005,
        "New bend patches must be created at the measured stock placement before physics");
      near(measured.rotation().angularDistance(expected.rotation()), 0, 0.0001,
        "New bend patches must retain the moved stock rotation");
      patches++;
    }
    if (patches == 0) throw "Moved-stock regression needs newly partitioned bend patches";
    session.step();
    near(moved.measuredAngle(bend.id), 0, Math.PI / 1800, "Starting a moved blank must retain its flat material state");
    moved.release();
    session.step();
    for (part in moved.physicalParts()) {
      var expected = destination.compose(transform(pressContact.placement))
        .compose(transform(part.geometry.frame(flat)));
      var measured = session.objectPose(part.object);
      near(measured.translation().sub(expected.translation()).norm(), 0, 0.00005,
        "Releasing moved stock must preserve its rigid child offsets");
    }
    session.reset();
    moved.reset();
    for (part in moved.physicalParts()) {
      var expected = origin.compose(transform(pressContact.placement))
        .compose(transform(part.geometry.frame(flat)));
      var measured = session.objectPose(part.object);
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
    return new PressBrakeFeedback(false, true, false, !decompressed, false, decompressed, false, 0, ram, true, true);

  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void {
    if (Math.abs(actual - expected) > tolerance) throw '$message: $actual / $expected';
  }

  static function transform(location:Location):Transform3 {
    var plane = location.plane, p = plane.origin, x = plane.xDirection, y = plane.yDirection, z = plane.normal;
    return Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
