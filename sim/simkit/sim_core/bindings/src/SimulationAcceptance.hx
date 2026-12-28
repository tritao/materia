package nativekit.sim;

import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Guarded;
import std.thread.ThreadLocal;

/** Harness boundary for a declared acceptance case. `Model` means model/data only:
 * constructing a simulation is then an error. Mixed cases may explicitly retain
 * Test comparisons, but those observations never satisfy engineering minima. */
class SimulationAcceptance {
  @:threadScoped("per-thread state via ThreadLocal")
  static final current = ThreadLocal<SimulationAcceptance>();
  final minimum:Null<SimulationFidelity>;
  final diagnosticComparison:Bool;
  final observed = Guarded<Array<SimulationFidelity>>([]);

  static function getCurrent():Null<SimulationAcceptance> {
    return current.value;
  }

  static function setCurrent(value:Null<SimulationAcceptance>):Void {
    current.value = value;
  }

  function new(final name:String, requirement:SimulationRequirement, final parent:Null<SimulationAcceptance>) {
    if (requirement == null) throw "An explicit acceptance requirement is required";
    minimum = switch requirement {
      case Model: null;
      case AtLeast(level, _): level;
    };
    diagnosticComparison = switch requirement {
      case Model: false;
      case AtLeast(_, compare): compare;
    };
  }

  /** Capture the caller's boundary, restoring the worker's prior context even on failure.
   * The caller must await its work before completing the acceptance case. */
  public static function bindCurrentScope(body:() -> Void):() -> Void {
    final scope = getCurrent();
    return () -> {
      final previous = getCurrent();
      setCurrent(scope);
      defer setCurrent(previous);
      body();
    };
  }

  function record(actual:SimulationFidelity):Void {
    observed.withVoid(list -> if (!list.contains(actual)) list.push(actual));
  }

  function observations():Array<SimulationFidelity> {
    return observed.with(list -> list.copy());
  }

  public static function observe(actual:SimulationFidelity):Void {
    var scope = getCurrent();
    while (scope != null) {
      final required = scope.minimum;
      if (required == null) {
        throw 'Model-only check "${scope.name}" constructed a ${SimulationCheck.label(actual)} session';
      }
      if (!(actual == SimulationFidelity.Test && scope.diagnosticComparison)) {
        SimulationCheck(scope.name, required, actual);
      }
      scope.record(actual);
      scope = scope.parent;
    }
  }

  public static function run(name:String, requirement:SimulationRequirement, body:() -> Void):Void {
    final parent = getCurrent();
    final scope = SimulationAcceptance(name, requirement, parent);
    {
      setCurrent(scope);
      defer setCurrent(parent);
      body();
    }
    final minimum = scope.minimum;
    final observed = scope.observations();
    if (minimum != null) {
      var satisfied = false;
      for (actual in observed) {
        if (SimulationCheck.supports(actual, minimum)) satisfied = true;
      }
      if (!satisfied) throw 'Check "$name" produced no ${SimulationCheck.label(minimum)} evidence';
    }
    final payload = JsonValue.Object(JsonObject.of([
      JsonField("name", JsonValue.Text(name)),
      JsonField("minimum", JsonValue.Text(minimum == null ? "Model" : SimulationCheck.label(minimum))),
      JsonField("observed",
        JsonValue.List([for (actual in observed) JsonValue.Text(SimulationCheck.label(actual))]))
    ]));
    println("SIMULATION_ACCEPTANCE " + Json.print(payload));
  }
}
