package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.FaceMate;
import machinekit.authoring.FaceMate.FaceMateEdit;
import machinekit.authoring.OuterFaces;

/** Two compatible cylinder picks on distinct occurrences, or face-mate reparenting in a linked recipe assembly. */
class MatePickTool {
  public private(set) var message:String;
  public private(set) var finished:Bool = false;
  public private(set) var mateId:Null<String> = null;
  /** The face mate whose parent this tool is replacing, or null when it adds a mate. */
  public private(set) var reparenting:Null<FaceMate> = null;
  var reparentLive:Null<() -> Bool>;
  final unchanged:() -> Bool;
  var first:Null<CylinderPick>;
  var pending:Null<{draft:PartInsertion, child:CylinderPick}>;

  public static function forInsertion(session:RecipeSessionSurface, draft:PartInsertion,
      child:CylinderPick):MatePickTool {
    return MatePickTool(session) {
      pending = {draft: draft, child: child},
      message = "Pick a cylinder on an existing part (Esc cancels pick)"
    };
  }

  /** Picks a new parent for an existing face mate. The child, axis, side and gap stay as they are. */
  public static function forFaceParent(session:RecipeSessionSurface, project:RecipeProject, mate:FaceMate,
      blocked:() -> Bool):MatePickTool {
    final tool = MatePickTool(session);
    final view = project.current;
    tool.reparenting = mate;
    tool.reparentLive = () -> !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && session.recipeScene.selectedId == RecipeScene.objectId(mate.child);
    final side = mate.sign > 0 ? "maximum" : "minimum";
    tool.message = 'Pick the $side ${mate.axis.toUpperCase()} face of the new parent (Esc cancels)';
    return tool;
  }

  /** A cancelled or replaced insertion must stop intercepting viewport input. */
  public function current():Bool {
    final insertion = pending;
    final live = reparentLive;
    if (live != null && !live()) return false;
    return !finished && (insertion == null ? session.activeInsertion() == null
      : insertion.draft.live(session) && insertion.draft.concentric == null);
  }

  public function new(final session:RecipeSessionSurface) {
    final loaded = session.generation;
    final projection = session.mechanical?.current;
    unchanged = () -> session.generation == loaded && session.mechanical?.current == projection
      && (projection == null || !projection.isClosed());
    message = "Pick the parent cylinder (Esc cancels)";
  }

  public function pick(sceneId:Null<String>, faceIndex:Int):Void {
    if (finished) return;
    if (!current() || !unchanged()) {
      first = null;
      message = "Assembly changed. Restart the mate tool.";
      return;
    }
    final refused = refusal();
    if (refused != null) {
      message = refused;
      return;
    }
    try {
      final mate = reparenting;
      if (mate != null) {
        reparent(mate, sceneId, faceIndex);
        return;
      }
      final target = resolveCylinder(sceneId, faceIndex);
      final insertion = pending;
      if (insertion != null) {
        switch insertion.draft.alignCylinder(target, insertion.child) {
          case Err(reason): message = reason;
          case Ok(_):
            session.placementError = null;
            finished = true;
            message = "Concentric mate ready";
        }
        return;
      }
      final parent = first;
      if (parent == null) {
        first = target;
        message = "Pick a cylinder on the linked part to move (Esc cancels)";
        return;
      }
      addConcentric(parent, target);
      message = "Concentric mate added";
      finished = true;
    } catch (error:Exception) message = error.message;
  }

  /** Why the open session does not accept this tool's picks, or null. */
  function refusal():Null<String> {
    if (session.mechanical == null) return "There is no editable linked assembly to mate.";
    if (pending != null || reparenting != null) return null;
    return session.canSaveAssembly() ? null : "This assembly cannot be edited.";
  }

  /** Throws to reject a face and keep picking. */
  function reparent(mate:FaceMate, sceneId:Null<String>, index:Int):Void {
    final project = session.mechanical ?? throw Exception("Missing assembly");
    final view = project.current;
    final source = view.source;
    final id = sceneId == null || index < 0 ? null : view.memberOf(sceneId);
    if (id == null || id.contains("/")) throw Exception("Pick a flat face of an assembly part");
    if (id == mate.child) throw Exception("Pick a face of another part");
    if (id == mate.parent) throw Exception("That part is already the parent");
    final plane = OuterFaces.at(view.shape(id), index, ["x", "y", "z"].indexOf(mate.axis));
    if (plane == null || plane.sign != mate.sign) {
      final side = mate.sign > 0 ? "maximum" : "minimum";
      throw Exception('Pick the flat $side ${mate.axis.toUpperCase()} face of the new parent');
    }
    switch project.apply(source, source.editFace(mate, SetParent(id))) {
      case Err(reason):
        session.rejectMateEdit(mate.id, reason);
        message = reason;
      case Ok(_):
        mateId = mate.id;
        session.placementError = null;
        session.recipeScene.select(RecipeScene.objectId(mate.child));
        finished = true;
        message = "Parent face changed";
    }
  }

  function resolveCylinder(sceneId:Null<String>, index:Int):CylinderPick {
    if (sceneId == null) throw Exception("Pick a cylindrical face");
    final project = session.mechanical ?? throw Exception("Missing assembly");
    return project.current.cylinder(sceneId, index);
  }

  function addConcentric(parent:CylinderPick, child:CylinderPick):Void {
    final project = session.mechanical ?? throw Exception("Missing assembly");
    final source = project.current.source;
    switch project.apply(source, source.constrainCylinders(parent, child)) {
      case Err(reason): throw Exception(reason);
      case Ok(_):
        mateId = project.current.source.coaxialMates().find(m -> m.child == child.member && m.axis == parent.axis)?.id;
        session.recipeScene.select(RecipeScene.objectId(child.member));
        session.placementError = null;
    }
  }
}
