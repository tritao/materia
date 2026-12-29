import NativeKitSim;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.machine.pressbrake.ToolProfile;
import materia.machine.pressbrake.ToolProfiles;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.ManufacturedSheetMotion;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.pressbrake.planning.PressStationGeometry;
import materia.machine.pressbrake.planning.SheetBodyGeometry;
import materia.machine.process.pressbrake.PressCarrier;
import materia.machine.process.pressbrake.SheetSuctionPayload;
import materia.machine.process.pressbrake.SimulatedSheet;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import std.Int64;

/** Focused physical-adapter checks. Actual hydraulic press integration is a separate acceptance gate. */
class SheetSimulationChecks {
  static var checks:Int = 0;

  static function near(actual:Float, expected:Float, tolerance:Float, label:String):Void {
    checks++;
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > tolerance)
      throw label + ": " + actual + " != " + expected;
  }

  public static function main():Void {
    checkStatePatches();
    checkSignedContactMotion();
    final steel = exercise("A", 1.5, 7850, 400, 250, 205000);
    final aluminium = exercise("B", 1, 2700, 228, 193, 70000);
    checks++;
    if (aluminium <= steel) throw "Material B must spring back further than material A";
    trace("Sheet physical adapter checks passed (" + checks + " assertions)");
  }

  static function checkStatePatches():Void {
    final sheet = SheetDemoParts.p3();
    final flat = sheet.flat();
    final worstCase = SheetBodyGeometry.of(sheet);
    final compact = SheetBodyGeometry.atState(sheet, flat);
    checks++;
    if (compact.length != sheet.walls().length + sheet.bends().length)
      throw "A rectangular flat bend must remain one exact physical patch";
    var volume = 0.0;
    var compactVolume = 0.0;
    for (part in worstCase) volume += part.properties.volume;
    for (part in compact) compactVolume += part.properties.volume;
    near(compactVolume, volume, volume * 1e-9, "Flat coalescing conserves developed volume and mass");
    final activeBend = sheet.bends()[0].id;
    final unrestricted = SheetBodyGeometry.atState(sheet, flat, 0.05, activeBend);
    final strip = [for (part in unrestricted) if (part.bend == activeBend) part];
    checks++;
    if (strip.length < 3 || !strip[0].sharesBendInterface(strip[1]) || !strip[1].sharesBendInterface(strip[0]))
      throw "Adjacent strip partitions share an internal material interface symmetrically";
    checks++;
    if (strip[0].sharesBendInterface(strip[strip.length - 1]))
      throw "Distant strip partitions must retain collision checks";
    for (wall in unrestricted) {
      if (wall.wall != 0) {
        checks++;
        if (wall.sharesBendInterface(strip[0]) || strip[0].sharesBendInterface(wall))
          throw "Walls must retain their physical contacts with strips and other walls";
      }
    }
    for (part in unrestricted) {
      if (part.bend != 0 && part.bend != activeBend) {
        checks++;
        if (strip[0].sharesBendInterface(part) || part.sharesBendInterface(strip[0]))
          throw "Separate bend regions must retain collision checks";
      }
    }
    final limited = SheetBodyGeometry.atState(sheet, flat, 0.05, activeBend, 1.7);
    checks++;
    if (limited.length >= unrestricted.length)
      throw "A smaller tooling travel envelope must avoid unnecessary physical patches";
    final limitState = flat.copy().set(activeBend, sheet.bends()[0].angle < 0 ? -1.7 : 1.7);
    final limitEvaluation = sheet.evaluate(limitState);
    var limitedVolume = 0.0;
    for (part in limited) {
      part.frame(limitEvaluation);
      limitedVolume += part.properties.volume;
      checks++;
      if (part.error > 0.05) throw "Tool-limited patches must retain the full geometric error guarantee";
    }
    near(limitedVolume, volume, volume * 1e-9, "Tool-limited patching conserves material at maximum travel");
    for (bend in sheet.bends()) {
      final state = flat.copy().set(bend.id, bend.angle * 1.01);
      final next = sheet.bends()[0].id == bend.id ? sheet.bends()[1] : sheet.bends()[0];
      final patches = SheetBodyGeometry.atState(sheet, state, 0.05, next.id);
      var total = 0.0;
      var active = 0;
      var previous = 0;
      for (part in patches) {
        total += part.properties.volume;
        checks++;
        if (part.error > 0.05) throw "Adaptive patches must retain the physical geometry tolerance";
        part.frame(sheet.evaluate(state));
        if (part.bend == next.id) active++;
        if (part.bend == bend.id) previous++;
      }
      near(total, volume, volume * 1e-9, "Repartitioning preserves all material after signed earlier bends");
      checks++;
      if (active <= 1 || previous <= 1) throw "Both the earlier curve and the next stroke need resolved geometry";
    }
  }

  static function checkSignedContactMotion():Void {
    final sheet = SheetDemoParts.p3();
    final bends = sheet.bends();
    final tooling = ProcessTooling("acute", "v12", 0.6, Math.PI / 6, 12, Math.PI / 6, 1);
    final station = PressStationGeometry("v12", 400, 0, 480);
    for (bend in bends) {
      for (reverse in [false, true]) {
        final other = bends[0].id == bend.id ? bends[1] : bends[0];
        final prior = other.angle * 1.01;
        final initial = sheet.flat().set(other.id, prior);
        final orientation = BendOrientation(bend.angle > 0, reverse, 20);
        final motion = ManufacturedSheetMotion(sheet, initial, bend.id, tooling, station, orientation);
        for (fraction in [0.0, 0.2, 0.6, 1.0]) {
          final angle = bend.angle * fraction;
          final actual = initial.copy().set(bend.id, angle);
          final contact = PressSheetPose.manufactured(sheet, actual, bend.id, tooling, station, orientation);
          final observed = motion.atDepth(contact.depth);
          near(observed.evaluation.bend(bend.id).angle, angle, 1e-9,
            "Signed depth inversion survives reversed insertion");
          near(observed.evaluation.bend(other.id).angle, prior, 1e-12,
            "The next stroke preserves prior manufacturing error");
        }
      }
    }
  }

  static function exercise(id:String, thickness:Float, density:Float, uts:Float, yield:Float, youngs:Float):Float {
    final punch = ToolingCatalogue.acute();
    final die = ToolingCatalogue.dies()[1];
    final tooling = ProcessTooling(punch.id, die.id, punch.tipRadius, punch.includedAngle, die.groove.vWidth,
      die.groove.includedAngle, die.groove.shoulderRadius);
    final rule = ProcessBendRule(tooling);
    final stock = SheetMaterial(id, thickness, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: rule,
      mechanical: {
        uts: uts,
        yield: yield,
        youngs: youngs
      }
    });
    final sheet = SheetDemoParts.p1(stock);
    final bend = sheet.bends()[0];
    final process = rule.predict(stock, bend.angle, bend.edgeA.span.length());
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 0.001, physicsSubsteps: 5});
    final session = SimSession(scene, world.nativeHandle());
    final floor = session.createObject(MotionType.Static, SimShape.box(3, 3, 0.1), Transform3(0, 0, -0.1));
    final diePieces:Array<Array<Float>> = [];
    for (piece in ToolProfiles.collisionSection(ToolProfile.SingleV(die), 0.01).convexPieces()) {
      final vertices:Array<Float> = [];
      for (x in [0.0, 0.48]) {
        for (point in piece) {
          vertices.push(x);
          vertices.push(point.y * 0.001);
          vertices.push(point.z * 0.001);
        }
      }
      diePieces.push(vertices);
    }
    final carrier = session.createObject(MotionType.Static, SimShape.compoundConvex(diePieces),
      Transform3(0, 0, 0.4));
    final part = SimulatedSheet(session, sheet, sheet.flat(),
      Transform3.from(Vec3(0, 0, 0.4), Quat.identity()), density);
    final root = part.root.handle;
    var area = 0.0;
    final suction = SheetSuctionPayload(part);
    final contactBodies = suction.contactObjects();
    checks++;
    if (contactBodies.length != sheet.walls().length)
      throw "Suction must expose the current sealable walls, excluding bend patches";
    for (wall in sheet.walls()) area += wall.outline.area();
    final developed = sheet.evaluate(sheet.flat());
    for (record in sheet.bends()) {
      for (region in record.materialRegions(developed.bend(record.id).allowance))
        area += region.area();
    }
    near(part.mass, area * thickness * density * 1e-9, 1e-9, "Physical mass conserves exact developed stock");
    final initialBody = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), part.root.handle);
    if (initialBody.status != 0) throw "Missing physical sheet root";
    part.beginStroke(bend.id, tooling, PressStationGeometry("v12", 400, 0, 480),
      BendOrientation(true, false, 0), Transform3.identity(), PressCarrier.ofObject(session, carrier));
    final clampedContacts = suction.contactObjects();
    for (i in 0...contactBodies.length) {
      checks++;
      if (clampedContacts[i] != contactBodies[i])
        throw "Preparing curved patches must preserve every wall's existing suction seal";
    }
    for (i in 0...101) {
      final angle = process.loadedAngle * i / 100;
      final actual = sheet.flat().set(bend.id, angle);
      final pose = PressSheetPose.manufactured(sheet, actual, bend.id, tooling,
        PressStationGeometry("v12", 400, 0, 480), BendOrientation(true, false, 0));
      part.driveAtDepth(pose.depth);
      session.step();
      near(part.measuredAngle(bend.id), angle, Math.PI / 1800, "Native wall angle follows supplied depth");
      final expected = pose.wall(bend.wallA).plane.origin;
      final measured = part.wallFrame(bend.wallA).translation();
      near(measured.sub(Vec3(expected.x * 0.001, expected.y * 0.001, expected.z * 0.001)).norm(), 0, 0.00005,
        "Native root placement follows the contact construction");
    }
    final clock = session.stepIndex();
    final loaded = part.measuredAngle(bend.id);
    final released = part.release();
    final releasedContacts = suction.contactObjects();
    checks++;
    if (suction.rootObject() != part.root || releasedContacts[0] != contactBodies[0])
      throw "Suction must retain the public root through physical springback";
    checks++;
    if (releasedContacts[1] == contactBodies[1])
      throw "Suction must resolve rebuilt child contacts instead of retaining removed bodies";
    checks++;
    if (part.root.handle != root || Int64.compare(session.stepIndex(), clock) != 0)
      throw "Springback must preserve the root object and shared clock";
    final releasedBody = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), part.root.handle);
    checks++;
    if (releasedBody.status != 0 || releasedBody.out_body.rawValue != initialBody.out_body.rawValue)
      throw "Springback must preserve the native root body";
    session.step();
    near(part.measuredAngle(bend.id), released, Math.PI / 1800, "Rebuilt physical bodies carry the released angle");
    near(released, bend.angle, Math.PI / 1800, "Nominal springback agrees with the process model");
    // Carry stock clear of the tooling before testing free rest on the table.
    session.stop();
    PressCarrier.ofObject(session, carrier).hold(part.root, Transform3.from(Vec3(0.8, 0, 0.2), Quat.identity()));
    session.step();
    near(part.measuredAngle(bend.id), released, Math.PI / 1800, "Transfer preserves the manufactured bend");
    for (_ in 0...10) {
      session.step();
    }
    session.stop();
    session.releaseObject(part.root);
    for (_ in 0...5000) {
      session.step();
    }
    final resting = part.wallFrame(bend.wallA);
    checks++;
    if (resting.translation().z < -0.01 || resting.translation().z > 0.15)
      throw 'The released part must actually reach the table: ${resting.translation().x},${resting.translation().y},${resting.translation().z}';
    for (_ in 0...1000) {
      session.step();
    }
    near(part.wallFrame(bend.wallA).translation().sub(resting.translation()).norm(), 0, 0.00005,
      "A free bent part rests stably on the table");
    near(part.wallFrame(bend.wallA).rotation().angularDistance(resting.rotation()), 0, Math.PI / 1800,
      "The resting part keeps its orientation");
    // A completed part can transfer to a carrier with its fixed children intact.
    session.stop();
    PressCarrier.ofObject(session, carrier).hold(part.root, Transform3.from(Vec3(0.8, 0, 0.2), Quat.identity()));
    session.step();
    near(session.objectPose(part.root).x, 0.8, 0.00005, "Regrip carries the completed rigid tree");
    near(session.objectPose(part.root).z, 0.6, 0.00005, "Regrip follows the carrier frame");
    near(part.measuredAngle(bend.id), released, Math.PI / 1800, "Regrip preserves the manufactured bend");
    session.stop();
    session.releaseObject(part.root);
    println('Physical sheet $id mass=${part.mass} loaded=$loaded released=$released root=$root');
    part.dispose();
    floor.dispose();
    carrier.dispose();
    session.dispose();
    world.dispose();
    scene.dispose();
    return Math.abs(loaded - released);
  }
}
