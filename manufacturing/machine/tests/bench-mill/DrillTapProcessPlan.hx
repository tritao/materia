import DrillTapTooling.DrillTapTool;
import ReferenceHousing.HousingFeature;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillSpindleServo;
import materia.machine.milling.MillToolTurret;

/** One operation: a tool at an index, on the features it cuts there. */
typedef PlannedOperation = {setup:String, index:Float, tool:String, features:Array<String>, seconds:Float, what:String};

/** A setup's line in the plan. */
typedef PlannedSetup = {
  setup:String,
  label:String,
  indices:Int,
  order:String,
  toolChanges:Int,
  removalCm3:Float,
  minutes:Float,
  indexMajorMinutes:Float,
  toolMajorMinutes:Float
};

/** The plan: operations in cutting order, per-setup times, and the rates and volumes they come from. */
typedef DrillTapPlan = {
  ops:Array<PlannedOperation>,
  setups:Array<PlannedSetup>,
  minutes:Float,
  roughingCm3PerMin:Float,
  powerLimitedCm3PerMin:Float,
  toolChangeSeconds:Float,
  stockVolume:Float,
  finishedVolume:Float,
  op1Removal:Float,
  op2Removal:Float
};

/** DT9a process plan and cycle time for the reference housing on the drill-tap configuration (DRILL_TAP_PLAN.md DT9).
 * Operations follow the DT2 feature-to-tool map, grouped by setup, index and tool. Times come from cutting data for 6061
 * with carbide (assumed, labelled below), the spindle's continuous power, removal volumes from CAD, the DT5 tool-change
 * sequence and the 4th axis's speed. Toolpaths themselves are DT9b; this sets the time they must meet.
 */
class DrillTapProcessPlan {
  /** 6061 specific cutting energy, J/mm³ (kc ≈ 700 N/mm²). */
  static inline final SPECIFIC_ENERGY:Float = 0.7;
  static inline final SPINDLE_EFFICIENCY:Float = 0.85;
  /** Roughing removal a BT30 column of this size holds without chatter, cm³/min (assumed until DT10's FEM). */
  static inline final RIGIDITY_CAP:Float = 200;
  public static inline final FINISH_FEED:Float = 2000;
  public static inline final FACE_FEED:Float = 1700;
  public static inline final FACE_STEP:Float = 35;
  public static inline final BORING_FEED:Float = 200;
  public static inline final DRILL_FEED:Float = 600;
  /** Ø6 ball finishing: 2 flutes at 0.1 mm per tooth and 12,000 rpm (assumed). */
  public static inline final BALL_FEED:Float = 2400;
  public static inline final TAP_FEED:Float = 1500;
  static inline final HOLE_MOVE:Float = 0.4;
  static inline final APPROACH:Float = 1.0;
  static inline final SPINDLE_START:Float = 0.8;
  static inline final BRAKE:Float = 0.3;
  static inline final PROBE_SECONDS:Float = 15;
  /** Cobot: open door, unload Op 2, move Op 1 to Op 2, load a bar, close door (machine-tending reference, assumed). */
  static inline final TRANSFER_SECONDS:Float = 45;
  static inline final TARGET_LOW:Float = 20;
  static inline final TARGET_HIGH:Float = 40;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function round(v:Float):Float return v.roundTo(1);

  static function at(setup:ReferenceHousing.HousingSetup, feature:HousingFeature):Float {
    final index = setup.index(feature.approach);
    if (index == null) throw '${feature.id} lies off its rotary plane';
    return index;
  }

  /** Seconds one tool spends on one feature, excluding roughing (counted from volume) and approach. */
  static function cut(feature:HousingFeature, tool:DrillTapTool, tooling:DrillTapTooling):Float {
    final depth = feature.depth();
    final radius = feature.diameter() / 2;
    if (DrillTapTooling.isBoringBar(tool)) return 2 * depth / BORING_FEED * 60;
    return switch tool.id {
      case "T01": Math.ceil(2 * ReferenceHousing.RADIUS / FACE_STEP + 1) * 100 / FACE_FEED * 60;
      case "T03":
        // Finishing walls in 20 mm steps: contours down to the A plane, tabs at the drum, bores and pockets their depth.
        switch feature.kind {
          // Contours also take a rest lap round the wall (DrillTapGuides).
          case "contour": (2 * Math.PI * ReferenceHousing.RADIUS * Math.ceil((ReferenceHousing.RADIUS + 6) / 20)
            + DrillTapGuides.length([DrillTapGuides.restLap(feature, tooling)])) / FINISH_FEED * 60;
          case "tab removal": 2 * Math.PI * ReferenceHousing.RADIUS * Math.ceil(10 / 20) / FINISH_FEED * 60;
          default: 2 * Math.PI * radius * Math.ceil(depth / 20) / FINISH_FEED * 60;
        }
      case "T04": 2 * Math.PI * radius * Math.ceil(depth / 2) / FINISH_FEED * 60;
      case "T05": DrillTapGuides.length(DrillTapGuides.ball(feature, tooling)) / BALL_FEED * 60;
      case "T07", "T08", "T09": (depth + 2) / DRILL_FEED * 60 + HOLE_MOVE;
      case "T11": 2 * (depth + 1) / TAP_FEED * 60 + 0.3 + HOLE_MOVE;
      case "T06", "T10": 0.5 + HOLE_MOVE;
      default: 0.0; // T02 roughing is counted from the removal volume.
    };
  }

