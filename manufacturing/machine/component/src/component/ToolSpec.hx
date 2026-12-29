package materia.machine.component;

import std.collections.ReadonlyArray;

/** Editable, typed inputs for a named cutting tool produced by a component. */
class ToolSpec {
  final inputs:Array<ComponentParameter>;

  public function new(public final name:String, inputs:Array<ComponentParameter>) {
    if (name == null || name == "" || inputs == null) throw "Incomplete tool specification";
    this.inputs = inputs.copy();
    final seen:Map<String, Bool> = [];
    for (input in inputs) {
      if (seen.exists(input.name)) throw 'Duplicate tool input "${input.name}" for "$name"';
      seen.set(input.name, true);
    }
  }

  public function parameters():ReadonlyArray<ComponentParameter> return inputs;

  public function defaults():ComponentValues {
    final result = ComponentValues();
    for (input in inputs) result.set(input.name, input.defaultValue);
    return result;
  }

  public function resolve(?overrides:ComponentValues):ComponentValues {
    final result = defaults();
    if (overrides == null) return result;
    for (name in overrides.names()) {
      var input:Null<ComponentParameter> = null;
      for (candidate in inputs) {
        if (candidate.name == name) input = candidate;
      }
      if (input == null) throw 'Unknown input "$name" for tool "$this.name"';
      final value = overrides.get(name);
      if (value == null) throw 'Missing input "$name" for tool "${this.name}"';
      input.validate(value);
      result.set(name, value);
    }
    return result;
  }

  public static function inputName(toolName:String,
      parameterName:String):String return 'tool_${toolName}_$parameterName';
}
