import CadKit;
import MachineKitTestSupport.annulus;
import MachineKitTestSupport.bounds;
import MachineKitTestSupport.check;
import MachineKitTestSupport.checkOverlap;
import MachineKitTestSupport.connectorNames;
import MachineKitTestSupport.near;
import MachineKitTestSupport.placedAt;
import MachineKitTestSupport.solid;
import MachineKitTestSupport.throws;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.FlangeBearingAssembly;
import materia.machine.assembly.GearPair;
import materia.machine.assembly.InstancePath;
import materia.machine.component.Bom;
import materia.machine.component.ComponentDetail;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.CasterWheel;
import materia.machine.motion.DriveWheel;
import materia.machine.motion.FlangeBearingHousing;
import materia.machine.motion.PillowBlock;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import std.test.Shards;

/** Gears, wheels and the bearing housings that carry shafts. */
class TransmissionPartTests {
  public static function gears():Void {
    final gear = SpurGear(2, 20, 12);
    check(gear.designation == "SPUR-M2-20T", "spur gear designation");
    near(gear.pitchDiameter, 40, "spur gear pitch diameter");
    near(gear.baseDiameter, 40 * Math.cos(SpurGear.STANDARD_PRESSURE_ANGLE), "spur gear base diameter");
    near(gear.outsideDiameter, 44, "spur gear outside diameter");
    near(gear.rootDiameter, 35, "spur gear root diameter");
    near(gear.pitchToothThickness(), Math.PI, "spur gear pitch tooth thickness");
    throws(() -> SpurGear(-1, 20, 12), "positive module");
    throws(() -> SpurGear(2, 5, 12), "at least 6 teeth");
    check(SpurGear.minimumUnshiftedTeeth(SpurGear.STANDARD_PRESSURE_ANGLE) == 18, "20 degree undercut limit");
    throws(() -> SpurGear(2, 17, 12), "would require undercut");
    final shifted = SpurGear(2, 17, 12, SpurGear.STANDARD_PRESSURE_ANGLE, 0.1, 0.2);
    check(shifted.designation == "SPUR-M2-17T-X0.1-B0.2", "profile-shifted gear designation");
    near(shifted.outsideDiameter, 38.4, "profile-shifted gear outside diameter");
    near(shifted.rootDiameter, 29.4, "profile-shifted gear root diameter");
    near(shifted.pitchToothThickness(),
      Math.PI + 0.4 * Math.tan(SpurGear.STANDARD_PRESSURE_ANGLE) - 0.2,
      "profile-shifted gear tooth thickness");
    near(SpurGear.minimumProfileShift(17),
      1 - 17 * Math.pow(Math.sin(SpurGear.STANDARD_PRESSURE_ANGLE), 2) / 2,
      "profile-shift minimum");
    throws(() -> SpurGear(2, 20, 12, SpurGear.STANDARD_PRESSURE_ANGLE, -1), "between -1 and 1.25");
    throws(() -> SpurGear(2, 20, 12, SpurGear.STANDARD_PRESSURE_ANGLE, 0, -0.1), "non-negative");
    throws(() -> SpurGear(2, 20, 12, SpurGear.STANDARD_PRESSURE_ANGLE, 0, 4), "leaves no tooth thickness");
    throws(() -> SpurGear(2, 20, -1), "positive face width");

    final part = gear.geometry();
    solid(part, "spur gear");
    final box = bounds(part);
    near(box.maxX, gear.outsideDiameter / 2, "spur gear outside radius");
    check(box.maxX > gear.pitchDiameter / 2, "spur gear teeth extend past the pitch circle");
    part.close();

    final pinion = SpurGear(2, 18, 12);
    throws(() -> pinion.centerDistance(SpurGear(2.5, 20, 12)), "different modules");
    throws(() -> GearPair.mesh(pinion, SpurGear(2, 20, 12, 25 * Math.PI / 180)), "different pressure angles");
    final pair = GearPair.mesh(pinion, gear);
    MachineAssemblyDescriptionTests.roundTrip(pair, "gear pair");
    near(pair.centerDistance, (pinion.pitchDiameter + gear.pitchDiameter) / 2, "gear pair centre distance");
    near(pair.operatingPressureAngle, SpurGear.STANDARD_PRESSURE_ANGLE, "gear pair operating pressure angle");
    near(pair.ratio(), gear.teeth / pinion.teeth, "gear pair ratio");
    near(pair.pose().x, pair.centerDistance, "gear pair pose offset");
    final pairModel = AssemblyModel();
    pair.addTo(pairModel, "gearbox");
    final pairState = pairModel.initialState("gear-pair");
    check(pair.connector("inputAxis", "gearbox").instanceId == "gearbox/a",
      "gear pair exposes its input axis through the prefix");
    near(pairState.worldConnector("gearbox/b", "axis").x,
      pair.centerDistance,
      "gear pair places output gear through MachineAssembly.addTo");
    check(pair.billOfMaterials().quantity(pinion.designation) == 1
      && pair.billOfMaterials().quantity(gear.designation) == 1,
      "gear pair BOM counts both gears");
    final shiftedPair = GearPair.mesh(SpurGear(2, 17, 12, SpurGear.STANDARD_PRESSURE_ANGLE, 0.1, 0.1),
      SpurGear(2, 20, 12, SpurGear.STANDARD_PRESSURE_ANGLE, 0.2, 0.05));
    near(shiftedPair.profileShiftSum, 0.3, "shifted gear pair profile shift");
    near(shiftedPair.backlash, 0.15, "shifted gear pair backlash");
    near(Math.tan(shiftedPair.operatingPressureAngle) - shiftedPair.operatingPressureAngle,
      Math.tan(SpurGear.STANDARD_PRESSURE_ANGLE)
      - SpurGear.STANDARD_PRESSURE_ANGLE + 2 * 0.3 * Math.tan(SpurGear.STANDARD_PRESSURE_ANGLE) / (17 + 20),
      "shifted gear pair involute operating angle");
    near(shiftedPair.centerDistance,
      (17 + 20) * Math.cos(SpurGear.STANDARD_PRESSURE_ANGLE) / Math.cos(shiftedPair.operatingPressureAngle),
      "shifted gear pair centre distance");
    near(shiftedPair.pose().x, shiftedPair.centerDistance, "shifted gear pair pose offset");
    final shiftedTwenty = GearPair.mesh(SpurGear(1, 20, 10, SpurGear.STANDARD_PRESSURE_ANGLE, 0.5),
      SpurGear(1, 20, 10, SpurGear.STANDARD_PRESSURE_ANGLE, 0.5));
    near(shiftedTwenty.centerDistance, 20.88, "20+20 shifted gear centre distance", 0.02);
    near(shiftedTwenty.operatingPressureAngle, 25.8 * Math.PI / 180, "20+20 shifted gear operating angle", 0.001);
    final minimumSixShift = SpurGear.minimumProfileShift(6);
    throws(() -> SpurGear(1, 6, 6, SpurGear.STANDARD_PRESSURE_ANGLE, minimumSixShift), "tip tooth thickness");
    throws(() -> SpurGear(1, 20, 10, SpurGear.STANDARD_PRESSURE_ANGLE, 1.2), "tip tooth thickness");
    throws(() -> GearPair.mesh(SpurGear(2, 40, 12, SpurGear.STANDARD_PRESSURE_ANGLE, -0.9),
      SpurGear(2, 40, 12, SpurGear.STANDARD_PRESSURE_ANGLE, -0.9)),
      "compatible profile shifts");
    final shiftedASolid = shiftedPair.a.geometry();
    final shiftedBSolid = shiftedPair.b.geometry();
    var shiftedMaxPenetration = 0.0;
    for (sample in 0...9) {
      final aAngle = 2 * Math.PI * sample / (shiftedPair.a.teeth * 8);
      final bAngle = shiftedPair.bRotation - aAngle * shiftedPair.a.teeth / shiftedPair.b.teeth;
      final aPlaced = shiftedASolid.placed(Location(Plane(Vector(0, 0, 0),
        Vector(Math.cos(aAngle), Math.sin(aAngle), 0),
        Vector.Z())));
      final bPlaced = shiftedBSolid.placed(Location(Plane(Vector(shiftedPair.centerDistance, 0, 0),
        Vector(Math.cos(bAngle), Math.sin(bAngle), 0),
        Vector.Z())));
      final overlap = aPlaced.intersect(bPlaced);
      shiftedMaxPenetration = Math.max(shiftedMaxPenetration, overlap.volume());
      overlap.close();
      aPlaced.close();
      bPlaced.close();
    }
    shiftedASolid.close();
    shiftedBSolid.close();
    check(shiftedMaxPenetration <= 0.05,
      'shifted gear mesh penetrates by $shiftedMaxPenetration mm^3 over one tooth pitch');
    final aSolid = pinion.geometry();
    final bSolid = gear.geometry();
    var maxPenetration = 0.0;
    for (sample in 0...17) {
      final aAngle = 2 * Math.PI * sample / (pinion.teeth * 16);
      final bAngle = pair.bRotation - aAngle * pinion.teeth / gear.teeth;
      final aPlaced = aSolid.placed(Location(Plane(Vector(0, 0, 0),
        Vector(Math.cos(aAngle), Math.sin(aAngle), 0),
        Vector.Z())));
      final bPlaced = bSolid.placed(Location(Plane(Vector(pair.centerDistance, 0, 0),
        Vector(Math.cos(bAngle), Math.sin(bAngle), 0),
        Vector.Z())));
      final overlap = aPlaced.intersect(bPlaced);
      maxPenetration = Math.max(maxPenetration, overlap.volume());
      overlap.close();
      aPlaced.close();
      bPlaced.close();
    }
    aSolid.close();
    bSolid.close();
    // The polyline tooth flanks and CAD booleans can leave tiny numerical overlap.
    check(maxPenetration <= 0.05, 'gear mesh penetrates by $maxPenetration mm^3 over one tooth pitch');
    final badA = pinion.geometry();
    final badBBase = gear.geometry();
    final badB = badBBase.placed(Location(Plane(Vector(pair.centerDistance, 0, 0),
      Vector(Math.cos(pair.bRotation + Math.PI / gear.teeth), Math.sin(pair.bRotation + Math.PI / gear.teeth), 0),
      Vector.Z())));
    final badOverlap = badA.intersect(badB);
    check(badOverlap.volume() > 1, "wrong tooth phase must produce detectable interference");
    badOverlap.close();
    badA.close();
    badB.close();
    badBBase.close();

    // SpurGear centres a tooth on local angle 0, so `a` points a tooth at the mesh point and
    // `b` must present a tooth space at its local angle pi: (pi - turn) / pitch angle = k + 1/2.
    for (teeth in [20, 21]) {
      final meshed = GearPair.mesh(pinion, SpurGear(2, teeth, 12));
      final meshedPose = meshed.pose();
      final turn = 2 * Math.atan2(meshedPose.qz, meshedPose.qw);
      near(turn, teeth % 2 == 0 ? Math.PI / teeth : 0.0, 'gear pair turn for $teeth teeth', 1e-9);
      near(meshed.bRotation, turn, 'gear pair bRotation for $teeth teeth', 1e-9);
      final phase = (Math.PI - turn) / (2 * Math.PI / teeth);
      near(phase - Math.ffloor(phase), 0.5, 'gear with $teeth teeth has a tooth space at the mesh point', 1e-9);
      near(meshedPose.x, meshed.centerDistance, 'gear pair offset for $teeth teeth');
    }
    throws(() -> SpurGear(2, 20, 12, 0.1), "between 14.5 and 25 degrees");
    throws(() -> SpurGear(2, 20, 12, 0.5), "between 14.5 and 25 degrees");
    check(SpurGear(2, 33, 12, 14.5 * Math.PI / 180).teeth == 33, "14.5 degree pressure angle accepted");
    check(SpurGear(2, 20, 12, 25 * Math.PI / 180).teeth == 20, "25 degree pressure angle accepted");
    check(SpurGear(0.8, 20, 5).designation == "SPUR-M0.8-20T", "fractional module designation");

    final rack = Rack(2, 10, 12);
    check(rack.designation == "RACK-M2-10T", "rack designation");
    near(rack.length, 10 * Math.PI * 2, "rack length");
    throws(() -> Rack(2, 0, 12), "at least one tooth");
    throws(() -> Rack(2, 10, 12, SpurGear.STANDARD_PRESSURE_ANGLE, -1), "non-negative");

    final rackPart = rack.geometry();
    solid(rackPart, "rack");
    final rackBox = bounds(rackPart);
    near(rackBox.minX, 0, "rack face start");
    near(rackBox.maxX, 12, "rack face width");
    near(rackBox.minZ, 0, "rack length start");
    near(rackBox.maxZ, rack.length, "rack length end");
    // Square ends: a 0.01 mm slice at each end is the full bar section below the root line
    // (faceWidth x barHeight); the nearest tooth flank starts about 0.66 mm in.
    for (end in [0.0, 1.0]) {
      final placedSlab = materia.machine.component.PartRecordings.evaluate(b -> b.translate(b.block(100, 100, 1.01), 0,
        0,
        end == 0 ? -1 : rack.length - 0.01));
      final cap = rackPart.intersect(placedSlab);
      placedSlab.close();
      near(cap.volume(),
        12 * rack.barHeight * 0.01,
        end == 0 ? "rack start face is square" : "rack end face is square",
        1e-3);
      cap.close();
    }
    rackPart.close();
    throws(() -> Rack(2, 10, 12, 0.5), "between 14.5 and 25 degrees");
    check(Rack(0.8, 10, 5).designation == "RACK-M0.8-10T", "fractional rack designation");
  }