  /** Operations for `l` in the faster order per setup, with the cycle they make. */
  public static function plan(l:DrillTapLayout):DrillTapPlan {
    final housing = l.housing;
    final servo = MillSpindleServo();
    final turret = MillToolTurret(l.turret);
    final atc = DrillTapAtc(turret, l.toolChangeHeight, ["spindle"].concat([for (t in l.tooling.tools) t.id]),
      "spindle");
    // Tool change chip to chip: the mean of the shortest and half-turn sequences, plus spindle run-up.
    var near = 0.0;
    var far = 0.0;
    for (step in atc.plan("T01")) near += step.seconds;
    atc.complete("T01");
    for (step in atc.plan("T12")) far += step.seconds;
    final change = (near + far) / 2 + SPINDLE_START;
    final aSpeed = l.indexer.number("maxSpeed");

    // Removal volumes: Op 1 leaves the finished drum with its tabs and without the Op 2 holes; Op 2 removes the rest.
    final stock = ReferenceHousing.stock();
    final inProcess = l.inProcessPart();
    final envelope = ReferenceHousing.envelope();
    final stockVolume = stock.volume();
    final inProcessVolume = inProcess.volume();
    var op2Holes = 0.0;
    for (feature in housing.featuresIn("op2")) {
      if (feature.section.length > 0) {
        final cutter = feature.cutter();
        final inside = cutter.intersect(envelope);
        op2Holes += inside.volume();
        inside.close();
        cutter.close();
      }
    }
    final tabs = ReferenceHousing.tabs();
    final tabsInside = tabs.intersect(envelope);
    final tabRemoval = tabs.volume() - tabsInside.volume();
    final finished = housing.geometry();
    final finishedVolume = finished.volume();
    PosedParts.closeAll([stock, inProcess, envelope, tabs, tabsInside, finished]);
    final op1Removal = stockVolume - inProcessVolume - op2Holes;
    final op2Removal = tabRemoval + op2Holes;
    final power = servo.continuousPower(10000) * SPINDLE_EFFICIENCY;
    final powerMrr = power / SPECIFIC_ENERGY * 60 / 1000;
    final mrr = Math.min(powerMrr, RIGIDITY_CAP);

    final ops:Array<PlannedOperation> = [];
    var total = 0.0;
    final rows:Array<PlannedSetup> = [];
    for (setup in housing.setups) {
      final features = housing.featuresIn(setup.id);
      final indices:Array<Float> = [];
      for (f in features) {
        final a = at(setup, f);
        if (!indices.contains(a)) indices.push(a);
      }
      indices.sort((a, b) -> std.Comparison.compare(a, b));
      final removal = setup.id == "op1" ? op1Removal : op2Removal;
      // Every (index, tool) pair with its features and cutting time; tool ids run in cutting order for each feature.
      final pairs:Array<PlannedOperation> = [];
      for (index in indices) {
        for (tool in l.tooling.tools) {
          final cuts = features.filter(f -> at(setup, f) == index && l.tooling.toolsFor(f).contains(tool));
          if (cuts.length == 0) continue;
          var seconds = APPROACH;
          for (f in cuts) seconds += cut(f, tool, l.tooling);
          pairs.push({
            setup: setup.id,
            index: index,
            tool: tool.id,
            features: [for (f in cuts) f.id],
            seconds: seconds,
            what: tool.label
          });
        }
      }
      // Roughing shares the setup's removal between the indices that rough.
      final roughCount = pairs.count(p -> p.tool == "T02");
      for (i in 0...pairs.length) {
        if (pairs[i].tool == "T02") {
          final p = pairs[i];
          pairs[i] = {
            setup: p.setup,
            index: p.index,
            tool: p.tool,
            features: p.features,
            seconds: p.seconds + removal / 1000 / mrr * 60 / roughCount,
            what: p.what
          };
        }
      }
      // Index-major (all tools at each face) or tool-major (index between holes with one tool): take the faster.
      function run(order:Array<PlannedOperation>):{seconds:Float, changes:Int} {
        var seconds = PROBE_SECONDS;
        var changes = 0;
        var tool = "";
        var index = 0.0;
        for (p in order) {
          if (p.index != index) seconds += Math.abs(p.index - index) * Math.PI / 180 / aSpeed + BRAKE;
          if (p.tool != tool) {
            seconds += change;
            changes++;
          }
          seconds += p.seconds;
          index = p.index;
          tool = p.tool;
        }
        return {seconds: seconds, changes: changes};
      }
      final byTool = pairs.copy();
      byTool.sort((a, b) -> a.tool == b.tool ? std.Comparison.compare(a.index, b.index) : std.Comparison.compare(a.tool,
        b.tool));
      final indexMajor = run(pairs);
      final toolMajor = run(byTool);
      final best = toolMajor.seconds < indexMajor.seconds ? toolMajor : indexMajor;
      for (p in (best == toolMajor ? byTool : pairs)) ops.push(p);
      var setupSeconds = best.seconds;
      final changes = best.changes;
      final order = best == toolMajor ? "tool-major" : "index-major";
      // Tab removal in Op 2 roughs with the Ø16 finisher; its volume goes at the same removal rate.
      if (setup.id == "op2") setupSeconds += tabRemoval / 1000 / mrr * 60;
      rows.push({
        setup: setup.id,
        label: setup.label,
        indices: indices.length,
        order: order,
        toolChanges: changes,
        removalCm3: removal / 1000,
        minutes: setupSeconds / 60,
        indexMajorMinutes: indexMajor.seconds / 60,
        toolMajorMinutes: toolMajor.seconds / 60
      });
      total += setupSeconds;
    }
    total += TRANSFER_SECONDS;
    return {
      ops: ops,
      setups: rows,
      minutes: total / 60,
      roughingCm3PerMin: mrr,
      powerLimitedCm3PerMin: powerMrr,
      toolChangeSeconds: change,
      stockVolume: stockVolume,
      finishedVolume: finishedVolume,
      op1Removal: op1Removal,
      op2Removal: op2Removal
    };
  }

