package app;

import cadkit.parametric.GeometricConnectors;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;

/**
	The two picks of a face mate (plan C4.5c): the viewport hands it each
	clicked face (a scene id and face index); after the second, on another
	part, it adds the mate to the session. A face whose feature cannot take
	the mate (a cylinder for a planar mate, say) is refused at once, so the
	user can pick again. `message` says what to do next or what went wrong.
*/
class MatePickTool {
  public final kind:AssemblyMateKind;
  public var message(default, null):String;
  /** The mate is added: the tool has nothing left to do. */
  public var finished(default, null):Bool = false;
  /** The id of the mate added, once `finished`. */
  public var mateId(default, null):Null<String> = null;
  final session:ProjectDocumentSession;
  var firstId:Null<String> = null;
  var firstFace:Int = -1;
  final projection:Null<app.RecipeProject.RecipeProjection>;
  var cylinder:Null<machinekit.authoring.CoaxialMate.CylinderPick>;

  public function new(session:ProjectDocumentSession, kind:AssemblyMateKind) {
    this.session = session;
    this.kind = kind;
    projection = kind == AssemblyMateKind.Coaxial ? session.mechanical?.current : null;
    message = projection == null
      ? 'Pick the first face for a $kind mate (Esc cancels)' : "Pick the parent cylinder (Esc cancels)";
  }

  /** Offers a clicked face (`sceneId` null or `faceIndex` < 0 for a click on nothing usable). */
  public function pick(sceneId:Null<String>, faceIndex:Int):Void {
    if (finished) return;
    if (projection != null) {
      final project = session.mechanical;
      if (project == null || project.current != projection || !session.canSaveAssembly()) {
        message = "Assembly changed. Restart the mate tool.";
        return;
      }
      try {
        if (sceneId == null) throw new Exception("Pick a cylindrical face");
        final picked = project.current.cylinder(sceneId, faceIndex);
        final parent = cylinder;
        if (parent == null) {
          cylinder = picked;
          message = "Pick a parallel cylinder on the linked part to move (Esc cancels)";
          return;
        }
        final source = project.current.source;
        switch project.apply(source, source.constrainCylinders(parent, picked)) {
          case Err(reason): message = reason;
          case Ok(_):
            mateId = project.current.source.coaxialMates().find(m -> m.child == picked.member
              && m.axis == picked.axis)?.id;
            session.scene.select(sceneId);
            session.placementError = null;
            finished = true;
            message = "Concentric mate added";
        }
      } catch (error:Exception) message = error.message;
      return;
    }
    if (sceneId == null || faceIndex < 0 || !sceneId.startsWith("project:")) {
      message = "Pick a face of an assembly part";
      return;
    }
    var feature = session.assemblyFaceFeature(sceneId, faceIndex);
    if (feature == null) {
      message = "That face offers nothing to mate; pick a flat or round face";
      return;
    }
    if (!GeometricConnectors.compatible(feature, kind)) {
      message = 'That face is a $feature; a $kind mate cannot use it';
      return;
    }
    var first = firstId;
    if (first == null) {
      firstId = sceneId;
      firstFace = faceIndex;
      message = 'Pick a face of another part for the $kind mate';
      return;
    }
    if (first == sceneId) {
      message = "Pick a face of another part";
      return;
    }
    try {
      mateId = session.addAssemblyFaceMate(kind, first, firstFace, sceneId, faceIndex);
      finished = true;
      var status = session.assemblyMateStatus();
      message = status == null ? "Mate added" : status;
    } catch (error:Exception) {
      message = "Could not add the mate: " + '$error';
    }
  }
}
