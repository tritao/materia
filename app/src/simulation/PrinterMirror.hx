package app.simulation;

import app.project.ProjectDocumentSession;
import materia.project.SceneArtifact.SceneArtifactPrinting;
import processkit.moonraker.MoonrakerStatus;

/**
 * The digital twin of a real printer: the project's printer assembly shown where the machine's nozzle is. Klipper's
 * `motion_report.live_position` gives the nozzle's x, y and z in millimetres, which are the assembly's axis joints in its
 * units, and the extruder's position as millimetres of filament, which the extruder's gear turns into an angle. It is
 * the live position, not `toolhead.position`: that is the end of the last move queued, ahead of the nozzle.
 */
class PrinterMirror {
  /** Past a limit by less than this, in the assembly's units or radians, is rounding and not worth a message. */
  static inline final ROUNDING = 1e-6;

  /**
   * Why `project` cannot show the machine now, or null when it can. A simulation or a geometry preview moves the same
   * parts, so the two would fight over where they are.
   */
  public static function blocked(project:ProjectDocumentSession, simulating:Bool, previewing:Bool):Null<String> {
    return project.printJob == null ? "the document in front has no print job"
      : simulating ? "a simulation moves the model; stop it first"
      : previewing ? "a preview moves the model; close it first" : null;
  }

  public final project:ProjectDocumentSession;
  /** The print job the design pose belongs to: reopening the project replaces the job, and its pose with it. */
  var job:SceneArtifactPrinting;
  /** Where the mirrored joints stood before the machine moved them, in the assembly's units. */
  var design:Map<String, Float>;
  /** The joints whose limits the machine has passed, each told once. */
  final passed:Map<String, Bool> = [];

  /** Remembers `project`'s pose, for `restore`. */
  public function new(project:ProjectDocumentSession) {
    this.project = project;
    job = jobOf(project);
    design = poseOf(project, job);
  }

  static function jobOf(project:ProjectDocumentSession):SceneArtifactPrinting {
    var job = project.printJob;
    if (job == null) throw "The project has no printer to mirror";
    return job;
  }

  static function poseOf(project:ProjectDocumentSession, job:SceneArtifactPrinting):Map<String, Float> {
    var state = project.projectAssemblyState;
    if (state == null) throw "This project has no assembly state to show";
    var driven = job.axes.concat([job.extruder]);
    var pose = new Map<String, Float>();
    for (joint in state.jointCoordinates) {
      if (driven.contains(joint.joint)) pose.set(joint.joint, joint.value);
    }
    return pose;
  }

  /**
   * Sets the printer's axes and extruder to where `status` says the machine is. A joint the machine has moved past its
   * limits in the model stays at the limit; the first time that happens to a joint, the result says so.
   */
  public function follow(status:MoonrakerStatus):Null<String> {
    var current = jobOf(project);
    if (current != job) {
      design = poseOf(project, current);
      job = current;
    }
    var definition = project.projectAssemblyDefinition;
    if (definition == null) throw "This project has no assembly state to show";
    var toUnits = 0.001 / project.assemblyUnitMetres();
    var values = new Map<String, Float>();
    for (axis in 0...3) values.set(job.axes[axis], status.position[axis] * toUnits);
    // The gear's radius is in metres and the extruder joint in radians, which are not lengths: filament travel over radius.
    values.set(job.extruder, status.position[3] * 0.001 / job.gearRadius);
    var notes:Array<String> = [];
    for (joint in definition.joints) {
      var asked = values.get(joint.id);
      if (asked == null || !Math.isFinite(asked)) continue;
      var held:Float = asked;
      if (joint.limits.lower != null) held = Math.max(held, joint.limits.lower);
      if (joint.limits.upper != null) held = Math.min(held, joint.limits.upper);
      if (held == asked) continue;
      values.set(joint.id, held);
      if (Math.abs(asked - held) < ROUNDING || passed.exists(joint.id)) continue;
      passed.set(joint.id, true);
      var linear = joint.id != job.extruder;
      var scale = linear ? 1.0 / toUnits : 180.0 / Math.PI, unit = linear ? "mm" : "deg";
      notes.push('The printer moved "${joint.id}" to ${rounded(asked * scale)} $unit, past its limit of '
        + '${rounded(held * scale)} $unit in the model, which stays at the limit.');
    }
    project.previewAssemblyJoints(values);
    return notes.length == 0 ? null : notes.join(" ");
  }

  /** Puts the mirrored joints back where they stood before; a project reopened since already shows its design pose. */
  public function restore():Void {
    if (project.printJob == job) project.previewAssemblyJoints(design);
  }

  static function rounded(value:Float):Float return value.roundTo(2);
}
