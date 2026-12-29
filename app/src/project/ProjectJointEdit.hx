package app.project;

import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;

/** A live coordinate preview which records only the final position on release. */
class ProjectJointEdit implements JointEditHandle {
  final generation:Int;
  var finished = false;
  public function new(final session:ProjectDocumentSession, final joint:String, final before:AssemblyStateRecord) {
    generation = session.generation;
  }
  public function update(value:Float):Void {
    if (finished || session.generation != generation) return;
    session.previewJointEdit(before, joint, value);
  }
  public function commit():Bool {
    if (finished) return false;
    finished = true;
    if (session.generation != generation) return false;
    return session.finishAssemblyDrag("Set joint " + joint, before, session.projectAssemblyState);
  }
  public function cancel():Void {
    if (finished) return;
    finished = true;
    if (session.generation == generation) session.finishAssemblyDrag("Set joint " + joint, before, null);
  }
}
