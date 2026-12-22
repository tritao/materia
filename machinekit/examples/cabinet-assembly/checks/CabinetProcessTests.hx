/** Pure process-recipe checks; no CAD scene, robot motion or physics needed. */
class CabinetProcessTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(action:Void->Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "Malformed process input must refuse");
  }
  public static function main():Void {
    var product = new CabinetProduct(), program = new CabinetProcessProgram(product, "reference-policy-unit");
    for (op in ["inspect-backplate", "test-backplate", "release-fixture", "inspect-cabinet", "accept-product"]) {
      var nominal = program.reference(op, 40, 2), result = program.evaluate(op, nominal, 40, 2);
      check(result.failed.length == 0 && result.seconds == program.seconds(op),
        "Every process stage needs a nominal clocked result");
      for (limit in program.limits(op)) {
        for (boundary in [limit.minimum, limit.maximum]) {
          var input = program.reference(op, 40, 2);
          for (value in input.values) if (value.id == limit.id) value.value = boundary;
          check(program.evaluate(op, input, 40, 2).failed.length == 0,
            "Inclusive reference limit must pass: " + limit.id);
        }
        var input = program.reference(op, 40, 2);
        for (value in input.values) if (value.id == limit.id) value.value = limit.maximum + 1;
        result = program.evaluate(op, input, 40, 2);
        check(result.failed.length == 1 && result.failed[0] == limit.id && result.seconds == input.seconds,
          "Out-of-window measurement must report its named failure and test duration");
        for (value in input.values) if (value.id == limit.id) value.value = limit.minimum - 1;
        check(program.evaluate(op, input, 40, 2).failed.length == 1, "Below-window measurements must fail acceptance");
        for (value in input.values) if (value.id == limit.id) value.value = Math.NaN;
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
        var input = program.reference(op, 40, 2);
        switch fault {
          case "unit": input.unit = "other-unit";
          case "source": input.source = "unbound-source";
          case "clock": input.clock = "native-clock";
          case "operation": input.operation = "other-operation";
          case "generation": input.generation = 1;
          case "stale": input.startedAt = 39;
          case "future": input.startedAt = 41;
          case "duration": input.seconds = Math.NaN;
          case "short": input.seconds = 0;
          case "missing": input.values.pop();
          case "duplicate": if (input.values.length > 1) input.values[1].id = input.values[0].id;
            else input.values.push(input.values[0]);
          case "unknown": input.values[0].id = "unbound-channel";
          case _: throw "Unknown test fault";
        }
        refuses(() -> program.evaluate(op, input, 40, 2));
      }
    }
    var channels = program.limits("test-backplate");
    check(channels.length == 14 && channels.filter(c -> (c.id).startsWith("continuity/")).length == 8,
      "Electrical recipe must test all eight connections, isolation, bus voltage and four responses");
    refuses(() -> program.limits("unknown-operation"));
    println("Cabinet process recipe: nominal stages, inclusive limits, every named measurement fault and identity/clock/generation/completeness refusals passed.");
  }
}
