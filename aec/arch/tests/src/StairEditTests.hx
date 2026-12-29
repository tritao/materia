import materia.arch.Plan;
import materia.arch.StairEdit;
import std.test.Expect;

function straightPlan():Plan return Plan.load(Embed.text("../../examples/stair.hxon")).unwrap();

function lStairPlan():Plan return Plan.load(Embed.text("../../examples/stair-l.hxon")).unwrap();

@:test function stairMetricsCompliant():Void {
  final plan = straightPlan();
  final m = StairEdit.metrics(plan.building.stairs[0]);
  Expect.equal(m.riserCount, 17);
  Expect.that(Math.abs(m.riserMm - 3000.0 / 17.0) < 0.01);
  Expect.equal(m.goingMm, 280.0);
  Expect.that(Math.abs(m.blondelMm - (2.0 * 3000.0 / 17.0 + 280.0)) < 0.01);
  Expect.that(m.pitchDeg > 32.0 && m.pitchDeg < 32.5);
  Expect.equal(m.headroomMm, 2000.0);
  Expect.that(m.compliant);
  Expect.equal(m.issues.length, 0);
  Expect.equal(m.summary, "17R × 176/280 mm · 2R+G 633 · 32.2°");

  // Exact 15R × 180/270 mm -> Blondel 630 mm, 33.7°
  final custom = Plan.load(Embed.text("../../examples/stair.hxon")
    .replace("height = 3m", "height = 2700mm")
    .replace("elevation = 3m", "elevation = 2700mm")
    .replace("run = 4480mm", "run = 3780mm")
    .replace("risers = 0", "risers = 15")).unwrap();
  final exact = StairEdit.metrics(custom.building.stairs[0]);
  Expect.equal(exact.riserCount, 15);
  Expect.equal(exact.riserMm, 180.0);
  Expect.equal(exact.goingMm, 270.0);
  Expect.equal(exact.blondelMm, 630.0);
  Expect.that(exact.compliant);
  Expect.equal(exact.summary, "15R × 180/270 mm · 2R+G 630 · 33.7°");
}

@:test function stairMetricsNonCompliant():Void {
  final plan = straightPlan();
  final steep = StairEdit.setRun(plan, "c1", 2400).unwrap();
  final mSteep = StairEdit.metrics(steep.building.stairs[0]);
  Expect.that(!mSteep.compliant);
  Expect.that(mSteep.issues.exists(msg -> msg.contains("Going")));
  Expect.that(mSteep.issues.exists(msg -> msg.contains("Blondel")));
  Expect.that(mSteep.issues.exists(msg -> msg.contains("Pitch")));

  final tallRisers = StairEdit.setRisers(plan, "c1", 12).unwrap();
  final mRiser = StairEdit.metrics(tallRisers.building.stairs[0]);
  Expect.that(!mRiser.compliant);
  Expect.that(mRiser.issues.exists(msg -> msg.contains("Riser")));

  final lowHead = plan.setLength("c1", "headroom", 1800).unwrap();
  final mHead = StairEdit.metrics(lowHead.building.stairs[0]);
  Expect.that(!mHead.compliant);
  Expect.that(mHead.issues.exists(msg -> msg.contains("Headroom")));
}

@:test function stairSetRunWidthRisers():Void {
  final plan = straightPlan();
  final longer = StairEdit.setRun(plan, "c1", 4640).unwrap();
  Expect.equal(longer.building.stairs[0].spec.run, 4640);
  Expect.equal(longer.building.stairs[0].strips[0].going, 290.0);
  Expect.that(StairEdit.setRun(plan, "c1", 0).isErr());
  Expect.that(StairEdit.setRun(plan, "c1", -100).isErr());
  Expect.that(StairEdit.setRun(plan, "missing", 4000).isErr());

  final wider = StairEdit.setWidth(longer, "c1", 1200).unwrap();
  Expect.equal(wider.building.stairs[0].spec.width, 1200);
  Expect.that(StairEdit.setWidth(plan, "c1", 0).isErr());

  final adjusted = StairEdit.setRisers(wider, "c1", 16).unwrap();
  Expect.equal(adjusted.building.stairs[0].count, 16);
  Expect.equal(adjusted.building.stairs[0].riser, 187.5);
  Expect.that(StairEdit.setRisers(plan, "c1", 1).isErr());
  Expect.that(StairEdit.setRisers(plan, "c1", 513).isErr());
}

