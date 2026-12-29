package materia.cad.parametric;

import materia.cad.modeling.Plane;

class ReferencePlaneElement extends Element {
  public function new(document:Document, id:ElementId, name:String, public private(set) var plane:Plane) {
    super(document, id, name, ElementKind.ReferencePlane);
  }
  public function setPlane(value:Plane):Void document.setReferencePlane(this, value);
  public function restorePlane(value:Plane):Void {
    plane = value;
    document.datumChanged(this);
  }
}
