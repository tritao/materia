/** Pure process-recipe checks; no CAD scene, robot motion or physics needed. */
class CabinetProcessTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:() -> Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Malformed process input must refuse");
  }
  public static function main():Void {
    final product = CabinetProduct();
    final program = CabinetProcessProgram(product, "reference-policy-unit");
    for (op in ["inspect-backplate", "test-backplate", "release-fixture", "inspect-cabinet", "accept-product"]) {
      final nominal = program.reference(op, 40, 2);
      var result = program.evaluate(op, nominal, 40, 2);
      check(result.failed.length == 0 && result.seconds == program.seconds(op),
        "Every process stage needs a nominal clocked result");
      for (limit in program.limits(op)) {
        for (boundary in [limit.minimum, limit.maximum]) {
          final base = program.reference(op, 40, 2);
          final input:CabinetProcessProgram.CabinetProcessSample = {
            unit: base.unit,
            source: base.source,
            clock: base.clock,
            operation: base.operation,
            generation: base.generation,
            startedAt: base.startedAt,
            seconds: base.seconds,
            values: [for (value in base.values) value.id == limit.id ? {id: value.id, value: boundary} : value]
          };
          check(program.evaluate(op, input, 40, 2).failed.length == 0,
            "Inclusive reference limit must pass: " + limit.id);
        }
        final base = program.reference(op, 40, 2);
        var input:CabinetProcessProgram.CabinetProcessSample = {
          unit: base.unit,
          source: base.source,
          clock: base.clock,
          operation: base.operation,
          generation: base.generation,
          startedAt: base.startedAt,
          seconds: base.seconds,
          values: [for (value in base.values) value.id == limit.id ? {id: value.id, value: limit.maximum + 1} : value]
        };
        result = program.evaluate(op, input, 40, 2);
        check(result.failed.length == 1 && result.failed[0] == limit.id && result.seconds == input.seconds,
          "Out-of-window measurement must report its named failure and test duration");
        input = {
          unit: base.unit,
          source: base.source,
          clock: base.clock,
          operation: base.operation,
          generation: base.generation,
          startedAt: base.startedAt,
          seconds: base.seconds,
          values: [for (value in base.values) value.id == limit.id ? {id: value.id, value: limit.minimum - 1} : value]
        };
        check(program.evaluate(op, input, 40, 2).failed.length == 1, "Below-window measurements must fail acceptance");
        input = {
          unit: base.unit,
          source: base.source,
          clock: base.clock,
          operation: base.operation,
          generation: base.generation,
          startedAt: base.startedAt,
          seconds: base.seconds,
          values: [for (value in base.values) value.id == limit.id ? {id: value.id, value: Math.NaN} : value]
        };
        check(program.evaluate(op, input, 40, 2).failed.length == 1, "Nonfinite measurements must fail acceptance");
      }
      for (fault in [
        "unit",
        "source",
        "clock",
        "operation",
        "generation",
        "stale",
        "future",
        "duration",
        "short",
        "missing",
        "duplicate",
        "unknown"
      ]) {
        final base = program.reference(op, 40, 2);
        final values = base.values.copy();
        var unit = base.unit;
        var source = base.source;
        var clock = base.clock;
        var operation = base.operation;
        var generation = base.generation;
        var startedAt = base.startedAt;
        var seconds = base.seconds;
        switch fault {
          case "unit": unit = "other-unit";
          case "source": source = "unbound-source";
          case "clock": clock = "native-clock";
          case "operation": operation = "other-operation";
          case "generation": generation = 1;
          case "stale": startedAt = 39;
          case "future": startedAt = 41;
          case "duration": seconds = Math.NaN;
          case "short": seconds = 0;
          case "missing": values.pop();
          case "duplicate": if (values.length > 1) values[1] = {id: values[0].id, value: values[1].value};
            else values.push(values[0]);
          case "unknown": values[0] = {id: "unbound-channel", value: values[0].value};
          case _: throw "Unknown test fault";
        }
        final input:CabinetProcessProgram.CabinetProcessSample = {
          unit: unit,
          source: source,
          clock: clock,
          operation: operation,
          generation: generation,
          startedAt: startedAt,
          seconds: seconds,
          values: values
        };
        refuses(() -> program.evaluate(op, input, 40, 2));
      }
    }
    final channels = program.limits("test-backplate");
    check(channels.length == 14 && channels.count(c -> (c.id).startsWith("continuity/")) == 8,
      "Electrical recipe must test all eight connections, isolation, bus voltage and four responses");
    refuses(() -> program.limits("unknown-operation"));
    println("Cabinet process recipe: nominal stages, inclusive limits, every named measurement fault and identity/clock/generation/completeness refusals passed.");
  }
}
