import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function blockingFitsBetweenStudWebsAndClearsOtherClips():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../../examples/wall-blocking.hxon")).unwrap().building);
  for (run in frame.walls) {
    final check = new SolidInterference();
    defer check.close();
    for (entry in run.schedule) {
      final m = entry.member, item = m.component;
      final stock = MachinedProfile.forMember(entry);
      defer stock.close();
      final placement = MachinedProfile.placementFor(m, false);
      final center = new Vector(m.centerX(), item.offset, m.centerZ());
      final block = m.role == "blocking" || m.role == "block-clip";
      check.add(item.id, block ? item.id : "frame", stock,
        new Plane(center.add(placement.origin), placement.xDirection, placement.normal));
      if (block) {
        Expect.equal(stock.solidCount(), 1);
        var area = m.length * (m.role == "blocking" ? 126 : 90.5);
        for (op in entry.operations) area -= Math.PI * Math.pow((op.diameter ?? 0) / 2, 2);
        Expect.equal(Math.abs(stock.volume() - area * 1.5) < 0.001, true);
      }
    }
    for (fix in run.blockFixings) {
      final pin = fix.pin, part = CassetteGeometry.rivet(pin);
      defer part.close();
      final axes = CassetteGeometry.rivetAxes(pin);
      check.add(pin.id, pin.id, part, new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
    }
  }
}
