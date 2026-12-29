package materia.cad.parametric;

import std.Observable;

import materia.cad.Shape;
import materia.cad.parametric.Document;

/** Persistent identity and metadata for one independently addressable document output. */
class Element implements Observable {
  public private(set) var output:Null<Feature>;
  public private(set) var localPlacement:Placement;
  public private(set) var placementParent:Null<ElementReference>;
  public private(set) var placementDerived:Bool;

  private var propertyValues:Map<String, TypedProperty>;
  private var committedOutput:Null<Feature>;
  private var directShape:Null<Shape>;
  private var placedShape:Null<Shape>;

  public function new(public final document:Document, public final id:ElementId, public private(set) var name:String,
      public final kind:String, ?output:Feature) {
    this.output = output;
    committedOutput = output;
    localPlacement = Placement.identity();
    placementParent = null;
    placementDerived = false;
    propertyValues = Map();
    placedShape = null;
    directShape = null;
  }

  @:borrowed public function shape():Shape {
    var result:Null<Shape> = directShape;
    if (result == null && committedOutput != null) result = committedOutput.currentShape();
    if (result == null) throw ParametricError("element has no committed geometry: " + id.value);
    final world = document.worldPlacement(this);
    if (world.isIdentity()) return result;
    if (placedShape == null) placedShape = world.location.apply(result);
    return placedShape;
  }

  public function restoreName(value:String):Void {
    if (name == value) return;
    name = value;
  }

  public function property(name:String):Null<TypedProperty> return propertyValues.get(name);

  public function properties():Array<TypedProperty> {
    final names = [for (name in propertyValues.keys()) name];
    std.Comparison.sort(names);
    return [for (name in names) propertyValues.get(name)];
  }

  /** Internal document history and codec path. */
  public function restoreProperty(name:String, value:Null<TypedProperty>):Void {
    final next = Map<String, TypedProperty>();
    for (key => existing in propertyValues) {
      if (key != name) next.set(key, existing);
    }
    if (value != null) next.set(name, value);
    propertyValues = next;
  }

  public function setProperty(value:TypedProperty):Void document.setElementProperty(this, value);

  public function removeProperty(name:String):Void document.removeElementProperty(this, name);

  public function restoreOutput(value:Feature):Void {
    output = value;
    clearPlacedShape();
  }

  @:borrowed public function cachedPlacedShape():Null<Shape> return placedShape;

  /** Publish the authored output pointer; the document retires the old placement cache afterward. */
  public function commitOutput():Void {
    committedOutput = output;
    placedShape = null;
  }

  public function restorePlacement(value:Placement, parent:Null<ElementReference>):Void {
    localPlacement = value;
    placementParent = parent;
    clearPlacedShape();
  }

  /** Generic authority marker used by adapters that derive placement from other authored data. */
  public function restorePlacementDerived(value:Bool):Void placementDerived = value;

  public function clearPlacedShape():Void {
    if (placedShape != null) {
      placedShape.close();
      placedShape = null;
    }
  }

  public function restoreDirectShape(value:Null<Shape>):Void {
    directShape = value;
    clearPlacedShape();
  }

  public function rename(value:String):Void document.renameElement(this, value);

  public function setOutput(value:Feature):Void document.setElementOutput(this, value);

  public function setPlacement(value:Placement):Void document.setElementPlacement(this, value);

  public function reparent(parent:Null<ElementReference>, preserveWorld:Bool):Void document.reparentElement(this,
    parent,
    preserveWorld);
}
