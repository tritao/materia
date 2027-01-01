import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.building.delivery.HousingTakeoff.FramingRoofPanels;
import materia.framing.ResolvedFraming;
import materia.framing.RoofPanelLayout;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function roofStudyIsolatesSpacingCoverAndHighWall():Void {
  final prices = HousingPrices.parse(HousingPrices.defaults()).unwrap();
  final r1 = Embed.text("../../examples/housing-t2-r1.hxon");
  final roofs = [for (s in [
    r1.replace("cassetteSpacing = 850mm", "cassetteSpacing = 600mm"),
    r1,
    Embed.text("../../examples/housing-t2-r2.hxon"),
    Embed.text("../../examples/housing-t2-r3.hxon")
  ]) HousingTakeoff.read(FramingPipeline.load(s, extensions: MepAuthoring.extensions()).unwrap()).unwrap()];
  final costs = roofs.map(m -> HousingCost(m, prices));
  for (i in 0...4) {
    final m = roofs[i];
    Expect.equal(m.get("roof_rows"), [16.0, 12.0, 12.0, 11.0][i]);
    Expect.equal(m.get("roof_members"), [776.0, 604.0, 604.0, 555.0][i]);
    Expect.equal(m.get("roof_operations"), [5800.0, 4472.0, 4472.0, 3974.0][i]);
    Expect.equal(m.get("downpipes"), i == 3 ? 1.0 : 2.0);
    Expect.equal(costs[i].get("self_house"), [129359.38, 127745.98, 126710.31, 127358.72][i]);
    Expect.equal(m.get("usable_m2"), roofs[0].get("usable_m2"));
    if (i < 2) {
      Expect.that(m.panels == null);
      Expect.equal(m.get("built_up_m2"), m.get("roof_m2"));
    } else {
      final panels = (m.panels as? FramingRoofPanels)?.layout ?? throw Exception("Missing panels");
      Expect.equal(m.get("built_up_m2"), 0.0);
      Expect.equal(panels.pieces.length, i == 2 ? 24 : 12);
      Expect.equal(panels.pieces[11].width, 549.0);
      Expect.equal(panels.endLaps, 0.0);
      Expect.that(Math.abs(panels.ordered - (i == 2 ? 111.984 : 110.34)) < 1e-6);
    }
  }
  Expect.equal(roofs[1].get("roof_kg"), roofs[2].get("roof_kg"));
  Expect.that(roofs[3].get("wall_kg") > roofs[2].get("wall_kg"));
  Expect.that(costs[3].get("roof_package") < costs[2].get("roof_package"));
  Expect.that(costs[3].get("self_house") > costs[2].get("self_house"));
}

@:test function panelSplicesNeedChordAndLapAllowance():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-r3.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final unit = ResolvedFraming(plan.building).cassettes[0];
  final layout = RoofPanelLayout(RoofPanelLayout.catalog()[1]);
  final rows = RoofPanelLayout.supports(unit);
  Expect.that(layout.add(unit, rows, 5000, 300).isErr());
  Expect.that(layout.add(unit, rows, 250, 150).isErr());
  Expect.equal(layout.pieces.length, 0);
  Expect.that(layout.add(unit, rows, 6000, 150).unwrap());
  Expect.equal(layout.pieces.length, 24);
  for (cut in layout.pieces) {
    Expect.that(cut.orderLength <= 6000);
    if (cut.course == 2)
      Expect.that(RoofPanelLayout.supports(unit).exists(row -> Math.abs(row - cut.start - 75) < 1e-6));
  }
  Expect.that(Math.abs(layout.endLaps - unit.length * 150 / 1e6) < 1e-6);
  Expect.that(layout.ordered > layout.net + layout.endLaps);
}