@:test function stairLandingDepthInsertAndUpdate():Void {
  final plan = lStairPlan();
  Expect.equal(plan.building.stairs[0].spec.landingDepth, 0);
  Expect.equal(plan.building.stairs[0].strips[1].run, 1000);
  Expect.that(!plan.binding.document.source.contains("landingDepth"));

  // Insert missing landingDepth field via Document/Binding edit.
  final inserted = StairEdit.setLandingDepth(plan, "c1", 1300).unwrap();
  Expect.equal(inserted.building.stairs[0].spec.landingDepth, 1300);
  Expect.equal(inserted.building.stairs[0].strips[1].run, 1300);
  Expect.that(inserted.binding.document.source.contains("landingDepth"));

  // Update the existing literal field cleanly.
  final updated = StairEdit.setLandingDepth(inserted, "c1", 1500).unwrap();
  Expect.equal(updated.building.stairs[0].spec.landingDepth, 1500);
  Expect.equal(updated.building.stairs[0].strips[1].run, 1500);

  // Reject invalid landing depth (< width) or straight stair landing depth.
  Expect.that(StairEdit.setLandingDepth(plan, "c1", 600).isErr());
  Expect.that(StairEdit.setLandingDepth(plan, "c1", 0).isErr());
  Expect.that(StairEdit.setLandingDepth(straightPlan(), "c1", 1200).isErr());
}

@:test function stairFlipTurn():Void {
  final lPlan = Plan.load(Embed.text("../../examples/stair-l.hxon")
    .replace("depth = 5m", "depth = 8m")
    .replace("y = 3800mm", "y = 4000mm")).unwrap();
  Expect.equal(lPlan.building.stairs[0].spec.layout, "l-right");
  final flipped = StairEdit.flipTurn(lPlan, "c1").unwrap();
  Expect.equal(flipped.building.stairs[0].spec.layout, "l-left");
  final back = StairEdit.flipTurn(flipped, "c1").unwrap();
  Expect.equal(back.building.stairs[0].spec.layout, "l-right");

  final uPlan = Plan.load(Embed.text("../../examples/stair-u.hxon")
    .replace("depth = 5m", "depth = 8m")
    .replace("y = 3800mm", "y = 4000mm")).unwrap();
  final uBefore = uPlan.building.stairs[0].spec.layout;
  final uFlipped = StairEdit.flipTurn(uPlan, "c1").unwrap();
  Expect.that(uFlipped.building.stairs[0].spec.layout != uBefore);
  Expect.that(uFlipped.building.stairs[0].spec.layout.startsWith("u-"));

  Expect.that(StairEdit.flipTurn(straightPlan(), "c1").isErr());
}

@:test function stairFormulaRejection():Void {
  final base = Embed.text("../../examples/stair-l.hxon");
  final runFormula = Plan.load(base.replace("run = 2240mm", "run = 2000mm + 240mm")).unwrap();
  switch StairEdit.setRun(runFormula, "c1", 2400) {
    case Err(msg): Expect.equal(msg, "Edit the stair formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for run");
  }

  final widthFormula = Plan.load(base.replace("width = 1000mm", "width = 800mm + 200mm")).unwrap();
  switch StairEdit.setWidth(widthFormula, "c1", 1100) {
    case Err(msg): Expect.equal(msg, "Edit the stair formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for width");
  }

  final riserFormula = Plan.load(base.replace("risers = 0", "risers = 10 + 7")).unwrap();
  switch StairEdit.setRisers(riserFormula, "c1", 16) {
    case Err(msg): Expect.equal(msg, "Edit the stair formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for risers");
  }

  final landingFormula = Plan.load(base.replace("headroom = 2000mm",
    "headroom = 2000mm\n    landingDepth = 1000mm + 200mm")).unwrap();
  switch StairEdit.setLandingDepth(landingFormula, "c1", 1500) {
    case Err(msg): Expect.equal(msg, "Edit the stair formula in Source");
    case Ok(_): Expect.fail("Expected formula rejection for landingDepth");
  }
}
