package materia.machine.motion;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;
import materia.material.ValueBasis;
import std.collections.ReadonlyArray;

/** A stated error bound, not an injected waveform. Units and interpretation travel with it.
    Runout bounds are TIR; eccentricity and cogging are amplitudes. */
class PrecisionError {
  public function new(public final quantity:String, public final bound:Float, public final unit:String,
      public final basis:ValueBasis) {
    if (quantity == "" || !Math.isFinite(bound) || bound < 0) throw "invalid precision error";
  }
}

/** Typed component facet, persisted through each component's recipe inputs. */
class PrecisionErrors implements ComponentFacet {
  final entries:Array<PrecisionError>;
  public function new(entries:Array<PrecisionError>) this.entries = entries.copy();
  public function all():ReadonlyArray<PrecisionError> return entries;
  public function check(component:MachineComponent):Void {
    final seen:Map<String, Bool> = [];
    for (e in entries) {
      if (seen.exists(e.quantity)) throw "duplicate precision error";
      seen.set(e.quantity, true);
    }
  }
  public function describe():String return [for (e in entries) '${e.quantity} <= ${e.bound} ${e.unit} (${e.basis})']
    .join(", ");
  public static function fromValues(values:materia.machine.component.ComponentValues,
      errors:Array<{name:String,
    unit:String}>):PrecisionErrors return PrecisionErrors([for (e in errors) PrecisionError(e.name,
    values.number(e.name),
    e.unit,
    materia.machine.component.EngineeringMetadata.basis(values.token("errorsBasis")))]);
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
    final result:Array<{part:String, error:PrecisionError}> = [];
    for (m in assembly.components()) {
      final f = of(m.component);
      if (f != null) {
        for (e in f.all()) result.push({part: m.id, error: e});
      }
    }
    result.sort((a, b) -> {
      final order = std.Comparison.compare(a.part, b.part);
      return order == 0 ? std.Comparison.compare(a.error.quantity, b.error.quantity) : order;
    });
    return result;
  }
}
