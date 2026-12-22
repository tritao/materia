import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.AnchorGeometry;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function blindBoresMatchAnchorsAndCatchOffset():Void {
  final plan = Plan.load(Embed.text("../../../examples/foundation.hxd")).unwrap();
  final result = new ResolvedFraming(plan.building);
  final a = result.anchors[0];
  final slab = AnchorGeometry.drilled(a.panel,result.anchors);
  defer slab.close();
  final bolt = AnchorGeometry.hardware(a);
  defer bolt.close();
  final removed = result.anchors.length*Math.PI*36*90;
  Expect.equal(Math.abs(a.panel.volume()-slab.volume()-removed)<0.001,true);
  Expect.equal(bolt.solidCount(),1);
  for (offset in [0,2]) {
    final check = new SolidInterference();
    defer check.close();
    check.add("foundation","slab",slab,Plane.XY());
    var clash = false;
    final p = new Vector(a.x-a.panel.part.x+offset,a.y-a.panel.part.y,a.panel.thickness);
    try {
      check.add(a.id,"bolt",bolt,new Plane(p,Vector.X(),Vector.Z()));
    } catch (error:Exception) {
      if (!error.message.contains("Solid interference between")) throw error;
      clash = true;
    }
    Expect.equal(clash,offset == 2);
  }
}

@:test function floorBoltAndSpacerClearLowerChordAndConcrete():Void {
  for (input in [Embed.text("../../../examples/lattice-foundation.hxd"),Embed.text("../../../examples/roof-to-foundation.hxd")]) {
    final floor = new ResolvedFraming(Plan.load(input).unwrap().building).floors[0];
    final panel = floor.panel, a = floor.foundations[0];
    final slab = AnchorGeometry.floorBase(floor);
    defer slab.close();
    final bolt = AnchorGeometry.floorBolt(a);
    defer bolt.close();
    final removed = floor.foundations.length*Math.PI*36*90;
    Expect.equal(Math.abs(1.0*panel.part.width*panel.part.depth*panel.floorFoundation-slab.volume()-removed)<0.001,true);
    Expect.equal(bolt.solidCount(),1);
    final entry = floor.schedule.find(e -> e.member.component.id == a.member) ?? throw new Exception("Missing anchored member");
    final steel = framingkit.geometry.MachinedProfile.forMember(entry);
    defer steel.close();
    final m = entry.member;
    final axes = framingkit.geometry.MachinedProfile.placementFor(m,false);
    final center = m.lattice ? new Vector(m.centerX(),m.component.offset,m.centerZ())
      : new Vector(m.centerX(),m.centerZ(),m.component.depth/2);
    final check = new SolidInterference();
    defer check.close();
    check.add("concrete","base",slab,new Plane(new Vector(0,0,-panel.floorFoundation-a.gap),Vector.X(),Vector.Z()));
    check.add(a.member,"steel",steel,new Plane(center.add(axes.origin),axes.xDirection,axes.normal));
    check.add(a.id,"bolt",bolt,new Plane(new Vector(a.x,a.y,0),Vector.X(),Vector.Z()));
  }
}
