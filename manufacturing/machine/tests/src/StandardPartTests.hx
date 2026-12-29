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
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.InstancePath;
import materia.machine.component.Bom;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineKitComponents;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewHand;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.LinearBearing;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.SteppedShaft;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.standard.Bushing;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexBolt;
import materia.machine.standard.HexNut;
import materia.machine.standard.ParallelKey;
import materia.machine.standard.RetainingRing;
import materia.machine.standard.ShaftCollar;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.motion.transmission.Sprocket;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.motion.transmission.TimingPulley;
import materia.project.SceneArtifact;
import std.test.Shards;

/** Standard parts: bearings, screws, motors, fasteners, shafts and the wider catalogue. */
class StandardPartTests {
  public static function bearings():Void {
    final bearing = DeepGrooveBearing.metric("6204");
    check(bearing.designation == "6204-2Z", "shielded designation");
    check(bearing.bore == 20 && bearing.outside == 47 && bearing.width == 14, "6204 dimensions");
    for (designation in DeepGrooveBearing.catalog().designations()) DeepGrooveBearing.metric(designation, false);
    throws(() -> DeepGrooveBearing.metric("6299"), 'Unknown deep groove bearing "6299"');
    throws(() -> DeepGrooveBearing.custom({designation: "invalid", bore: 10, outside: 20, width: 6, chamfer: 2}, false),
      "Invalid deep groove bearing");

    final envelope = bearing.geometry(Envelope);
    solid(envelope, "bearing envelope");
    near(envelope.volume(), annulus(47, 20, 14), "bearing envelope volume");
    envelope.close();
    final preview = bearing.geometry();
    solid(preview, "bearing preview");
    final box = bounds(preview);
    near(box.maxX, 23.5, "bearing outside radius");
    near(box.minZ, 0, "bearing front face");
    near(box.maxZ, 14, "bearing back face");
    check(preview.volume() < annulus(47, 20, 14), "preview removes shield recesses");
    preview.close();

    final seat = bearing.housingSeat(10, BearingHousingFit.Interference);
    near(seat.volume(), Math.PI * Math.pow((47 - 0.03) / 2, 2) * 10, "housing seat fit volume");
    near(bearing.journalDiameter(BearingShaftFit.Interference), 20.02, "journal interference fit");
    near(bearing.journalDiameter(BearingShaftFit.Slip), 19.98, "journal slip fit");
    near(bearing.journalDiameterAllowance(0.01), 20.01, "explicit journal allowance");
    final slipSeat = bearing.housingSeat(10, BearingHousingFit.Slip);
    check(slipSeat.volume() > seat.volume(), "housing slip fit is larger than press fit");
    final explicitSeat = bearing.housingSeatAllowance(10, -0.02);
    near(explicitSeat.volume(), Math.PI * Math.pow(46.98 / 2, 2) * 10, "explicit housing allowance");
    seat.close();
    slipSeat.close();
    explicitSeat.close();
    near(bearing.connector("axis").frame.z, 7, "bearing axis connector");
    // Connector +Y is the bearing axis (+Z).
    final axis = AssemblyFrames.transformVector(bearing.connector("back").frame, 0, 1, 0);
    near(axis.z, 1, "bearing connector axis");
  }

  public static function screws():Void {
    final screw = SocketHeadCapScrew.metric("M6", 25);
    check(screw.designation == "ISO4762-M6x25", "screw part number");
    near(screw.pitch, 1, "M6 pitch");
    near(screw.threadLength, 24, "M6 thread length");
    near(SocketHeadCapScrew.metric("M6", 12.5).threadLength, 12.5, "short screws are fully threaded");
    check(SocketHeadCapScrew.metric("M6", 12.5).designation == "ISO4762-M6x12.5", "fractional length");
    throws(() -> SocketHeadCapScrew.metric("M7", 20), 'Unknown metric screw size "M7"');
    throws(() -> SocketHeadCapScrew.metric("M6", 0), "positive length");

    final envelope = screw.geometry(Envelope);
    solid(envelope, "screw envelope");
    near(envelope.volume(), Math.PI * (25 * 6 + 9 * 25), "screw envelope volume");
    final preview = screw.geometry(Preview);
    solid(preview, "screw preview");
    final socketArea = 3 * Math.sqrt(3) / 2 * Math.pow(5 / Math.sqrt(3), 2);
    near(envelope.volume() - preview.volume(), socketArea * 3, "hex socket volume");
    final box = bounds(preview);
    near(box.minZ, -25, "screw tip");
    near(box.maxZ, 6, "screw head top");
    envelope.close();
    preview.close();

    near(screw.clearanceDiameter(Fine), 6.4, "fine clearance");
    near(screw.clearanceDiameter(), 6.6, "medium clearance");
    near(screw.clearanceDiameter(Coarse), 7, "coarse clearance");
    final clearance = screw.clearanceHole(10);
    near(clearance.volume(), Math.PI * 3.3 * 3.3 * 10, "clearance hole volume");
    near(bounds(clearance).maxZ, 0, "clearance hole seat");
    clearance.close();
    final tap = screw.tapHole(12);
    near(tap.volume(), Math.PI * 2.5 * 2.5 * 12, "tap hole volume");
    tap.close();
    final counterbore = screw.counterboreHole(15);
    solid(counterbore, "counterbore tool");
    near(counterbore.volume(), Math.PI * (3.3 * 3.3 * (15 - 6.4) + 5.5 * 5.5 * 6.4), "counterbore volume");
    counterbore.close();
    throws(() -> screw.counterboreHole(5), "needs depth");
    for (size in ["M14", "M16", "M20"]) {
      final large = SocketHeadCapScrew.metric(size, 40);
      final largePart = large.geometry(Preview);
      solid(largePart, size + " screw preview");
      largePart.close();
    }
    for (reference in [
      {name: "M14", coarse: 16.5, bore: 24.0, depth: 14.6},
      {name: "M16", coarse: 18.5, bore: 26.0, depth: 16.6},
      {name: "M20", coarse: 24.0, bore: 33.0, depth: 20.6}
    ]) {
      final standard = SocketHeadCapScrew.metric(reference.name, 40);
      near(standard.clearanceDiameter(Coarse), reference.coarse, reference.name + " ISO 273 coarse clearance");
      near(standard.spec.counterboreDiameter, reference.bore, reference.name + " DIN 974-1 counterbore diameter");
      near(standard.spec.counterboreDepth, reference.depth, reference.name + " DIN 974-1 counterbore depth");
    }
  }

