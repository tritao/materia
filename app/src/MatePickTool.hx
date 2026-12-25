package app;

import cadkit.parametric.GeometricConnectors;
import machinekit.authoring.CoaxialMate.CylinderPick;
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
  final session:ProjectDocumentSession;
  final unchanged:Void->Bool;
  final linked:Bool;
  var first:Null<MateTarget>;
  var pending:Null<{draft:PartInsertion, child:CylinderPick}>;

  public static function forInsertion(session:ProjectDocumentSession, draft:PartInsertion,
      child:CylinderPick):MatePickTool {
    final tool = new MatePickTool(session, AssemblyMateKind.Coaxial);
    tool.pending = {draft: draft, child: child};
    tool.message = "Pick a cylinder on an existing part (Esc cancels pick)";
    return tool;
  }

  /** A cancelled or replaced insertion must stop intercepting viewport input. */
  public function current():Bool {
    final insertion = pending;
    return !finished && (insertion == null ? session.activeInsertion() == null
      : insertion.draft.live(session) && insertion.draft.concentric == null);
  }

  public function new(session:ProjectDocumentSession, kind:AssemblyMateKind) {
    this.session = session;
    this.kind = kind;
    unchanged = session.matePickCheck();
    linked = kind == AssemblyMateKind.Coaxial && session.mechanical != null;
    message = linked ? "Pick the parent cylinder (Esc cancels)" : 'Pick the first face for a $kind mate (Esc cancels)';
  }

  public function pick(sceneId:Null<String>, faceIndex:Int):Void {
    if (finished) return;
    if (!current() || !unchanged()) {
      first = null;
      message = "Assembly changed. Restart the mate tool.";
      return;
    }
    if (linked && pending == null && !session.canSaveAssembly()) {
      message = "This assembly cannot be edited.";
      return;
    }
    try {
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

  function resolve(sceneId:Null<String>, index:Int):MateTarget {
    if (linked) {
      if (sceneId == null) throw new Exception("Pick a cylindrical face");
      final project = session.mechanical ?? throw new Exception("Missing assembly");
      return Cylinder(project.current.cylinder(sceneId, index));
    }
    if (sceneId == null || index < 0 || !sceneId.startsWith("project:"))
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
