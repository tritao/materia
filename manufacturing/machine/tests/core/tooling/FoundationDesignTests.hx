import MillProject;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.casting.CastingCavities;
import materia.casting.CastingPatterns;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.component.PartRecordings;
import materia.machine.structural.MineralCasting;
import materia.machine.testing.SupplierCadAvailability;

/** Independent frozen pre-migration CAD plus exact neutral/CAD intersection checks. */
class FoundationDesignTests {
  static var assertions = 0;

  static function same(a:Part, b:Part, id:String):Void {
    final added = a.subtract(b);
    final removed = b.subtract(a);
    final difference = added.volume() + removed.volume();
    added.close();
    removed.close();
    assertions++;
    if (difference > 1e-3) throw id + " symmetric difference: " + difference;
    println(id + " symmetric difference: " + difference);
  }

  /** Certify that the approved radius adds only the two intended fillets,
   * leaving the base and every column service-hole frame unchanged. */
  static function columnCornerCorrection(frame:BenchMillFrame):Void {
    final details = MillCastingDetails();
    details.columnFootCornerRadiusMm = 3.2;
    final previous = BenchMillFrame.create(frame.layout, frame.zAxis, frame.xyAxis, details);
    final scope = materia.cad.modeling.Scope();
    defer scope.close();
    final radius = frame.casting.columnFootCornerRadiusMm;
    assertions++;
    if (radius != 12) throw "Approved structural column corner radius must be 12 mm";
    final before = scope.own(previous.column.body.geometry());
    final after = scope.own(frame.column.body.geometry());
    final added = scope.own(after.subtract(before));
    final removed = scope.own(before.subtract(after));
    final regions:Array<Part> = [];
    for (side in [-1, 1]) {
      regions.push(scope.own(PartRecordings.evaluate(b -> b.translate(b.block(radius, frame.layout.columnDepth,
        radius), side * (frame.layout.columnWidth / 2 + radius / 2), 0,
        materia.machine.milling.MillFrameLayout.COLUMN_FOOT_HEIGHT))));
    }
    final outside = scope.own(added.subtractAll(regions));
    final expected = 2 * frame.layout.columnDepth * (1 - Math.PI / 4) * (radius * radius - 3.2 * 3.2);
    assertions++;
    if (removed.volume() > 1e-3 || outside.volume() > 1e-3 || Math.abs(added.volume() - expected)
      > 1e-3) {
      throw "Column corner correction changes geometry outside the approved fillets";
    }
    println("Approved column corner correction adds "
      + added.volume() + " mm3; removed " + removed.volume() + " mm3");
    var oldRows:Array<materia.machine.structural.MineralFoundation.PostCureInsertPlacement> =
      [for (row in previous.column.insertLocations()) {
        id: row.id, purpose: row.purpose, part: row.part, pose: row.pose
      }];
    oldRows = oldRows.concat(previous.column.postCureLocations());
    var rows:Array<materia.machine.structural.MineralFoundation.PostCureInsertPlacement> =
      [for (row in frame.column.insertLocations()) {
        id: row.id, purpose: row.purpose, part: row.part, pose: row.pose
      }];
    rows = rows.concat(frame.column.postCureLocations());
    for (row in rows) {
      final old = oldRows.filter(entry -> entry.id == row.id);
      assertions++;
      if (old.length != 1
        || materia.tooling.ToolingCodec.canonical(old[0].pose) != materia.tooling.ToolingCodec.canonical(row.pose)
        || materia.tooling.ToolingCodec.canonical(old[0].part.insertSpec().holes)
        != materia.tooling.ToolingCodec.canonical(row.part.insertSpec().holes)) {
        throw "Column corner correction moved an insert or service hole: " + row.id;
      }
    }
    same(scope.own(previous.base.body.geometry()),
      scope.own(frame.base.body.geometry()),
      "mill-base unchanged by column corner correction");
  }