  public static function motors():Void {
    for (frame in [17, 23, 34]) {
      final motor = NemaStepper.frame(frame);
      final preview = motor.geometry();
      solid(preview, 'NEMA $frame preview');
      final box = bounds(preview);
      near(box.maxX, motor.variant.bodyFace / 2, 'NEMA $frame face');
      near(box.minZ, -motor.bodyLength, 'NEMA $frame body');
      near(box.maxZ, motor.variant.shaftLength, 'NEMA $frame shaft');
      preview.close();
    }
    final motor = NemaStepper.frame(17, 40);
    check(NemaStepper.model("23HS22-2804S").variant.shaftDiameter == 6.35, "named motor variant shaft");
    check(NemaStepper.frame(23).spec.boltSpacing == 47.14, "NEMA frame bolt spacing");
    check(motor.designation == "GENERIC-NEMA17-L40", "motor designation");
    throws(() -> NemaStepper.frame(11), 'Unknown NEMA frame "11"');
    final envelope = motor.geometry(Envelope);
    final shaftBeyondPilot = Math.PI * 2.5 * 2.5 * (24 - 2);
    near(envelope.volume(), 42 * 42 * 40 + Math.PI * 11 * 11 * 2 + shaftBeyondPilot, "motor envelope volume");
    envelope.close();
    near(motor.connector("bolt1").frame.x, 15.5, "bolt connector x");
    near(motor.connector("bolt3").frame.y, -15.5, "bolt connector y");
    near(motor.connector("shaftTip").frame.z, 24, "shaft tip connector");
    check(motor.mountScrew(8).spec.size == "M3", "NEMA 17 uses M3");
    final holes = motor.mountingHoles(5);
    check(holes.length == 5 && holes[0].name == "pilot", "motor plate holes are the pilot and four bolts");
    near(holes[0].diameter, 22.2, "motor pilot hole");
    for (hole in holes.slice(1)) near(hole.diameter, 3.4, "motor bolt clearance");
  }

