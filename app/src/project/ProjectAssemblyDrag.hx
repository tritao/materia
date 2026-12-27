package app.project;

import cadkit.modeling.AssemblyDrag;
import cadkit.modeling.AssemblyMateDrag;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** What one CadKit drag does: the joint (IK) and mate solvers differ only here. */
private typedef DragSolver = {
  var occurrence:String;
  /** Follows a target in the assembly's length unit. */
  var follow:(Float, Float, Float) -> {following:Bool, message:String};
  var grabbed:() -> Array<Float>;
  var poseOf:(String) -> AssemblyFrame;
  /** The configuration the current preview amounts to. */
  var record:() -> AssemblyStateRecord;
  var freeDetents:(Bool) -> Void;
}

/**
 * The document session's `SceneAssemblyDrag`: a CadKit drag previewed in the scene, committed as one configuration
 * edit. A drag the assembly changed under (an edit, undo, refresh or load) is dropped: it records nothing.
 */
class ProjectAssemblyDrag implements SceneAssemblyDrag {
  final session:ProjectDocumentSession;
  final solver:DragSolver;
  final before:AssemblyStateRecord;
  final unchanged:() -> Bool;
  final metresPerUnit:Float;
  var currentTarget:Array<Float>;
  var lastMessage = "Following";
  var onTarget = true;
  var moved = false;
  var finished = false;

  function new(session:ProjectDocumentSession, solver:DragSolver, before:AssemblyStateRecord, metresPerUnit:Float) {
    this.session = session;
    this.solver = solver;
    this.before = before;
    this.metresPerUnit = metresPerUnit;
    unchanged = session.assemblyRevisionCheck();
    currentTarget = grabbedPoint();
  }

  /** Moves the joints above the grabbed occurrence. */
  public static function joints(session:ProjectDocumentSession, drag:AssemblyDrag, before:AssemblyStateRecord,
      metresPerUnit:Float):ProjectAssemblyDrag return new ProjectAssemblyDrag(session, {occurrence: drag.occurrence,
    follow: (x, y, z) -> {
      var result = drag.drag(new AssemblyFrame(x, y, z, 0.0, 0.0, 0.0, 1.0));
      return {following: result.status == Following, message: result.message};
    },
      grabbed: () -> {
    var pose = drag.grabbedPose();
    return [pose.x, pose.y, pose.z];
  },
    poseOf: drag.previewPose,
    record: drag.commit,
    freeDetents: free -> drag.snapToDetents = !free}, before, metresPerUnit);

  /** Moves a part as its mates allow. */
  public static function mates(session:ProjectDocumentSession, drag:AssemblyMateDrag, before:AssemblyStateRecord,
      metresPerUnit:Float):ProjectAssemblyDrag return new ProjectAssemblyDrag(session, {occurrence: drag.occurrence,
    follow: (x, y, z) -> {
      var result = drag.drag(new Vec3(x, y, z));
      return {following: result.following, message: result.message};
    },
      grabbed: () -> {
    var point = drag.grabbedPoint();
    return [point.x, point.y, point.z];
  },
    poseOf: drag.previewPose,
    record: drag.commit,
    freeDetents: _ -> {}
  }, before, metresPerUnit);

  /** False once finished. A stale drag finishes here and leaves the scene at the recorded configuration. */
  function live():Bool {
    if (finished) return false;
    if (unchanged()) return true;
    finished = true;
    onTarget = false;
    lastMessage = "The assembly changed during the drag";
    session.discardAssemblyPreview();
    return false;
  }

  public function update(x:Float, y:Float, z:Float):Void {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z) || !live()) return;
    currentTarget = [x, y, z];
    var result = solver.follow(x / metresPerUnit, y / metresPerUnit, z / metresPerUnit);
    onTarget = result.following;
    lastMessage = result.message;
    moved = true;
    session.previewAssemblyDrag(solver.record(), solver.poseOf);
  }

  public function setFreeDetents(free:Bool):Void solver.freeDetents(free);

  public function grabbedPoint():Array<Float> return [for (value in solver.grabbed()) value * metresPerUnit];

  public function target():ReadonlyArray<Float> return currentTarget;

  public function following():Bool return onTarget;

  public function message():String return lastMessage;

  public function commit():Bool {
    if (!live()) return false;
    finished = true;
    return session.finishAssemblyDrag("Drag " + solver.occurrence, before, moved ? solver.record() : null);
  }

  public function cancel():Void {
    if (!live()) return;
    finished = true;
    session.finishAssemblyDrag("Drag " + solver.occurrence, before, null);
  }
}
