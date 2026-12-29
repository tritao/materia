package materia.sim.blueprint.ui;

import materia.cad.ui.SectionPlaneTool.SectionAnchor;
import materia.cad.ui.SectionPlaneTool.SectionFaceSource;
import materia.spatial.Vec3;

/** Flat faces of assembly occurrences, for dropping the section plane on. */
class BlueprintSectionFaces implements SectionFaceSource {
  public function new(final session:BlueprintAssemblySession) {}

  public function sectionFace(objectId:String, faceIndex:Int):Null<SectionAnchor> {
    final id = BlueprintScene.targetId(session, objectId);
    if (id == null) return null;
    return switch session.mateTool.pickBrepFace(id, faceIndex) {
      case Ok(face) if (face.surfaceKind == Plane):
        SectionAnchor(pointM: Vec3(face.origin[0], face.origin[1], face.origin[2]),
          normal: Vec3(face.axisZ[0], face.axisZ[1], face.axisZ[2]));
      default: null;
    };
  }
}
