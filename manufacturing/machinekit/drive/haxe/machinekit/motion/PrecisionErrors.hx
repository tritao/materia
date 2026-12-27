package machinekit.motion;

import machinekit.component.ComponentFacet;
import machinekit.component.MachineComponent;
import materialkit.ValueBasis;
import std.collections.ReadonlyArray;

/** A stated error bound, not an injected waveform. Units and interpretation travel with it.
    Runout bounds are TIR; eccentricity and cogging are amplitudes. */
class PrecisionError {
  public final quantity:String;
  public final bound:Float;
  public final unit:String;
  public final basis:ValueBasis;
  public function new(quantity:String, bound:Float, unit:String, basis:ValueBasis) {
    if (quantity == "" || !Math.isFinite(bound) || bound < 0) throw "invalid precision error";
    this.quantity = quantity;
    this.bound = bound;
    this.unit = unit;
    this.basis = basis;
  }
}

/** Typed component facet, persisted through each component's recipe inputs. */
class PrecisionErrors implements ComponentFacet {
  final entries:Array<PrecisionError>;
  public function new(entries:Array<PrecisionError>) this.entries = entries.copy();
  public function all():ReadonlyArray<PrecisionError> return entries;
  public function check(component:MachineComponent):Void {
    var seen:Map<String, Bool> = [];
    for (e in entries) {
      if (seen.exists(e.quantity)) throw "duplicate precision error";
      seen.set(e.quantity, true);
    }
  }
  public function describe():String return [for (e in entries) '${e.quantity} <= ${e.bound} ${e.unit} (${e.basis})']
    .join(", ");
  public static function fromValues(values:machinekit.component.ComponentValues,
      errors:Array<{name:String,
    unit:String}>):PrecisionErrors return new PrecisionErrors([for (e in errors) new PrecisionError(e.name,
    values.number(e.name),
    e.unit,
    machinekit.component.EngineeringMetadata.basis(values.token("errorsBasis")))]);
  public static function of(component:MachineComponent):Null<PrecisionErrors> {
    for (f in component.facets()) {
      if (f is PrecisionErrors) return f;
    }
    return null;
  }
  /** Path-qualified readout, including nested assemblies, without recentering or applying errors. */
  public static function inAssembly(assembly:{function components():Array<{
    var id:String;
    var component:MachineComponent;
  }>;
  }):Array<{part:String, error:PrecisionError}> {
    var result:Array<{part:String, error:PrecisionError}> = [];
    for (m in assembly.components()) {
      var f = of(m.component);
      if (f != null) {
        for (e in f.all()) result.push({part: m.id, error: e});
      }
    }
    result.sort((a, b) -> {
      var order = std.Comparison.compare(a.part, b.part);
      return order == 0 ? std.Comparison.compare(a.error.quantity, b.error.quantity) : order;
    });
    return result;
  }
}