  /** Source pockets meet at declared openings; they never share interior.
   * Bounds only discard separated pairs. Profiles use the exact CAD cavity. */
  static function disjointPockets(source:MineralCasting, id:String):Void {
    final cavities = source.finishedCavities();
    final envelope = source.castingEnvelope();
    final entries = [for (feature in source.castingFeatures()) if (feature.kind != InsertRecess) {
      id: feature.id, bounds: materia.casting.CastingRegionBounds.box(CastingCavities.cutRegion(envelope,
        feature)), cavity: cavities.filter(cavity -> cavity.featureId == feature.id)[0]
    }];
    for (index in 0...entries.length) {
      for (other in index + 1...entries.length) {
        final a = entries[index];
        final b = entries[other];
        if (a.bounds != null && b.bounds != null && materia.casting.BoxAlgebra.intersection(a.bounds,
          b.bounds) == null) {
          continue;
        }
        var volume:Float;
        {
          final partA = materia.machine.structural.CastingCavityCad.part(a.cavity);
          defer partA.close();
          final partB = materia.machine.structural.CastingCavityCad.part(b.cavity);
          defer partB.close();
          final common = partA.intersect(partB);
          defer common.close();
          volume = common.volume();
        }
        if (volume > 1e-7) throw "Source pockets overlap: " + id + ": " + a.id + ", " + b.id;
      }
    }
    assertions++;
  }

  /** Catalogue sockets remain single source inserts, without duplicate box seats. */
  static function socketCount(foundation:materia.machine.structural.MineralFoundation):Void {
    final sockets = foundation.insertLocations().filter(row -> switch row.part.insertSpec().origin {
      case Catalogue(product):
        product.reference == materia.machine.structural.FixingSockets.PFEIFER_REFERENCE;
      default:
        false;
    });
    assertions++;
    // Ten tray clamps since the X motor bay opened (758a9ae92 removed the two inner clamp/socket pairs).
    if (sockets.length != 10) {
      throw "Hobber tray needs ten catalogue sockets without duplicate box seats: "
        + sockets.length;
    }
  }

  static function sourceGeometrySupport():Void {
    for (rounded in [false, true]) {
      final baseFeature = CastingPatterns.box(rounded ? "rounded-source" : "drafted-source",
        materia.casting.CastingFeature.CastingFeatureKind.Lightening,
        [CastingPatterns.face("body.z-min")],
        20,
        20,
        20);
      final feature:materia.casting.CastingFeature = {
        id: baseFeature.id,
        kind: baseFeature.kind,
        geometry: baseFeature.geometry,
        openings: baseFeature.openings,
        draft: rounded ? baseFeature.draft : {degrees: 3, axis: {x: 0, y: 0, z: -1}},
        cornerRadius: rounded ? 3 : baseFeature.cornerRadius,
        owner: baseFeature.owner,
        adjustable: baseFeature.adjustable
      };
      final source = MineralCasting(ComponentValues().setNumber("width", 100).setNumber("depth",
        80).setNumber("height",
        120).setToken("features",
        CastingPatterns.encode([feature])));
      assertions++;
      if (source.collisionHullQualification.status
        != materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus.Unsupported) {
        throw "A box-only hull must not approximate rounded or drafted source intent";
      }
      if (rounded) {
        final body = source.geometry();
        final volume = body.volume();
        body.close();
        final expected = 100 * 80 * 120 - (400 - (4 - Math.PI) * 9) * 20;
        assertions++;
        if (Math.abs(volume - expected) > 1e-5) throw "Rounded source CAD differs from the analytic cavity volume";
      } else {
        final body = source.geometry();
        final volume = body.volume();
        body.close();
        final offset = 20 * Math.tan(3 * Math.PI / 180);
        final expected = 100 * 80 * 120 - 20 * (400 - 40 * offset + 4 * offset * offset / 3);
        assertions++;
        if (Math.abs(volume - expected) > 1e-5) throw "Drafted source CAD differs from the analytic cavity volume";
      }
    }
  }

