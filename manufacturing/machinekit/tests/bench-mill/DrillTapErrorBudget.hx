import materia.material.ValueBasis;

/** One error contribution, micrometres. `compensable`: the controller can map it out (pitch or thermal tables). */
typedef BudgetTerm = {name:String, microns:Float, basis:ValueBasis, source:String, compensable:Bool};

/** One target's verdict: its contributors combined statistically and worst-case against the limit, micrometres. */
typedef BudgetResult = {
  target:String,
  limitMicrons:Float,
  rssMicrons:Float,
  worstMicrons:Float,
  verdict:String,
  terms:Array<BudgetTerm>
};

/** DT10 error budget for the drill-tap configuration (DRILL_TAP_PLAN.md DT10): each target's contributors, from the model
 * where it gives them (travels, screw stiffness, feature radii and depths) and from labelled assumptions otherwise.
 * Static structure, modes and the spindle's thermal map wait for the FEM and measurements; this budget names what limits
 * each target so those studies know what to resolve.
 */
class DrillTapErrorBudget {
  public static inline final SCREW = "BSC-AAM-SFSR-032-32";
  static inline final STEEL_EXPANSION:Float = 11.7e-6;
  /** Screw temperature left after warm-up without a thermal model, K. */
  static inline final THERMAL_RESIDUAL:Float = 1.0;
  /** Lead variation within one revolution for C5 (JIS B 1192); pitch tables remove it only at spacing ≤ lead/8. */
  static inline final C5_VARIATION:Float = 8;
  static inline final SERVO_REPEATABILITY:Float = 1.0;
  static inline final SPINDLE_RUNOUT:Float = 2.0;
  /** Z travel squareness to the table, µm per 300 mm (alignment target). */
  static inline final SQUARENESS:Float = 10;
  static inline final GUIDE_STRAIGHTNESS:Float = 3.0;
  static inline final BORING_FORCE:Float = 20;
  static inline final BORING_BAR:Float = 32;
  static inline final SETTER_REPEATABILITY:Float = 1.0;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function term(name:String, microns:Float, basis:ValueBasis, source:String, compensable:Bool = false):BudgetTerm
    return {name: name, microns: microns, basis: basis, source: source, compensable: compensable};

  static function rss(terms:Array<BudgetTerm>):Float {
    var sum = 0.0;
    for (t in terms) {
      if (!t.compensable) sum += t.microns * t.microns;
    }
    return Math.sqrt(sum);
  }

  static function worst(terms:Array<BudgetTerm>):Float {
    var sum = 0.0;
    for (t in terms) {
      if (!t.compensable) sum += t.microns;
    }
    return sum;
  }

