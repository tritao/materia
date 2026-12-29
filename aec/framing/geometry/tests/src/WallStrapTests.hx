import materia.arch.Plan;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.MachinedProfile;
import std.test.Expect;

@:test function flatStripsHaveActualThroughHolesOnBothWallAxes():Void {
  final frame = ResolvedFraming(Plan.load(Embed.text("../../../examples/wall-bracing.hxon")).unwrap().building);
  var count = 0;
  for (run in frame.walls) {
    for (entry in run.schedule) {
      final m = entry.member;
      final line = m.strap;
      if (line == null) continue;
      count++;
      final stock = MachinedProfile.forMember(entry);
      defer stock.close();
      final plane = MachinedProfile.placementFor(m, run.wall.vertical);
      final placed = stock.placed(plane.location());
      defer placed.close();
      Expect.equal(placed.solidCount(), 1);
      var area = m.length * line.width;
      for (op in entry.operations) area -= Math.PI * Math.pow((op.diameter ?? 0) / 2, 2);
      Expect.equal(Math.abs(placed.volume() - area * m.component.depth) < 0.001, true);
      Expect.equal(Math.abs(plane.xDirection.z - line.dz) < 0.000001, true);
      Expect.equal(Math.abs((run.wall.vertical ? plane.xDirection.y : plane.xDirection.x) - line.dx) < 0.000001, true);
    }
  }
  Expect.equal(count, 4);
}
