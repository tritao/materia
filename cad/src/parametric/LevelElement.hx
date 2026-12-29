package materia.cad.parametric;

class LevelElement extends Element {
  public private(set) var relativeTo:Null<ElementReference>;

  public function new(document:Document,
      id:ElementId,
      name:String,
      public private(set) var elevation:Float,
      public private(set) var offset:Float = 0,
      ?relativeTo:ElementReference) {
    super(document, id, name, ElementKind.Level);
    if (!Math.isFinite(elevation)
      || !Math.isFinite(offset)) {
      throw ParametricError("level elevations must be finite");
    }
    this.relativeTo = relativeTo;
  }
  public function setElevation(value:Float, unit:String = "mm"):Void document.setLevelElevation(this,
    UnitConversion.toCanonical(value, "length", unit));
  public function restoreElevation(value:Float):Void {
    elevation = value;
    document.datumChanged(this);
  }
}
