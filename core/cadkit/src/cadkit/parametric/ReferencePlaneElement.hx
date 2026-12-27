package cadkit.parametric;

import cadkit.modeling.Plane;

class ReferencePlaneElement extends Element {
  public private(set) var plane:Plane;
  public function new(document:Document, id:ElementId, name:String, plane:Plane) {
    super(document, id, name, ElementKind.ReferencePlane);
    this.plane = plane;
  }
  public function setPlane(value:Plane):Void document.setReferencePlane(this, value);
  public function restorePlane(value:Plane):Void {
    plane = value;
    document.datumChanged(this);
  }
}