  public static function flangeBearingAssembly():Void {
    final bearing = DeepGrooveBearing.metric("6204");
    final block = FlangeBearingAssembly(bearing);
    MachineAssemblyDescriptionTests.roundTrip(block, "flange bearing assembly");
    check(block.housing.fit == BearingHousingFit.Slip, "flange assembly uses a named housing fit");
    check(block.housing.mountScrew == "M6", "flange assembly mount screw size");
    near(block.housing.face, 68.4, "flange housing face leaves 1 mm around the M6 heads");
    near(block.housing.depth, 23.4, "flange housing depth");
    near(block.housing.boltSpacing, 56.4, "flange housing bolt spacing");
    for (designation in ["608", "6000", "6001", "6002", "6003", "6204"]) {
      final housing = FlangeBearingHousing(DeepGrooveBearing.metric(designation));
      final screw = housing.mountScrewPart(10).spec;
      final edge = (housing.face - housing.boltSpacing) / 2;
      check(edge >= screw.headDiameter / 2 + 1 - 1e-9, 'housing for $designation keeps screw heads on the face');
      check(edge > screw.clearanceCoarse / 2, 'housing for $designation bolt holes stay inside the edge');
      final part = housing.geometry();
      solid(part, 'housing for $designation');
      part.close();
    }

    final envelope = block.housing.geometry(Envelope);
    solid(envelope, "flange housing envelope");
    final envelopeVolume = envelope.volume();
    near(envelopeVolume,
      68.4 * 68.4 * 23.4 - Math.PI * Math.pow((47 + block.housing.allowance) / 2, 2) * 23.4,
      "flange housing envelope volume");
    envelope.close();
    final preview = block.housing.geometry();
    solid(preview, "flange housing preview");
    check(preview.volume() < envelopeVolume, "preview also removes bolt holes");
    preview.close();

    near(block.housing.connector("bore").frame.z, 11.7, "flange housing bore connector");
    near(block.housing.connector("bolt1").frame.x, 28.2, "flange housing bolt connector x");

    final model = AssemblyModel();
    block.addTo(model, "flange");
    final definition = model.definition("flange-bearing-assembly");
    check(definition.joints.length == 5, "flange assembly joint count");
    final state = model.initialState("flange-bearing-assembly");
    final depth = block.housing.depth;
    near(state.worldConnector("flange/bearing", "axis").z, depth / 2, "bearing centred in the housing depth");
    near(state.worldConnector("flange/bearing", "front").z,
      depth / 2 - bearing.width / 2,
      "bearing front inside the housing");
    check(block.connector("bearingAxis", "flange").instanceId == "flange/bearing",
      "flange assembly exposes its named bearing axis with the caller prefix");
    // Screws seat on the outer face and reach through the mounting face into the frame.
    near(block.screw.length, 35, "flange assembly screw: next standard length over depth + 1.5 d");
    check(block.screw.length >= depth + 1.5 * block.screw.diameter, "flange assembly screw engagement");
    for (i in 1...5) {
      final head = state.worldConnector('flange/screw$i', "head");
      final bolt = block.housing.connector('bolt$i').frame;
      near(head.x, bolt.x, 'flange assembly screw$i on its bolt x');
      near(head.y, bolt.y, 'flange assembly screw$i on its bolt y');
      near(head.z, depth, 'flange assembly screw$i head on the outer face');
      check(state.worldConnector('flange/screw$i', "tip").z < 0, 'flange assembly screw$i tip below the mounting face');
    }
    near(FlangeBearingAssembly.standardScrewLength(20), 20, "standard screw length exact");
    near(FlangeBearingAssembly.standardScrewLength(20.1), 25, "standard screw length rounds up");

    final lines = block.bom().lines();
    check(lines.length == 3, "flange assembly BOM line count");
    check(block.bom().quantity(block.screw.designation) == 4, "flange assembly screw quantity");
    for (entry in block.components()) {
      final part = entry.component.geometry(Envelope);
      check(part.valid(), '${entry.id} envelope is invalid');
      part.close();
    }
  }