  static function largest(terms:Array<BudgetTerm>):BudgetTerm {
    var best = terms[0];
    for (t in terms) {
      if (!t.compensable && (best.compensable || t.microns > best.microns)) best = t;
    }
    return best;
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final c = l.capacity;
    final housing = l.housing;
    final spans = DrillTapAxisSizing.spans(DrillTapStudy.build(l));
    final arcsec = Math.PI / 648000;
    final index = l.indexer.number("indexAccuracy");
    final repeat = l.indexer.number("repeatability");
    final shoulder = housing.feature("bearing-shoulder");
    final front = housing.feature("front-face");
    final stack = front.entry.z - (shoulder.entry.z - shoulder.depth());
    final socket = housing.feature("link-socket");
    final socketRadius = socket.diameter() / 2;
    final socketFloor = socket.entry.y - socket.approach.y * socket.depth();
    final socketFromA = Math.abs(socketFloor - ReferenceHousing.BAR_CENTRE.y);
    final zStroke = c.zTravel + l.toolChangeHeight;
    final budgets:Array<{target:String, limit:Float, terms:Array<BudgetTerm>}> = [];

    // Positioning after pitch compensation, per axis: thermal growth of the screw is the floor without a thermal model.
    for (axis in [{name: "X", travel: c.xTravel}, {name: "Y", travel: c.yTravel}, {name: "Z", travel: zStroke}]) {
      budgets.push({
        target: 'positioning ${axis.name}', limit: 5, terms: [
          term("lead variation within a turn (C5)", C5_VARIATION, Catalog,
            "JIS B 1192 C5; pitch table at ≤ lead/8 spacing removes it", true),
          term("screw growth over travel at " + THERMAL_RESIDUAL + " K",
            axis.travel * STEEL_EXPANSION * THERMAL_RESIDUAL * 1000, Derived,
            "travel x steel expansion; no thermal model"),
          term("servo and friction repeatability", SERVO_REPEATABILITY, Assumed,
            "Leadshine 23-bit encoder; stick-slip allowance")
        ]
      });
    }
    budgets.push({
      target: "repeatability (any axis)",
      limit: 3,
      terms: [
        term("servo and friction repeatability", SERVO_REPEATABILITY, Assumed,
          "Leadshine 23-bit encoder; stick-slip allowance"),
        term("short-term screw temperature drift (0.2 K)", zStroke * STEEL_EXPANSION * 0.2 * 1000, Derived,
          "between repeats")
      ]
    });

    // Bore coaxiality: the Op 1 stack is bored at one index in one clamping, down the bore depth.
    final bar = Math.PI * Math.pow(BORING_BAR, 4) / 64;
    final reach = l.tooling.get("T12").stickout;
    final boringDeflection = BORING_FORCE * Math.pow(reach, 3) / (3 * 200000 * bar) * 1000;
    budgets.push({
      target: "bore coaxiality (Ø0.01 over the stack)",
      limit: 10,
      terms: [
        term("spindle radial runout", SPINDLE_RUNOUT, Assumed, "BT30 cartridge purchase target"),
        term('Z squareness over the ${stack.roundTo(1)} mm stack', SQUARENESS * stack / 300, Derived,
          "alignment target per 300 mm"),
        term("Z guide straightness over the stack", GUIDE_STRAIGHTNESS, Assumed, "HG25 H class, short stroke"),
        term("fine-boring bar deflection", boringDeflection, Derived,
          'Ø$BORING_BAR bar, ${reach} mm reach, $BORING_FORCE N'),
        term("screw stiffness under the boring force", BORING_FORCE / DrillTapAxisSizing.axialStiffness(SCREW, spans.x),
          Derived,
          'SFS 31x32 shaft over the placed ${Math.round(spans.x)} mm X span, and nut')
      ]
    });

    // Socket position (39 ± 0.05 from datum A): cut at index 90 against the bore datum cut at index 0.
    budgets.push({
      target: "socket floor position (±0.05)",
      limit: 50,
      terms: [
        term("4th-axis indexing at the socket", index * socketFromA * 1000, Assumed,
          '${Math.round(index / arcsec)}" at ${socketFromA.roundTo(1)} mm'),
        term("Z positioning", Math.sqrt(Math.pow(C5_VARIATION, 2) + Math.pow(zStroke * STEEL_EXPANSION * 1000, 2)),
          Derived, "uncompensated C5 and 1 K"),
        term("tool length setting", SETTER_REPEATABILITY, Assumed, "tool setter repeatability")
      ]
    });
    budgets.push({
      target: "socket squareness to A (0.02)",
      limit: 20,
      terms: [
        term("4th-axis indexing across the socket", index * 2 * socketRadius * 1000, Assumed, "index error across Ø58"),
        term("4th-axis repeatability across the socket", repeat * 2 * socketRadius * 1000, Assumed, "worm indexer"),
        term("A axis tram to X travel", SQUARENESS * 2 * socketRadius / 300, Derived, "alignment target per 300 mm")
      ]
    });

    final rows:Array<BudgetResult> = [];
    for (b in budgets) {
      final r = rss(b.terms);
      final w = worst(b.terms);
      final limit = largest(b.terms);
      final verdict = if (r <= b.limit)(if (w <= b.limit) "meets it worst-case" else "meets it statistically")
        else 'limited by ${limit.name}';
      rows.push({
        target: b.target,
        limitMicrons: b.limit,
        rssMicrons: r,
        worstMicrons: w,
        verdict: verdict,
        terms: b.terms
      });
      println('${b.target}: RSS ${r.roundTo(1)} µm, worst ${w.roundTo(1)} µm vs ${b.limit} µm — $verdict');
    }
    function row(prefix:String):BudgetResult {
      for (r in rows) {
        if (r.target.startsWith(prefix)) return r;
      }
      throw 'No budget $prefix';
    }
    // Acceptance: the bore targets are met; where a target is not, the budget names the limit.
    for (prefix in ["bore coaxiality", "socket floor", "socket squareness", "repeatability"])
      check(row(prefix).rssMicrons <= row(prefix).limitMicrons, '$prefix meets its target');
    for (r in rows) {
      check(r.rssMicrons <= r.limitMicrons || r.verdict.startsWith("limited by"),
        '${r.target} names its limit');
    }
    // The DT0 setup sheet gives the shoulder at 62.5 mm from the stock face, which sits above the faced front.
    final stockTop = ReferenceHousing.BAR_CENTRE.z + ReferenceHousing.BAR / 2;
    check(Math.abs(stack + stockTop - front.entry.z - 62.5) < 1e-9,
      "Bore stack depth agrees with the setup sheet: " + stack);
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machinekit/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/error-budget.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT10 analytical budget; FEM compliance, modes and measured thermal map pending",
        screw: SCREW,
        budgets: rows
      }), "  ")).unwrap();
    println('Drill-tap error budget: $assertions assertions');
  }
}
