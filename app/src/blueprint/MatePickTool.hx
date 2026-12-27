package app.blueprint;

import app.project.ProjectDocumentSession;
import cadkit.parametric.GeometricConnectors;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.FaceMate;
import machinekit.authoring.FaceMate.FaceMateEdit;
import machinekit.authoring.OuterFaces;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;

private enum MateTarget {
  Face(id:String, index:Int);
  Cylinder(pick:CylinderPick);
}

/** Two compatible picks on distinct occurrences. Insertion supplies its child from the Inspector. */
class MatePickTool {
  public final kind:AssemblyMateKind;
  public private(set) var message:String;
  public private(set) var finished:Bool = false;
  public private(set) var mateId:Null<String> = null;
  /** The face mate whose parent this tool is replacing, or null when it adds a mate. */
  public private(set) var reparenting:Null<FaceMate> = null;
  var reparentLive:Null<() -> Bool>;
  final session:ProjectDocumentSession;
  final unchanged:() -> Bool;
  final linked:Bool;
  var first:Null<MateTarget>;
  var pending:Null<{draft:PartInsertion, child:CylinderPick}>;

  public static function forInsertion(session:ProjectDocumentSession, draft:PartInsertion,
      child:CylinderPick):MatePickTool {
    return new MatePickTool(session, AssemblyMateKind.Coaxial) {
      pending = {draft: draft, child: child},
      message = "Pick a cylinder on an existing part (Esc cancels pick)"
    };
  }

  /** Picks a new parent for an existing face mate. The child, axis, side and gap stay as they are. */
  public static function forFaceParent(session:ProjectDocumentSession, project:RecipeProject, mate:FaceMate,
      blocked:() -> Bool):MatePickTool {
    final tool = new MatePickTool(session, AssemblyMateKind.Planar);
    final view = project.current;
    tool.reparenting = mate;
    tool.reparentLive = () -> !blocked() && session.canSaveAssembly() && session.mechanical == project
      && project.current == view && session.scene.selectedId == RecipeScene.objectId(mate.child);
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

  public function new(session:ProjectDocumentSession, kind:AssemblyMateKind) {
    this.session = session;
    this.kind = kind;
    unchanged = session.matePickCheck();
    linked = switch session.assemblyAuthority() {
      case LinkedAssembly(_): true;
      case GeneratedAssembly | NoAssembly: false;
    }
    message = linked ? "Pick the parent cylinder (Esc cancels)" : 'Pick the first face for a $kind mate (Esc cancels)';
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
      final target = resolve(sceneId, faceIndex);
      final insertion = pending;
      if (insertion != null) {
        switch target {
          case Cylinder(fixed):
            switch insertion.draft.alignCylinder(fixed, insertion.child) {
              case Err(reason): message = reason;
              case Ok(_):
                session.placementError = null;
                finished = true;
                message = "Concentric mate ready";
            }
          case Face(_, _): message = "Pick a cylinder";
        }
        return;
      }
      final parent = first;
      if (parent == null) {
        first = target;
        message = linked ? "Pick a cylinder on the linked part to move (Esc cancels)"
          : 'Pick a face of another part for the $kind mate';
        return;
      }
      switch [parent, target] {
        case [Face(a, from), Face(b, to)]:
          if (a == b) throw new Exception("Pick a face of another part");
          try mateId = session.addAssemblyFaceMate(kind, a, from, b, to)
          catch (error:Exception) throw new Exception("Could not add the mate: " + error);
          message = session.assemblyMateStatus() ?? "Mate added";
        case [Cylinder(a), Cylinder(b)]:
          addConcentric(a, b);
          message = "Concentric mate added";
        case _: throw new Exception("Incompatible mate selections");
      }
      finished = true;
    } catch (error:Exception) message = error.message;
  }

  /** Why the assembly's authority does not accept this tool's picks, or null. */
  function refusal():Null<String> {
    // Insertion and reparenting are linked-only; `current` checks the rest of their liveness.
    final sourceEdit = pending != null || reparenting != null;
    return switch session.assemblyAuthority() {
      case LinkedAssembly(_):
        if (sourceEdit) null;
        else if (kind != AssemblyMateKind.Coaxial) "Only concentric mates can be picked in a linked assembly.";
        else session.canSaveAssembly() ? null : "This assembly cannot be edited.";
      case GeneratedAssembly: sourceEdit ? "Assembly changed. Restart the mate tool." : null;
      case NoAssembly: "There is no assembly to mate.";
    }
  }

  /** Throws to reject a face and keep picking. */
  function reparent(mate:FaceMate, sceneId:Null<String>, index:Int):Void {
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    final view = project.current;
    final source = view.source;
    final id = sceneId == null || index < 0 ? null : view.memberOf(sceneId);
    if (id == null || id.contains("/")) throw new Exception("Pick a flat face of an assembly part");
    if (id == mate.child) throw new Exception("Pick a face of another part");
    if (id == mate.parent) throw new Exception("That part is already the parent");
    final plane = OuterFaces.at(view.shape(id), index, ["x", "y", "z"].indexOf(mate.axis));
    if (plane == null || plane.sign != mate.sign) {
      final side = mate.sign > 0 ? "maximum" : "minimum";
      throw new Exception('Pick the flat $side ${mate.axis.toUpperCase()} face of the new parent');
    }
    switch project.apply(source, source.editFace(mate, SetParent(id))) {
      case Err(reason):
        session.rejectMateEdit(mate.id, reason);
        message = reason;
      case Ok(_):
        mateId = mate.id;
        session.placementError = null;
        session.scene.select(RecipeScene.objectId(mate.child));
        finished = true;
        message = "Parent face changed";
    }
  }

  function resolve(sceneId:Null<String>, index:Int):MateTarget {
    if (linked) {
      if (sceneId == null) throw new Exception("Pick a cylindrical face");
      final project = session.mechanical ?? throw new Exception("Missing assembly");
      return Cylinder(project.current.cylinder(sceneId, index));
    }
    if (sceneId == null || index < 0 || session.assemblyOccurrenceId(sceneId) == null)
      throw new Exception("Pick a face of an assembly part");
    final feature = session.assemblyFaceFeature(sceneId, index)
      ?? throw new Exception("That face offers nothing to mate; pick a flat or round face");
    if (!GeometricConnectors.compatible(feature, kind))
      throw new Exception('That face is a $feature; a $kind mate cannot use it');
    return Face(sceneId, index);
  }

  function addConcentric(parent:CylinderPick, child:CylinderPick):Void {
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    final source = project.current.source;
    switch project.apply(source, source.constrainCylinders(parent, child)) {
      case Err(reason): throw new Exception(reason);
      case Ok(_):
        mateId = project.current.source.coaxialMates().find(m -> m.child == child.member && m.axis == parent.axis)?.id;
        session.scene.select(RecipeScene.objectId(child.member));
        session.placementError = null;
    }
  }
}