  static function buriedThreadExit():Void {
    final choice =
      materia.machine.structural.InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(12).mating());
    final dimensions = ComponentValues().setNumber("width", 100).setNumber("depth", 100).setNumber("height", 60);
    final insertValues = materia.machine.structural.CastInsert.boxValues(40, 40, 25).setToken("role",
      "threaded-anchor");
    var failed = false;
    try materia.machine.structural.MineralFoundation(dimensions,
      [{
        id: "anchor",
        purpose: materia.casting.InsertSpec.InsertRole.ThreadedAnchor,
        pose: F.translation(0, 0, 35),
        openings: [CastingPatterns.face("body.z-max")],
        part: materia.machine.structural.CastInsert(insertValues.setToken("holes",
          materia.machine.structural.InsertHoles.tappedThrough(choice, 25)))
      }]) catch (error:Exception) failed =
      '$error'.contains("Through insert thread exits into casting material: anchor/fixing");
    assertions++;
    if (!failed) throw "A buried tapped through-hole must be rejected by the source design";
    final foundation = materia.machine.structural.MineralFoundation(dimensions,
      [{
        id: "anchor",
        purpose: materia.casting.InsertSpec.InsertRole.ThreadedAnchor,
        pose: F.translation(0, 0, 35),
        openings: [CastingPatterns.face("body.z-max")],
        part: materia.machine.structural.CastInsert(insertValues.setToken("holes",
          materia.machine.structural.InsertHoles.tappedBlind(choice, 25)))
      }]);
    final hole =
      materia.machine.structural.InsertHoles.records(foundation.insertLocations()[0].part.parameterToken("holes"))[0];
    assertions++;
    if (hole.extent != Blind || hole.depth != 22 || hole.clearanceDiameter
      != 13.5) {
      throw "Blind C45 anchor must preserve its policy back wall and ISO 273 medium clearance";
    }
    for (width in [40.0, 4.0]) {
      final opening = materia.machine.structural.CastingFeaturePatterns.box("service",
        ServiceOpening,
        [CastingPatterns.face("body.z-min")],
        {width: width, depth: 40, height: 35, x: 0, y: 0, z: 0});
      var accepted = true;
      try materia.machine.structural.MineralFoundation(dimensions.setToken("features",
        CastingPatterns.encode([opening])),
        [{
          id: "anchor",
          purpose: materia.casting.InsertSpec.InsertRole.ThreadedAnchor,
          pose: F.translation(0, 0, 35),
          openings: [
            CastingPatterns.face("body.z-max"),
            CastingPatterns.feature("service")
          ],
          part: materia.machine.structural.CastInsert(insertValues.setToken("holes",
            materia.machine.structural.InsertHoles.tappedThrough(choice, 25)))
        }]) catch (error:Exception) {
        if (!'$error'.contains("Through insert thread exits into casting material: anchor/fixing")) throw error;
        accepted = false;
      }
      assertions++;
      if (accepted
        != (width == 40)) {
        throw "The whole thread exit disk must open into the declared feature, not just its centre";
      }
    }

  }

  public static function main():Void {
    sourceGeometrySupport();
    buriedThreadExit();
    final flat = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.blindFastener(flat, "flat-bottom anchor", {
      length: 40,
      grip: 20,
      threadDepth: 23.5,
      cylindricalDrillDepth: 27,
      drillTip: 0,
      thickness: 30,
      minEngagement: 15.6,
      minTipGap: 1.75,
      minBack: 3
    });
    flat.throwIfErrors();
    assertions++;
    var negativePoint = false;
    try materia.machine.design.DesignChecks.blindFastener(flat, "invalid point", {
      length: 40,
      grip: 20,
      threadDepth: 23.5,
      cylindricalDrillDepth: 27,
      drillTip: -1,
      thickness: 30,
      minEngagement: 15.6,
      minTipGap: 1.75,
      minBack: 3
    }) catch (error:Exception) negativePoint = '$error'.contains("Invalid blind drill point");
    assertions++;
    if (!negativePoint) throw "A flat bottom must not admit an invalid negative drill point";

    final spec = materia.machine.standard.FastenerThreads.coarse(12).mating();
    final limits = materia.machine.design.ThreadedHolePolicy.resolve(spec, C45Bright);
    assertions++;
    if (Math.abs(limits.minEngagement - 15.6) > 1e-9
      || limits.minTipGap != spec.pitch || limits.minBack != 3 || limits.minWall != 12
      || Math.abs(limits.minClearance - 1.2) > 1e-9) {
      throw "Steel hole policy must resolve dimensional design minima";
    }
    final custom = materia.machine.design.ThreadedHolePolicy.resolve(spec, C45Bright, {minEngagement: 18});
    assertions++;
    if (custom.minEngagement != 18
      || custom.overrides.minEngagement != 18 || custom.minWall != limits.minWall || limits.overrides.minEngagement
      != null) {
      throw "Hole limit overrides must be recorded without changing policy defaults";
    }
    var rejected = false;
    try materia.machine.design.ThreadedHolePolicy.resolve(spec,
      C45Bright, {minWall: 0}) catch (e:Exception) rejected = '$e'.contains("finite and positive: minWall");
    assertions++;
    if (!rejected) throw "Hole policy accepted a placeholder wall limit";
    final pattern = materia.machine.structural.InsertHoles.records(materia.machine.structural.InsertHoles.through(6,
      20));
    final p0 = pattern[0];
    final p0f = p0.frame;
    pattern[0] = {
      id: "left",
      frame: AssemblyFrame(-10, p0f.y, p0f.z, p0f.qx, p0f.qy, p0f.qz, p0f.qw),
      diameter: p0.diameter,
      depth: p0.depth,
      extent: p0.extent,
      thread: p0.thread,
      tapDrill: p0.tapDrill,
      threadDepth: p0.threadDepth,
      clearanceDiameter: p0.clearanceDiameter,
      counterbore: p0.counterbore,
      relief: p0.relief,
      limits: p0.limits
    };
    final r0 = materia.machine.structural.InsertHoles.records(materia.machine.structural.InsertHoles.through(6, 20))[0];
    final r0f = r0.frame;
    final right:materia.casting.InsertHole = {
      id: "right",
      frame: AssemblyFrame(10, r0f.y, r0f.z, r0f.qx, r0f.qy, r0f.qz, r0f.qw),
      diameter: r0.diameter,
      depth: r0.depth,
      extent: r0.extent,
      thread: r0.thread,
      tapDrill: r0.tapDrill,
      threadDepth: r0.threadDepth,
      clearanceDiameter: r0.clearanceDiameter,
      counterbore: r0.counterbore,
      relief: r0.relief,
      limits: r0.limits
    };
    pattern.push(right);
    final encoded = materia.machine.structural.InsertHoles.fromNeutral(pattern);
    final restored = materia.machine.structural.InsertHoles.records(encoded);
    final interfaces = materia.machine.structural.InsertHoles.facet(restored, 50, 40, 20);
    final copied = materia.machine.structural.InsertHoles.copy(interfaces);
    assertions++;
    if (copied.length != 2
      || copied[0].frame.x != -10 || copied[1].frame.x != 10
      || materia.machine.structural.InsertHoles.fromNeutral(copied)
      != encoded) {
      throw "Insert hole pattern must retain frames and resolved policy through the facet";
    }
    final c1 = copied[1];
    copied[1] = {
      id: c1.id,
      frame: c1.frame,
      diameter: c1.diameter,
      depth: c1.depth,
      extent: c1.extent,
      thread: c1.thread,
      tapDrill: c1.tapDrill,
      threadDepth: c1.threadDepth,
      clearanceDiameter: c1.clearanceDiameter,
      counterbore: {diameter: 12, depth: 3},
      relief: c1.relief,
      limits: c1.limits
    };
    final analytic = materia.casting.InsertHoleGeometry.massProperties(50, 40, 20, copied);
    final insert = materia.machine.structural.CastInsert(materia.machine.structural.CastInsert.boxValues(50, 40,
      20).setToken("role",
      "generic-mount").setToken("holes",
      materia.machine.structural.InsertHoles.fromNeutral(copied)));
    final solid = insert.geometry();
    final physical = solid.massProperties();
    solid.close();
    assertions++;
    if (Math.abs(analytic.volume - physical.volume) > 1e-6 || Math.abs(analytic.center.x - physical.centerOfMass.x)
      > 1e-7 || Math.abs(analytic.center.z - physical.centerOfMass.z)
      > 1e-7) {
      throw "Multi-hole insert mass and centroid must agree with actual drilled steel CAD";
    }
    final b0 = materia.machine.structural.InsertHoles.records(materia.machine.structural.InsertHoles.through(6, 20))[0];
    final blind:materia.casting.InsertHole = {
      id: b0.id,
      frame: b0.frame,
      diameter: b0.diameter,
      depth: 8,
      extent: materia.casting.InsertHole.HoleExtent.Blind,
      thread: b0.thread,
      tapDrill: b0.tapDrill,
      threadDepth: b0.threadDepth,
      clearanceDiameter: b0.clearanceDiameter,
      counterbore: {diameter: 12, depth: 3},
      relief: b0.relief,
      limits: b0.limits
    };
    final blindInsert = materia.machine.structural.CastInsert(materia.machine.structural.CastInsert.boxValues(50,
      40, 20).setToken("role",
      "generic-mount").setToken("holes",
      materia.machine.structural.InsertHoles.fromNeutral([blind])));
    final drilled = blindInsert.geometry();
    final actualBlind = drilled.massProperties();
    final maskCache = PosedParts();
    final mask = maskCache.posed(materia.machine.tooling.ToolingPin.boreMask(blind), blind.frame);
    maskCache.close();
    final common = mask.intersect(drilled);
    final overlapVolume = common.volume();
    common.close();
    mask.close();
    drilled.close();
    final expectedBlind = materia.casting.InsertHoleGeometry.massProperties(50, 40, 20, [blind]);
    assertions++;
    if (overlapVolume > 1e-7 || Math.abs(expectedBlind.volume - actualBlind.volume)
      > 1e-6) {
      throw "Blind counterbore depth and stepped protection must agree with actual CAD";
    }
    final tapped =
      materia.machine.structural.InsertHoles
      .records(materia.machine.structural.InsertHoles.tappedThrough(materia.machine.structural.InsertHoles
      .metricThread(materia.machine.standard.FastenerThreads.coarse(12).mating()),
      20));
    final t0 = tapped[0];
    tapped[0] = {
      id: t0.id,
      frame: t0.frame,
      diameter: t0.diameter,
      depth: t0.depth,
      extent: t0.extent,
      thread: t0.thread,
      tapDrill: t0.tapDrill,
      threadDepth: t0.threadDepth,
      clearanceDiameter: t0.clearanceDiameter,
      counterbore: t0.counterbore,
      relief: t0.relief,
      limits: materia.machine.design.ThreadedHolePolicy.neutral(custom)
    };
    final overridden = materia.machine.structural.InsertHoles.fromNeutral(tapped);
    final recovered = materia.machine.structural.InsertHoles
      .copy(materia.machine.structural.InsertHoles.facet(materia.machine.structural.InsertHoles.records(overridden),
      50,
      40,
      20));
    assertions++;
    if (recovered[0].limits.policyId != custom.policyId
      || recovered[0].limits.overrides[0].value != 18 || materia.machine.structural.InsertHoles.fromNeutral(recovered)
      != overridden) {
      throw "Insert facet lost resolved limits or their recorded overrides";
    }
    final target = materia.machine.structural.CastInsert(materia.machine.structural.CastInsert.boxValues(50, 40,
      20).setToken("role",
      "generic-mount").setToken("holes",
      materia.machine.structural.InsertHoles.tappedThrough(materia.machine.structural.InsertHoles
      .metricThread(materia.machine.standard.FastenerThreads.coarse(12).mating()),
      20)));
    final clamp = materia.machine.structural.CastInsert(materia.machine.structural.CastInsert.boxValues(50, 50,
      5).setToken("role",
      "generic-mount").setToken("holes",
      materia.machine.structural.InsertHoles.through(14, 5)));
    final screw = materia.machine.standard.SocketHeadCapScrew.metric("M12", 30,
      materia.machine.standard.PropertyClass.Steel88);
    final head = materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 25, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final joint = materia.machine.assembly.MachineAssembly();
    joint.addComponent("target", target);
    joint.addComponent("clamp", clamp, materia.assembly.AssemblyFrames.translation(0, 0, 20));
    joint.addComponent("screw",
      screw,
      materia.assembly.AssemblyFrames.compose(head, materia.assembly.AssemblyFrames.inverse(screw.bearingFrame())));
    joint.addDesignRequirement(materia.machine.design.DesignRequirement.FastenerJoint("through-fixing",
      "screw",
      {member: "target", feature: "fixing"},
      [{member: "clamp", feature: "fixing"}]));
    final throughAudit = materia.machine.structural.AssemblyDesignChecks.check(joint);
    throughAudit.throwIfErrors();
    assertions++;
    joint.replaceComponent("screw",
      materia.machine.standard.SocketHeadCapScrew.metric("M12", 10, materia.machine.standard.PropertyClass.Steel88));
    final shortAudit = materia.machine.structural.AssemblyDesignChecks.check(joint);
    assertions++;
    if (shortAudit.items.count(item -> item.subject == "through-fixing thread engagement")
      != 1) {
      throw "Through-hole fasteners must still enforce numeric engagement limits";
    }
    rejected = false;
    try materia.machine.structural.InsertHoles.records('{"version":2,"holes":[]}') catch (e:Exception) rejected =
      '$e'.contains("Unsupported insert hole recipe");
    assertions++;
    if (!rejected) throw "Legacy insert hole encoding must be rejected";
    final root =
      materia.machine.catalog.RepositoryRoot.path("manufacturing/machine/tests/tooling/fixtures/foundation-design");
    final frame = MillProject.smallFrame();
    columnCornerCorrection(frame);
    if (std.process.Environment.arguments().contains("--export-approved-mill")) {
      for (row in [{id: "mill-base", body: frame.base.body}, {id: "mill-column", body: frame.column.body}]) {
        final part = row.body.geometry();
        defer part.close();
        part.shape.exportStep(root + "/" + row.id + "-simplified.step");
      }
      return;
    }
    if (std.process.Environment.arguments().contains("--export-approved-hobber")) {
      final sources:Array<{id:String, part:materia.machine.structural.MineralFoundation}> = [
        {id: "hobber-bed", part: hobber.MineralCastBed(hobber.HobberSkeleton.reference())},
        {id: "hobber-column", part: hobber.MineralCastColumn(hobber.HobberSkeleton.reference())}
      ];
      for (row in sources) {
        final part = row.part.body.geometry();
        defer part.close();
        part.shape.exportStep(root + "/" + row.id + "-simplified.step");
      }
      return;
    }
    final columnBolts = frame.components().filter(row -> row.id.startsWith("columnBolt"));
    assertions++;
    if (columnBolts.length != 4) throw "Mill needs its four column service screws";
    for (row in columnBolts) {
      final bolt = cast(row.component, materia.machine.standard.SocketHeadCapScrew);
      assertions++;
      if (bolt.length != 40 || bolt.propertyClass != materia.machine.standard.PropertyClass.Steel88) {
        throw "Mill column service screws must derive the 40 mm stack length and class 8.8";
      }
    }
    final mold = materia.machine.tooling.CastingMoldCad.plan(MillMoldSetup.document(frame),
      MillMoldSetup.options(frame));
    assertions++;
    if (mold.coreUnits.length != 10 || mold.coreUnits.count(unit -> unit.coreIds.length == 1)
      != 10) {
      throw "Six directly authored underside pockets and four foot-access pockets need ten individual core units";
    }
    final reference =
      materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(root + "/reference.json").unwrap());
    if (std.process.Environment.arguments().contains("--audit-openings")) {
      for (source in [
        frame.base.body,
        frame.column.body
      ]) {
        for (feature in source.castingFeatures()) {
          println(feature.id
            + " " + materia.project.CanonicalJson.write(feature.openings));
        }
      }
    }
    final millOnly = std.process.Environment.arguments().contains("--mill-only");
    if (millOnly && std.process.Environment.arguments().contains("--write-baseline-current"))
      throw "A focused mill check cannot overwrite the four-foundation baseline";
    final foundations:Array<{id:String, part:materia.machine.structural.MineralFoundation}> = [
      {id: "mill-base", part: frame.base},
      {id: "mill-column", part: frame.column}
    ];
    if (!millOnly
      && SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"], "FoundationDesignTests (hobber foundations)")) {
      foundations.push({id: "hobber-bed", part: hobber.MineralCastBed(hobber.HobberSkeleton.reference())});
      foundations.push({id: "hobber-column", part: hobber.MineralCastColumn(hobber.HobberSkeleton.reference())});
    }
    final baseline = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(root
      + "/../../../../../../machines/flexspline-hobber/checks/evidence/BASELINE_FOUNDATIONS.json").unwrap());
    if (baseline.string("format") != "machinekit.foundation-baseline"
      || baseline.int("version") != 3) {
      throw "Unsupported foundation migration baseline";
    }
    final frozenRows = materia.casting.CastingRecordCodec.array(baseline, "currentBeforeMigration");
    final currentRows:Array<std.json.JsonValue> = [];
    for (row in foundations) {
      disjointPockets(row.part.body, row.id);
      assertions++;
      if (row.part.body.castingFeatures().any(feature -> feature.id.contains("-fragment-")))
        throw "Foundation pockets must be directly authored at named design stations: " + row.id;
      final result = std.process.Command("gzip").args(["-dc", root + "/" + row.id + "-simplified.step.gz"])
        .output().unwrap();
      if (!result.succeeded()) throw "Cannot decode frozen migration CAD fixture";
      final text = result.stdoutText();
      final records = materia.casting.CastingRecordCodec.array(reference.object(row.id.startsWith("mill-")
        ? "approvedSimplification" : "approvedHobberSimplification"), "files");
      final matches = records.filter(record -> materia.casting.CastingRecordCodec.string(record, "id") == row.id);
      assertions++;
      if (matches.length != 1
        || std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex()
        != materia.casting.CastingRecordCodec.string(matches[0], "stepSha256")
        || std.bytes.Bytes.ofString(text).length
        != materia.casting.CastingRecordCodec.number(matches[0], "stepBytes")) {
        throw "Frozen migration CAD fixture fingerprint mismatch: " + row.id;
      }
      final previous = Part(materia.cad.Shape.importStepText(text));
      final actual = row.part.body.geometry();
      same(previous, actual, row.id + " approved source simplification");
      final sourceDatums = row.part.body.foundationDatumScheme();
      final sourceInput = materia.machine.tooling.FoundationToolingAdapter.snapshot(row.part,
        sourceDatums?.foundationId ?? row.id,
        1);
      final unsupported = row.part.body.finishedCavities().filter(cavity -> !CastingCavities.supportsBoxes(cavity));
      final boxSupported = row.part.body.collisionHullQualification.status
        == materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus.Supported;
      final boxes = boxSupported ? row.part.body.materialBoxes() : null;
      final half = row.id == "hobber-bed"
        ? hobber.HobberSkeleton.reference().xNominal().footSpan / 2 : row.part.body.parameterNumber("width") / 2;
      currentRows.push(materia.project.CanonicalJson.toJsonValue({
        id: row.id,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(sourceInput),
        sourceCodecVersion: materia.tooling.ToolingCodec.VERSION,
        volumeMm3: actual.volume(),
        massKg: row.part.body.massProperties().mass,
        boxStatus: boxSupported ? "pass" : "unsupported",
        boxReason: row.part.body.collisionHullQualification.reason,
        unsupportedFeatures: [for (cavity in unsupported) cavity.featureId],
        minimumIyMm4: boxes == null ? null : materia.casting.BoxAlgebra.minimumIy(boxes, -half, half)
      }));
      previous.close();
      actual.close();
      if (row.id.startsWith("hobber-")) {
        final cursor = std.text.TextCursor(row.id);
        cursor.skipText("hobber-");
        final kind = row.id.slice(cursor.index());
        final frozen = frozenRows.filter(before -> materia.casting.CastingRecordCodec.string(before, "id") == kind)[0];
        final frozenCells = materia.casting.CastingRecordCodec.array(frozen, "cells");
        final previousCells:Array<materia.casting.Box3> = [for (box in frozenCells) {
          x: materia.casting.CastingRecordCodec.number(box,
            "x"), y: materia.casting.CastingRecordCodec.number(box, "y"),
          z: materia.casting.CastingRecordCodec.number(box,
            "z"), width: materia.casting.CastingRecordCodec.number(box,
            "width"), depth: materia.casting.CastingRecordCodec.number(box,
            "depth"), height: materia.casting.CastingRecordCodec.number(box,
            "height")
        }];
        final frozenHalf = materia.casting.CastingRecordCodec.number(frozen, "halfSpan");
        final historicalIy = materia.casting.BoxAlgebra.minimumIy(previousCells,
          -frozenHalf, frozenHalf);
        final frozenIy = materia.casting.CastingRecordCodec.number(frozen, "minimumIy");
        assertions++;
        if (Math.abs(historicalIy - frozenIy)
          > frozenIy * 1e-10) {
          throw "Shared algebra changes historical frozen section Iy: " + row.id;
        }
        final boxFeatures = row.part.body.castingFeatures()
          .filter(feature -> materia.casting.CastingFeature.CastingGeometrySolids.isBox(feature.geometry.solid));
        final cells = materia.casting.BoxAlgebra.material(row.part.body.castingEnvelope(), boxFeatures);
        // The historic cells still prove the shared section algebra above.
        // Approved geometry intentionally differs from them. Prove current
        // box material against native booleans; the full source is separately
        // compared with its approved frozen STEP, including non-box hardware.
        final boxValues = row.part.body.values().copy().setToken("features",
          CastingPatterns.encode(boxFeatures)).setToken("embeddedAnchors",
          "[]");
        final nativeBoxes = MineralCasting(boxValues).geometry();
        var neutralBoxes:Part;
        try neutralBoxes = PartRecordings.evaluate(b -> b.unionAll([for (cell in cells) b.boxBetween(cell.x,
          cell.x + cell.width, cell.y, cell.y + cell.depth, cell.z, cell.z + cell.height)])) catch (error:Exception) {
            nativeBoxes.close();
            throw error;
          }
        {
          defer {
            nativeBoxes.close();
            neutralBoxes.close();
          }
          same(nativeBoxes,
            neutralBoxes, row.id + " shared box material versus native booleans");
        }
        if (kind == "bed") socketCount(row.part);
        if (kind == "bed") {
          var message = "";
          try row.part.body.minimumSectionIy(-half, half) catch (error:Exception) message = '$error';
          assertions++;
          if (!message.startsWith("Unsupported non-box anchor material for inserts: ")
            || row.part.body.embeddedAnchors().any(anchor -> !message.contains(anchor.owner))) {
            throw "Final casting box-only stiffness must name its unsupported anchor owners: " + message;
          }
        }
        final features = row.part.body.castingFeatures();
        if (kind == "bed") {
          assertions++;
          if (features.any(feature -> feature.kind == InterfaceRecess
            && feature.owner != null && feature.owner.startsWith("footSeat"))) {
            throw "Compression feet must not leave cast plate registers";
          }
        }
        assertions++;
        if (row.part.insertLocations().filter(entry -> entry.id == "driveSeat")[0].part.parameterToken("role")
          != "drive-mount") {
          throw "Hobber drive seats require their explicit source role";
        }
      }
    }
    if (std.process.Environment.arguments().contains("--write-baseline-current")) {
      final updated =
        materia.casting.CastingRecordCodec.withField(materia.casting.CastingRecordCodec.withField(baseline,
        "currentDesign", currentRows),
        "currentDesignBasis",
        "Exact native volumes; box-only sections are Unsupported for non-box socket recesses and embedded anchor hardware, never approximated.");
      std.fs.Files.writeText(root
        + "/../../../../../../machines/flexspline-hobber/checks/evidence/BASELINE_FOUNDATIONS.json",
        std.json.Json.print(updated, "  ") + "\n").unwrap();
    }
    println("FoundationDesignTests: " + assertions + " assertions passed");
  }
}
