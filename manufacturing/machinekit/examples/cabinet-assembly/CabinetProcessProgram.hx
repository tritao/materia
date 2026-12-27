typedef CabinetProcessValue = {id:String, value:Float};
typedef CabinetProcessSample = {
  unit:String, source:String, clock:String, operation:String, generation:Int, startedAt:Float, seconds:Float,
  values:Array<CabinetProcessValue>
};
typedef CabinetProcessLimit = {id:String, minimum:Float, maximum:Float, nominal:Float};
typedef CabinetProcessEvaluation = {seconds:Float, failed:Array<String>};

/** Explicit reference process recipe. Electrical limits and durations are
 * illustrative concept inputs, not supplier specifications or energized
 * simulation. A producer supplies identified numerical test outcomes.
 */
class CabinetProcessProgram {
  final product:CabinetProduct;
  public final source:String;
  public final unit:String;
  public function new(product:CabinetProduct, unit:String, source:String = "cabinet-reference-process") {
    if (product == null || unit == null || (unit).trim() == "" || source == null
      || source == "") {
      throw "Process program needs a product and identified result source";
    }
    this.product = product;
    this.unit = unit;
    this.source = source;
  }
  public function seconds(operation:String):Float return switch operation {
    case "inspect-backplate", "inspect-cabinet": 2;
    case "test-backplate", "accept-product": 10;
    case "release-fixture": 0.5;
    case _: throw "Unknown cabinet process operation";
  };
  public function limits(operation:String):Array<CabinetProcessLimit> {
    seconds(operation);
    if (operation == "release-fixture") return [{id: "clamps-clear", minimum: 1, maximum: 1, nominal: 1}];
    if (operation == "inspect-backplate" || operation == "inspect-cabinet")
      return [{id: "visual-check", minimum: 1, maximum: 1, nominal: 1}];
    var result:Array<CabinetProcessLimit> = [
      {id: "bus-voltage", minimum: 22.8, maximum: 25.2, nominal: 24},
      {id: "isolation-ohm", minimum: 1000000, maximum: 1000000000000.0, nominal: 10000000}
    ];
    for (c in product.connections) result.push({id: "continuity/" + c.id, minimum: 0, maximum: 0.5, nominal: 0.1});
    for (id in ["controller", "drive-x", "drive-y", "drive-z"])
      result.push({id: "response/" + id, minimum: 1, maximum: 1, nominal: 1});
    return result;
  }
  public function reference(operation:String, now:Float, generation:Int):CabinetProcessSample
    return {
      unit: unit,
      source: source,
      clock: "cabinet-planning",
      operation: operation,
      generation: generation,
      startedAt: now,
      seconds: seconds(operation),
      values: [for (limit in limits(operation)) {id: limit.id, value: limit.nominal}]
    };
  /** Malformed/stale inputs refuse without consuming time. Well-formed failing
   * measurements consume their modeled test duration and leave acceptance open.
   */
  public function evaluate(operation:String, sample:CabinetProcessSample, now:Float,
      generation:Int):CabinetProcessEvaluation {
    var policy = limits(operation);
    if (generation < 0 || sample == null || sample.unit != unit || sample.source != source
      || sample.clock != "cabinet-planning" || sample.operation != operation || sample.generation != generation
      || !Math.isFinite(now) || now < 0 || !Math.isFinite(sample.startedAt) || Math.abs(sample.startedAt - now) > 1e-9
      || !Math.isFinite(sample.seconds) || sample.seconds < seconds(operation) || sample.seconds > 120
      || sample.values == null || sample.values.length != policy.length) {
      throw "Process result has wrong identity, generation, clock, start or duration/check count";
    }
    var values:Map<String, Float> = [], failed:Array<String> = [];
    for (value in sample.values) {
      if (value == null || values.exists(value.id)
        || [for (limit in policy) if (limit.id == value.id) limit].length != 1) {
        throw "Process result needs distinct identified recipe channels";
      }
      values.set(value.id, value.value);
    }
    for (limit in policy) {
      var value = values.get(limit.id);
      if (value == null || !Math.isFinite(value) || value < limit.minimum
        || value > limit.maximum) {
        failed.push(limit.id);
      }
    }
    return {seconds: sample.seconds, failed: failed};
  }
}
