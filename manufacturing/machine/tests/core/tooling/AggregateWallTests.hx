import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Vector;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.CastingPatterns as P;
import materia.machine.component.PartRecordings;
import materia.machine.tooling.CastingWallReview;
import materia.machine.tooling.CastingWallReview.WallObstacle;
import materia.tooling.process.AggregateGate;
import materia.tooling.process.CastingProcessSpec.CastabilityLimits;

class AggregateWallTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function limits():CastabilityLimits return {
    maximumAggregateSizeMm: 8,
    minimumWallAggregateRatio: 5,
    steelAggregateMarginMm: 5,
    steelSpacingAggregateRatio: 4.0 / 3.0,
    minimumPassageAggregateRatio: 3,
    evidence: ["synthetic test rules"]
  };
  static function obstacle(id:String, part:Part, insert:Bool = false, ?owner:String):WallObstacle {
    final bounds = part.shape.bounds();
    final a = bounds.get_min();
    final b = bounds.get_max();
    return {
      ids: [id],
      featureIds: [owner ?? id],
      assemblyIds: insert ? [owner ?? id] : [],
      tooling: !insert,
      insert: insert,
      part: part,
      box: {
        x: a.get_x(),
        y: a.get_y(),
        z: a.get_z(),
        width: b.get_x() - a.get_x(),
        depth: b.get_y() - a.get_y(),
        height: b.get_z() - a.get_z()
      }
    };
  }
  public static function main():Void {
    final scope = Scope();
    {
      defer scope.close();
      final slab = scope.own(PartRecordings.evaluate(b -> b.block(100, 80, 20)));
      final slabGaps = CastingWallReview.measure("slab", slab, [], limits(), scope);
      check(slabGaps.length == 1 && Math.abs(slabGaps[0].measuredMm - 20) < 1e-6,
        "a solid slab has one real 20 mm opposing-plane wall");
      final assessed = AggregateGate.evaluate("slab",
        std.crypto.Sha256.digest(std.bytes.Bytes.ofString("slab")).toHex(),
        limits(), slabGaps);
      check(assessed.failures.length == 1 && assessed.failures[0].requiredMm == 40,
        "8 mm aggregate requires the declared 5x wall");
      final support = scope.own(PartRecordings.evaluate(b -> b.translate(b.block(20, 20, 10), 0, 0, -10)));
      final mixedSlab = scope.own(PartRecordings.evaluate(b -> b.block(100, 80, 30)));
      final mixed = CastingWallReview.measure("mixed-owner",
        mixedSlab,
        [obstacle("local-steel-contact", support, true)],
        limits(),
        scope);
      check(mixed.any(gap -> gap.kind == materia.tooling.process.AggregateGate.AggregateGapKind.Wall
        && Math.abs(gap.measuredMm - 30) < 1e-6),
        "a local insert contact does not turn the entire coplanar wall into a passage");
      check(mixed.any(gap -> gap.kind == materia.tooling.process.AggregateGate.AggregateGapKind.SteelCover
        && gap.sourceIds.contains("local-steel-contact") && Math.abs(gap.measuredMm - 30) < 1e-6),
        "the actual insert contact footprint retains its own passage attribution");
      final baseProfile = P.box("rounded-bay", Lightening, [P.face("body.z-min")], 40, 40, 42);
      final profile:materia.casting.CastingFeature = {
        id: baseProfile.id,
        kind: baseProfile.kind,
        geometry: baseProfile.geometry,
        openings: baseProfile.openings,
        draft: baseProfile.draft,
        cornerRadius: 3.2,
        owner: baseProfile.owner,
        adjustable: baseProfile.adjustable
      };
      final casting =
        materia.machine.structural.MineralCasting(materia.machine.component.ComponentValues().setNumber("width",
        100).setNumber("depth",
        80).setNumber("height",
        60).setToken("features",
        P.encode([profile])));
      final source = scope.own(casting.geometry());
      final cut = scope.own(materia.machine.structural.CastingCavityCad.part(casting.finishedCavities()[0]));
      final gaps = CastingWallReview.measure("rounded", source, [obstacle("rounded-bay", cut)], limits(), scope);
      check(gaps.any(gap -> Math.abs(gap.measuredMm - 18) < 1e-6
        && gap.sourceIds.contains("rounded-bay")),
        "finished rounded cavity has the exact 18 mm roof");
      check(!gaps.any(gap -> gap.measuredMm < 18 - 1e-6),
        "corner arcs do not invent thin material partitions");
      final body = scope.own(PartRecordings.evaluate(b -> b.block(120, 100, 80)));
      final voids:Array<Part> = [];
      for (item in [{id: "left",
        x: -30.0, w: 40.0}, {id: "bridge", x: 0.0, w: 20.0}, {id: "right", x: 30.0, w: 40.0}]) {
        voids.push(scope.own(PartRecordings.evaluate(b -> b.translate(b.block(item.w, 40, 40), item.x, 0, 20))));
      }
      final network = scope.own(body.subtractAll(voids));
      final networkGaps = CastingWallReview.measure("network",
        network,
        [for (index in 0...voids.length) obstacle(["left", "bridge", "right"][index], voids[index])],
        limits(),
        scope);
      check(!networkGaps.any(gap -> gap.region.x >= -10 - 1e-6 && gap.region.x + gap.region.width <= 10 + 1e-6
        && gap.region.y >= -20 - 1e-6 && gap.region.y + gap.region.depth <= 20 + 1e-6
        && gap.region.z >= 20 - 1e-6 && gap.region.z + gap.region.height <= 60 + 1e-6),
        "a 20 mm air bridge between two cavities is not reported as a material wall");
      final slabWithBubble = scope.own(PartRecordings.evaluate(b -> b.block(100, 80, 30)));
      final bubble = scope.own(PartRecordings.evaluate(b -> b.translate(b.block(20, 20, 5), 0, 0, 12)));
      final bubbleSource = scope.own(slabWithBubble.subtract(bubble));
      final bubbleGaps = CastingWallReview.measure("bubble", bubbleSource, [obstacle("bubble", bubble)], limits(),
        scope);
      check(bubbleGaps.any(gap -> Math.abs(gap.measuredMm - 12) < 1e-6)
        && bubbleGaps.any(gap -> Math.abs(gap.measuredMm - 13) < 1e-6),
        "intervening voids retain their real 12 and 13 mm walls without inventing partition thicknesses");
      final insertBody = scope.own(PartRecordings.evaluate(b -> b.block(100, 80, 60)));
      final insert = scope.own(PartRecordings.evaluate(b -> b.cylinderZ(4, 40, 60, 40, 0)));
      final resin = scope.own(insertBody.subtract(insert));
      final insertGaps = CastingWallReview.measure("insert-case",
        resin,
        [obstacle("source-insert", insert, true)],
        limits(),
        scope);
      final narrow = insertGaps.filter(gap -> gap.kind
        == materia.tooling.process.AggregateGate.AggregateGapKind.SteelCover && Math.abs(gap.measuredMm - 6) < 1e-6);
      check(narrow.length > 0 && narrow[0].witness != null,
        "circular insert clearance is measured on native surfaces and has a real witness");
      final insertReport = AggregateGate.evaluate("insert-case",
        std.crypto.Sha256.digest(std.bytes.Bytes.ofString("insert")).toHex(),
        limits(),
        insertGaps);
      check(insertReport.failures.any(row -> Math.abs(row.gap.measuredMm - 6) < 1e-6 && row.requiredMm == 13),
        "steel cover uses dg+5, separately from flow passages and 5x walls");
      for (sample in [
        {
          id: "bubble",
          source: bubbleSource,
          body: slabWithBubble,
          obstacles: [obstacle("bubble", bubble)],
          expected: bubbleGaps
        },
        {
          id: "insert-case",
          source: resin,
          body: insertBody,
          obstacles: [obstacle("source-insert", insert, true)],
          expected: insertGaps
        }
      ]) {
        final localGaps = CastingWallReview.measure(sample.id,
          sample.source,
          sample.obstacles,
          limits(),
          scope,
          sample.body);
        function signature(rows:Array<materia.tooling.process.AggregateGate.AggregateGap>):String {
          final values = [for (row in rows) row.kind
            + "/" + Math.round(row.measuredMm * 1e6) + "/" + row.sourceIds.join(",")];
          std.Comparison.sort(values);
          return values.join(";");
        }
        check(signature(localGaps) == signature(sample.expected),
          "local distributive Booleans preserve complete-source findings: " + sample.id);
      }
      final loftBody = scope.own(PartRecordings.evaluate(b -> b.block(80, 80, 30)));
      final socketLocal =
        scope.own(materia.machine.structural.InsertBodies
        .part(materia.casting.InsertSpec.InsertBody.CrimpedSocket(materia.casting.CastingSolid.Cylinder(8, 10),
        {length: 10, width: 10, thickness: 2, wave: 1, blend: 1})));
      final socket = scope.own(socketLocal.translated(Vector(0,
        0, 5)));
      final loftResin = scope.own(loftBody.subtract(socket));
      final coverage:Array<materia.tooling.ToolingValidation> = [];
      final loftGaps = CastingWallReview.measure("loft-case",
        loftResin,
        [obstacle("crimped-socket", socket, true)],
        limits(),
        scope,
        loftBody,
        coverage);
      check(coverage.length > 0
        && coverage.count(row -> row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
        && row.affectedIds.contains("crimped-socket")) == coverage.length,
        "unsupported loft shadows name their owner without stopping independent wall checks");
      check(loftGaps.any(row -> Math.abs(row.measuredMm - 5) < 1e-6),
        "known roof and floor gaps survive a separate loft-shadow capability gap");
      final assemblyBody = scope.own(PartRecordings.evaluate(b -> b.block(100, 80, 60)));
      final plate = scope.own(PartRecordings.evaluate(b -> b.translate(b.block(40, 40, 5), 0, 0, 20)));
      final head = scope.own(PartRecordings.evaluate(b -> b.translate(b.block(20, 20, 3), 0, 0, 27.2)));
      final assemblyResin = scope.own(assemblyBody.subtractAll([plate, head]));
      final same = CastingWallReview.measure("assembly",
        assemblyResin,
        [obstacle("plate", plate, true, "insert-A"), obstacle("head", head, true, "insert-A")],
        limits(),
        scope,
        assemblyBody);
      final bodyBox:materia.casting.Box3 = {x: -50, y: -40, z: 0, width: 100, depth: 80, height: 60};
      final cuts = [obstacle("plate", plate).box, obstacle("head", head).box];
      final fill = materia.tooling.process.FillAnalysis.analyze("assembly",
        materia.casting.BoxAlgebra.subtract([bodyBox], cuts),
        [],
        60,
        {
          sourceFingerprint: "source",
          processFingerprint: "process",
          cores: [],
          densityKgM3: 2400,
          gravityMps2: 9.81,
          pourRateMm3PerSecond: null,
          maximumAirEscapeWidthMm: 100
        });
      final assessedSame = AggregateGate.evaluate("assembly", "source", limits(), same, fill);
      final own = assessedSame.groups.filter(group -> group.kind
        == materia.tooling.process.AggregateGate.AggregateGapKind.WithinAssembly);
      check(own.length == 1
        && Math.abs(own[0].minimumMeasuredMm - 2.2) < 1e-6 && own[0].requiredMm == null && own[0].status == "pass",
        "an open 2.2 mm gap within one insert assembly is not a 24 mm passage failure");
      check(own[0].witnessCount > 1 && own[0].featurePair.join("/") == "insert-A/insert-A",
        "multiple head/plate witnesses become one row for the source feature pair and rule");
      final separate = CastingWallReview.measure("assembly",
        assemblyResin,
        [obstacle("plate", plate, true, "insert-A"), obstacle("head", head, true, "insert-B")],
        limits(),
        scope,
        assemblyBody);
      final separateReport = AggregateGate.evaluate("assembly", "source", limits(), separate, fill);
      final spacing = separateReport.groups.filter(group -> group.kind
        == materia.tooling.process.AggregateGate.AggregateGapKind.SteelSpacing);
      check(spacing.length == 1 && spacing[0].requiredMm == 13 && spacing[0].status == "fail",
        "the same physical gap between separate insert assemblies fails the 13 mm steel spacing rule");
      final touchingHead = scope.own(PartRecordings.evaluate(b -> b.translate(b.block(20, 20, 3), 0, 0, 25)));
      final touchingResin = scope.own(assemblyBody.subtractAll([plate, touchingHead]));
      final touchingGaps = CastingWallReview.measure("assembly",
        touchingResin,
        [obstacle("plate", plate, true, "insert-A"), obstacle("head", touchingHead, true, "insert-B")],
        limits(),
        scope,
        assemblyBody);
      final touchingReport = AggregateGate.evaluate("assembly", "source", limits(), touchingGaps, fill);
      check(touchingReport.groups.count(group -> group.kind
        == materia.tooling.process.AggregateGate.AggregateGapKind.SteelSpacing
        && group.minimumMeasuredMm == 0 && group.status == "fail") == 1,
        "a zero-width contact between separate inserts cannot disappear from the resin-only spacing check");
      final neck:Array<materia.casting.Box3> = [
        {x: 0, y: 0, z: 0, width: 2, depth: 2, height: 10},
        {x: 2, y: 0, z: 0, width: 2, depth: 2, height: 2},
        {x: 4, y: 0, z: 0, width: 4, depth: 2, height: 6}
      ];
      final trapped = materia.tooling.process.FillAnalysis.analyze("assembly",
        neck,
        [{id: "insert-A", box: {x: 4, y: 0, z: 6, width: 4, depth: 2, height: 1}}],
        10,
        {
          sourceFingerprint: "source",
          processFingerprint: "process",
          cores: [],
          densityKgM3: 2400,
          gravityMps2: 9.81,
          pourRateMm3PerSecond: null,
          maximumAirEscapeWidthMm: 100
        });
      final trappedReport = AggregateGate.evaluate("assembly", "source", limits(), same, trapped);
      check(trapped.trappedPockets.length > 0 && trappedReport.groups.filter(group -> group.kind
        == materia.tooling.process.AggregateGate.AggregateGapKind.WithinAssembly)[0].status == "fail",
        "an owner-attributed narrow dead-end recess remains a failure under the matrix-fines exemption");
      final left = scope.own(PartRecordings.evaluate(b -> b.block(10, 10, 10)));
      final right = scope.own(left.translated(Vector(17, 0, 0)));
      final witness = left.shape.distanceWitness(right.shape);
      check(Math.abs(witness.get_distance() - 7) < 1e-9 && witness.get_count() > 0,
        "distance witness preserves the native scalar distance");
      final a = Vector.fromNative(witness.get_first());
      final b = Vector.fromNative(witness.get_second());
      check(Math.abs(a.subtract(b).length() - 7) < 1e-9, "witness points reproduce the measured distance");
      var message = "";
      try left.shape.distanceWitness(right.shape,
        witness.get_count()) catch (error:Exception) message = '$error';
      check(message.contains("index out of range"), "native witness rejects an invalid solution index");
      final contact = left.shape.distanceWitness(left.shape);
      check(contact.get_count() == 0 && contact.get_distance() == 0, "contact has no positive-gap witness");
    }
    println("AggregateWallTests: " + assertions + " assertions passed");
  }
}
