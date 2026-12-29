import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertAnchorGeometry;

class ProductionAnchorTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function checkMold(frame:BenchMillFrame, foundation:materia.machine.structural.MineralFoundation):Void {
    final baseDocument = MillMoldSetup.document(frame);
    final snapshot = materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation,
      baseDocument.input.id,
      baseDocument.input.revision);
    final ds = baseDocument.setup;
    final document:materia.tooling.ToolingDocument = {
      input: snapshot,
      setup: {
        id: ds.id,
        revision: ds.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(snapshot),
        sourceToMold: ds.sourceToMold,
        fillHeightMm: ds.fillHeightMm,
        freeboardMm: ds.freeboardMm
      },
      recipe: baseDocument.recipe
    };
    final plan = materia.machine.tooling.CastingMoldCad.plan(document, MillMoldSetup.options(frame));
    final interference = materia.machine.tooling.InsertAnchorReview.reviewMold(plan);
    check(interference.length > 0, "production mold checks every derived anchor");
    for (finding in interference) {
      check(finding.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
        finding.rule + ": " + finding.message);
    }
    final review = materia.machine.tooling.CastingMoldCad.review(plan);
    check(review.symmetricDifferenceMm3 < 1e-6, "production mold reconstructs the exact anchored source resin");
    for (hardware in materia.machine.tooling.CastingMoldCad.anchorComponents(plan)) {
      check(review.assemblyGroups.count(group -> group.members.contains(hardware.id)) == 1,
        "real anchor hardware belongs to exactly one checked insertion group: " + hardware.id);
    }
    println("Production anchored mold: "
      + interference.length + " source anchors, exact reconstruction and complete swept graphs passed");
  }
  static function neighbours(foundation:materia.machine.structural.MineralFoundation,
      row:materia.machine.structural.MineralFoundation.CastInsertPlacement):Void {
    final parts:Array<materia.cad.modeling.Part> = [];
    function own(part:materia.cad.modeling.Part):materia.cad.modeling.Part {
      parts.push(part);
      return part;
    }
    defer {
      for (part in parts) part.close();
    }
    final placed = own(materia.machine.structural.CastingRegionCad.part(materia.casting.CastingRegion.Placed({
      solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(row.part.insertSpec().body),
      pose: row.pose
    })));
    final features = foundation.body.castingFeatures();
    var minimum = Math.POSITIVE_INFINITY;
    var nearest = "";
    var overlap = 0.0;
    var conflict = "";
    for (cavity in foundation.body.finishedCavities()) {
      final feature = features.filter(f -> f.id == cavity.featureId)[0];
      if (feature.owner == row.id) continue;
      final other = materia.machine.structural.CastingCavityCad.part(cavity);
      var common:Null<materia.cad.modeling.Part> = null;
      defer {
        common?.close();
        other.close();
      }
      common = placed.intersect(other);
      final volume = common.volume();
      final distance = placed.shape.distance(other.shape);
      if (volume > overlap) {
        overlap = volume;
        conflict = cavity.featureId;
      }
      if (distance < minimum) {
        minimum = distance;
        nearest = cavity.featureId;
      }
    }
    check(overlap < 1e-6,
      "enlarged source insert " + row.id + " intersects neighbouring feature " + conflict + ": " + overlap + " mm3");
    println("INSERT-NEIGHBOUR " + row.id + " minimum " + minimum + " mm to " + nearest);
  }

  public static function main():Void {
    final rule = MillCastingDetails().anchorRule;
    final plate = CastInsert(CastInsert.boxValues(50, 60, 20).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    final first = InsertAnchorGeometry.derive("plate", plate, rule, FootprintOnly, 0);
    final second = InsertAnchorGeometry.derive("plate", plate, rule, FootprintOnly, 0);
    check(materia.tooling.ToolingCodec.canonical(first.insertSpec())
      == materia.tooling.ToolingCodec.canonical(second.insertSpec()),
      "footprint derivation is deterministic");
    check(switch first.insertSpec().anchorage {
      case Bolted(_, anchors):
        anchors.length >= 2 && !anchors.any(anchor -> anchor.screw.thread.majorDiameter < 5);
      default:
        false;
    }, "unloaded steel receives a policy-compliant ISO 4162 anchor pair");
    final loaded = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(50, 60, 30),
      materia.machine.structural.InsertHoles.tappedBlind(materia.machine.structural.InsertHoles
      .metricThread(materia.machine.standard.FastenerThreads.coarse(12).mating()),
      30)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    final sized = InsertAnchorGeometry.derive("loaded-plate", loaded, rule, FootprintOnly, 0);
    final selected = switch sized.insertSpec().anchorage {
      case Bolted(r, a):
        {rules: r, anchors: a};
      default:
        throw "Missing load-sized anchors";
    };
    var admitted = 0.0;
    for (anchor in selected.anchors) admitted += anchor.screw.assemblyPreloadN;
    check(admitted >= materia.casting.InsertAnchorage.InsertAnchorageCodec.demandN(selected.rules),
      "the source M12 assembly preload is covered by the declared anchor steel-side admission");
    check(selected.anchors.length == 4
      && selected.anchors.count(anchor -> anchor.screw.thread.majorDiameter == 8) == 4,
      "demand and policy footprint choose four M8 anchors instead of the unloaded M5 pair");
    final unloaded = CastInsert(CastInsert.boxValues(50, 60, 30).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    check(InsertAnchorGeometry.minimumOuterLand("loaded-land", loaded, rule, 0).x
      > InsertAnchorGeometry.minimumOuterLand("unloaded-land",
      unloaded,
      rule,
      0).x,
      "source placement reserves resin cover for the demand-sized flange rather than the smallest bolt");
    var error = "";
    try InsertAnchorGeometry.derive("too-small",
      CastInsert(CastInsert.boxValues(8,
      8, 2).setToken("role", materia.casting.InsertSpec.InsertRole.GenericMount)),
      rule,
      FootprintOnly,
      0) catch (e:Exception) error = '$e';
    check(error.contains("Insert too-small:"), "unsatisfiable insert fails with its source ID");
    final hatchThread =
      materia.machine.structural.InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(4).mating());
    final smallHatch = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(20, 20, 10),
      materia.machine.structural.InsertHoles.tappedBlind(hatchThread, 10)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    error = "";
    try InsertAnchorGeometry.derive("small-hatch",
      smallHatch, rule, FootprintOnly, 0) catch (e:Exception) error = '$e';
    check(error.contains("Insert small-hatch:") && error.contains("thicker stock"),
      "the old hatch stock cannot silently receive an undersized thread or a one-anchor fallback");
    final hatch = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(30, 20, 12),
      materia.machine.structural.InsertHoles.tappedBlind(hatchThread, 12)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    error = "";
    try InsertAnchorGeometry.derive("thin-wall-hatch",
      hatch, rule, FootprintOnly, 0) catch (e:Exception) error = '$e';
    check(error.contains("Insert thin-wall-hatch:"),
      "nonintersecting taps still fail when the service-hole material wall is missing");
    final largerHatch = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(44, 20, 12),
      materia.machine.structural.InsertHoles.tappedBlind(hatchThread, 12)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    final hatchPattern = InsertAnchorGeometry.derive("hatch-control", largerHatch, rule, FootprintOnly, 0);
    check(switch hatchPattern.insertSpec().anchorage {
      case Bolted(r, a):
        a.length == 2 && a.count(anchor -> anchor.screw.thread.majorDiameter == 5) == 2
          && materia.casting.InsertAnchorage.InsertAnchorageCodec.demandN(r) == 6030;
      default:
        false;
    }, "the enlarged hatch control carries its M4 service preload through two policy-compliant M5 anchors");
    final longHoles:Array<materia.casting.InsertHole> = [];
    for (y in [-442.5, -295.0]) {
      final baseHole =
        materia.machine.structural.InsertHoles
        .records(materia.machine.structural.InsertHoles.tappedBlind(materia.machine.structural.InsertHoles
        .metricThread(materia.machine.standard.FastenerThreads.coarse(5).mating()),
        20))[0];
      final bf = baseHole.frame;
      final hole:materia.casting.InsertHole = {
        id: "service-" + longHoles.length,
        frame: AssemblyFrame(bf.x, y, bf.z, bf.qx, bf.qy, bf.qz, bf.qw),
        diameter: baseHole.diameter,
        depth: baseHole.depth,
        extent: baseHole.extent,
        thread: baseHole.thread,
        tapDrill: baseHole.tapDrill,
        threadDepth: baseHole.threadDepth,
        clearanceDiameter: baseHole.clearanceDiameter,
        counterbore: baseHole.counterbore,
        relief: baseHole.relief,
        limits: baseHole.limits
      };
      longHoles.push(hole);
    }
    final longSeat = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(40, 900, 20),
      materia.machine.structural.InsertHoles.fromNeutral(longHoles)).setToken("role",
      materia.casting.InsertSpec.InsertRole.GuideSeat));
    final longPattern = InsertAnchorGeometry.derive("long-seat", longSeat, rule, FootprintOnly, 0).insertSpec();
    final anchorIds = switch longPattern.anchorage {
      case Bolted(_, a):
        [for (anchor in a) anchor.holeId];
      default:
        throw "Missing long-seat pattern";
    };
    final stations = [for (hole in longPattern.holes) if (anchorIds.contains(hole.id)) hole.frame.y];
    std.Comparison.sort(stations);
    var largest = Math.max(stations[0] + 450, 450 - stations[stations.length - 1]);
    for (index in 1...stations.length) largest = Math.max(largest, stations[index] - stations[index - 1]);
    check(largest <= rule.maximumPitchInShortWidths * 40,
      "removing back-anchor sites beside service holes preserves the declared maximum station interval");
    for (width in [70.0, 71.0]) {
      final holes =
        materia.machine.structural.InsertHoles
        .records(materia.machine.structural.InsertHoles.tappedBlind(materia.machine.structural.InsertHoles
        .metricThread(materia.machine.standard.FastenerThreads.coarse(12).mating()),
        30));
      final h0 = holes[0];
      final hf = h0.frame;
      holes[0] = {
        id: h0.id,
        frame: AssemblyFrame(width / 2 + 4.0 - 22, 45.0 / 2 + 4.5 - 27, hf.z, hf.qx, hf.qy, hf.qz, hf.qw),
        diameter: h0.diameter,
        depth: h0.depth,
        extent: h0.extent,
        thread: h0.thread,
        tapDrill: h0.tapDrill,
        threadDepth: h0.threadDepth,
        clearanceDiameter: h0.clearanceDiameter,
        counterbore: h0.counterbore,
        relief: h0.relief,
        limits: h0.limits
      };
      final compact = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, 45, 30),
        materia.machine.structural.InsertHoles.fromNeutral(holes)).setToken("role",
        materia.casting.InsertSpec.InsertRole.LiftingMount));
      error = "";
      var count = 0;
      try {
        final selectedSpec = InsertAnchorGeometry.derive("compact-lifting", compact, rule, FootprintOnly,
          1000).insertSpec();
        count = switch selectedSpec.anchorage {
          case Bolted(_, anchors):
            anchors.length;
          default:
            0;
        };
      } catch (e:Exception) error = '$e';
      check(width == 70 ? error.contains("Insert compact-lifting:") : error == "" && count == 4,
        "the compact source blank retains full service-hole walls and admits demand at 71 mm, rejecting 70 mm");
    }
    if (std.process.Environment.arguments().contains("--patterns-only")) {
      println('ProductionAnchorTests: $assertions footprint assertions passed');
      return;
    }
    final sourceStart = std.time.Clock.unixTime();
    final frame = MillProject.smallFrame();
    println("ANCHOR-SOURCE-WALL-TIME " + (std.time.Clock.unixTime() - sourceStart)
      + " seconds (complete frame construction)");
    final foundations = [frame.base, frame.column];
    for (foundation in foundations) {
      final steel = materia.machine.structural.AssemblyDesignChecks.check(foundation);
      check(!steel.hasErrors(),
        "production insert material walls: " + steel.items.map(item -> item.message).join("; "));
      var count = 0;
      for (row in foundation.insertLocations()) {
        final spec = row.part.insertSpec();
        final raw = switch materia.casting.InsertFinishing.assess(spec.body, spec.interfaces) {
          case Resolved(value):
            value;
          case Invalid(reason), Unsupported(reason):
            throw Exception(reason.map(item -> item.message).join("; "));
        };
        final stock = materia.casting.InsertFinishing.box(raw);
        if (stock == null) throw "Production source insert must have rectangular stock: " + row.id;
        println("INSERT-STOCK " + (foundation
          == frame.base ? "base/" : "column/") + row.id + " " + stock.width + "x" + stock.depth + "x" + stock.height);
        final sourceHoles = switch spec.anchorage {
          case Bolted(_, anchors):
            final ids = [for (anchor in anchors) anchor.holeId];
            println("ANCHORS " + (foundation == frame.base
              ? "base/" : "column/") + row.id + " " + anchors.length + "x" + anchors[0].screw.thread.designation);
            spec.holes.filter(h -> !ids.contains(h.id));
          default:
            spec.holes;
        };
        if (row.part.parameterToken("role") == materia.casting.InsertSpec.InsertRole.LiftingMount
          || row.part.parameterToken("role") == materia.casting.InsertSpec.InsertRole.HatchMount) {
          neighbours(foundation,
            row);
        }
        if (row.part.parameterToken("role") == materia.casting.InsertSpec.InsertRole.LiftingMount) {
          check(Math.abs(sourceHoles[0].frame.x) + Math.abs(sourceHoles[0].frame.y) < 1e-8,
            "approved lifting correction centres the service thread in one shared blank: " + row.id);
        }
        if (row.part.parameterToken("role") == materia.casting.InsertSpec.InsertRole.HatchMount) {
          final service = materia.assembly.AssemblyFrames.transformPoint(row.pose,
            sourceHoles[0].frame.x,
            sourceHoles[0].frame.y,
            sourceHoles[0].frame.z);
          final xy = frame.xyAxis;
          if (xy == null) throw "Hatch source position needs the mill XY layout";
          check(Math.abs(Math.abs(service.x) - 75) < 1e-8 && Math.abs(service.y
            - (xy.yServiceRear + 2 - frame.layout.columnCentreY)) < 1e-8
            && Math.abs(service.z
            - ((row.id.endsWith("Lower") ? xy.yHatchLowerZ : xy.yHatchUpperZ) - frame.layout.railPlane)) < 1e-8,
            "enlarging the source hatch insert retains its existing service-face hole position: " + row.id);
        }
        check(switch row.part.insertSpec().anchorage {
          case Bolted(_, anchors):
            count += anchors.length;
            anchors.length >= 2;
          default:
            false;
        }, "every production insert has its derived anchors: " + row.id);
      }
      println("Production anchor count: " + count);
      final datums:materia.casting.FoundationDatumScheme = foundation.body.foundationDatumScheme()
        ?? throw Exception("Missing foundation datum scheme");
      check(datums != null, "production foundations declare their source datum scheme");
      final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation, datums.foundationId, 1);
      for (finding in materia.machine.tooling.InsertAnchorReview.review(input)) {
        println(finding.rule + " " + finding.status + " " + finding.message);
        check(finding.rule.contains(".capacity.")
          ? finding.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
          : finding.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
          "production anchor geometry/material input: " + finding.rule);
      }
    }
    if (std.process.Environment.arguments().contains("--check-mold")) {
      checkMold(frame, foundations[0]);
    }
    println('ProductionAnchorTests: $assertions assertions passed');
  }
}
