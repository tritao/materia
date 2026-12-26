package cadbridge.bim;

import bimkit.core.Building;
import robotkit.spatial.FrameTransform3;
import robotkit.spatial.FrameTree3;
import spatialkit.LengthUnit;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/**
 * Registers a `bimkit.core.Building`'s spatial hierarchy
 * (`:project -> :site -> building.id -> storey.id`) as `FrameTree3` edges,
 * named `"bim:" + id`. Project/site/building containers carry identity edges;
 * each storey gets a Z-only translation from its millimeter elevation
 * converted into RobotKit's meters.
 */
class BimFrameBridge {
  public static function frameName(id:String):String return "bim:" + id;

  public static function registerHierarchy(building:Building, tree:FrameTree3):Void {
    if (building == null || tree == null) throw "BIM frame bridge requires a building and a frame tree";
    tree.add(new FrameTransform3(frameName(":project"), frameName(":site"), Transform3.identity()));
    tree.add(new FrameTransform3(frameName(":site"), frameName(building.id), Transform3.identity()));
    for (storey in building.storeys) {
      final offset = Transform3.from(new Vec3(0.0, 0.0, LengthUnit.mmToMetres(storey.elevation)), Quat.identity());
      tree.add(new FrameTransform3(frameName(building.id), frameName(storey.id), offset));
    }
  }
}
