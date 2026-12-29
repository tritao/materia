package materia.bim.ifc;

import materia.bim.IfcCeiling;
import materia.bim.IfcExporter;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcPartGeometry;
import materia.bim.core.Building;
import materia.cad.modeling.Part;
import materia.framing.geometry.SolidInterference;

/** Parts and shared solids gathered during one export, before `IfcExporter` writes them. */
internal class BuildingIfcContext {
  public final ceilings:Map<String, IfcCeiling> = [];
  public final parts:Map<String, Array<IfcWallPart>> = [];
  public final machined:Map<String, {geometry:IfcPartGeometry, volume:Float}> = [];
  // Keep the original OCCT solids only while checking roof interfaces.
  public final stockByKey:Map<String, Part> = [];
  public final joints:Map<String, SolidInterference> = [];

  public function new(public final building:Building) {}

  /** Stable GUID of a part, from a key that is unique within the building. */
  public function guid(key:String):String return IfcExporter.guidFor('archkit:${building.id}:$key');

  /** Parts gathered for a host so far, or a new list that the caller must store in `parts`. */
  public function children(host:String):Array<IfcWallPart> return parts.get(host) ?? [];

  public function release():Void {
    for (joint in joints) joint.close();
    for (stock in stockByKey) stock.close();
    joints.clear();
    stockByKey.clear();
  }
}
