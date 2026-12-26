import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function flushFlangeRivetsFitOnlyWithSeats():Void {
  final src = Embed.text("../../../examples/floor.hxon");
  for (input in [src, src.replace("C90S41", "C150S41")]) {
    final floor = new ResolvedFraming(Plan.load(input).unwrap().building).floors[0];
    for (name in ["rim/start", "rim/end"]) {
      final track = floor.schedule.find(e -> e.member.component.id == name) ?? throw new Exception("Missing rim");
      final pin = floor.rivets.find(r -> r.first == name) ?? throw new Exception("Missing fixing");
      final rivet = CassetteGeometry.rivet(pin);
      defer rivet.close();
      final axes = CassetteGeometry.rivetAxes(pin);
      final m = track.member;
      final center = new Vector(m.centerX(), m.centerZ(), m.component.depth / 2);
      final placement = MachinedProfile.placementFor(m, false);
      final rim = MachinedProfile.forMember(track);
      defer rim.close();
      final blank = MachinedProfile.forMember(track.with(operations: track.operations.map(o -> o.with(bore: null))));
      defer blank.close();
      final seats = track.operations.filter(o -> o.bore != null).length;
      final delta = seats * Math.PI * (4.5 * 4.5 - 2.55 * 2.55) * pin.front / 2;
      Expect.equal(Math.abs(blank.volume() - rim.volume() - delta) < 0.001, true);
      for (missing in [false, true]) {
        final check = new SolidInterference();
        defer check.close();
        check.add(name, "rim", missing ? blank : rim,
          new Plane(center.add(placement.origin), placement.xDirection, placement.normal));
        var clash = false;
        try {
          check.add(pin.id, "pin", rivet, new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
        } catch (error:Exception) {
          if (!error.message.contains("Solid interference between")) throw error;
          clash = true;
        }
        Expect.equal(clash, missing);
      }
    }
  }
}

@:test function rakingTrackAndStudShareTheSameBore():Void {
  final src = Embed.text("../../../examples/sloped-wall.hxon");
  for (input in [src, src.replace("pitch = 20", "pitch = -20")]) {
    final wall = new ResolvedFraming(Plan.load(input).unwrap().building).walls[0];
    final pin = wall.rivets.find(r -> r.first == "top-track" && r.second == "end-start/stud/1")
      ?? throw new Exception("Missing raking track fixing");
    final check = new SolidInterference();
    defer check.close();
    for (id in [pin.first, pin.second]) {
      final entry = wall.schedule.find(e -> e.member.component.id == id) ?? throw new Exception("Missing member");
      final m = entry.member;
      final center = new Vector(m.centerX(), m.component.offset, m.centerZ());
      final placement = MachinedProfile.placementFor(m, false);
      final part = MachinedProfile.forMember(entry);
      defer part.close();
      check.add(id, id, part, new Plane(center.add(placement.origin), placement.xDirection, placement.normal));
    }
    final rivet = CassetteGeometry.rivet(pin);
    defer rivet.close();
    final axes = CassetteGeometry.rivetAxes(pin);
    check.add(pin.id, "pin", rivet, new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
  }
}

@:test function panelRivetNeedsBothWebHoles():Void {
  final frame =
    new ResolvedFraming(framingkit.authoring.FramingPipeline.load(Embed.text("../../../examples/panel-break.hxon"))
    .unwrap().building);
  final run = frame.walls[0];
  final pin = run.rivets.find(p -> p.dx == 1) ?? throw new Exception("Missing panel fixing");
  final stock = CassetteGeometry.rivet(pin);
  defer stock.close();
  final axes = CassetteGeometry.rivetAxes(pin);
  for (id in [pin.first, pin.second]) {
    final entry = run.schedule.find(e -> e.member.component.id == id) ?? throw new Exception("Missing end stud");
    final m = entry.member;
    final placement = MachinedProfile.placementFor(m, false);
    final center = new Vector(m.centerX(), m.component.offset, m.centerZ());
    for (missing in [false, true]) {
      final check = new SolidInterference();
      defer check.close();
      final part = MachinedProfile.forMember(missing
        ? entry.with(operations: entry.operations.filter(op -> op.bore?.id != pin.id)) : entry);
      defer part.close();
      check.add(id, "stud", part, new Plane(center.add(placement.origin), placement.xDirection, placement.normal));
      var clash = false;
      try {
        check.add(pin.id, "pin", stock, new Plane(new Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
      } catch (error:Exception) {
        if (!error.message.contains("Solid interference between")) throw error;
        clash = true;
      }
      Expect.equal(clash, missing);
    }
  }
}

@:test function shiftedHeaderSeat():Void {
  final src = Embed.text("../../../examples/automatic-storeys.hxon");
  for (input in [
    src,
    src.replace('face = "south"', 'face = "south" assembly = "c2" steelFlangeSide = "positive" steelRivet = "R40"')
  ]) {
    final plan = framingkit.authoring.FramingPipeline.load(input).unwrap();
    final rules = new framingkit.authoring.SteelLayout.SteelRules("c2", "c1", "c3", "", true);
    final frame = framingkit.authoring.SteelLayout.preview(plan, rules).unwrap().frame;
    final run = frame.walls.find(r -> r.wall.id == "b1") ?? throw new Exception("Missing entry");
    final pin = run.rivets.find(r -> r.first == "d1/header" && r.second.endsWith("/above"))
      ?? throw new Exception("Missing shifted fixing");
    final rivet = CassetteGeometry.rivet(pin);
    defer rivet.close();
    final axes = CassetteGeometry.rivetAxes(pin);
    for (displaced in [false, true]) {
      final check = new SolidInterference();
      defer check.close();
      for (id in [pin.first, pin.second]) {
        final entry = run.schedule.find(e -> e.member.component.id == id) ?? throw new Exception("Missing member");
        final m = entry.member;
        final center = new Vector(m.centerX(), m.component.offset, m.centerZ());
        final placement = MachinedProfile.placementFor(m, false);
        final part = MachinedProfile.forMember(entry);
        defer part.close();
        check.add(id, id, part, new Plane(center.add(placement.origin), placement.xDirection, placement.normal));
      }
      var clash = false;
      try {
        check.add(pin.id, "pin", rivet,
          new Plane(new Vector(pin.x, pin.y, pin.z - (displaced ? 2 : 0)), axes.xDirection, axes.normal));
      } catch (error:Exception) {
        if (!error.message.contains("Solid interference between")) throw error;
        clash = true;
      }
      Expect.equal(clash, displaced);
    }
  }
}
