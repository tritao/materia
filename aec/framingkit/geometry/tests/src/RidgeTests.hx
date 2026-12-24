import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.RoofCassette;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function originalBottomChordsClashAndSetbackClearsThem():Void {
  final plan = Plan.load(Embed.text("../../../examples/cassettes.hxon")).unwrap();
  final units = RoofCassette.resolve(plan.building.roofs[0]);
  for (original in [true, false]) {
    final check = new SolidInterference();
    defer check.close();
    var clash = false;
    for (unit in units) {
      final e = unit.schedule.find(row -> row.member.component.id == "lattice/end/bottom-track")
        ?? throw new Exception("Missing lower chord");
      final m = e.member;
      final stock = MachinedProfile.forMember(e);
      defer stock.close();
      final local = CassetteGeometry.orient(unit, MachinedProfile.placementFor(m, false));
      final center = unit.point(m.centerX(), m.component.offset + (original ? unit.joint.setback : 0),
        m.centerZ() - unit.roof.spec.thickness);
      final pos = new Vector(center.x, center.y, center.z).add(local.origin);
      try {
        check.add(unit.id, unit.id, stock, new Plane(pos, local.xDirection, local.normal));
      } catch (error:Exception) {
        if (!error.message.contains("Solid interference between")) throw error;
        clash = true;
      }
    }
    Expect.equal(clash, original);
  }
}

@:test function foldedFootTouchesTrackAndRejectsPenetration():Void {
  final plan = Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap();
  final result = new framingkit.ResolvedFraming(plan.building);
  final unit = result.cassettes[0];
  final seat = unit.schedule.find(e -> e.member.role == "eave-seat") ?? throw new Exception("Missing seat");
  final run = result.walls.find(r -> r.wall.id == seat.member.bayEnd) ?? throw new Exception("Missing wall");
  final track = run.schedule.find(e -> e.member.role == "top-track") ?? throw new Exception("Missing track");
  final foot = MachinedProfile.forMember(seat);
  defer foot.close();
  final wall = MachinedProfile.forMember(track);
  defer wall.close();
  final m = seat.member;
  final center = unit.point(m.centerX(), m.component.offset, m.centerZ() - unit.roof.spec.thickness);
  final local = CassetteGeometry.orient(unit, Plane.XY());
  final axes = MachinedProfile.placementFor(track.member, false);
  final pos = new Vector(run.wall.left() + track.member.centerX(), run.wall.y, track.member.centerZ()).add(axes.origin);
  for (drop in [0, 1]) {
    final check = new SolidInterference();
    defer check.close();
    check.add("wall", "wall", wall, new Plane(pos, axes.xDirection, axes.normal));
    var clash = false;
    try {
      check.add("seat", "seat", foot,
        new Plane(new Vector(center.x, center.y, center.z - drop), local.xDirection, local.normal));
    } catch (error:Exception) {
      if (!error.message.contains("Solid interference between")) throw error;
      clash = true;
    }
    Expect.equal(clash, drop == 1);
  }
}

@:test function rivetFitsBothClosureBoresAndRejectsOffset():Void {
  final plan = Plan.load(Embed.text("../../../examples/cassettes.hxon")).unwrap();
  final result = new framingkit.ResolvedFraming(plan.building);
  final unit = result.cassettes[0];
  final r = unit.rivets.find(p -> p.id.contains("/seam/")) ?? throw new Exception("No seam rivet");
  final pin = CassetteGeometry.rivet(r);
  defer pin.close();
  final axes = CassetteGeometry.orient(unit, CassetteGeometry.rivetAxes(r));
  for (face in result.cassettes) {
    final entry = face.schedule.find(e -> e.member.role == "ridge-closure") ?? throw new Exception("Missing closure");
    final m = entry.member;
    final sheet = MachinedProfile.forMember(entry);
    defer sheet.close();
    final stock = MachinedProfile.forMember(entry.with(operations: []));
    defer stock.close();
    final removed = entry.operations.length * Math.PI * 2.55 * 2.55 * face.joint.gauge;
    Expect.equal(Math.abs(stock.volume() - sheet.volume() - removed) < 0.001, true);
    final plane = CassetteGeometry.orient(face, Plane.XY());
    final origin = face.point(m.centerX(), m.component.offset, m.centerZ() - face.roof.spec.thickness);
    for (offset in [0, 1]) {
      final check = new SolidInterference();
      defer check.close();
      check.add(face.id, "sheet", sheet,
        new Plane(new Vector(origin.x, origin.y, origin.z), plane.xDirection, plane.normal));
      final p = unit.point(r.x + offset, r.y, r.z - unit.roof.spec.thickness);
      var clash = false;
      try {
        check.add(r.id, "pin", pin, new Plane(new Vector(p.x, p.y, p.z), axes.xDirection, axes.normal));
      } catch (error:Exception) {
        if (!error.message.contains("Solid interference between")) throw error;
        clash = true;
      }
      Expect.equal(clash, offset == 1);
    }
  }
}

@:test function foldedRidgeAndTieCutsRemoveFullGauge():Void {
  final plan = Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap();
  final result = new framingkit.ResolvedFraming(plan.building);
  for (face in result.cassettes) {
    for (role in ["ridge-track", "uplift-tie"]) {
      final entry = face.schedule.find(e -> e.member.role == role) ?? throw new Exception("Missing " + role);
      final piece = entry.member.sheetPiece ?? throw new Exception("Missing sheet section");
      final part = MachinedProfile.forMember(entry);
      defer part.close();
      final expected = piece.area * entry.member.length - entry.operations.length * Math.PI * 2.55 * 2.55
        * face.joint.gauge;
      Expect.equal(part.solidCount(), 1);
      Expect.equal(Math.abs(part.volume() - expected) < 0.001, true);
    }
  }
}

@:test function narrowEndBayKeepsRidgeReturnClearOfDiagonal():Void {
  // The T2's original last post at 11400 left a 67 mm clear bay.
  for (length in [11549, 11589]) {
    final source = Embed.text("../../../examples/cassettes.hxon").replace("width = 2000mm", 'width = ${length}mm');
    final frame = new framingkit.ResolvedFraming(Plan.load(source).unwrap().building);
    for (unit in frame.cassettes) {
      final last = unit.schedule.find(e -> e.member.component.id == "lattice/end/brace/20")
        ?? throw new Exception("Missing diagonal");
      final m = last.member;
      final r = unit.rivets.find(p -> p.id.endsWith("/return/20")) ?? throw new Exception("Missing return");
      final check = new SolidInterference();
      defer check.close();
      final stock = MachinedProfile.forMember(last);
      defer stock.close();
      final pin = CassetteGeometry.rivet(r);
      defer pin.close();
      final brace = MachinedProfile.placementFor(m, false);
      final center = new Vector(m.centerX(), m.component.offset, m.centerZ()).add(brace.origin);
      check.add("brace", "brace", stock, new Plane(center, brace.xDirection, brace.normal));
      final axes = CassetteGeometry.rivetAxes(r);
      check.add("return", "return", pin, new Plane(new Vector(r.x, r.y, r.z), axes.xDirection, axes.normal));
    }
  }
}
