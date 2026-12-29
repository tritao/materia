import hobber.HobberSkeleton;
import materia.cad.modeling.Part;
import materia.casting.BoxAlgebra;
import materia.casting.CastingCavities;
/** Exact support volumes, independently of assembly mates or collision exclusions. */
class HobberDriveSupportChecks {
  static function box(b:Array<Float>):Part return materia.machine.component.PartRecordings
    .evaluate(doc -> doc.boxBetween(b[0], b[3], b[1], b[4], b[2], b[5]));
  public static function ribProbes(body:Part):Array<{label:String, missingMm3:Float}> {
    final l = HobberSkeleton.reference().xNominal(), c = l.bedCentre, start = l.deckStart - c, end = l.motorFace - c;
    final probes:Array<{label:String, bounds:Array<Float>}> = [];
    for (side in [-1, 1]) {
      probes.push({
        label: 'longitudinal web ' + side,
        bounds: [start, side * 112.5 - 17.5, 85, end, side * 112.5 + 17.5, 660]
      });
    }
    for (station in [l.floatingCentre, l.screwStart]) {
      probes.push({
        label: 'bearing cross-rib ' + station,
        bounds: [station - c - 15, -275, 230, station - c + 15, 275, 660]
      });
    }
    final rear = HobberSkeleton.reference().feet()[2];
    for (side in [-1, 1]) {
      probes.push({
        label: 'rear foot boss/web junction ' + side,
        bounds: [rear.x - 40, side < 0 ? -95.0 : 90.0, 160, rear.x + 40, side < 0 ? -90.0 : 95.0, 230]
      });
    }
    return [for (p in probes) {
      final solid = box(p.bounds), gap = solid.subtract(body), v = gap.volume();
      gap.close();
      solid.close();
      {
        label: p.label, missingMm3: v
      };
    }];
  }
  static function section(path:String, cells:Array<Array<Float>>, workX:Float):Void {
    final x = workX - HobberSkeleton.reference().xNominal().bedCentre;
    final parts =
      ['<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="1050" viewBox="0 0 1000 1050"><rect width="1000" height="1050" fill="white"/><g font-family="sans-serif" fill="#222"><text x="50" y="35" font-size="21">Bed transverse section: work X = '
      + workX
      + ' mm</text><text x="50" y="62" font-size="15">Dark: exact box intermediate BEFORE round socket and anchor cuts. Dimensions in mm.</text>'];
    for (b in cells) {
      if (x > b[0] && x < b[3]) {
        parts.push('<rect x="' + (500 + b[1])
          + '" y="' + (920 - b[5]) + '" width="' + (b[4] - b[1]) + '" height="' + (b[5] - b[2]) + '" fill="#515862"/>');
      }
    }
    for (z in [0, 85, 660, 710, 720, 800]) {
      parts.push('<path d="M 80 ' + (920 - z) + ' H 920" stroke="#aab1ba" stroke-dasharray="3 5"/><text x="20" y="'
        + (925 - z) + '" font-size="14">' + z + '</text>');
    }
    parts.push('<g fill="#087eab" stroke="#087eab" stroke-width="1.5"><path d="M350 300 H650 M350 294 V306 M650 294 V306 M925 200 V260 M919 200 H931 M919 260 H931"/><text x="410" y="325" stroke="none" font-size="16">300 mm cap width</text><text x="934" y="236" stroke="none" font-size="16">60</text></g>');
    parts.push('<text x="50" y="970" font-size="16">Z measured from casting bottom; transverse Y spans -400 to +400.</text><text x="50" y="998" font-size="15">Cap Z=660..720; 35 mm webs at Y=±112.5. Structural/modal stiffness unqualified.</text></g></svg>');
    std.fs.Files.writeText(path, parts.join("\n")).unwrap();
  }
  public static function run():Void {
    final machine = FlexsplineHobber();
    final source = machine.bed.body;
    final body = source.geometry();
    final composite = machine.bed.asCastCompositeGeometry();
    final cavities = source.finishedCavities();
    final boxIds = [for (cavity in cavities) if (CastingCavities.supportsBoxes(cavity)) cavity.featureId];
    final boxFeatures = source.castingFeatures().filter(feature -> boxIds.contains(feature.id));
    // This exact intermediate validates the shared BOX algebra. It is never published
    // as the final casting's collision hull or stiffness result.
    final values = source.values().copy().setToken("features",
      materia.casting.CastingPatterns.encode(boxFeatures)).setToken("embeddedAnchors",
      "[]");
    final intermediateSource = materia.machine.structural.MineralCasting(values);
    final intermediate = intermediateSource.geometry();
    final cells = intermediateSource.materialBoxes();
    final nonbox = cavities.filter(cavity -> !CastingCavities.supportsBoxes(cavity));
    final row = machine.bed.insertLocations().filter(p -> p.id == "driveSeat")[0];
    final size = row.part.boxDimensions(row.id);
    final backing = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(-size.width / 2,
      size.width / 2, -size.depth / 2, size.depth / 2, -50, 0),
      row.pose));
    final missing = backing.subtract(composite);
    final missingVolume = missing.volume();
    final required = backing.volume();
    missing.close();
    backing.close();
    var n = 0;
    final measureOnly = std.process.Environment.arguments().contains("measure-only");
    final probes:Array<{label:String, missingMm3:Float}> = [];
    defer {
      intermediate.close();
      composite.close();
      body.close();
    }
    n++;
    if (!measureOnly
      && missingVolume > 0.001) {
      throw 'X drive seat lacks 50 mm full-footprint casting backing: $missingVolume mm3';
    }
    for (p in ribProbes(body)) {
      n++;
      probes.push(p);
      if (!measureOnly && p.missingMm3 > 0.001) throw 'Missing casting support ${p.label}: ${p.missingMm3} mm3';
    }
    n++;
    if (body.solidCount() != 1) throw "Bed casting is disconnected";
    n++;
    if (Math.abs(BoxAlgebra.volume(cells) - intermediate.volume())
      > intermediate.volume() * 1e-9) {
      throw "Box intermediate disagrees with its exact CAD";
    }
    final compact = BoxAlgebra.compact(cells);
    final cuts = cavities.filter(cavity -> CastingCavities.supportsBoxes(cavity));
    n++;
    if (Math.abs(BoxAlgebra.volume(compact) - intermediate.volume())
      > intermediate.volume() * 1e-9) {
      throw "Compaction changes the box intermediate";
    }
    for (cell in compact) {
      final b = BoxAlgebra.limits(cell);
      n++;
      if (b[0] < -source.parameterNumber("width") / 2 || b[3] > source.parameterNumber("width") / 2 || b[1] < -400
        || b[4] > 400 || b[2] < 0 || b[5] > 800) {
        throw "Intermediate collision box leaves casting envelope";
      }
      for (cut in cuts) {
        for (piece in CastingCavities.boxes(cut)) {
          final c = BoxAlgebra.limits(piece);
          var v = 1.0;
          for (a in 0...3) v *= Math.max(0, Math.min(b[a + 3], c[a + 3]) - Math.max(b[a], c[a]));
          n++;
          if (v > 0.001) throw "Compacted intermediate box fills casting void " + cut.featureId;
        }
      }
    }
    final toolScope = materia.cad.modeling.Scope();
    var reconstructed:Part;
    {
      defer toolScope.close();
      final tools:Array<Part> = [];
      for (cavity in nonbox) tools.push(toolScope.own(materia.machine.structural.CastingCavityCad.part(cavity)));
      for (anchor in materia.machine.structural.InsertAnchorGeometry.embeddedParts(source.embeddedAnchors()))
        tools.push(toolScope.own(anchor));
      reconstructed = intermediate.subtractAll(tools);
    }
    {
      defer reconstructed.close();
      final added = reconstructed.subtract(body);
      final removed = body.subtract(reconstructed);
      defer {
        added.close();
        removed.close();
      }
      n++;
      if (added.volume() + removed.volume() > 0.001) throw "Round-cavity subtraction changes the actual casting";
    }
    n++;
    if (nonbox.length != 12 || source.collisionHullQualification.status
      != materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus.Unsupported) {
      throw "Final box-only hull must identify the twelve source socket recesses";
    }
    var unsupported = "";
    try source.minimumSectionIy(-HobberSkeleton.reference().xNominal().footSpan / 2,
      HobberSkeleton.reference().xNominal().footSpan / 2) catch (error:Exception) unsupported = '$error';
    n++;
    if (!unsupported.startsWith("Unsupported non-box anchor material for inserts: ")
      || source.embeddedAnchors().any(anchor -> !unsupported.contains(anchor.owner))) {
      throw "Final box-only section screen must name its unsupported anchor owners: " + unsupported;
    }
    final output = std.process.Environment.variable("HOBBER_DRIVE_SUPPORT_EVIDENCE");
    if (output != null) {
      section(output + "-box-intermediate-motor-flange.svg",
        [for (b in cells) BoxAlgebra.limits(b)],
        HobberSkeleton.reference().xNominal().motorFace - 10);
      section(output + "-box-intermediate-under-motor.svg",
        [for (b in cells) BoxAlgebra.limits(b)],
        (HobberSkeleton.reference().xNominal().motorFace + HobberSkeleton.reference().xNominal().motorRear) / 2);
    }
    final result = {
      assertions: n,
      boxIntermediate: {before: cells.length, after: compact.length, volumeMm3: intermediate.volume()},
      finalBoxHull: {
        status: "unsupported",
        features: [for (cavity in nonbox) cavity.featureId],
        anchorOwners: [for (anchor in source.embeddedAnchors()) anchor.owner]
      },
      finalSection: {status: "unsupported", message: unsupported},
      exactFinalReconstruction: true,
      driveSeatRequiredBackingMm3: required,
      driveSeatMissingBackingMm3: missingVolume,
      backingDepthMm: 50,
      probes: probes,
      solidCount: body.solidCount(),
      castingMassKg: machine.bed.castingByWeight().kg,
      scope: "Exact native support continuity and box-intermediate regression; final round-cavity and anchor occupancy box hull/stiffness unsupported. Not structural qualification."
    };
    if (output != null) {
      std.fs.Files.writeText(output + ".json",
        materia.project.CanonicalJson.write(result)).unwrap();
    }
    println("HOBBER_DRIVE_SUPPORT " + materia.project.CanonicalJson.write(result));
  }
}