  public static function wheels():Void {
    final wheel = DriveWheel(150, 40, 6.35, 40, 10);
    check(connectorNames(wheel) == "bore,centre", "a drive wheel has a bore and a centre");
    near(wheel.connector("centre").frame.z, 30, "the wheel centre is mid-tread");
    near(wheel.radius, 75, "drive wheel radius");
    final solid = wheel.geometry();
    check(solid.valid() && solid.solidCount() == 1, "a drive wheel is one solid");
    final envelope = wheel.geometry(Envelope);
    check(solid.volume() < envelope.volume(), "the bore and dish come out of the drive wheel");
    solid.close();
    envelope.close();
    check(DriveWheel.recipeType().create(wheel.values()).designation == wheel.designation,
      "a drive wheel rebuilds from its recipe values");
    throws(() -> DriveWheel(150, 40, 40, 40, 10), "bore inside its hub");
    throws(() -> DriveWheel(60, 40, 8, 40, 10), "hub inside its tread");

    final caster = CasterWheel(75, 25, 110, 30, 60);
    check(connectorNames(caster) == "mount,swivel,floor", "a caster has a mount, a swivel and a floor contact");
    near(caster.connector("floor").frame.z, -110, "the caster touches the floor its height below the plate");
    near(caster.connector("floor").frame.x, -30, "the caster wheel trails the swivel");
    final body = caster.geometry();
    check(body.valid() && body.solidCount() == 1, "a caster is one solid");
    final extent = bounds(body);
    near(extent.minZ, -110, "the caster wheel reaches the floor", 1e-3);
    near(extent.maxZ, 0, "the caster plate tops out at its mount", 1e-3);
    body.close();
    check(CasterWheel.recipeType().create(caster.values()).designation == caster.designation,
      "a caster rebuilds from its recipe values");
    throws(() -> CasterWheel(100, 25, 110, 30, 60), "room above its wheel");
  }

