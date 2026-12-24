import archkit.Plan;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ResolvedFraming;
import framingkit.geometry.CassetteGeometry;
import framingkit.geometry.MachinedProfile;
import framingkit.geometry.SolidInterference;
import std.test.Expect;

@:test function latticeBoresRemoveOneGaugeAndFitRivets():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap().building);
  final unit = frame.cassettes[0];
  for (name in ["lattice/start/brace/1", "lattice/start/brace/2", "transverse-strap/start"]) {
    final entry = unit.schedule.find(e -> e.member.component.id == name) ?? throw new Exception(name);
    final m = entry.member;
    final drilled = MachinedProfile.forMember(entry);
    defer drilled.close();
    final stock = MachinedProfile.forMember(entry.with(operations: entry.operations.filter(o -> o.bore == null)));
    defer stock.close();
    final pins = unit.rivets.filter(pin -> pin.first == name);
    Expect.equal(pins.length >= 2, true);
    Expect.equal(Math.abs(stock.volume() - drilled.volume() - pins.length * Math.PI * 2.55 * 2.55 * unit.joint.gauge)
      < 0.001, true);
    final check = new SolidInterference();
    defer check.close();
    final axes = MachinedProfile.placementFor(m, false);
    final center = new Vector(m.centerX(), m.component.offset, m.centerZ());
    check.add(name, name, drilled, new Plane(center.add(axes.origin), axes.xDirection, axes.normal));
    for (pin in pins) {
      final solid = CassetteGeometry.rivet(pin);
      defer solid.close();
      final plane = CassetteGeometry.rivetAxes(pin);
      check.add(pin.id, pin.id, solid, new Plane(new Vector(pin.x, pin.y, pin.z), plane.xDirection, plane.normal));
    }
  }
}

@:test function transverseStrapClearsProjectingTip():Void {
  final frame = new ResolvedFraming(Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap().building);
  final unit = frame.cassettes[0];
  final strap = unit.schedule.find(e -> e.member.component.id == "transverse-strap/start")
    ?? throw new Exception("No strap");
  final brace = unit.schedule.find(e -> e.member.component.id == "lattice/start/brace/1")
    ?? throw new Exception("No brace");
  final steel = MachinedProfile.forMember(brace);
  defer steel.close();
  final flat = MachinedProfile.forMember(strap);
  defer flat.close();
  final m = brace.member, s = strap.member;
  final axes = MachinedProfile.placementFor(m, false);
  final center = new Vector(m.centerX(), m.component.offset, m.centerZ());
  for (original in [true, false]) {
    final check = new SolidInterference();
    defer check.close();
    check.add("brace", "brace", steel, new Plane(center.add(axes.origin), axes.xDirection, axes.normal));
    var clash = false;
    try {
      check.add("strap", "strap", flat,
        new Plane(new Vector(original ? 65 : s.centerX(), s.component.offset, s.centerZ()),
        Vector.X(), Vector.Z()));
    } catch (error:Exception) {
      if (!error.message.contains("Solid interference between")) throw error;
      clash = true;
    }
    Expect.equal(clash, original);
  }
}
