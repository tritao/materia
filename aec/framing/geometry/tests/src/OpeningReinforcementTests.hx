import materia.arch.Plan;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import std.test.Expect;

@:test function reinforcedJambsAndTracksHaveClearBearingAndDrilledWebs():Void {
  final frame = ResolvedFraming(Plan.load(Embed.text("../../../examples/reinforced.hxon")).unwrap().building);
  final run = frame.walls[0];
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
    final detail = c.id.startsWith("b1/") || c.id.startsWith("d1/");
    check.add(c.id, detail ? c.id : "wall", stock, Plane(center.add(p.origin), p.xDirection, p.normal));
  }
  for (pin in run.rivets) {
    final stock = CassetteGeometry.rivet(pin);
    defer stock.close();
    final axes = CassetteGeometry.rivetAxes(pin);
    check.add(pin.id, pin.id, stock, Plane(Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
  }
}
