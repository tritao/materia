import materia.arch.Plan;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import materia.framing.geometry.WallInterference;
import std.test.Expect;

@:test function m2CentredFeetClearSouthTrackAndStuds():Void {
  final model = Plan.load(Embed.text("../../../examples/housing-t2-m2.hxon")).unwrap().building;
  final trial = ResolvedFraming(model, true);
  final run = trial.walls.find(r -> r.wall.id == "b1") ?? throw Exception("Missing south wall");
  final unit = trial.cassettes.find(u -> u.id == "f9/cassette/1") ?? throw Exception("Missing cassette");
  final check = SolidInterference();
  defer check.close();
  final local = CassetteGeometry.orient(unit, Plane.XY());
  final xs:Array<Float> = [];
  for (bay in [4, 9, 15, 16]) {
    final id = 'eave-seat/b1/$bay';
    final entry = unit.schedule.find(e -> e.member.component.id == id) ?? throw Exception("Missing seat");
    final m = entry.member;
    final seat = MachinedProfile.forMember(entry);
    defer seat.close();
    final center = unit.point(m.centerX(), m.component.offset, m.centerZ() - unit.roof.spec.thickness);
    check.add(id, "seat", seat, Plane(Vector(center.x, center.y, center.z), local.xDirection, local.normal));
    for (end in ["foot", "upper"]) {
      final r = unit.rivets.find(p -> p.id.endsWith('/$id/$end')) ?? throw Exception("Missing rivet");
      Expect.that(Math.abs(r.x - m.centerX()) < 1e-6);
      final pin = CassetteGeometry.rivet(r);
      defer pin.close();
      final axes = CassetteGeometry.orient(unit, CassetteGeometry.rivetAxes(r));
      final p = unit.point(r.x, r.y, r.z - unit.roof.spec.thickness);
      check.add(r.id, "pin", pin, Plane(Vector(p.x, p.y, p.z), axes.xDirection, axes.normal));
      if (end == "foot") xs.push(p.x - run.wall.left());
    }
  }
  var studs = 0;
  for (entry in run.schedule) {
    final m = entry.member;
    final c = m.component;
    if (m.role != "top-track"
      && !(m.role == "stud" && xs.exists(x -> x >= c.along - 25 && x <= c.along + c.width + 25))) {
      continue;
    }
    if (m.role == "stud") studs++;
    final member = MachinedProfile.forMember(entry);
    defer member.close();
    final center = Vector(run.wall.left() + m.centerX(), run.wall.y + c.offset, run.storey.elevation + m.centerZ());
    check.add(c.id, "wall", member, WallInterference.world(center, false, MachinedProfile.placementFor(m, false)));
  }
  Expect.that(studs >= 4);
}
