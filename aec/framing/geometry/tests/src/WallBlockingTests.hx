import materia.arch.Plan;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import std.test.Expect;

@:test function blockingFitsBetweenStudWebsAndClearsOtherClips():Void {
  final frame = ResolvedFraming(Plan.load(Embed.text("../../../examples/wall-blocking.hxon")).unwrap().building);
  for (run in frame.walls) {
    final check = SolidInterference();
    defer check.close();
    for (entry in run.schedule) {
      final m = entry.member;
      final item = m.component;
      final stock = MachinedProfile.forMember(entry);
      defer stock.close();
      final placement = MachinedProfile.placementFor(m, false);
      final center = Vector(m.centerX(), item.offset, m.centerZ());
      final block = m.role == "blocking" || m.role == "block-clip";
      check.add(item.id, block ? item.id : "frame", stock,
        Plane(center.add(placement.origin), placement.xDirection, placement.normal));
      if (block) {
        Expect.equal(stock.solidCount(), 1);
        var area = m.length * (m.role == "blocking" ? 126 : 90.5);
        for (op in entry.operations) area -= Math.PI * Math.pow((op.diameter ?? 0) / 2, 2);
        Expect.equal(Math.abs(stock.volume() - area * 1.5) < 0.001, true);
      }
    }
    for (fix in run.blockFixings) {
      final pin = fix.pin;
      final part = CassetteGeometry.rivet(pin);
      defer part.close();
      final axes = CassetteGeometry.rivetAxes(pin);
      check.add(pin.id, pin.id, part, Plane(Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
    }
  }
}
