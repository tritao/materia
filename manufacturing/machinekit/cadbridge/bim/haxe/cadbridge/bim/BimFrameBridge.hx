package cadbridge.bim;

import bimkit.BimDocument;
import bimkit.BimSchema;
import cadkit.parametric.ElementId;
import robotkit.spatial.FrameTransform3;
import robotkit.spatial.FrameTree3;
import spatialkit.LengthUnit;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/**
 * Registers a BimKit document's spatial aggregation hierarchy
 * (project -> site -> building -> storey, `bimkit.BimSchema.Aggregates`
 * edges) as `FrameTree3` edges, named `"bim:" + elementId.value`. Project/
 * site/building objects carry no geometry of their own (they are generic
 * classified CadKit objects, not features), so their edges are identity; a
 * storey with a base Level gets a Z-only translation from that level's
 * elevation, converted from BimKit's millimeters into RobotKit's meters.
 */
class BimFrameBridge {
  public static function frameName(elementId:ElementId):String return "bim:" + elementId.value;

  public static function registerHierarchy(bim:BimDocument, tree:FrameTree3):Void {
    if (bim == null || tree == null) throw "BIM frame bridge requires a document and a frame tree";
    for (relationship in bim.cad.allRelationships()) {
      if (relationship.typeName != BimSchema.Aggregates) continue;
      if (relationship.source.documentId.value != bim.cad.id.value
        || relationship.target.documentId.value != bim.cad.id.value) continue;
      var parentId = relationship.source.elementId;
      var childId = relationship.target.elementId;
      tree.add(new FrameTransform3(frameName(parentId), frameName(childId), storeyTransform(bim, childId)));
    }
  }

  static function storeyTransform(bim:BimDocument, elementId:ElementId):Transform3 {
    var element = bim.cad.element(elementId);
    var classification = element.property("bim.class");
    if (classification == null || classification.value != BimSchema.Storey) return Transform3.identity();
    var base = bim.storeyBaseLevel(elementId);
    if (base == null) return Transform3.identity();
    var elevationMm = bim.cad.levelElevation(base);
    return Transform3.from(new Vec3(0.0, 0.0, LengthUnit.mmToMetres(elevationMm)), Quat.identity());
  }
}
