package materia.machine.component;

import materia.material.ValueBasis;

/** Unverified catalogue-class layout part. Ratings and envelopes are assumptions,
 * never vendor data. Subclasses supply a saved recipe and meaningful interfaces. */
class AssumedCatalogComponent extends MachineComponent {
  final assumedInputs:ComponentValues;
  public final ratingsBasis:ValueBasis = Assumed;
  function new(id:String,
      label:String, material:String, parameters:Array<ComponentParameter>, ?inputs:ComponentValues) {
    final v = ComponentRecipeSupport.resolve(parameters, inputs);
    if (v.get("material") == null) v.setToken("material", material);
    super(ComponentRecipeSupport.designationFor(id, "assumed", v), "Assumed " + label, v.token("material"), false, v);
    assumedInputs = v.copy();
  }
  public function flag(name:String):Bool return assumedInputs.boolean(name);
  public function io():MachineIo return {inputs: [], outputs: [], analogOutputs: []};
  public function n(name:String):Float return parameterNumber(name);
  public function positive(names:Array<String>):Void {
    for (name in names) {
      if (!Math.isFinite(n(name))
        || n(name) <= 0) {
        throw designation + ": " + name + " must be finite and positive";
      }
    }
  }
  public function require(ok:Bool, message:String):Void {
    if (!ok) throw designation + ": " + message;
  }
  override public function engineeringMaturity():Null<ValueBasis> return ratingsBasis;
  override public function hasGeometry():Bool return true;
}
