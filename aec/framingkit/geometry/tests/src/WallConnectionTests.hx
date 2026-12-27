import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function junctionRivetsPassThroughBothWalls():Void {
  final frame =
    new ResolvedFraming(framingkit.authoring.FramingPipeline.load(Embed.text("../../../examples/junction-framing.hxon"))
    .unwrap().building);
  for (id in ["a2", "b2", "b3"]) {
    final branch = frame.walls.find(r -> r.wall.id == id) ?? throw new Exception("Missing branch");
    final pin = branch.rivets.find(p -> p.secondHost != "") ?? throw new Exception("Missing wall fixing");
    final host = frame.walls.find(r -> r.wall.id == pin.secondHost) ?? throw new Exception("Missing support");
    final rivet = CassetteGeometry.rivet(pin);
    defer rivet.close();
    final w = branch.wall;
    // The test branches run along world Y.
    final position = new Vector(w.x - pin.y, w.bottom() + pin.x, pin.z);
    final placement = new Plane(position, new Vector(-1, 0, 0), new Vector(0, pin.dx, 0));
    for (run in [host, branch]) {
      final wall = run.wall;
      final part = wall.vertical ? pin.first : pin.second;
      final entry = run.schedule.find(e -> e.member.component.id == part)
        ?? throw new Exception("Missing connection stud");
      final m = entry.member;
      final center = new Vector(wall.vertical ? wall.x : wall.left() + m.centerX(),
        wall.vertical ? wall.bottom() + m.centerX() : wall.y, m.centerZ());
      final local = MachinedProfile.placementFor(m, wall.vertical);
      for (missing in [false, true]) {
        final check = new SolidInterference();
        defer check.close();
        final profile = MachinedProfile.forMember(missing
          ? entry.with(operations: entry.operations.filter(op -> op.bore?.id != pin.id)) : entry);
        defer profile.close();
        check.add(part, "stud", profile, new Plane(center.add(local.origin), local.xDirection, local.normal));
        var clash = false;
        try {
          check.add(pin.id, "pin", rivet, placement);
        } catch (error:Exception) {
          if (!error.message.contains("Solid interference between")) throw error;
          clash = true;
        }
        Expect.equal(clash, missing);
      }
    }
  }
}

@:test function crossingSpliceAndBothFlangesShareEachEndStud():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../../examples/four-way.hxon")).unwrap().building);
  final check = new SolidInterference();
  defer check.close();
  var count = 0;
  for (run in frame.walls) {
    final w = run.wall;
    function world(x:Float, y:Float, z:Float):Vector return new Vector(w.vertical ? w.x - y : w.left() + x,
      w.vertical ? w.bottom() + x : w.y + y, z);
    function rotate(v:Vector):Vector return w.vertical ? new Vector(-v.y, v.x, v.z) : v;
    for (entry in run.schedule) {
      final m = entry.member;
      if (m.role != "stud" || !entry.operations.exists(op -> op.kind == ConnectionHole)) continue;
      final center = world(m.centerX(), m.component.offset, m.centerZ());
      final local = MachinedProfile.placementFor(m, w.vertical);
      final part = MachinedProfile.forMember(entry);
      defer part.close();
      check.add(w.id, w.id, part, new Plane(center.add(local.origin), local.xDirection, local.normal));
      count++;
    }
    for (pin in run.rivets) {
      if (pin.secondHost != "") {
        final axes = CassetteGeometry.rivetAxes(pin);
        final stock = CassetteGeometry.rivet(pin);
        defer stock.close();
        check.add(pin.id, pin.id, stock,
          new Plane(world(pin.x, pin.y, pin.z), rotate(axes.xDirection), rotate(axes.normal)));
        count++;
      }
    }
  }
  Expect.equal(count, 34);
}
