import materia.casting.InsertSpec.InsertRole;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;

class LiftingSourceTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  public static function main():Void {
    final witness =
      materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues().setNumber("width",
      100).setNumber("depth", 100).setNumber("height", 50),
      []);
    final poured = materia.machine.structural.FoundationSizing.asCastMass(witness);
    witness.addComponent("removable-foot-plate", materia.machine.structural.LevelingFoot.of(Plate(60, 60, 15, 18)));
    final after = materia.machine.structural.FoundationSizing.asCastMass(witness);
    check(Math.abs(after.mass - poured.mass) < 1e-9,
      "post-cure removable hardware does not inflate pour lifting demand");
    check(witness.massProperties().mass > poured.mass,
      "the installed assembly still includes its removable hardware mass");
    final frame = MillProject.smallFrame();
    for (foundation in [frame.base, frame.column]) {
      final rows =
        foundation.insertLocations().filter(row -> row.part.parameterToken("role") == InsertRole.LiftingMount);
      check(rows.length == 4, "each mill foundation declares four source lifting connections");
      final mass = materia.machine.structural.FoundationSizing.asCastMass(foundation);
      final xs = [for (row in rows) row.pose.x];
      final ys = [for (row in rows) row.pose.y];
      std.Comparison.sort(xs);
      std.Comparison.sort(ys);
      check(mass.mass > 0 && mass.unaccounted.length == 0 && mass.centreOfMass.x > xs[0] && mass.centreOfMass.x
        < xs[xs.length - 1] && mass.centreOfMass.y > ys[0] && mass.centreOfMass.y < ys[ys.length - 1],
        "final anchored casting CoM lies inside its lifting footprint");
      for (row in rows) {
        final spec = row.part.insertSpec();
        final occupied = materia.casting.InsertAnchorage.InsertAnchorageCodec.occupiedHoleIds(spec.anchorage);
        final service = spec.holes.filter(hole -> !occupied.contains(hole.id));
        check(service.length == 1
          && service[0].thread != null && service[0].extent == materia.casting.InsertHole.HoleExtent.Blind,
          "lifting thread is a real blind source interface, separate from embedded anchor holes");
        final facet = materia.machine.design.DesignInterfaces.of(row.part);
        check(facet != null && facet.holes.count(hole -> hole.id == service[0].id) == 1,
          "lifting fixture and service connection share the source HoleInterface");
        check(switch spec.anchorage {
          case Bolted(_, anchors):
            anchors.length >= 2;
          default:
            false;
        }, "lifting inserts receive the same production anchor rule");
        final owned = foundation.body.castingFeatures().filter(feature -> feature.owner == row.id);
        check(owned.length == 1, "lifting steel owns exactly one source recess");
      }
      final diagnostics = materia.machine.structural.AssemblyDesignChecks.check(foundation);
      check(!diagnostics.hasErrors(),
        "source foundation interfaces: " + diagnostics.items.map(item -> item.message).join("; "));
      final datums:materia.casting.FoundationDatumScheme = foundation.body.foundationDatumScheme()
        ?? throw Exception("Missing foundation datum scheme");
      check(datums != null, "production foundations declare their source datum scheme");
      final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation, datums.foundationId, 1);
      var anchorCount = 0;
      var capacityCount = 0;
      for (insert in input.inserts) {
        switch insert.anchorage {
          case Bolted(_, anchors):
            anchorCount += anchors.length;
          default:
            throw "Production insert has no source anchors: " + insert.id;
        }
      }
      for (finding in materia.machine.tooling.InsertAnchorReview.review(input)) {
        final material = finding.rule.endsWith(".capacity.bearing") || finding.rule.endsWith(".capacity.cone");
        if (material) capacityCount++;
        check(finding.status == (material ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending
          : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass),
          finding.rule + ": " + finding.message);
      }
      check(capacityCount == 2 * anchorCount, "each anchor retains both unresolved mix-strength checks");
    }
    final p = materia.machine.tooling.CastingMoldCad.plan(MillMoldSetup.document(frame), MillMoldSetup.options(frame));
    final bed = p.panels.members.filter(member -> member.panel.id == "bed")[0];
    final panelCache = materia.machine.assembly.PosedParts();
    final world = panelCache.posed(materia.machine.tooling.ToolingPanel.fromPlan(bed.panel), bed.pose);
    panelCache.close();
    {
      defer world.close();
      for (fixture in p.fixtures) {
        if (fixture.insertId.indexOf("lift") == 0) {
          final datum = materia.machine.tooling.ToolingVolume.geometryOf(MoldFixtures.datum(fixture));
          defer datum.close();
          final overlap = world.intersect(datum);
          final volume = overlap.volume();
          overlap.close();
          check(volume < 1e-5, "native bed/datum pair has no interior overlap: " + fixture.insertId + " " + volume);
        }
      }
    }
    final source = materia.machine.tooling.CastingMoldCad.source(p);
    final rebuilt = materia.machine.tooling.CastingMoldCad.reconstructed(p);
    {
      defer {
        source.close();
        rebuilt.close();
      }
      final missing = source.subtractAll([rebuilt]);
      final excess = rebuilt.subtractAll([source]);
      final difference = missing.volume() + excess.volume();
      missing.close();
      excess.close();
      check(difference < 1e-5, "sealed fixture clearance bores are not resin: " + difference);
    }
    println('LiftingSourceTests: $assertions assertions passed');
  }
}
