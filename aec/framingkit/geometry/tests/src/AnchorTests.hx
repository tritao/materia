import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.AnchorGeometry;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function blindBoresMatchAnchorsAndCatchOffset():Void {
  final plan = Plan.load(Embed.text("../../../examples/foundation.hxon")).unwrap();
  final result = new ResolvedFraming(plan.building);
  final a = result.anchors[0];
  final panel = a.run.storey.slabs.find(p -> p.id == a.supportId) ?? throw new Exception("Missing anchor slab");
  final slab = AnchorGeometry.drilled(panel, result.anchors);
  defer slab.close();
  final bolt = AnchorGeometry.hardware(a);
  defer bolt.close();
  final removed = result.anchors.length * Math.PI * 36 * 90;
  Expect.equal(Math.abs(panel.volume() - slab.volume() - removed) < 0.001, true);
  Expect.equal(bolt.solidCount(), 1);
  for (offset in [0, 2]) {
    final check = new SolidInterference();
    defer check.close();
    check.add("foundation", "slab", slab, Plane.XY());
    var clash = false;
    final p = new Vector(a.x - panel.part.x + offset, a.y - panel.part.y, panel.thickness);
    try {
      check.add(a.id, "bolt", bolt, new Plane(p, Vector.X(), Vector.Z()));
    } catch (error:Exception) {
      if (!error.message.contains("Solid interference between")) throw error;
      clash = true;
    }
    Expect.equal(clash, offset == 2);
  }
}

@:test function floorBoltAndSpacerClearLowerChordAndConcrete():Void {
  for (input in [
    Embed.text("../../../examples/lattice-foundation.hxon"),
    Embed.text("../../../examples/roof-to-foundation.hxon")
  ]) {
    final floor = new ResolvedFraming(Plan.load(input).unwrap().building).floors[0];
    final panel = floor.panel, a = floor.foundations[0];
    final slab = AnchorGeometry.floorBase(floor);
    defer slab.close();
    final bolt = AnchorGeometry.floorBolt(a);
    defer bolt.close();
    final removed = floor.foundations.length * Math.PI * 36 * 90;
    Expect.equal(Math.abs(1.0 * panel.part.width * panel.part.depth * panel.floorFoundation - slab.volume() - removed)
      < 0.001, true);
    Expect.equal(bolt.solidCount(), 1);
    final entry = floor.schedule.find(e -> e.member.component.id == a.member)
      ?? throw new Exception("Missing anchored member");
    final steel = framingkit.geometry.MachinedProfile.forMember(entry);
    defer steel.close();
    final m = entry.member;
    final axes = framingkit.geometry.MachinedProfile.placementFor(m, false);
    final center = m.lattice ? new Vector(m.centerX(), m.component.offset, m.centerZ())
      : new Vector(m.centerX(), m.centerZ(), m.component.depth / 2);
    final check = new SolidInterference();
    defer check.close();
    check.add("concrete", "base", slab,
      new Plane(new Vector(0, 0, -panel.floorFoundation - a.gap), Vector.X(), Vector.Z()));
    check.add(a.member, "steel", steel, new Plane(center.add(axes.origin), axes.xDirection, axes.normal));
    check.add(a.id, "bolt", bolt, new Plane(new Vector(a.x, a.y, 0), Vector.X(), Vector.Z()));
  }
}

@:test function clippedPadBore():Void {
  final plan = Plan.load(Embed.text("../../../../archkit/examples/polygon-pad.hxon")).unwrap();
  final pad = plan.building.pads[0];
  final pin = new framingkit.ConcreteJoint("pin", "post", pad.id, "z", 3550, 2500, -200);
  var volume = 0.0;
  for (part in pad.parts) {
    final stock = framingkit.geometry.JointGeometry.drilled(part, [pin]);
    defer stock.close();
    volume += stock.volume();
  }
  Expect.that(Math.abs(volume - pad.volume() + Math.PI * 100 * 110) < 0.01);
}

@:test function perimeterBoresFollowRealCourses():Void {
  final strip = Embed.text("../../../examples/automatic-perimeter.hxon");
  for (input in [
    strip,
    strip.replace("stripWidth = 600mm stripDepth = 300mm", "raftThickness = 90mm raftEdgeDrop = 250mm")
  ]) {
    final plan = framingkit.authoring.FramingPipeline.load(input).unwrap();
    final rules = new framingkit.authoring.SteelLayout.SteelRules("c2", "c1", "c3", "", true, true);
    final frame = framingkit.authoring.SteelLayout.preview(plan, rules).unwrap().frame;
    final s = frame.foundationSupport ?? throw new Exception("Missing concrete");
    final stock = AnchorGeometry.drilledSupport(s, frame.anchors);
    defer stock.close();
    var gross = 0.0;
    for (box in s.boxes) gross += box.volume();
    Expect.equal(Math.abs(gross - stock.volume() - frame.anchors.length * Math.PI * 36 * 90) < 0.01, true);
    final pin = frame.anchors[0];
    final bolt = AnchorGeometry.hardware(pin);
    defer bolt.close();
    for (shift in [0, 2]) {
      final installed = bolt.translated(new Vector(pin.x + shift, pin.y, s.top - s.bottom));
      defer installed.close();
      Expect.equal(SolidInterference.overlap(stock, installed) > 0, shift > 0);
    }
  }
}
