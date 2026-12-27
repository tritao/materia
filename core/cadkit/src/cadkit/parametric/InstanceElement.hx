package cadkit.parametric;

import cadkit.parametric.DefinitionInput;
import std.json.JsonValue;

class InstanceElement extends Element {
  public private(set) var definitionId:DefinitionId;

  private var overrides:Map<String, JsonValue>;

  public function new(document:Document, id:ElementId, name:String, definitionId:DefinitionId) {
    super(document, id, name, ElementKind.Instance);
    this.definitionId = definitionId;
    overrides = new Map();
  }

  public function overrideValue(name:String):Null<Float> {
    var input = document.definition(definitionId).input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    var value = overrides.get(name);
    return value?.asNumber();
  }

  public function typedOverrideValue(name:String):Null<DefinitionValue> {
    var value = overrides.get(name);
    return value == null ? null : DefinitionValue.fromJson(value);
  }

  public function overrideNames():Array<String> {
    var result = [];
    for (name in overrides.keys()) result.push(name);
    std.Comparison.sort(result);
    return result;
  }

  public function resolved(name:String):Float {
    var input = document.definition(definitionId).input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    return resolvedValue(name).toFloat();
  }

  public function resolvedValue(name:String):DefinitionValue {
    var value = overrides.get(name);
    return value == null ? document.definition(definitionId).input(name).defaultValue : DefinitionValue.fromJson(value);
  }

  public function resolvedBoolean(name:String):Bool {
    if (document.definition(definitionId).input(name).kind
      != TypedProperty.TypeBoolean) {
      throw new ParametricError("definition input is not boolean: " + name);
    }
    return resolvedValue(name).toBool();
  }

  public function resolvedInteger(name:String):Int {
    if (document.definition(definitionId).input(name).kind
      != TypedProperty.TypeInteger) {
      throw new ParametricError("definition input is not integer: " + name);
    }
    return resolvedValue(name).toInt();
  }

  public function resolvedToken(name:String):String {
    if (document.definition(definitionId).input(name).kind
      != TypedProperty.TypeToken) {
      throw new ParametricError("definition input is not a token: " + name);
    }
    return resolvedValue(name).toText();
  }

  public function setOverride(name:String, value:Float, ?unit:String):Void document.setInstanceOverride(this,
    name,
    value,
    unit);

  public function setTypedOverride(name:String,
      value:DefinitionValue):Void document.setInstanceOverrideTyped(this, name, value);

  public function connector(name:String):Placement return document.worldPlacement(this)
    .compose(DefinitionEvaluatorRegistry.connector(document.definition(definitionId),
    this,
    name));

  public function connectorNames():Array<String> return DefinitionEvaluatorRegistry.connectorNames(document.definition(definitionId),
    this);

  /** Give this instance its own editable definition while preserving its identity and placement. */
  public function makeUnique(?definitionName:String):Definition return document.makeInstanceUnique(this,
    definitionName);

  public function removeOverride(name:String):Void document.removeInstanceOverride(this, name);

  public function restoreOverride(name:String, value:Null<DefinitionValue>):Void {
    var next = new Map<String, JsonValue>();
    for (key => existing in overrides) {
      if (key != name) next.set(key, existing);
    }
    if (value != null) next.set(name, DocumentCodec.toJsonValue(value));
    overrides = next;
  }

  public function restoreDefinitionId(value:DefinitionId):Void {
    definitionId = value;
  }
}