  public static function main():Void {
    final p = plan(DrillTapLayout());
    final ops = p.ops;
    final minutes = p.minutes;
    final perDay = Math.floor(16 * 60 / minutes);
    final mrr = p.roughingCm3PerMin;
    final powerMrr = p.powerLimitedCm3PerMin;
    final change = p.toolChangeSeconds;
    final stockVolume = p.stockVolume;
    final finishedVolume = p.finishedVolume;
    final op1Removal = p.op1Removal;
    final op2Removal = p.op2Removal;
    for (row in p.setups)
      println('${row.setup}: ${row.indices} indices, ${row.order}, ${row.toolChanges} tool changes, ${round(row.removalCm3)} cm³ removed, ${round(row.minutes)} min');
    println('Cycle ${round(minutes)} min per housing (target ${TARGET_LOW}–${TARGET_HIGH}); ${perDay} a day on two shifts; '
      + 'roughing at ${round(mrr)} cm³/min (${round(powerMrr)} power-limited, ${RIGIDITY_CAP} rigidity cap); tool change ${round(change)} s');

    check(Math.abs(stockVolume - op1Removal - op2Removal - finishedVolume) < 1,
      "Stock = finished housing + Op 1 + Op 2 removal");
    check(op1Removal > 0 && op2Removal > 0, "Both operations remove material");
    check(ops.length > 0 && ops.any(o -> o.setup == "op2"), "Both operations have operations");
    check(minutes <= TARGET_HIGH, 'The cycle meets the ${TARGET_HIGH} min target: ${round(minutes)} min');
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/process-plan.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT9a process plan; toolpaths and the editor cut are DT9b",
        cycleMinutes: minutes,
        partsPerTwoShiftDay: perDay,
        targetMinutes: [TARGET_LOW, TARGET_HIGH],
        roughingCm3PerMin: mrr,
        powerLimitedCm3PerMin: powerMrr,
        rigidityCapCm3PerMin: RIGIDITY_CAP,
        toolChangeSeconds: change,
        transferSeconds: TRANSFER_SECONDS,
        setups: p.setups,
        operations: ops
      }), "  ")).unwrap();
    println('Drill-tap process plan: $assertions assertions, ${ops.length} operations');
  }
}
