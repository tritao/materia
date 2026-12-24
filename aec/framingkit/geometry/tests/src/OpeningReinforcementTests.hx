import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function reinforcedJambsAndTracksHaveClearBearingAndDrilledWebs():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../../examples/reinforced.hxon")).unwrap().building);
  final run = frame.walls[0];
  final check = new SolidInterference();
  defer check.close();
  for (e in run.schedule) {
    final m = e.member, c = m.component;
    final stock = MachinedProfile.forMember(e);
    defer stock.close();
    Expect.equal(stock.solidCount(), 1);
    final p = MachinedProfile.placementFor(m, false);
    final center = new Vector(m.centerX(), c.offset, m.centerZ());
    final detail = c.id.startsWith("b1/") || c.id.startsWith("d1/");
    check.add(c.id, detail ? c.id : "wall", stock, new Plane(center.add(p.origin), p.xDirection, p.normal));
  }
  for (pin in run.rivets) {
    final stock = CassetteGeometry.rivet(pin);
    defer stock.close();
    final axes = CassetteGeometry.rivetAxes(pin);
    check.add(pin.id, pin.id, stock, new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
  }
}
