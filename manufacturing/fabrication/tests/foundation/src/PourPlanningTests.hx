import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.process.FillAnalysis;
import materia.tooling.process.FillAnalysis.FillLevel;
import materia.tooling.process.FillAnalysis.FillModel;
import materia.tooling.process.FillAnalysis.FillReport;
import materia.tooling.process.PourPlanning;
import materia.tooling.process.PourPlanning.MixComposition;
import materia.tooling.process.PourPlanning.MixIngredient;
import materia.tooling.process.PourPlanning.PourAssessment;
import materia.tooling.process.PourPlanning.PourMixerSpec;
import materia.tooling.process.PourPlanning.PourSchedule;

/** Synthetic ratios and equipment exercise planning, not production selections. */
class PourPlanningTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-9,
    message + ': $a vs $b');
  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }
  static function composition():MixComposition return {
    reference: "synthetic mix by weight",
    compoundReference: "synthetic resin system",
    ingredients: [
      {id: "resin", kind: Resin, materialReference: "test resin", massFraction: 0.1},
      {id: "hardener", kind: Hardener, materialReference: "test hardener", massFraction: 0.05},
      {id: "aggregate", kind: Aggregate, materialReference: "test aggregate", massFraction: 0.85}
    ]
  };
  static function mixer(?capacityKg:Float,
      ?mixingSeconds:Float,
      ?transferSeconds:Float,
      ?workingTimeSeconds:Float):PourMixerSpec return {
        reference: "synthetic single mixer",
        capacityKg: capacityKg ?? 0.7,
        mixingSeconds: mixingSeconds ?? 1,
        transferSeconds: transferSeconds ?? 1,
        workingTimeSeconds: workingTimeSeconds ?? 20,
        workingTimeReference: "synthetic working-time input"
      };
  static function withMixer(m:PourMixerSpec,
      ?capacityKg:Float,
      ?mixingSeconds:Float,
      ?transferSeconds:Float,
      ?workingTimeSeconds:Float):PourMixerSpec return {
        reference: m.reference,
        capacityKg: capacityKg ?? m.capacityKg,
        mixingSeconds: mixingSeconds ?? m.mixingSeconds,
        transferSeconds: transferSeconds ?? m.transferSeconds,
        workingTimeSeconds: workingTimeSeconds ?? m.workingTimeSeconds,
        workingTimeReference: m.workingTimeReference
      };
  static function withIngredient(i:MixIngredient, ?id:String, ?massFraction:Float):MixIngredient return {
    id: id ?? i.id,
    kind: i.kind,
    materialReference: i.materialReference,
    massFraction: massFraction ?? i.massFraction
  };
  static function withFillModel(r:FillReport, model:FillModel):FillReport return {
    sourceFingerprint: r.sourceFingerprint,
    processFingerprint: r.processFingerprint,
    model: model,
    criticalHeightsMm: r.criticalHeightsMm,
    totalMixVolumeMm3: r.totalMixVolumeMm3,
    geometricResinVolumeMm3: r.geometricResinVolumeMm3,
    openFillAreaMm2: r.openFillAreaMm2,
    openFillGeometry: r.openFillGeometry,
    levels: r.levels,
    trappedPockets: r.trappedPockets,
    validation: r.validation
  };
  static function withLevelTime(l:FillLevel, timeSeconds:Null<Float>):FillLevel return {
    heightMm: l.heightMm,
    mixVolumeMm3: l.mixVolumeMm3,
    mixMassKg: l.mixMassKg,
    timeSeconds: timeSeconds,
    maximumHeadPa: l.maximumHeadPa,
    panelHeads: l.panelHeads,
    cores: l.cores
  };
  static function cube(rate:Null<Float>, ?extra:Array<Float>):FillReport return FillAnalysis.analyze("cast",
    [{x: 0.0, y: 0, z: 0, width: 100.0, depth: 100.0, height: 100.0}],
    [],
    100,
    {
      sourceFingerprint: "source",
      processFingerprint: "fill-spec",
      densityKgM3: 2000,
      gravityMps2: 9.80665,
      pourRateMm3PerSecond: rate,
      maximumAirEscapeWidthMm: null,
      extraLevels: extra
    });
  static function schedule(report:PourAssessment):PourSchedule {
    final result = report.schedule;
    if (result == null) throw "Expected a computed pour schedule";
    return result;
  }
  public static function run():Void {
    final fill = cube(100000);
    final recipe = composition();
    var equipment = mixer();
    final result = PourPlanning.analyze("cast", fill, recipe, equipment);
    final plan = schedule(result);
    near(result.totalMixMassKg, 2, "total mass comes from the existing corrected fill curve");
    check(plan.batches.length == 3, "capacity selects three batches");
    near(plan.batches[0].massKg, 0.7, "first batch usable capacity");
    near(plan.batches[2].massKg, 0.6, "final partial batch");
    near(plan.batches[0].upperHeightMm, 35, "first batch reaches its actual fill level");
    near(plan.batches[1].lowerHeightMm, 35, "level ranges join without a gap");
    near(plan.batches[1].upperHeightMm, 70, "second fill level");
    near(plan.batches[2].upperHeightMm, 100, "final fill level");
    near(plan.totalElapsedSeconds, 16, "timeline includes mixing and transfer for each batch");
    var total = 0.0;
    for (batch in plan.batches) {
      total += batch.massKg;
      var ingredients = 0.0;
      for (q in batch.quantities) ingredients += q.massKg;
      near(ingredients, batch.massKg, "each batch balances by weight");
    }
    near(total, result.totalMixMassKg, "batch mass conservation");
    near(result.quantities.filter(q -> q.ingredientId == "resin")[0].massKg, 0.2, "resin quantity");
    near(result.quantities.filter(q -> q.ingredientId == "hardener")[0].massKg, 0.1, "hardener quantity");
    near(result.quantities.filter(q -> q.ingredientId == "aggregate")[0].massKg, 1.7, "aggregate quantity");
    final dense = schedule(PourPlanning.analyze("cast", cube(100000, [for (i in 0...1001) i / 10.0]), recipe,
      equipment));
    for (i in 0...plan.batches.length) {
      near(dense.batches[i].lowerHeightMm, plan.batches[i].lowerHeightMm, "dense level curve preserves batch start");
      near(dense.batches[i].upperHeightMm, plan.batches[i].upperHeightMm, "dense level curve preserves batch end");
    }
    equipment = withMixer(equipment, 10, null, null, 5);
    final limited = schedule(PourPlanning.analyze("cast", fill, recipe, equipment));
    check(limited.batches.length == 8, "working time and following-batch arrival constrain capacity");
    near(limited.totalElapsedSeconds, 26, "working-time-constrained sequential timeline");
    check(limited.minimumWorkingTimeMarginSeconds >= 0,
      "both transfer and first interface contact meet the declared deadline");
    for (i in 1...limited.batches.length) {
      check(limited.batches[i].pourStartSeconds - limited.batches[i - 1].mixingStartSeconds <= 5 + 1e-9,
        "every incoming batch reaches the prior batch before its deadline");
    }
    equipment = withMixer(equipment, null, null, null, 12);
    check(schedule(PourPlanning.analyze("cast", fill, recipe, equipment)).batches.length == 1,
      "one batch does not reserve an unnecessary following-batch mixing cycle");
    equipment = withMixer(equipment, null, null, null, 3);
    final impossible = PourPlanning.analyze("cast", fill, recipe, equipment);
    check(impossible.schedule == null
      && impossible.validation.count(v -> v.status == ToolingCheckStatus.Fail) == 1,
      "impossible sequential handover fails explicitly");
    var missing = PourPlanning.analyze("cast", fill, null, null);
    check(missing.schedule == null && missing.quantities.length == 0
      && missing.validation.count(v -> v.status == ToolingCheckStatus.Pending) == 2,
      "undeclared inputs stay pending without invented ratios");
    missing = PourPlanning.analyze("cast", fill, recipe, null);
    check(missing.quantities.length == 3 && missing.schedule == null, "known quantities survive missing equipment");
    missing = PourPlanning.analyze("cast", cube(null), recipe, mixer());
    check(missing.schedule == null
      && missing.validation.count(v -> v.status == ToolingCheckStatus.Pending) == 1,
      "unknown pour rate stays pending");
    final unknown = withFillModel(cube(100000), FillModel.Brep);
    final unsupported = PourPlanning.analyze("cast", unknown, recipe, mixer());
    check(unsupported.schedule == null
      && unsupported.validation.count(v -> v.status == ToolingCheckStatus.Unsupported) == 1,
      "non-box level inversion is never approximated by a line");
    final stepped = FillAnalysis.analyze("cast",
      [
        {x: 0.0, y: 0, z: 0, width: 10.0, depth: 10.0, height: 5.0},
        {x: 0.0, y: 0, z: 5, width: 20.0, depth: 10.0, height: 5.0}
      ],
      [],
      10,
      {
        sourceFingerprint: "source",
        processFingerprint: "fill-spec",
        densityKgM3: 2000,
        gravityMps2: 9.80665,
        pourRateMm3PerSecond: 1000,
        maximumAirEscapeWidthMm: null
      });
    final small = mixer(0.0012, 0.01, 0.01);
    final stepPlan = schedule(PourPlanning.analyze("cast", stepped, recipe, small));
    near(stepPlan.batches[0].upperHeightMm, 5.5, "batch level inversion spans a real section-area event");
    near(stepPlan.batches[1].upperHeightMm, 8.5, "subsequent batch follows the larger area");
    final trapped = FillAnalysis.analyze("cast",
      [
        {x: 0.0, y: 0, z: 0, width: 2.0, depth: 2.0, height: 10.0},
        {x: 2.0, y: 0, z: 0, width: 2.0, depth: 2.0, height: 2.0},
        {x: 4.0, y: 0, z: 0, width: 4.0, depth: 2.0, height: 6.0}
      ],
      [{id: "ceiling", box: {x: 4.0, y: 0, z: 6, width: 4.0, depth: 2.0, height: 4.0}}],
      10,
      {
        sourceFingerprint: "source",
        processFingerprint: "fill-spec",
        densityKgM3: 2400,
        gravityMps2: 9.80665,
        pourRateMm3PerSecond: 2,
        maximumAirEscapeWidthMm: null
      });
    final trapMixer = mixer(0.00004, 0.1, 0.1);
    final trapPlan = PourPlanning.analyze("cast", trapped, recipe, trapMixer);
    near(trapPlan.totalMixMassKg, 64 * 2400 / 1e9, "weighed quantities exclude the sealed air volume");
    near(schedule(trapPlan).batches[1].upperHeightMm,
      7.0 / 3,
      "batch heights follow the corrected curve past neck closure");
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(trapped.validation.concat(trapPlan.validation))
      .ready,
      "a calculable batch proposal does not qualify a trapped casting");
    final tooSmall = mixer(1e-12);
    final bounded = PourPlanning.analyze("cast", fill, recipe, tooSmall);
    check(bounded.schedule == null
      && bounded.validation.count(v -> v.status == ToolingCheckStatus.Unsupported) == 1,
      "huge batch counts are bounded before integer conversion or allocation");
    recipe.ingredients.reverse();
    check(PourPlanning.analyze("cast", fill, recipe, mixer()).mixingFingerprint == result.mixingFingerprint,
      "ingredient order does not change fingerprint");
    equipment = mixer(0.6);
    check(PourPlanning.analyze("cast", fill, recipe, equipment).mixingFingerprint != result.mixingFingerprint,
      "equipment choices enter fingerprint");
    var bad = composition();
    bad.ingredients[0] = withIngredient(bad.ingredients[0], null, 0.5);
    rejects(() -> PourPlanning.copyComposition(materia.project.CanonicalJson.toJsonValue(bad)),
      "fractions must sum to one");
    bad = composition();
    bad.ingredients[0] = withIngredient(bad.ingredients[0], bad.ingredients[1].id);
    rejects(() -> PourPlanning.copyComposition(materia.project.CanonicalJson.toJsonValue(bad)),
      "duplicate mix ingredient");
    equipment = mixer(0);
    rejects(() -> PourPlanning.copyMixer(materia.project.CanonicalJson.toJsonValue(equipment)),
      "Invalid mixer capacity");
    final times = cube(100000, [50]);
    times.levels[1] = withLevelTime(times.levels[1], 4);
    rejects(() -> PourPlanning.analyze("cast", times, recipe, mixer()), "Fill times disagree");
    final raw = materia.casting.CastingRecordCodec.withField(mixer(), "capacityLitres", 1);
    rejects(() -> PourPlanning.copyMixer(raw), "Unexpected casting record fields");
    println('PourPlanningTests: $assertions assertions passed');
  }
}
