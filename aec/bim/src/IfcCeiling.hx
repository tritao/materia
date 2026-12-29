package materia.bim;

import materia.bim.IfcGeometry.IfcPlane;

/** A decomposed IfcCovering positioned relative to its building storey. */
struct IfcCeiling {
  public final storey:String;
  public final globalId:String;
  public final tag:String;
  public final label:String;
  public final placement:IfcPlane;
}
