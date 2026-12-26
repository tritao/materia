import hobber.*;
import hobber.HobberSkeleton;
import materia.casting.BoxAlgebra;
import materia.casting.CastingCavities;
import materia.casting.CastingPatterns;
import materia.assembly.AssemblyFrames as F;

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
      var values = HobberSkeleton.reference().foundationBodyValues(kind),
        cuts = CastingPatterns.decode(values.token("features"));
      var envelope = materia.casting.CastingEnvelope.build(values.number("width"),
        values.number("depth"),
        values.number("height"));
      var cavities = CastingCavities.derive(envelope, cuts);
      check(cavities.length == cuts.length, "Every declared source cut derives exactly: " + kind);
      var byFeature = new Map<String, Array<materia.casting.Box3>>(), voids:Array<materia.casting.Box3> = [];
      for (cavity in cavities) {
        check(CastingCavities.supportsBoxes(cavity),
          "Hobber design cuts retain exact box topology: " + cavity.featureId);
        var boxes = CastingCavities.boxes(cavity);
        byFeature.set(cavity.featureId, boxes);
        voids = voids.concat(boxes);
      }
      for (group in BoxAlgebra.groups(BoxAlgebra.subtract(voids, []))) {
        var members = cuts.filter(feature -> {
          var boxes = byFeature.get(feature.id);
          if (boxes == null) throw 'Missing cavity boxes for ${feature.id}';
          return BoxAlgebra.volume(BoxAlgebra.subtract(boxes, group)) < BoxAlgebra.volume(boxes) - 1e-7;
        });
        check(members.filter(feature -> feature.openings.filter(opening -> opening.kind == BodyFace).length > 0).length
          > 0,
          "Every source cavity network has a declared body opening: "
          + [for (feature in members) feature.id].join(", "));
      }
      if (kind == "column") {
        check(cuts.length == 3
          && cuts.filter(feature -> feature.kind == ServiceOpening && feature.id.startsWith("head-recess-")).length
          == 3,
          "The column is solid apart from its declared head recess");
      } else {
        var drive = cuts.filter(feature -> feature.id == "pocket-driveRibRear-leftWebInside-floor")[0];
        check(drive.openings.filter(opening -> opening.kind == BodyFace && opening.target == "body.z-min").length == 1,
          "The drive chamber opens directly to the sole");
        var duct = cuts.filter(feature -> feature.id == "cable-route")[0];
        check(duct.openings.length == 2 && duct.openings.filter(opening -> opening.kind == BodyFace).length == 2,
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
      var values = HobberSkeleton.reference().foundationBodyValues(kind);
      return CastingCavities.derive(materia.casting.CastingEnvelope.build(values.number("width"),
        values.number("depth"), values.number("height")), CastingPatterns.decode(values.token("features")));
    }
    function limitsOf(cavity:materia.casting.CastingCavities.FinishedCastingCavity):Array<Float>
      return BoxAlgebra.limits(CastingCavities.boxes(cavity)[0]);
    var bed = cavities("bed");
    var channel = limitsOf(bed.filter(cavity -> cavity.featureId == "X-drive-channel")[0]),
      well = limitsOf(bed.filter(cavity -> cavity.featureId == "work-well")[0]);
    var wall = channel[0] - well[3];
    check(wall >= HobberCastingPockets.WALL - 1e-7,
      "The X drive channel leaves " + wall + " mm of wall to the work well, less than " + HobberCastingPockets.WALL);
    var column = new MineralCastColumn(HobberSkeleton.reference()), measured = 0;
    for (row in column.insertLocations()) {
      // The drive seat opens into the recess; the others are buried beside it.
      if (row.purpose == materia.casting.InsertSpec.InsertRole.DriveMount) continue;
      var box = materia.casting.CastingRegionBounds.box(Placed({solid: Insert(row.part.bodySpec()), pose: row.pose}));
      if (box == null) throw "Column insert has no exact box: " + row.id;
      var steel = BoxAlgebra.limits(box);
      for (cavity in cavities("column")) {
        var recess = limitsOf(cavity), squared = 0.0;
        for (axis in 0...3) {
          var gap = Math.max(0.0, Math.max(recess[axis] - steel[axis + 3], steel[axis] - recess[axis + 3]));
          squared += gap * gap;
        }
        measured++;
        var cover = Math.sqrt(squared);
        check(cover >= MineralCastBed.SOURCE_STEEL_COVER_MM - 1e-7,
          cavity.featureId + " leaves " + cover + " mm of resin over " + row.id + ", less than "
          + MineralCastBed.SOURCE_STEEL_COVER_MM);
      }
    }
    // Four soles, two rail seats and two lifting plates against three recesses.
    check(measured == 24, "Every buried column insert is measured against every head recess: " + measured);
  }

  static function foundationIntent():Void {
    var selections = std.process.Environment.arguments().indexOf("--column-only") >= 0
      ? [HobberMoldSetup.HobberMoldCasting.Column]
      : std.process.Environment.arguments().indexOf("--plinth-only") >= 0
      ? [HobberMoldSetup.HobberMoldCasting.Plinth] : [
        HobberMoldSetup.HobberMoldCasting.Plinth,
        HobberMoldSetup.HobberMoldCasting.Column
      ];
    for (kind in selections) {
      var foundation:machinekit.structural.MineralFoundation = kind
        == Plinth ? new hobber.MineralCastBed(hobber.HobberSkeleton.reference())
        : new hobber.MineralCastColumn(hobber.HobberSkeleton.reference());
      var document = HobberMoldSetup.document(foundation, kind), input = document.input;
      var axis = kind == Plinth ? F.transformVector(document.setup.sourceToMold, 0, 0,
        1) : F.transformVector(document.setup.sourceToMold,
        0,
        1,
        0);
      check(axis.z < -1 + 1e-8, "Declared mounting faces point toward the mold bed: " + kind);
      var lifting = input.inserts.filter(insert -> insert.role == materia.casting.InsertSpec.InsertRole.LiftingMount);
      var points = [for (point in input.liftingPoints) {
        var insert = input.inserts.filter(insert -> insert.id == point.insertId)[0];
        var hole = insert.holes.filter(hole -> hole.id == point.holeId)[0];
        var position = F.transformPoint(F.compose(insert.pose, hole.frame), 0, 0, 0);
        {
          id: point.id, x: position.x, y: position.y, z: position.z
        };
      }];
      check(points.length == 4 && lifting.length == (kind == Plinth ? 4 : 2),
        "Four source lifting threads; the column shares two continuous plates");
      for (point in points.filter(point -> point.id == "liftLeft" || point.id == "liftRight")) {
        var expectedX = kind == Plinth
          ? -150 - hobber.HobberSkeleton.reference().xNominal().bedCentre : (point.id == "liftLeft" ? -160.0 : 160.0);
        var expectedY = kind == Plinth ? (point.id == "liftLeft" ? -310.0 : 310.0) : -40.0;
        check(Math.abs(point.x - expectedX) + Math.abs(point.y - expectedY) < 1e-7,
          "Original lifting service X/Y centre does not move: " + point.id);
      }
      var additional = points.filter(point -> point.id.startsWith("liftAdditional"));
      check(additional.length == 2, "The source retains exactly two additional lifting points");
      check(kind == Plinth ? Math.abs(additional[0].x - additional[1].x) < 1e-7
        && Math.abs(additional[0].y + additional[1].y) < 1e-7 : Math.abs(additional[0].x + additional[1].x) < 1e-7
        && Math.abs(additional[0].y - additional[1].y) < 1e-7,
        "The additional lifting pair remains symmetric");
      var mass = machinekit.structural.FoundationSizing.asCastMass(foundation);
      var relative = F.compose(HobberMoldSetup.options(input).serviceOrientation,
        F.inverse(document.setup.sourceToMold));
      var handling:materia.tooling.casting.CastingMoldPlan.HandlingPlan = {
        liftingPoints: input.liftingPoints,
        requiresFlip: F.transformVector(relative, 0, 0, 1).z < 1 - 1e-8,
        moldToService: relative,
        castingMassKg: mass.mass,
        centerOfMassMoldMm: F.transformPoint(document.setup.sourceToMold,
          mass.centreOfMass.x,
          mass.centreOfMass.y,
          mass.centreOfMass.z)
      };
      var liftingChecks = HobberMoldReview.liftingReview(document, handling);
      check(liftingChecks.filter(row -> row.status
        == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail).length == 0,
        "Delivered lift review resolves each explicit thread, including multiple threads on one plate");
      check(liftingChecks.filter(row -> row.rule == "tooling.handling.lift-polygon"
        && row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass).length == 1,
        "Delivered lifting polygon uses all four source threads");
      var xs = [for (point in points) point.x], ys = [for (point in points) point.y];
      std.Comparison.sort(xs);
      std.Comparison.sort(ys);
      var x0 = xs[0], x1 = xs[xs.length - 1], y0 = ys[0], y1 = ys[ys.length - 1], c = mass.centreOfMass;
      check(mass.unaccounted.length == 0 && c.x > x0 && c.x < x1 && c.y > y0 && c.y < y1,
        "Actual source CoM lies inside the four-thread lifting polygon");
      var total = 0.0;
      for (point in points) {
        var wx = Math.abs(point.x - x0) < 1e-7 ? (x1 - c.x) / (x1 - x0) : (c.x - x0) / (x1 - x0);
        var wy = Math.abs(point.y - y0) < 1e-7 ? (y1 - c.y) / (y1 - y0) : (c.y - y0) / (y1 - y0);
        var force = mass.mass * 9.80665 * wx * wy;
        total += force;
        check(force > 0 && force <= mass.mass * 9.80665 / 2,
          "Nominal vertical point share is positive and below the two-load-path anchor demand: " + point.id);
      }
      check(Math.abs(total - mass.mass * 9.80665) < 1e-6,
        "Nominal vertical shares balance source weight; hardware and sling qualification remain Pending");
      for (insert in lifting) {
        var count = input.liftingPoints.filter(point -> point.insertId == insert.id).length;
        var rules = switch insert.anchorage {
          case Bolted(rules, _):
            rules;
          default:
            throw "Missing lifting anchors";
        };
        var expected = mass.mass * 9.80665 * Math.min(2, count) / 2;
        check(Math.abs(rules.demand.liftingShareN - expected) < 1e-4,
          "A shared plate carries both possible active lifting paths, not only one point's share: " + insert.id);
        var size = materia.casting.InsertSpec.InsertBodyCodec.box(insert.body, insert.id);
        println("Source lifting " + kind + "/" + insert.id + " at "
          + insert.pose.x + ", " + insert.pose.y + "; blank " + size.width + " x " + size.depth + " x " + size.height);
      }
      var minimum = document.recipe.designReview.minimumLiftingPoints;
      check(minimum != null && materia.tooling.casting.CastHandling.liftingIds(document).length >= minimum,
        "Source lifting threads satisfy the unchanged shop point-count rule: " + kind);
      for (insert in input.inserts) {
        var stock = F.compose(document.setup.sourceToMold, insert.pose);
        var face = materia.tooling.casting.InsertFixturePlanner.mountingFace(insert,
          document.setup.sourceToMold,
          document.recipe.hardware);
        var holes = materia.tooling.casting.InsertFixturePlanner.availableHoles(insert);
        check(holes.filter(hole -> materia.tooling.casting.InsertFixturePlanner.select(hole,
          stock,
          face,
          document.recipe.hardware) != null).length > 0,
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
        var rows = foundation.insertLocations(), site = rows.filter(row -> row.id == "liftRight")[0];
        var neighbours = new machinekit.structural.SourceSteel(rows.filter(row -> row.id != site.id)),
          resin = new machinekit.structural.MineralCasting(HobberSkeleton.reference().foundationBodyValues("column"))
            .geometry();
        var cover = switch site.part.insertSpec().anchorage {
          case Bolted(rules, _):
            rules.minimumCoverMm;
          default:
            throw "Missing lifting anchors";
        };
        var dimensions = HobberSkeleton.reference().foundationDimensions("column"), rail = neighbour(rows, "railRight");
        function rejection(offset:materia.assembly.AssemblyRecord.AssemblyFrame,
            openings:Array<materia.casting.CastingFeature.CastingOpening>):String {
          var moved:machinekit.structural.MineralFoundation.CastInsertPlacement = {
            id: site.id,
            purpose: site.purpose,
            part: site.part,
            openings: openings,
            pose: F.compose(site.pose, offset)
          };
          try machinekit.structural.InsertAnchorGeometry.checkSourceClearance(moved, neighbours, resin, dimensions,
            cover)
          catch (error:Exception) return '$error';
          return "";
        }
        defer {
          neighbours.close();
          resin.close();
        }
        machinekit.structural.InsertAnchorGeometry.checkSourceClearance(site, neighbours, resin, dimensions, cover);
        var toward = rejection(F.translation(0, 1, 0), site.openings);
        check(toward.indexOf("Lifting blank lacks casting cover to source") >= 0 && toward.indexOf(rail.id) >= 0,
          "Moving a merged plate 1 mm toward the rails is rejected: " + toward);
        // The rail's anchors end below the plates, so its blank bounds them there. Level with the highest anchor, the plate
        // keeps its cover to that blank and only the heads behind it are too close. It is buried there, so it opens no face of the body.
        var heads = [for (anchor in machinekit.structural.InsertAnchorGeometry.components(rail.part.insertSpec()))
          F.compose(rail.pose, anchor.pose).z];
        std.Comparison.sort(heads);
        var level = rejection(F.translation(0, 0, heads[heads.length - 1] - site.pose.z
          - site.part.boxDimensions(site.id).height / 2), []);
        check(level.indexOf("Lifting blank lacks casting cover to source anchor:") >= 0 && level.indexOf(rail.id) >= 0,
          "A plate level with the rail's anchors is rejected against their real heads, not only the rail blanks: "
          + level);
        check(lifting.length == 2 && points.length == 4,
          "The merged source keeps four independent threads on two clear plates");
      }
      if (std.process.Environment.arguments().indexOf("--mold-check") >= 0) {
        var planned = machinekit.tooling.CastingMoldCad.plan(document, HobberMoldSetup.options(document.input));
        for (fixture in planned.fixtures) check(fixture.fixings.length > 0,
          "Every declared source fixture thread has a supported screw chase: " + fixture.insertId);
        var review = machinekit.tooling.CastingMoldCad.review(planned);
        HobberMoldReview.run(planned, review);
        check(review.symmetricDifferenceMm3 < 1e-3, "Exact corrected hobber reconstruction: " + kind);
        for (rule in ["reconstruction", "coverage", "assembly-graph", "demolding-graph"])
          check(review.validation.filter(row -> row.rule == "tooling.cad." + rule && row.status == "pass").length == 1,
            "Corrected hobber native " + rule + ": " + kind);
      }
    }
  }

  static function neighbour(rows:Array<machinekit.structural.MineralFoundation.CastInsertPlacement>,
      id:String):machinekit.structural.MineralFoundation.CastInsertPlacement {
    for (row in rows) if (row.id == id) return row;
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