  public static function pillowBlock():Void {
    final block = PillowBlock.metric("UCP204");
    check(block.designation == "UCP204", "UCP pillow block designation");
    check(block.bearing.designation == "6204-2Z", "UCP pillow block insert bearing");
    near(block.boreDiameter, 20, "UCP pillow block bore");
    near(block.baseWidth, 38, "UCP pillow block base width");
    near(block.length, 127, "UCP pillow block length");
    near(block.shaftHeight, 33.3, "UCP pillow block shaft height");
    near(block.baseHeight, 16, "UCP pillow block base height");
    near(block.overallHeight, 64.5, "UCP pillow block overall height");
    near(block.boltSpacing, 95, "UCP pillow block bolt spacing");
    near(block.mountHoleDiameter, 13, "UCP pillow block mounting hole diameter");
    check(block.mountScrew == "M10", "UCP pillow block mounting screw");
    final envelope = block.geometry(Envelope);
    solid(envelope, "UCP pillow block envelope");
    final envelopeBounds = envelope.shape.bounds();
    near(envelopeBounds.get_min().get_y(), 0, "UCP pillow block base bottom");
    near(envelopeBounds.get_max().get_y(), 64.5, "UCP pillow block top");
    near(envelopeBounds.get_min().get_x(), -63.5, "UCP pillow block length start");
    near(envelopeBounds.get_max().get_x(), 63.5, "UCP pillow block length end");
    near(envelopeBounds.get_min().get_z(), -19, "UCP pillow block width start");
    near(envelopeBounds.get_max().get_z(), 19, "UCP pillow block width end");
    final envelopeVolume = envelope.volume();
    envelope.close();
    final preview = block.geometry();
    solid(preview, "UCP pillow block preview");
    check(preview.volume() < envelopeVolume, "UCP preview removes mounting holes");
    preview.close();
    near(block.connector("axis").frame.y, 33.3, "UCP shaft axis connector height");
    near(block.connector("input").frame.z, -19, "UCP input connector");
    near(block.connector("output").frame.z, 19, "UCP output connector");
    near(block.connector("bolt1").frame.x, -47.5, "UCP first bolt connector");
    near(block.connector("bolt2").frame.x, 47.5, "UCP second bolt connector");
    final model = AssemblyModel();
    block.addTo(model, "ucp");
    final state = model.initialState("ucp");
    near(state.worldConnector("ucp", "axis").y, 33.3, "UCP axis assembly height");
    near(state.worldConnector("ucp", "base").y, 0, "UCP base assembly face");
    final screw = block.mountScrewPart(20);
    final screwModel = AssemblyModel();
    block.addTo(screwModel, "block");
    screw.addTo(screwModel, "mount-screw");
    screwModel.mate("mount-screw-seat", "fixed", "block", "bolt1", "mount-screw", "head");
    final screwState = screwModel.initialState("block");
    final screwAxis = AssemblyFrames.transformVector(screwState.worldConnector("mount-screw", "head"), 0, 1, 0);
    near(Math.abs(screwAxis.y), 1, "UCP mounting screw is vertical");
    near(screwAxis.x, 0, "UCP mounting screw has no X tilt");
    near(screwAxis.z, 0, "UCP mounting screw has no Z tilt");
    final bom = Bom();
    bom.addComponent(block);
    check(bom.quantity("UCP204") == 1, "UCP pillow block BOM");
    check(block.mountScrewPart(20).designation == "ISO4762-M10x20", "UCP mounting screw companion");
    final mountingBom = block.billOfMaterials(true, 20);
    check(mountingBom.quantity("UCP204") == 1, "UCP mounting BOM unit");
    check(mountingBom.quantity("ISO4762-M10x20") == 2, "UCP mounting BOM screws");
    for (reference in [
      {name: "UCP205", bore: 25, length: 140, height: 36.5, boltSpacing: 105, screw: "M10"},
      {name: "UCP206", bore: 30, length: 165, height: 42.9, boltSpacing: 121, screw: "M14"},
      {name: "UCP207", bore: 35, length: 167, height: 47.6, boltSpacing: 127, screw: "M14"},
      {name: "UCP208", bore: 40, length: 184, height: 49.2, boltSpacing: 137, screw: "M14"},
      {name: "UCP209", bore: 45, length: 190, height: 54, boltSpacing: 146, screw: "M14"},
      {name: "UCP210", bore: 50, length: 206, height: 57.2, boltSpacing: 159, screw: "M16"},
      {name: "UCP211", bore: 55, length: 219, height: 63.5, boltSpacing: 171, screw: "M16"},
      {name: "UCP212", bore: 60, length: 241, height: 69.8, boltSpacing: 184, screw: "M16"},
      {name: "UCP213", bore: 65, length: 265, height: 76.2, boltSpacing: 203, screw: "M20"}
    ]) {
      final candidate = PillowBlock.metric(reference.name);
      near(candidate.boreDiameter, reference.bore, reference.name + " bore");
      near(candidate.length, reference.length, reference.name + " length");
      near(candidate.shaftHeight, reference.height, reference.name + " shaft height");
      near(candidate.boltSpacing, reference.boltSpacing, reference.name + " bolt spacing");
      check(candidate.mountScrew == reference.screw, reference.name + " mounting screw");
      check(candidate.mountScrewPart(40).designation == 'ISO4762-${reference.screw}x40',
        reference.name + " mounting screw companion");
      final candidateBom = candidate.billOfMaterials(true, 40);
      check(candidateBom.quantity('ISO4762-${reference.screw}x40') == 2,
        reference.name + " mounting screw BOM quantity");
      final candidatePart = candidate.geometry(Envelope);
      solid(candidatePart, reference.name + " envelope");
      candidatePart.close();
    }
    throws(() -> PillowBlock.metric("UCP299"), 'Unknown pillow block unit "UCP299"');
  }
}
