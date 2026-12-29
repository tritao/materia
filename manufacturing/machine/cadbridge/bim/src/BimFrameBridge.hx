package materia.cadbridge.bim;

import materia.bim.core.Building;
import materia.robot.spatial.FrameTransform3;
import materia.robot.spatial.FrameTree3;
import materia.spatial.LengthUnit;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * Registers a `materia.bim.core.Building`'s spatial hierarchy
 * (`:project -> :site -> building.id -> storey.id`) as `FrameTree3` edges,
 * named `"bim:" + id`. Project/site/building containers carry identity edges;
 * each storey gets a Z-only translation from its millimeter elevation
 * converted into RobotKit's meters.
 */
class BimFrameBridge {
  public static function frameName(id:String):String return "bim:" + id;

  public static function registerHierarchy(building:Building, tree:FrameTree3):Void {
    if (building == null || tree == null) throw "BIM frame bridge requires a building and a frame tree";
    tree.add(FrameTransform3(frameName(":project"), frameName(":site"), Transform3.identity()));
    tree.add(FrameTransform3(frameName(":site"), frameName(building.id), Transform3.identity()));
    for (storey in building.storeys) {
      final offset = Transform3.from(Vec3(0.0, 0.0, LengthUnit.mmToMetres(storey.elevation)), Quat.identity());
      tree.add(FrameTransform3(frameName(building.id), frameName(storey.id), offset));
    }
  }
}
