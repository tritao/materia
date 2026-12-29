import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.SteelPreset;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import std.test.Expect;

@:test function sectionAreaMatchesUncutSolid():Void {
  for (s in SteelPreset.catalog()) {
    final stock = MachinedProfile.build(s.web, s.flange, s.lip, s.thickness, 100, []);
    defer stock.close();
    Expect.equal(stock.solidCount(), 1);
    Expect.equal(Math.abs(stock.volume() - 100 * s.properties().area) < 0.001, true);
  }
}

@:test function catalogMembersAndPinsDoNotOverlap():Void {
  checkWallSolids(Embed.text("../../../examples/sections.hxon"));
}

@:test function flushTrackWithoutSpacer():Void {
  checkWallSolids(Embed.text("../../../examples/wall.hxon")
    .replace('wallContribution = "lgs-90"',
    'steelAssembly = "InteriorGypsumBothSides" steelPreset = "FERMAC-LSF02" steelTrack = "FERMAC-LSF01"')
    .replace('layer "Core" #e11 { thickness = 90mm }', 'steelCore = 93mm'));
}

function checkWallSolids(source:String):Void {
  final frame = ResolvedFraming(materia.framing.authoring.FramingPipeline.load(source).unwrap().building);
  for (run in frame.walls) {
    final check = SolidInterference();
    defer check.close();
    for (e in run.schedule) {
      final m = e.member;
      final c = m.component;
      final stock = MachinedProfile.forMember(e);
      defer stock.close();
      Expect.equal(stock.solidCount(), 1);
      final p = MachinedProfile.placementFor(m, false);
      final center = Vector(m.centerX(), c.offset, m.centerZ());
      check.add(c.id, c.id, stock, Plane(center.add(p.origin), p.xDirection, p.normal));
    }
    for (pin in run.rivets) {
      final stock = CassetteGeometry.rivet(pin);
      defer stock.close();
      final axes = CassetteGeometry.rivetAxes(pin);
      check.add(pin.id, pin.id, stock, Plane(Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
    }
  }
}
