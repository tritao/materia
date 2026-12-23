package bimkit;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;

enum IfcPartGeometry {
  Box(width:Float, depth:Float, height:Float);
  Sweep(outline:Array<Vector>, length:Float);
  Tessellation(vertices:Array<Vector>, triangles:Array<Int>);
}

enum IfcWallPartKind {
  Rivet(diameter:Float, grip:Float);
  AnchorBolt(diameter:Float, grip:Float);
  SuspensionRod(diameter:Float, grip:Float);
  Dowel(diameter:Float, grip:Float);
  Member;
  Stud;
  Panel;
  Insulation;
}

/** Optional IFC decomposition of a source wall. Placement is relative to that wall. */
struct IfcWallPart {
  public final globalId:String;
  public final source:String;
  public final label:String;
  public final role:String;
  public final kind:IfcWallPartKind;
  public final material:String;
  public final placement:Plane;
  public final geometry:IfcPartGeometry;
  public final profile:Null<String> = null;
  public final thickness:Null<Float> = null;
  public final length:Null<Float> = null;
  public final area:Null<Float> = null;
  public final volume:Null<Float> = null;
  /** Identical nonempty keys share one representation within an export. */
  public final geometryKey:String = "";
  public final mark:Null<String> = null;
  public final panel:String = "";
  public final trackAngle:Float = 0;
  public final headAngle:Float = 0;
}
