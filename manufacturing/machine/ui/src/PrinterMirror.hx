package materia.machine.ui;

import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.ui.ProcessJobCapabilities.PrintJobCapability;
import materia.process.moonraker.MoonrakerStatus;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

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
  public static function blocked(project:MachineDocumentSurface, simulating:Bool, previewing:Bool):Null<String> {
    return if (PrintJobCapability.of(project) == null) "the document in front has no print job" else if (simulating)
      "a simulation moves the model; stop it first" else if (previewing) "a preview moves the model; close it first"
      else null;
  }

  /** The print job the design pose belongs to: reopening the project replaces the job, and its pose with it. */
  var job:SceneArtifactPrinting;
  /** Where the mirrored joints stood before the machine moved them, in the assembly's units. */
  var design:Map<String, Float>;
  /** The joints whose limits the machine has passed, each told once. */
  final passed:Map<String, Bool> = [];

  /** Remembers `project`'s pose, for `restore`. */
  public function new(public final project:MachineDocumentSurface) {
    job = jobOf(project);
    design = poseOf(project, job);
  }

  static function jobOf(project:MachineDocumentSurface):SceneArtifactPrinting {
    final job = PrintJobCapability.of(project);
    if (job == null) throw "The project has no printer to mirror";
    return job;
  }

  static function poseOf(project:MachineDocumentSurface, job:SceneArtifactPrinting):Map<String, Float> {
    final state = project.projectAssemblyState;
    if (state == null) throw "This project has no assembly state to show";
    final driven = job.axes.concat([job.extruder]);
    final pose = Map<String, Float>();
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
    final current = jobOf(project);
    if (current != job) {
      design = poseOf(project, current);
      job = current;
    }
    final definition = project.projectAssemblyDefinition;
    if (definition == null) throw "This project has no assembly state to show";
    final toUnits = 0.001 / project.assemblyUnitMetres();
    final values = Map<String, Float>();
    for (axis in 0...3) values.set(job.axes[axis], status.position[axis] * toUnits);
    // The gear's radius is in metres and the extruder joint in radians, which are not lengths: filament travel over radius.
    values.set(job.extruder, status.position[3] * 0.001 / job.gearRadius);
    final notes:Array<String> = [];
    for (joint in definition.joints) {
      final asked = values.get(joint.id);
      if (asked == null || !Math.isFinite(asked)) continue;
      var held:Float = asked;
      if (joint.limits.lower != null) held = Math.max(held, joint.limits.lower);
      if (joint.limits.upper != null) held = Math.min(held, joint.limits.upper);
      if (held == asked) continue;
      values.set(joint.id, held);
      if (Math.abs(asked - held) < ROUNDING || passed.exists(joint.id)) continue;
      passed.set(joint.id, true);
      final linear = joint.id != job.extruder;
      final scale = linear ? 1.0 / toUnits : 180.0 / Math.PI;
      final unit = linear ? "mm" : "deg";
      notes.push('The printer moved "${joint.id}" to ${rounded(asked * scale)} $unit, past its limit of '
        + '${rounded(held * scale)} $unit in the model, which stays at the limit.');
    }
    project.previewAssemblyJoints(values);
    return notes.length == 0 ? null : notes.join(" ");
  }

  /** Puts the mirrored joints back where they stood before; a project reopened since already shows its design pose. */
  public function restore():Void {
    if (PrintJobCapability.of(project) == job) project.previewAssemblyJoints(design);
  }

  static function rounded(value:Float):Float return value.roundTo(2);
}