  public static function fasteners():Void {
    final bolt = HexBolt.metric("M6", 25);
    check(bolt.designation == "ISO4017-M6x25", "bolt designation");
    near(bolt.pitch, 1, "M6 bolt pitch");
    near(bolt.threadLength, 25, "ISO 4017 bolts are fully threaded");
    throws(() -> HexBolt.metric("M7", 20), 'Unknown hex bolt size "M7"');
    throws(() -> HexBolt.metric("M6", 0), "positive length");

    final corner = bolt.acrossCorners;
    near(corner, 10 / Math.cos(Math.PI / 6), "bolt across corners");
    final envelope = bolt.geometry(Envelope);
    solid(envelope, "bolt envelope");
    near(envelope.volume(), Math.PI * (corner / 2) * (corner / 2) * 4 + Math.PI * 9 * 25, "bolt envelope volume");
    envelope.close();
    final preview = bolt.geometry();
    solid(preview, "bolt preview");
    near(preview.volume(), Math.sqrt(3) / 2 * 100 * 4 + Math.PI * 9 * 25, "bolt preview volume");
    final box = bounds(preview);
    near(box.maxX, 5, "bolt head across flats");
    near(box.minZ, -25, "bolt tip");
    near(box.maxZ, 4, "bolt head top");
    preview.close();
    near(bolt.connector("head").frame.z, 0, "bolt head connector");
    near(bolt.connector("tip").frame.z, -25, "bolt tip connector");

    near(bolt.clearanceDiameter(Fine), 6.4, "bolt fine clearance");
    final clearance = bolt.clearanceHole(10);
    near(clearance.volume(), Math.PI * 3.3 * 3.3 * 10, "bolt clearance hole volume");
    clearance.close();
    final tap = bolt.tapHole(12);
    near(tap.volume(), Math.PI * 2.5 * 2.5 * 12, "bolt tap hole volume");
    tap.close();
    final seatRadius = (corner + 0.5) / 2;
    final counterbore = bolt.counterboreHole(6);
    solid(counterbore, "bolt counterbore tool");
    near(counterbore.volume(), Math.PI * (seatRadius * seatRadius * 4.5 + 3.3 * 3.3 * 1.5), "bolt counterbore volume");
    counterbore.close();
    throws(() -> bolt.counterboreHole(4), "needs depth over");

    final nut = HexNut.metric("M6");
    check(nut.designation == "ISO4032-M6", "nut designation");
    throws(() -> HexNut.metric("M7"), 'Unknown hex nut size "M7"');
    final nutEnvelope = nut.geometry(Envelope);
    solid(nutEnvelope, "nut envelope");
    near(nutEnvelope.volume(), Math.sqrt(3) / 2 * 100 * 5.2, "nut envelope volume");
    nutEnvelope.close();
    final nutPreview = nut.geometry();
    solid(nutPreview, "nut preview");
    near(nutPreview.volume(), Math.sqrt(3) / 2 * 100 * 5.2 - Math.PI * 9 * 5.2, "nut preview volume");
    nutPreview.close();
    near(nut.connector("axis").frame.z, 2.6, "nut axis connector");
    final pocket = nut.pocket(6);
    solid(pocket, "nut pocket");
    near(pocket.volume(), Math.sqrt(3) / 2 * 10.5 * 10.5 * 6, "nut pocket volume");
    pocket.close();
    throws(() -> nut.pocket(5), "needs depth at least");

    final washer = FlatWasher.metric("M6");
    check(washer.designation == "ISO7089-M6", "washer designation");
    throws(() -> FlatWasher.metric("M7"), 'Unknown flat washer size "M7"');
    final washerPart = washer.geometry();
    solid(washerPart, "washer");
    near(washerPart.volume(), Math.PI * (6 * 6 - 3.2 * 3.2) * 1.6, "washer volume");
    washerPart.close();
    near(washer.connector("axis").frame.z, 0.8, "washer axis connector");
  }

