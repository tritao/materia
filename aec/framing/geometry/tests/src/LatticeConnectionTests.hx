import materia.arch.Plan;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.MachinedProfile;
import materia.framing.geometry.SolidInterference;
import std.test.Expect;

@:test function latticeBoresRemoveOneGaugeAndFitRivets():Void {
  final frame = ResolvedFraming(Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap().building);
  final unit = frame.cassettes[0];
  for (name in ["lattice/start/brace/1", "lattice/start/brace/2", "transverse-strap/start"]) {
    final entry = unit.schedule.find(e -> e.member.component.id == name) ?? throw Exception(name);
    final m = entry.member;
    final drilled = MachinedProfile.forMember(entry);
    defer drilled.close();
    final stock = MachinedProfile.forMember(entry.with(operations: entry.operations.filter(o -> o.bore == null)));
    defer stock.close();
    final pins = unit.rivets.filter(pin -> pin.first == name);
    Expect.equal(pins.length >= 2, true);
    Expect.equal(Math.abs(stock.volume() - drilled.volume() - pins.length * Math.PI * 2.55 * 2.55 * unit.joint.gauge)
      < 0.001, true);
    final check = SolidInterference();
    defer check.close();
    final axes = MachinedProfile.placementFor(m, false);
    final center = Vector(m.centerX(), m.component.offset, m.centerZ());
    check.add(name, name, drilled, Plane(center.add(axes.origin), axes.xDirection, axes.normal));
    for (pin in pins) {
      final solid = CassetteGeometry.rivet(pin);
      defer solid.close();
      final plane = CassetteGeometry.rivetAxes(pin);
      check.add(pin.id, pin.id, solid, Plane(Vector(pin.x, pin.y, pin.z), plane.xDirection, plane.normal));
    }
  }
}

@:test function transverseStrapClearsProjectingTip():Void {
  final frame = ResolvedFraming(Plan.load(Embed.text("../../../examples/eaves.hxon")).unwrap().building);
  final unit = frame.cassettes[0];
  final strap = unit.schedule.find(e -> e.member.component.id == "transverse-strap/start")
    ?? throw Exception("No strap");
  final brace = unit.schedule.find(e -> e.member.component.id == "lattice/start/brace/1")
    ?? throw Exception("No brace");
  final steel = MachinedProfile.forMember(brace);
  defer steel.close();
  final flat = MachinedProfile.forMember(strap);
  defer flat.close();
  final m = brace.member;
  final s = strap.member;
  final axes = MachinedProfile.placementFor(m, false);
  final center = Vector(m.centerX(), m.component.offset, m.centerZ());
  for (original in [true, false]) {
    final check = SolidInterference();
    defer check.close();
    check.add("brace", "brace", steel, Plane(center.add(axes.origin), axes.xDirection, axes.normal));
    var clash = false;
    try {
      check.add("strap", "strap", flat,
        Plane(Vector(original ? 65 : s.centerX(), s.component.offset, s.centerZ()),
        Vector.X(), Vector.Z()));
    } catch (error:Exception) {
      if (!error.message.contains("Solid interference between")) throw error;
      clash = true;
    }
    Expect.equal(clash, original);
  }
}
