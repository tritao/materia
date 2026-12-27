import framingkit.AssemblyPlan;
import framingkit.AssemblyPlan.KitLimits;
import framingkit.AssemblyReport;
import framingkit.ProductionPlan.ProductionLimits;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

function model():ResolvedFraming {
  return new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon")).unwrap().building);
}

@:test function kitRegisterReconcilesAndKeepsSubassemblies():Void {
  final frame = model();
  final limits = new KitLimits(revision: "M2-A01");
  final plan = new AssemblyPlan(frame, limits, new ProductionLimits());
  Expect.equal(plan.kits.length, 100);
  Expect.equal(plan.special, 30);
  Expect.equal(plan.hosts.length, 20);
  Expect.equal(plan.hosts[0].stage, "Exterior");
  Expect.equal(plan.hosts[9].stage, "Interior");
  Expect.equal(plan.hosts[18].stage, "Roof");
  Expect.that(plan.hosts[18].supports.contains("b1"));
  Expect.equal(plan.hosts[19].supports.length, 4);
  final keys:Map<String, Bool> = [], tags:Map<String, Bool> = [];
  var kg = 0.0;
  for (h in plan.hosts) {
    for (k in h.kits) {
      kg += k.kg;
      Expect.that(k.pieces.length > 0 && k.pieces.length <= limits.count);
      if (k.handling == "GROUP") Expect.that(k.kg <= limits.mass && k.span <= limits.span);
      else Expect.equal(k.pieces.length, 1);
      for (i in 0...k.pieces.length) {
        final piece = k.pieces[i];
        Expect.equal(piece.part.host, h.id);
        Expect.equal(piece.part.entry.member.panel, k.panel);
        Expect.equal(piece.dispatch, k.dispatch);
        Expect.that(!keys.exists(piece.key) && !tags.exists(k.tag(i)));
        keys.set(piece.key, true);
        tags.set(k.tag(i), true);
      }
    }
  }
  Expect.equal([for (id in keys.keys()) id].length, 817);
  Expect.that(Math.abs(kg - plan.production.audit.kg) < 1e-6);
  Expect.equal(plan.register(), new AssemblyPlan(frame, limits, new ProductionLimits()).register());
  Expect.equal(AssemblyReport.labels(plan).split("<article ").length, 918);
}

@:test function kitHoldsAndPackingThresholdsRemainIndependent():Void {
  final plan = new AssemblyPlan(model(), new KitLimits(20, 5, 4000),
    new ProductionLimits(deck: 6000, payload: 1000, longBar: 6000));
  Expect.equal(plan.kits.count(k -> k.stockHold), 26);
  Expect.equal(plan.kits.count(k -> k.dispatch == "HOLD_LENGTH"), 30);
  Expect.that(plan.kits.exists(k -> k.handling == "LONG_HEAVY"));
  for (k in plan.kits) {
    Expect.that(k.pieces.length <= 5);
    if (k.stockHold || k.dispatch.startsWith("HOLD") || k.handling != "GROUP") Expect.equal(k.pieces.length, 1);
    else Expect.that(k.kg <= 20 && k.span <= 4000);
    for (p in k.pieces) Expect.equal(p.dispatch, k.dispatch);
  }
  Expect.that(AssemblyReport.labels(plan).contains("HOLD_STOCK / HOLD_LENGTH"));
}

@:test function assemblyRejectsBadLimitsAndRevision():Void {
  for (bad in [
    new KitLimits(mass: Math.NaN),
    new KitLimits(count: 0),
    new KitLimits(span: -1),
    new KitLimits(revision: "<draft>"),
    new KitLimits(revision: "")
  ]) {
    var failed = false;
    try bad.validate() catch (_:Exception) failed = true;
    Expect.that(failed);
  }
}