  public static function shafts():Void {
    final key = ParallelKey.forShaft(6, 6);
    check(key.designation == "DIN6885-B-2x2x6", "key designation");
    check(key.spec.width == 2 && key.spec.height == 2, "key cross-section");
    final keyPreview = key.geometry();
    solid(keyPreview, "key preview");
    near(keyPreview.volume(), 2 * 2 * 6, "key volume");
    keyPreview.close();
    throws(() -> ParallelKey.metric("9x9", 10), 'Unknown parallel key "9x9"');
    throws(() -> ParallelKey.forShaft(100, 10), "No DIN 6885-1 key fits shaft diameter 100");
    throws(() -> ParallelKey.forShaft(0, 10), "positive shaft diameter");
    throws(() -> ParallelKey.forShaft(5.9, 10), "No DIN 6885-1 key fits shaft diameter 5.9");
    throws(() -> ParallelKey.custom({minShaft: 6, maxShaft: 8, width: 2, height: 2, shaftDepth: 2.1, hubDepth: 1}, 10),
      "inconsistent DIN 6885 dimensions");

    final shaft = SteppedShaft([{diameter: 8, length: 51.5}, {diameter: 6, length: 8.5}],
      [{name: "bearingA", z: 10}, {name: "bearingB", z: 43}],
      [{name: "outputKey", z0: 52, key: key}],
      [{name: "ring", z0: 50, width: 1.2, diameter: 7.6}]);
    near(shaft.totalLength, 60, "shaft total length");
    near(shaft.diameterAt(0), 8, "shaft start diameter");
    near(shaft.diameterAt(51.5), 6, "shaft boundary belongs to the next section");
    near(shaft.diameterAt(60), 6, "shaft end diameter");
    throws(() -> shaft.diameterAt(-1), "outside 0..60");
    throws(() -> shaft.diameterAt(61), "outside 0..60");

    final envelope = shaft.geometry(Envelope);
    solid(envelope, "shaft envelope");
    near(envelope.volume(), Math.PI * 16 * 51.5 + Math.PI * 9 * 8.5, "shaft envelope volume");
    envelope.close();
    final preview = shaft.geometry();
    solid(preview, "shaft preview");
    // Groove: an outer annulus 7.6..8 wide 1.2. Keyway: the 2 mm slot's circular segment above y=1.8.
    final grooveVolume = Math.PI * (16 - 3.8 * 3.8) * 1.2;
    final keywayVolume = 6 * (Math.sqrt(8) + 9 * Math.atan2(1, Math.sqrt(8)) - 3.6);
    near(preview.volume(),
      Math.PI * 16 * 51.5 + Math.PI * 9 * 8.5 - grooveVolume - keywayVolume,
      "preview removes the outer groove annulus and keyway",
      1e-3);
    final previewBox = bounds(preview);
    near(previewBox.maxX, 4, "groove leaves the shaft's outer surface elsewhere");
    preview.close();
    // A shaft with faces, a keyway or a groove has a capped geometry identity, which those features change.
    final plain = SteppedShaft([{diameter: 8, length: 51.5}, {diameter: 6, length: 8.5}], [
      {name: "bearingA", z: 10},
      {name: "bearingB", z: 43}
    ],
      [], [{name: "ring", z0: 50, width: 1.2, diameter: 7.6}]);
    check(shaft.designation.startsWith("SHAFT-STEPPED-")
      && shaft.designation.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH
      && shaft.designation != plain.designation,
      "shaft designation identifies its faces, keyway and groove: " + shaft.designation);
    check(SteppedShaft([{diameter: 6.35, length: 20}]).designation == "SHAFT-6.35x20",
      "fractional shaft designation is rounded, not a raw float");

    near(shaft.connector("input").frame.z, 0, "shaft input connector");
    near(shaft.connector("output").frame.z, 60, "shaft output connector");
    near(shaft.connector("bearingA").frame.z, 10, "shaft bearingA connector");
    final seat = shaft.connector("outputKey").frame;
    near(seat.z, 55, "keyway connector z");
    near(seat.y, 3 - 1.2, "keyway connector floor");
    near(shaft.connector("ring").frame.z, 50.6, "groove connector z");
    near(shaft.journalDiameterAt(10, BearingShaftFit.Slip), 7.99, "shaft slip journal fit");
    near(shaft.journalDiameterAllowance(10, 0.02), 8.02, "shaft explicit journal allowance");

    final detailedShaft = SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}],
      null,
      null,
      null,
      {
        inputChamfer: 1,
        outputChamfer: 0.5,
        inputThread: {diameter: 10, pitch: 1.5, length: 6},
        outputThread: {diameter: 6, pitch: 1, length: 5},
        shoulders: [{z: 20, reliefWidth: 2, reliefDiameter: 7.5}]
      });
    // Chamfers, shoulders and threads are part of the shaft's capped geometry identity.
    final undetailedShaft = SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}]);
    check(detailedShaft.designation.startsWith("SHAFT-STEPPED-")
      && detailedShaft.designation.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH
      && detailedShaft.designation != undetailedShaft.designation,
      "detailed shaft designation identifies chamfers, shoulders and threads: " + detailedShaft.designation);
    final otherDetailedShaft = SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}],
      null,
      null,
      null,
      {
        inputChamfer: 2,
        outputChamfer: 0.5,
        inputThread: {diameter: 10, pitch: 1.5, length: 6},
        outputThread: {diameter: 6, pitch: 1, length: 5},
        shoulders: [{z: 20, reliefWidth: 2, reliefDiameter: 7.5}]
      });
    check(otherDetailedShaft.bom.partNumber != detailedShaft.bom.partNumber,
      "different shaft features have different BOM part numbers");
    final unnamedGroove = SteppedShaft([{diameter: 8, length: 20}], null, null, [
      {z0: 5, width: 1.2, diameter: 7.6}
    ]);
    for (original in [detailedShaft, unnamedGroove]) {
      check(SteppedShaft.fromRecipe(original.recipeValues()).designation == original.designation,
        "a shaft's recipe rebuilds it when its optional shoulder and groove fields are absent");
    }
    final shaftBom = Bom();
    shaftBom.addComponent(detailedShaft);
    shaftBom.addComponent(otherDetailedShaft);
    check(shaftBom.lines().length == 2, "different shaft features remain separate in the BOM");
    near(detailedShaft.connector("inputThread").frame.z, 3, "input thread connector");
    near(detailedShaft.connector("outputThread").frame.z, 37.5, "output thread connector");
    final detailedEnvelope = detailedShaft.geometry(Envelope);
    final detailedPreview = detailedShaft.geometry();
    solid(detailedEnvelope, "detailed shaft envelope");
    solid(detailedPreview, "detailed shaft preview");
    check(detailedPreview.volume() < detailedEnvelope.volume(), "detailed shaft machining features");
    check(bounds(detailedPreview).maxX <= 6.001, "detailed shaft shoulder envelope");
    check(detailedPreview.shape.threadedFaces().length == 2, "detailed shaft marks both threaded ends");
    final shaftFaces = detailedPreview.shape.elementNames(CadKit.ShapeKind.Face);
    for (edge in ["input-thread", "output-thread", "undercut-1", "input-chamfer", "section-1", "section-2"]) {
      check([for (name in shaftFaces) if (name.contains(':e.$edge)')) name].length == 1,
        'detailed shaft names its $edge face: $shaftFaces');
    }
    detailedPreview.close();
    detailedEnvelope.close();

    throws(() -> SteppedShaft([{diameter: -1, length: 10}]), "positive diameter and length");
    throws(() -> SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}], null, null, null,
      {shoulders: [{z: 20, fillet: 0.5, reliefWidth: 2, reliefDiameter: 7.5}]}),
      "takes a root fillet or an undercut, not both");
    throws(() -> SteppedShaft([{diameter: 8,
      length: 10}], [{name: "x", z: 20}]), 'Face "x" lies outside the shaft');
    throws(() -> SteppedShaft([{diameter: 8, length: 10}], null, [{
      name: "k",
      z0: 5,
      key: ParallelKey.forShaft(6, 8)
    }]),
      'Keyway "k" lies outside the shaft');
    throws(() -> SteppedShaft([{diameter: 8, length: 10}, {diameter: 6, length: 10}],
      null,
      [{name: "k", z0: 8, key: ParallelKey.forShaft(6, 4)}]),
      'Keyway "k" must lie within one shaft section');
    throws(() -> SteppedShaft([{diameter: 2, length: 10}], null, [{
      name: "k",
      z0: 0,
      key: ParallelKey.forShaft(6, 4)
    }]),
      'Keyway "k" is deeper than the shaft radius');
    throws(() -> SteppedShaft([{diameter: 8, length: 10}], null, null, [{z0: 0, width: 20, diameter: 6}]),
      "Retaining ring groove lies outside the shaft");
    throws(() -> SteppedShaft([{diameter: 8, length: 10}, {diameter: 6, length: 10}],
      null,
      null,
      [{z0: 8, width: 4, diameter: 5}]),
      "Retaining ring groove must lie within one shaft section");
    throws(() -> SteppedShaft([{diameter: 8, length: 10}], null, null, [{z0: 0, width: 2, diameter: 9}]),
      "Retaining ring groove diameter must be smaller than the shaft");
    throws(() -> SteppedShaft([{diameter: 10, length: 10}, {diameter: 12, length: 2}, {diameter: 10, length: 10}],
      null,
      [{name: "k", z0: 8, key: ParallelKey.forShaft(10, 6)}]),
      'Keyway "k" must lie within one shaft section');
    throws(() -> SteppedShaft([{diameter: 10, length: 10}, {diameter: 12, length: 2}, {diameter: 10, length: 10}],
      null,
      null,
      [{z0: 9, width: 4, diameter: 9}]),
      "Retaining ring groove must lie within one shaft section");
    throws(() -> SteppedShaft([{diameter: 12, length: 40}],
      null,
      [{name: "k", z0: 0, key: ParallelKey.metric("10x8", 20)}]),
      'Keyway "k" is too wide for the shaft');
    throws(() -> SteppedShaft([{diameter: 8, length: 10}], null, null, null, {inputChamfer: 4.1}),
      "smaller than its radius");
    throws(() -> SteppedShaft([{diameter: 8, length: 10}],
      null,
      null,
      null,
      {inputThread: {diameter: 8, pitch: 1, length: 4}}),
      "below the shaft diameter");
    throws(() -> SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}],
      null,
      null,
      null,
      {shoulders: [{z: 20, fillet: 2}]}),
      "fillet at z=20 is too large");
    throws(() -> SteppedShaft([{diameter: 8, length: 10}, {diameter: 6, length: 10}],
      null,
      null,
      null,
      {shoulders: [{z: 5, reliefWidth: 1, reliefDiameter: 4}]}),
      "not a section boundary");
  }

  public static function shaftHardware():Void {
    final ring = RetainingRing.forShaft(8);
    check(ring.designation == "DIN471-8", "ring designation");
    check(ring.spec.grooveDiameter == 7.6 && ring.spec.outerDiameter == 12.2, "ring dimensions (DIN 471 d2)");
    check(ring.thickness == 0.8 && ring.grooveSpec().width == 0.9, "ring thickness differs from groove width");
    check(ring.grooveSpec().diameter == 7.6, "ring groove diameter");
    throws(() -> RetainingRing.forShaft(9), 'Unknown retaining ring shaft diameter "9"');
    throws(() -> RetainingRing.forShaft(8.5), 'Unknown retaining ring shaft diameter "8.5"');
    check(RetainingRing.forShaft(12).spec.grooveDiameter == 11.5, "12 mm ring groove diameter");

    final envelope = ring.geometry(Envelope);
    solid(envelope, "ring envelope");
    near(envelope.volume(), annulus(12.2, 7.6, 0.8), "ring envelope volume");
    envelope.close();
    final preview = ring.geometry();
    solid(preview, "ring preview");
    near(preview.volume(), annulus(12.2, 7.6, 0.8) * 8 / 9, "ring preview volume (gapped)");
    preview.close();
    near(ring.connector("seat").frame.z, 0.4, "ring seat connector");

    final collar = ShaftCollar.forShaft(8);
    check(collar.designation == "COLLAR-8", "collar designation");
    check(collar.spec.setScrew == "M4", "collar set screw size");
    throws(() -> ShaftCollar.forShaft(9), 'Unknown shaft collar bore diameter "9"');
    throws(() -> ShaftCollar.forShaft(6.35), 'Unknown shaft collar bore diameter "6.35"');
    final collarPart = collar.geometry();
    solid(collarPart, "collar");
    near(collarPart.volume(), Math.PI * (8 * 8 - 4 * 4) * 11, "collar volume");
    collarPart.close();
    near(collar.connector("axis").frame.z, 5.5, "collar axis connector");
  }

  public static function catalogExtras():Void {
    final bushing = Bushing(8);
    check(bushing.designation == "BUSHING-8x11x12", "bushing designation");
    check(Bushing.recipeType().create(bushing.values()).designation == bushing.designation,
      "bushing designation survives a recipe round trip");
    throws(() -> Bushing(-1), "positive bore diameter");
    final bushingPart = bushing.geometry();
    solid(bushingPart, "bushing");
    near(bushingPart.volume(), Math.PI * (5.5 * 5.5 - 4 * 4) * 12, "bushing volume");
    bushingPart.close();
    near(bushing.connector("axis").frame.z, 6, "bushing axis connector");

    final coupling = ShaftCoupling(5, 8);
    check(coupling.designation == "COUPLING-5x8-14.4x24", "shaft coupling designation");
    check(coupling.setScrew == "M3", "shaft coupling set screw size");
    check(coupling.setScrews.length == 2, "shaft coupling default set screws");
    near(coupling.setScrewHoleDiameter, 2.5, "shaft coupling tap drill");
    throws(() -> ShaftCoupling(-1, 8), "positive bore diameters");
    final couplingEnvelope = coupling.geometry(Envelope);
    final couplingPart = coupling.geometry();
    solid(couplingEnvelope, "shaft coupling envelope");
    solid(couplingPart, "shaft coupling");
    check(couplingPart.volume() < Math.PI * 7.2 * 7.2 * 24, "shaft coupling removes both bores");
    check(couplingPart.volume() < couplingEnvelope.volume(), "shaft coupling set screw holes");
    check(coupling.connector("setScrew1").role == Mount, "shaft coupling set screw connector");
    near(AssemblyFrames.transformVector(coupling.connector("setScrew1").frame, 0, 1, 0).x,
      1,
      "shaft coupling set screw radial axis");
    couplingPart.close();
    couplingEnvelope.close();
    near(coupling.connector("sideB").frame.z, 24, "shaft coupling sideB connector");
    final couplingBom = coupling.billOfMaterials(8);
    check(couplingBom.quantity(coupling.designation) == 1, "shaft coupling BOM body");
    check(couplingBom.quantity(coupling.setScrewPart(8).designation) == 2, "shaft coupling set screw BOM");
    final customCoupling = ShaftCoupling(5, 8, null, null, [{z: 6, angle: 0}, {z: 18, angle: Math.PI / 2}]);
    check(customCoupling.setScrews.length == 2, "custom shaft coupling set screws");
    final customPart = customCoupling.geometry();
    solid(customPart, "custom shaft coupling holes");
    customPart.close();
    throws(() -> ShaftCoupling(5, 8, null, null, [{z: 4, angle: 0}]), "clear both ends by 1.5 screw diameters");
    throws(() -> ShaftCoupling(5, 8, null, null, [{z: 24, angle: 0}]), "clear both ends by 1.5 screw diameters");
    throws(() -> ShaftCoupling(5, 8, null, null, [{z: 6, angle: 0}, {z: 6, angle: 0}]), "must be unique");

    final linearBearing = LinearBearing.metric("LM8UU");
    check(linearBearing.designation == "LM8UU", "linear bearing designation");
    near(linearBearing.guideRodDiameter(BearingShaftFit.Slip), 7.99, "linear bearing shaft fit diameter");
    near(linearBearing.housingSeatDiameter(BearingHousingFit.Slip), 15.0375, "linear bearing housing fit diameter");
    final linearSeat = linearBearing.housingSeat(10, BearingHousingFit.Interference);
    near(linearSeat.volume(), Math.PI * Math.pow((15 - 0.015) / 2, 2) * 10, "linear bearing housing seat tool");
    linearSeat.close();
    throws(() -> LinearBearing.metric("LM9UU"), 'Unknown linear bearing "LM9UU"');
    final linearEnvelope = linearBearing.geometry(Envelope);
    solid(linearEnvelope, "linear bearing envelope");
    near(linearEnvelope.volume(), Math.PI * (7.5 * 7.5 - 4 * 4) * 24, "linear bearing envelope volume");
    final linearBearingPart = linearBearing.geometry();
    solid(linearBearingPart, "linear bearing preview");
    check(linearBearingPart.volume() < linearEnvelope.volume(), "linear bearing preview seal tracks");
    near(bounds(linearBearingPart).maxX,
      bounds(linearEnvelope).maxX,
      "linear bearing retaining rims stay inside the outside diameter");
    linearBearingPart.close();
    linearEnvelope.close();

    final sprocket = Sprocket(12.7, 20, 8, 6);
    check(sprocket.designation == "GENERIC-SPROCKET-P12.7-20T", "sprocket designation");
    near(sprocket.pitchDiameter, 12.7 / Math.sin(Math.PI / 20), "sprocket pitch diameter");
    near(sprocket.rollerDiameter, 0.625 * 12.7, "sprocket default roller diameter");
    near(sprocket.rootDiameter, sprocket.pitchDiameter - 0.625 * 12.7, "sprocket root = pitch - roller diameter");
    near(sprocket.outsideDiameter,
      12.7 * (0.6 + Math.cos(Math.PI / 20) / Math.sin(Math.PI / 20)),
      "sprocket outside diameter p(0.6 + cot(pi/z))");
    near(Sprocket(12.7, 20, 8, 6, 7.92).rootDiameter, sprocket.pitchDiameter - 7.92, "sprocket roller override");
    final ansi40 = Sprocket.forChain("ANSI40", 20, 8, 6);
    check(ansi40.designation == "SPROCKET-ANSI40-20T", "chain family designation");
    near(ansi40.rollerDiameter, 7.92, "ANSI40 roller from catalog");
    near(Sprocket.forChain("ANSI35", 20, 6, 6).pitch, 9.525, "ANSI35 pitch from catalog");
    throws(() -> Sprocket.forChain("ANSI45", 20, 8, 6), "Unknown roller chain");
    throws(() -> Sprocket(12.7, 20, 8, 6, 7.8, "ANSI40"), "must match its catalog entry");
    throws(() -> Sprocket(12.7, 20, 8, 6, 13), "roller diameter must be positive and less than the pitch");
    throws(() -> Sprocket(12.7, 5, 8, 6), "at least 8 teeth");
    throws(() -> Sprocket(12.7, 8, 40, 6), "tooth-root land");
    throws(() -> Sprocket.forChain("ANSI25", 8, 13, 5), "tooth-root land");
    final sprocketPart = sprocket.geometry();
    solid(sprocketPart, "sprocket");
    final sprocketBox = bounds(sprocketPart);
    check(sprocketBox.maxX <= sprocket.outsideDiameter / 2 + 1e-6, "sprocket stays within its outside radius");
    check(sprocketBox.maxX > sprocket.pitchDiameter / 2, "sprocket teeth extend past the pitch circle");
    sprocketPart.close();

    final pulley = TimingPulley(GT2, 20, 5, 6);
    check(pulley.designation == "PULLEY-GT2-20T", "timing pulley designation");
    near(pulley.pitchDiameter, 2 * 20 / Math.PI, "timing pulley pitch diameter");
    near(pulley.pitchLineDifferential, 0.254, "GT2 pitch line differential");
    near(pulley.outsideDiameter, 2 * 20 / Math.PI - 2 * 0.254, "timing pulley OD = PD - 2 PLD");
    near(TimingPulley(HTD3M, 20, 5, 6).pitchLineDifferential, 0.381, "3 mm pitch line differential");
    near(TimingPulley(HTD5M, 20, 5, 6).pitchLineDifferential, 0.5715, "5 mm pitch line differential");
    check(TimingPulley(T5, 20, 5, 6).designation == "PULLEY-T5-20T", "T5 family has its own designation");
    near(TimingPulley(T5, 20, 5, 6).pitchLineDifferential, 0.5, "T5 PLD differs from HTD5M");
    near(TimingPulley(XL, 20, 5, 6).outsideDiameter, 5.08 * 20 / Math.PI - 0.508, "explicit PLD");
    check(TimingPulley(Custom("CUSTOM",
      2.032, 0.254), 20, 5, 6).designation == "PULLEY-CUSTOM-CUSTOM-P2.032-PLD0.254-20T",
      "fractional pulley designation");
    throws(() -> TimingPulley(Custom("CUSTOM2032", 2.032, 0.254), 20, 5, 6), "must be \"CUSTOM\"");
    throws(() -> TimingPulley(GT2, 5, 5, 6), "at least 8 teeth");
    throws(() -> TimingPulley(GT2, 8, 11, 6), "must clear the bore");
    final pulleyPart = pulley.geometry();
    solid(pulleyPart, "timing pulley");
    final pulleyBox = bounds(pulleyPart);
    check(pulleyBox.maxX <= pulley.outsideDiameter / 2 + 1e-6, "timing pulley stays within its outside radius");
    check(pulleyBox.maxX > pulley.grooveDiameter / 2, "timing pulley lands extend past the groove circle");
    pulleyPart.close();

    // A belt round two 20-tooth GT2 pulleys: two centre distances plus one pulley circumference.
    final belt = TimingBelt.twoPulley(GT2, 20, 20, 100, 6);
    near(belt.length, 2 * 100 + 40, "two-pulley belt length");
    check(belt.teeth == 120, "two-pulley belt tooth count");
    near(belt.centreAdjustment(), 0, "a whole-tooth belt needs no centre adjustment");
    final longer = TimingBelt.twoPulley(GT2, 20, 20, 100.5, 6);
    check(longer.teeth == 121, "a belt 1 mm longer rounds to the next tooth");
    near(longer.slack(), 1, "its slack is the tooth length less the path");
    near(longer.centreAdjustment(), 0.5, "moving one pulley by half the slack makes it whole teeth", 1e-9);
    final strand = belt.strands()[0];
    near(strand.startY, -(2 * 20 / (2 * Math.PI)), "the first strand runs below the pulleys");
    near(belt.pointAt(belt.length + 10).x, belt.pointAt(10).x, "the path wraps round at its length");
    near(belt.pointAt(belt.strands()[0].length + 10).x, 100 + 20 / Math.PI, "the path follows the far pulley", 1e-9);
    check(belt.rotation(0, 0, 1, 0) == 1 && belt.rotation(0, 0, -1, 0) == -1,
      "a pulley turns with the strand it carries");
    final triangle = TimingBelt(GT2, 6, [BeltWrap(0, 0, 10), BeltWrap(100, 0, 10), BeltWrap(50, 60, 10)]);
    near(triangle.length,
      100 + 2 * Math.sqrt(50 * 50 + 60 * 60) + 2 * Math.PI * 10,
      "a belt round three equal pulleys is their triangle plus one circle",
      1e-6);
    final beltPart = belt.geometry();
    solid(beltPart, "timing belt");
    final beltBox = bounds(beltPart);
    near(beltBox.maxX,
      100 + 2 * 20 / (2 * Math.PI) + 1.38 / 2,
      "timing belt band reaches past the pitch line by half its thickness",
      0.01);
    beltPart.close();
    check(MachineKitComponents.defaultRegistry().byId("machinekit.transmission.timing-belt")
      .create(MachineKitComponents.defaultRegistry().byId("machinekit.transmission.timing-belt").defaults()) != null,
      "timing belt recipe builds");
    final beltType = belt.componentType();
    check(beltType != null && beltType.create(belt.values()).designation == belt.designation,
      "belt rebuilds from its recipe");

    final thread = LeadScrewThread(MetricTrapezoidal, 8, 2);
    final nut = LeadScrewNut(thread);
    check(nut.designation == "LEADNUT-TR-D8-P2-S1-RH", "lead screw nut designation");
    check(nut.thread.pitch == 2 && nut.thread.starts == 1, "nut carries pitch and starts");
    check(nut.mountScrew == "M3", "lead screw nut mount screw size");
    near(nut.travelPerRevolution(), -2, "right-hand nut moves toward -Z per positive screw revolution");
    near(nut.rotationFor(10), -10 / 2 * 2 * Math.PI, "right-hand nut rotation for travel toward +Z");
    throws(() -> LeadScrewThread(MetricTrapezoidal, -1, 2), "positive screw diameter");
    throws(() -> LeadScrewThread(MetricTrapezoidal, 8, -1), "positive pitch");
    throws(() -> LeadScrewThread(MetricTrapezoidal, 8, 2, 0), "at least one start");
    throws(() -> LeadScrewNut(thread, 2), "at least 3 mounting bolts");
    throws(() -> LeadScrewNut(thread, 100), "leaves too little material between mounting holes");
    final multi = LeadScrewNut(LeadScrewThread(MetricTrapezoidal, 8, 2, 4));
    check(multi.designation == "LEADNUT-TR-D8-P2-S4-RH", "multi-start nut designation");
    near(multi.lead, 8, "four-start lead is four times pitch");
    near(multi.travelPerRevolution(), -8, "four-start right-hand travel per positive revolution");
    final left = LeadScrewNut(LeadScrewThread(MetricTrapezoidal, 8, 2, 4, LeftHand));
    near(left.travelPerRevolution(), 8, "left-hand nut moves toward +Z per positive screw revolution");

    final nutEnvelope = nut.geometry(Envelope);
    solid(nutEnvelope, "lead screw nut envelope");
    near(nutEnvelope.volume(),
      Math.PI * 5.2 * 5.2 * 16 + Math.PI * 12 * 12 * 3 - Math.PI * 4 * 4 * 19,
      "lead screw nut envelope volume");
    nutEnvelope.close();
    final nutPreview = nut.geometry();
    solid(nutPreview, "lead screw nut preview");
    nutPreview.close();
    near(nut.connector("bore").frame.z, 8, "lead screw nut bore connector");
    near(nut.connector("mount1").frame.z, 19, "lead screw nut mount connector z");
    near(nut.connector("mount1").frame.x, 7.9, "lead screw nut mount connector x");
    for (size in [6.0, 8.0, 10.0, 12.0, 16.0, 20.0, 25.0]) {
      final sized = LeadScrewNut(LeadScrewThread(MetricTrapezoidal, size, 2));
      final screw = sized.mountScrewPart(10).spec;
      final r = sized.boltCircleDiameter / 2;
      check(r - screw.clearanceMedium / 2 >= sized.bodyDiameter / 2 + 1 - 1e-9,
        'lead screw nut D$size mount holes clear the body');
      check(r + screw.headDiameter / 2 <= sized.flangeDiameter / 2 - 1 + 1e-9,
        'lead screw nut D$size mount screw heads stay on the flange');
    }
    throws(() -> LeadScrewNut(LeadScrewThread(MetricTrapezoidal, 10, 2), 100),
      "too little material between mounting holes");
    check(LeadScrewNut(LeadScrewThread(Acme, 6.35, 3.175)).designation == "LEADNUT-ACME-D6.35-P3.175-S1-RH",
      "fractional nut designation");
  }
}
