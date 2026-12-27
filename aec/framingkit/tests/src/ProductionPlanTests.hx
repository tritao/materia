import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ManufacturingAudit;
import framingkit.ManufacturingAudit.ShopPart;
import framingkit.ProductionPlan;
import framingkit.ProductionPlan.ProductionLimits;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming.CutMember;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

function channel(id:String, length:Float):ShopPart {
  final c = new WallComponent(id, "Stud", 0, 0, 41, length, 90, new WallSection(1.5, 8, false, false));
  return new ShopPart("ground", "east", new MemberSchedule(new CutMember(c, "C90S41", length, "stud", 0, false), []));
}

@:test function pooledCutsAccountForEveryKerfAndTrim():Void {
  final audit = new ManufacturingAudit([channel("long", 3500), channel("short", 2484)]);
  final plan = new ProductionPlan(audit, new ProductionLimits());
  final bars = plan.batches[0].bars;
  Expect.equal(bars.length, 1);
  Expect.equal(bars[0].used, 6000.0);
  Expect.equal(bars[0].length, 6000.0);
  Expect.equal(plan.tailKg, 0.0);
  Expect.that(Math.abs(plan.isolatedKg - 2 * plan.orderedKg) < 1e-8);
  final more = new ProductionPlan(audit, new ProductionLimits(kerf: 4));
  Expect.that(more.orderedKg > plan.orderedKg);
  Expect.equal(more.batches[0].bars[0].length, 12000.0);
}

@:test function stockAndDispatchAreIndependent():Void {
  final audit = new ManufacturingAudit([channel("exact", 5987), channel("over", 5988)]);
  final plan = new ProductionPlan(audit, new ProductionLimits(deck: 5987, payload: 100, longBar: 6000));
  Expect.equal(plan.stockHolds, 1);
  Expect.equal(plan.held.length, 1);
  Expect.equal(plan.held[0].dispatch, "HOLD_LENGTH");
  Expect.that(plan.schedule().contains("HOLD_STOCK"));
  final light = new ProductionPlan(audit, new ProductionLimits(payload: 14));
  Expect.equal(light.loads.length, 2);
  final blocked = new ProductionPlan(audit, new ProductionLimits(payload: 1));
  Expect.equal(blocked.loads.length, 0);
  Expect.equal(blocked.held.length, 2);
  Expect.equal(blocked.stockHolds, 0);
  for (rules in [
    new ProductionLimits(trim: -1),
    new ProductionLimits(payload: 0),
    new ProductionLimits(kerf: Math.NaN),
    new ProductionLimits(longBar: 5000)
  ]) {
    var rejected = false;
    try rules.validate() catch (_:Exception) rejected = true;
    Expect.that(rejected);
  }
}

@:test function m2ProductionReconcilesAndPreservesLongMembers():Void {
  final frame =
    new ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon")).unwrap().building);
  final audit = ManufacturingAudit.resolve(frame);
  final plan = new ProductionPlan(audit, new ProductionLimits());
  Expect.equal(plan.batches.length, 10);
  Expect.equal(plan.stockHolds, 0);
  Expect.equal(plan.held.length, 0);
  Expect.equal(plan.loads.length, 1);
  Expect.equal(plan.loads[0].pieces.length, 817);
  Expect.that(Math.abs(plan.loads[0].kg - audit.kg) < 1e-6);
  Expect.that(plan.orderedKg < plan.isolatedKg);
  Expect.that(Math.abs(plan.orderedKg - plan.channelKg - plan.trimKg - plan.tailKg) < 1e-6);
  final ids:Map<String, Bool> = [];
  for (batch in plan.batches) {
    for (bar in batch.bars) {
      Expect.that(!batch.sheet && bar.used <= bar.length);
      for (piece in bar.pieces) {
        Expect.equal(piece.family.stock, batch.stock);
        Expect.that(!ids.exists(piece.key));
        ids.set(piece.key, true);
      }
    }
    if (batch.sheet) {
      for (piece in batch.pieces) ids.set(piece.key, true);
    }
  }
  Expect.equal([for (id in ids.keys()) id].length, audit.members);
  for (p in plan.loads[0].pieces) Expect.that(ids.exists(p.key));
  final extended = new ProductionPlan(audit, new ProductionLimits(extra: 12010));
  Expect.that(extended.orderedKg < plan.orderedKg - 200);
  Expect.that(Math.abs(extended.orderedKg - extended.channelKg - extended.trimKg - extended.tailKg) < 1e-6);
  Expect.that(extended.batches.exists(b -> b.bars.exists(bar -> bar.length == 12010 && bar.pieces.length == 4
    && bar.used == 12010)));
  for (limit in [4000, 6000, 11000, 11549]) {
    final alt = new ProductionPlan(audit, new ProductionLimits(deck: limit));
    Expect.equal(alt.held.length, limit == 4000 ? 42 : limit == 6000 ? 30 : limit == 11000 ? 28 : 0);
  }
}
