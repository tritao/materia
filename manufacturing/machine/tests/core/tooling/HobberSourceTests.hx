import hobber.HobberCastingPockets;
import hobber.HobberSkeleton;
import hobber.MineralCastBed;
import hobber.MineralCastColumn;
import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.casting.CastingCavities;
import materia.casting.CastingPatterns;
import materia.machine.testing.SupplierCadAvailability;

/** Approved source declarations, independent of artifact export. Native kit
 * review still proves reconstruction, fixture clearance and both motion graphs. */
@:access(hobber.HobberFoundationSizing) class HobberSourceTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  public static function bodyIntent():Void {
    for (kind in ["bed", "column"]) {
      final values = HobberSkeleton.reference().foundationBodyValues(kind);
      final cuts = CastingPatterns.decode(values.token("features"));
      final envelope = materia.casting.CastingEnvelope.build(values.number("width"),
        values.number("depth"),
        values.number("height"));
      final cavities = CastingCavities.derive(envelope, cuts);
      check(cavities.length == cuts.length, "Every declared source cut derives exactly: " + kind);
      final byFeature = Map<String, Array<materia.casting.Box3>>();
      var voids:Array<materia.casting.Box3> = [];
      for (cavity in cavities) {
        check(CastingCavities.supportsBoxes(cavity),
          "Hobber design cuts retain exact box topology: " + cavity.featureId);
        final boxes = CastingCavities.boxes(cavity);
        byFeature.set(cavity.featureId, boxes);
        voids = voids.concat(boxes);
      }
      for (group in BoxAlgebra.groups(BoxAlgebra.subtract(voids, []))) {
        final members = cuts.filter(feature -> {
          final boxes = byFeature.get(feature.id);
          if (boxes == null) throw 'Missing cavity boxes for ${feature.id}';
          return BoxAlgebra.volume(BoxAlgebra.subtract(boxes, group)) < BoxAlgebra.volume(boxes) - 1e-7;
        });
        check(members.any(feature -> feature.openings.any(opening -> opening.kind == BodyFace)),
          "Every source cavity network has a declared body opening: "
          + [for (feature in members) feature.id].join(", "));
      }
      if (kind == "column") {
        check(cuts.length == 3
          && cuts.count(feature -> feature.kind == ServiceOpening && feature.id.startsWith("head-recess-"))
          == 3,
          "The column is solid apart from its declared head recess");
      } else {
        final drive = cuts.filter(feature -> feature.id == "pocket-driveRibRear-leftWebInside-floor")[0];
        check(drive.openings.count(opening -> opening.kind == BodyFace && opening.target == "body.z-min") == 1,
          "The drive chamber opens directly to the sole");
        final duct = cuts.filter(feature -> feature.id == "cable-route")[0];
        check(duct.openings.length == 2 && duct.openings.count(opening -> opening.kind == BodyFace) == 2,
          "The cable duct has two real end-face openings");
      }
    }
  }

  /**
   * The aggregate rules on the design's own boxes, before any mold is planned: the wall between the plinth's X drive channel
   * and work well, and the resin between the column's head recesses and the steel cast in beside them. `CastingAggregateReview`
   * certifies both on the exact castings.
   */
  static function aggregateLands():Void {
    function cavities(kind:String):Array<materia.casting.CastingCavities.FinishedCastingCavity> {
      final values = HobberSkeleton.reference().foundationBodyValues(kind);
      return CastingCavities.derive(materia.casting.CastingEnvelope.build(values.number("width"),
        values.number("depth"), values.number("height")), CastingPatterns.decode(values.token("features")));
    }
    function limitsOf(cavity:materia.casting.CastingCavities.FinishedCastingCavity):Array<Float>
      return BoxAlgebra.limits(CastingCavities.boxes(cavity)[0]);
    final bed = cavities("bed");
    final channel = limitsOf(bed.filter(cavity -> cavity.featureId == "X-drive-channel")[0]);
    final well = limitsOf(bed.filter(cavity -> cavity.featureId == "work-well")[0]);
    final wall = channel[0] - well[3];
    check(wall >= HobberCastingPockets.WALL - 1e-7,
      "The X drive channel leaves " + wall + " mm of wall to the work well, less than " + HobberCastingPockets.WALL);
    final column = MineralCastColumn(HobberSkeleton.reference());
    var measured = 0;
    for (row in column.insertLocations()) {
      // The drive seat opens into the recess; the others are buried beside it.
      if (row.purpose == materia.casting.InsertSpec.InsertRole.DriveMount) continue;
      final box = materia.casting.CastingRegionBounds.box(Placed({solid: Insert(row.part.bodySpec()), pose: row.pose}));
      if (box == null) throw "Column insert has no exact box: " + row.id;
      final steel = BoxAlgebra.limits(box);
      for (cavity in cavities("column")) {
        final recess = limitsOf(cavity);
        var squared = 0.0;
        for (axis in 0...3) {
          final gap = Math.max(0.0, Math.max(recess[axis] - steel[axis + 3], steel[axis] - recess[axis + 3]));
          squared += gap * gap;
        }
        measured++;
        final cover = Math.sqrt(squared);
        check(cover >= MineralCastBed.SOURCE_STEEL_COVER_MM - 1e-7,
          cavity.featureId + " leaves " + cover + " mm of resin over " + row.id + ", less than "
          + MineralCastBed.SOURCE_STEEL_COVER_MM);
      }
    }
    // Four soles, two rail seats and two lifting plates against three recesses.
    check(measured == 24, "Every buried column insert is measured against every head recess: " + measured);
  }

  static function foundationIntent():Void {
    final selections = if (std.process.Environment.arguments().contains("--column-only"))
      [HobberMoldSetup.HobberMoldCasting.Column] else if (std.process.Environment.arguments().contains("--plinth-only"))
      [HobberMoldSetup.HobberMoldCasting.Plinth] else [
        HobberMoldSetup.HobberMoldCasting.Plinth,
        HobberMoldSetup.HobberMoldCasting.Column
      ];
    for (kind in selections) {
      final foundation:materia.machine.structural.MineralFoundation = kind
        == Plinth ? MineralCastBed(HobberSkeleton.reference())
        : MineralCastColumn(HobberSkeleton.reference());
      final document = HobberMoldSetup.document(foundation, kind);
      final input = document.input;
      final axis = kind == Plinth ? F.transformVector(document.setup.sourceToMold, 0, 0,
        1) : F.transformVector(document.setup.sourceToMold,
        0,
        1,
        0);
      check(axis.z < -1 + 1e-8, "Declared mounting faces point toward the mold bed: " + kind);
      final lifting = input.inserts.filter(insert -> insert.role == materia.casting.InsertSpec.InsertRole.LiftingMount);
      final points = [for (point in input.liftingPoints) {
        final insert = input.inserts.filter(insert -> insert.id == point.insertId)[0];
        final hole = insert.holes.filter(hole -> hole.id == point.holeId)[0];
        final position = F.transformPoint(F.compose(insert.pose, hole.frame), 0, 0, 0);
        {
          id: point.id, x: position.x, y: position.y, z: position.z
        };
      }];
      check(points.length == 4 && lifting.length == (kind == Plinth ? 4 : 2),
        "Four source lifting threads; the column shares two continuous plates");
      for (point in points.filter(point -> point.id == "liftLeft" || point.id == "liftRight")) {
        final expectedX = if (kind == Plinth) -150
          - HobberSkeleton.reference().xNominal().bedCentre else if (point.id == "liftLeft") -160.0 else 160.0;
        final expectedY = if (kind == Plinth)(if (point.id == "liftLeft") -310.0 else 310.0) else -40.0;
        check(Math.abs(point.x - expectedX) + Math.abs(point.y - expectedY) < 1e-7,
          "Original lifting service X/Y centre does not move: " + point.id);
      }
      final additional = points.filter(point -> point.id.startsWith("liftAdditional"));
      check(additional.length == 2, "The source retains exactly two additional lifting points");
      check(kind == Plinth ? Math.abs(additional[0].x - additional[1].x) < 1e-7
        && Math.abs(additional[0].y + additional[1].y) < 1e-7 : Math.abs(additional[0].x + additional[1].x) < 1e-7
        && Math.abs(additional[0].y - additional[1].y) < 1e-7,
        "The additional lifting pair remains symmetric");
      final mass = materia.machine.structural.FoundationSizing.asCastMass(foundation);
      final relative = F.compose(HobberMoldSetup.options(input).serviceOrientation,
        F.inverse(document.setup.sourceToMold));
      final handling:materia.tooling.casting.CastingMoldPlan.HandlingPlan = {
        liftingPoints: input.liftingPoints,
        requiresFlip: F.transformVector(relative, 0, 0, 1).z < 1 - 1e-8,
        moldToService: relative,
        castingMassKg: mass.mass,
        centerOfMassMoldMm: F.transformPoint(document.setup.sourceToMold,
          mass.centreOfMass.x,
          mass.centreOfMass.y,
          mass.centreOfMass.z)
      };
      final liftingChecks = HobberMoldReview.liftingReview(document, handling);
      check(!liftingChecks.any(row -> row.status
        == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
        "Delivered lift review resolves each explicit thread, including multiple threads on one plate");
      check(liftingChecks.count(row -> row.rule == "tooling.handling.lift-polygon"
        && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == 1,
        "Delivered lifting polygon uses all four source threads");
      final xs = [for (point in points) point.x];
      final ys = [for (point in points) point.y];
      std.Comparison.sort(xs);
      std.Comparison.sort(ys);
      final x0 = xs[0];
      final x1 = xs[xs.length - 1];
      final y0 = ys[0];
      final y1 = ys[ys.length - 1];
      final c = mass.centreOfMass;
      check(mass.unaccounted.length == 0 && c.x > x0 && c.x < x1 && c.y > y0 && c.y < y1,
        "Actual source CoM lies inside the four-thread lifting polygon");
      var total = 0.0;
      for (point in points) {
        final wx = Math.abs(point.x - x0) < 1e-7 ? (x1 - c.x) / (x1 - x0) : (c.x - x0) / (x1 - x0);
        final wy = Math.abs(point.y - y0) < 1e-7 ? (y1 - c.y) / (y1 - y0) : (c.y - y0) / (y1 - y0);
        final force = mass.mass * 9.80665 * wx * wy;
        total += force;
        check(force > 0 && force <= mass.mass * 9.80665 / 2,
          "Nominal vertical point share is positive and below the two-load-path anchor demand: " + point.id);
      }
      check(Math.abs(total - mass.mass * 9.80665) < 1e-6,
        "Nominal vertical shares balance source weight; hardware and sling qualification remain Pending");
      for (insert in lifting) {
        final count = input.liftingPoints.count(point -> point.insertId == insert.id);
        final rules = switch insert.anchorage {
          case Bolted(rules, _):
            rules;
          default:
            throw "Missing lifting anchors";
        };
        final expected = mass.mass * 9.80665 * Math.min(2, count) / 2;
        check(Math.abs(rules.demand.liftingShareN - expected) < 1e-4,
          "A shared plate carries both possible active lifting paths, not only one point's share: " + insert.id);
        final size = materia.casting.InsertSpec.InsertBodyCodec.box(insert.body, insert.id);
        println("Source lifting " + kind + "/" + insert.id + " at "
          + insert.pose.x + ", " + insert.pose.y + "; blank " + size.width + " x " + size.depth + " x " + size.height);
      }
      final minimum = document.recipe.designReview.minimumLiftingPoints;
      check(minimum != null && materia.tooling.casting.CastHandling.liftingIds(document).length >= minimum,
        "Source lifting threads satisfy the unchanged shop point-count rule: " + kind);
      for (insert in input.inserts) {
        final stock = F.compose(document.setup.sourceToMold, insert.pose);
        final face = materia.tooling.casting.InsertFixturePlanner.mountingFace(insert,
          document.setup.sourceToMold,
          document.recipe.hardware);
        final holes = materia.tooling.casting.InsertFixturePlanner.availableHoles(insert);
        check(holes.any(hole -> materia.tooling.casting.InsertFixturePlanner.select(hole,
          stock,
          face,
          document.recipe.hardware) != null),
          "Every source insert has its own usable fixing thread: " + kind + "/" + insert.id);
        if (insert.origin is Fabricated(_)) {
          check(switch insert.anchorage {
            case Bolted(_, anchors):
              anchors.length >= 2;
            default:
              false;
          }, "Made inserts use the shared demand-sized bolted anchor rule: " + kind + "/" + insert.id);
        }
      }
      if (kind == Column) {
        final rows = foundation.insertLocations();
        final site = rows.filter(row -> row.id == "liftRight")[0];
        final neighbours = materia.machine.structural.SourceSteel(rows.filter(row -> row.id != site.id));
        final resin =
          materia.machine.structural.MineralCasting(HobberSkeleton.reference().foundationBodyValues("column"))
          .geometry();
        final cover = switch site.part.insertSpec().anchorage {
          case Bolted(rules, _):
            rules.minimumCoverMm;
          default:
            throw "Missing lifting anchors";
        };
        final dimensions = HobberSkeleton.reference().foundationDimensions("column");
        final rail = neighbour(rows, "railRight");
        function rejection(offset:materia.assembly.AssemblyRecord.AssemblyFrame,
            openings:Array<materia.casting.CastingFeature.CastingOpening>):String {
          final moved:materia.machine.structural.MineralFoundation.CastInsertPlacement = {
            id: site.id,
            purpose: site.purpose,
            part: site.part,
            openings: openings,
            pose: F.compose(site.pose, offset)
          };
          try materia.machine.structural.InsertAnchorGeometry.checkSourceClearance(moved, neighbours, resin, dimensions,
            cover)
          catch (error:Exception) return '$error';
          return "";
        }
        defer {
          neighbours.close();
          resin.close();
        }
        materia.machine.structural.InsertAnchorGeometry.checkSourceClearance(site, neighbours, resin, dimensions,
          cover);
        final toward = rejection(F.translation(0, 1, 0), site.openings);
        check(toward.contains("Lifting blank lacks casting cover to source") && toward.contains(rail.id),
          "Moving a merged plate 1 mm toward the rails is rejected: " + toward);
        // The rail's anchors end below the plates, so its blank bounds them there. Level with the highest anchor, the plate
        // keeps its cover to that blank and only the heads behind it are too close. It is buried there, so it opens no face of the body.
        final heads =
          [for (anchor in materia.machine.structural.InsertAnchorGeometry.components(rail.part.insertSpec()))
          F.compose(rail.pose, anchor.pose).z];
        std.Comparison.sort(heads);
        final level = rejection(F.translation(0, 0, heads[heads.length - 1] - site.pose.z
          - site.part.boxDimensions(site.id).height / 2), []);
        check(level.contains("Lifting blank lacks casting cover to source anchor:") && level.contains(rail.id),
          "A plate level with the rail's anchors is rejected against their real heads, not only the rail blanks: "
          + level);
        check(lifting.length == 2 && points.length == 4,
          "The merged source keeps four independent threads on two clear plates");
      }
      if (std.process.Environment.arguments().contains("--mold-check")) {
        final planned = materia.machine.tooling.CastingMoldCad.plan(document, HobberMoldSetup.options(document.input));
        for (fixture in planned.fixtures) {
          check(fixture.fixings.length > 0,
            "Every declared source fixture thread has a supported screw chase: " + fixture.insertId);
        }
        final review = materia.machine.tooling.CastingMoldCad.review(planned);
        HobberMoldReview.run(planned, review);
        check(review.symmetricDifferenceMm3 < 1e-3, "Exact corrected hobber reconstruction: " + kind);
        for (rule in ["reconstruction", "coverage", "assembly-graph", "demolding-graph"]) {
          check(review.validation.count(row -> row.rule == "tooling.cad." + rule && row.status == "pass") == 1,
            "Corrected hobber native " + rule + ": " + kind);
        }
      }
    }
  }

  static function neighbour(rows:Array<materia.machine.structural.MineralFoundation.CastInsertPlacement>,
      id:String):materia.machine.structural.MineralFoundation.CastInsertPlacement {
    for (row in rows) {
      if (row.id == id) return row;
    }
    throw "Missing source insert: " + id;
  }

  public static function main():Void {
    if (!SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"], "HobberSourceTests")) return;
    bodyIntent();
    println("Hobber source cavity intent passed");
    aggregateLands();
    foundationIntent();
    println('HobberSourceTests: $assertions assertions passed');
  }
}
