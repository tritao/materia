package cadkit.parametric;

import std.Observable;

/** Persistent typed edge between two document elements. */
class Relationship implements Observable {
  public final document:Document;
  public final id:RelationshipId;
  public final typeName:String;
  public private(set) var source:ElementReference;
  public private(set) var target:ElementReference;

  private var propertyValues:Map<String, TypedProperty>;

  public function new(document:Document,
      id:RelationshipId,
      typeName:String,
      source:ElementReference,
      target:ElementReference) {
    if (typeName == null
      || typeName.trim() == "") {
      throw new ParametricError("relationship type name must not be empty");
    }
    if (source == null || target == null) throw new ParametricError("relationship endpoints must not be null");
    this.document = document;
    this.id = id;
    this.typeName = typeName;
    this.source = source;
    this.target = target;
    propertyValues = new Map();
  }

  public function sourceElement():Element return document.resolveElement(source);

  public function targetElement():Element return document.resolveElement(target);

  /** Internal document history path. */
  public function restoreEndpoints(source:ElementReference, target:ElementReference):Void {
    this.source = source;
    this.target = target;
  }

  public function property(name:String):Null<TypedProperty> return propertyValues.get(name);

  public function properties():Array<TypedProperty> {
    var names = [for (name in propertyValues.keys()) name];
    std.Comparison.sort(names);
    return [for (name in names) propertyValues.get(name)];
  }

  /** Internal document history and codec path. */
  public function restoreProperty(name:String, value:Null<TypedProperty>):Void {
    var next = new Map<String, TypedProperty>();
    for (key => existing in propertyValues) {
      if (key != name) next.set(key, existing);
    }
    if (value != null) next.set(name, value);
    propertyValues = next;
  }

  public function setProperty(value:TypedProperty):Void document.setRelationshipProperty(this, value);

  public function removeProperty(name:String):Void document.removeRelationshipProperty(this, name);

  public function remove():Void document.removeRelationship(id);
}
