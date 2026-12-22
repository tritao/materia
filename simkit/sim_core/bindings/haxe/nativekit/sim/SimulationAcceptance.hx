package nativekit.sim;

import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Mutex;
#if !wasm
import std.thread.ThreadLocal;
#end

/** Harness boundary for a declared acceptance case. `Model` means model/data only:
 * constructing a simulation is then an error. Mixed cases may explicitly retain
 * Test comparisons, but those observations never satisfy engineering minima. */
class SimulationAcceptance {
  #if wasm
  static var currentValue:Null<SimulationAcceptance> = null;
  #else
  static final current = new ThreadLocal<SimulationAcceptance>();
  #end
  final parent:Null<SimulationAcceptance>;
  final name:String;
  final minimum:Null<SimulationFidelity>;
  final diagnosticComparison:Bool;
  final observed:Array<SimulationFidelity> = [];
  final observationsLock = new Mutex();

  static function getCurrent():Null<SimulationAcceptance> {
    #if wasm
    return currentValue;
    #else
    return current.value;
    #end
  }

  static function setCurrent(value:Null<SimulationAcceptance>):Void {
    #if wasm
    currentValue = value;
    #else
    current.value = value;
    #end
  }

  function new(name:String, requirement:SimulationRequirement, parent:Null<SimulationAcceptance>) {
    this.parent = parent;
    if (requirement == null) throw "An explicit acceptance requirement is required";
    this.name = name;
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
  public static function bindCurrentScope(body:Void->Void):Void->Void {
    var scope = getCurrent();
    return () -> {
      var previous = getCurrent();
      setCurrent(scope);
      try body() catch (error:Exception) {
        setCurrent(previous);
        throw error;
      }
      setCurrent(previous);
    };
  }

  function record(actual:SimulationFidelity):Void {
    observationsLock.acquire();
    if (observed.indexOf(actual) < 0) observed.push(actual);
    observationsLock.release();
  }

  function observations():Array<SimulationFidelity> {
    observationsLock.acquire();
    var result = observed.copy();
    observationsLock.release();
    return result;
  }

  public static function observe(actual:SimulationFidelity):Void {
    var scope = getCurrent();
    while (scope != null) {
      var required = scope.minimum;
      if (required == null) {
        throw 'Model-only check "${scope.name}" constructed a ${SimulationCheck.label(actual)} session';
      }
      if (!(actual == SimulationFidelity.Test && scope.diagnosticComparison)) {
        new SimulationCheck(scope.name, required, actual);
      }
      scope.record(actual);
      scope = scope.parent;
    }
  }

  public static function run(name:String, requirement:SimulationRequirement, body:Void->Void):Void {
    var parent = getCurrent();
    var scope = new SimulationAcceptance(name, requirement, parent);
    setCurrent(scope);
    try body() catch (error:Exception) {
      setCurrent(parent);
      throw error;
    }
    setCurrent(parent);
    var minimum = scope.minimum;
    var observed = scope.observations();
    if (minimum != null) {
      var satisfied = false;
      for (actual in observed) if (SimulationCheck.supports(actual, minimum)) satisfied = true;
      if (!satisfied) throw 'Check "$name" produced no ${SimulationCheck.label(minimum)} evidence';
    }
    var payload = JsonValue.Object(JsonObject.of([
      new JsonField("name", JsonValue.Text(name)),
      new JsonField("minimum", JsonValue.Text(minimum == null ? "Model" : SimulationCheck.label(minimum))),
      new JsonField("observed",
        JsonValue.List([for (actual in observed) JsonValue.Text(SimulationCheck.label(actual))]))
    ]));
    println("SIMULATION_ACCEPTANCE " + Json.print(payload));
  }
}
