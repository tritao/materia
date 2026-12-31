package materia.machine.process.printing;

import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.trajectory.InputShaper;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.PrinterBinding;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** One scene-job adapter for application execution and planning benchmarks.
 * Logical XYZ positions are machine metres; explicit joint offsets account for
 * the assembly's initial placement. Shaping is explicit opt-in; measured printer
 * overhead and the original AM5b performance targets remain an open follow-up.
 */
class PrintingMotionBinding {
  public final blueprint:MotionSystemBlueprint;
  public final machine:MachineBinding;
  public final printer:PrinterBinding;
  public final binding:ToolpathMotionBinding;
  public final initialPositions:Array<Float>;

  /** Fresh parser/writer state using the same filament as physical motion lowering. */
  public function gcodeController():materia.cnc.CncController return materia.cnc.CncController(Printer,
    null,
    materia.cnc.PrinterSettings(printer.filamentDiameter));

  public function new(job:SceneArtifactPrinting,
      context:PrintingMotionContext,
      ?pressureAdvanceOverride:Float,
      applyShaping:Bool = false,
      ?timing:materia.motion.planner.PathTimingBackend) {
    if (job.axes.length != 3 || context.initialPositions.length != 3 || !Math.isFinite(context.metresPerUnit)
      || context.metresPerUnit <= 0) {
      throw "Printing motion needs three placed axes and a positive assembly unit scale";
    }
    initialPositions = [];
    final axes:Array<MotionAxisBlueprint> = [];
    var rapid = 0.0;
    for (index in 0...job.axes.length) {
      final id = job.axes[index];
      final found = [for (joint in context.definition.joints) if (joint.id == id) joint];
      if (found.length != 1
        || '${found[0].type}' != "prismatic") {
        throw 'Print axis "$id" must be a prismatic joint of the printer';
      }
      final lower = found[0].limits.lower;
      final upper = found[0].limits.upper;
      if (lower == null || upper == null) throw 'Print axis "$id" needs travel limits';
      final initial = context.initialPositions[index] * context.metresPerUnit;
      initialPositions.push(initial);
      final limits = context.model.coupledLimits(id, context.steady, true);
      final velocity = limits.requireVelocity();
      final acceleration = limits.requireAcceleration();
      if (!(velocity > 0) || !(acceleration > 0)) throw 'Print axis "$id" needs positive motor limits';
      rapid = Math.max(rapid, velocity);
      axes.push(MotionAxisBlueprint(id,
        [id],
        lower * context.metresPerUnit,
        upper * context.metresPerUnit,
        velocity,
        acceleration,
        {homePosition: initial, jointScales: [1.0], jointOffsets: [-initial]}));
    }
    blueprint = MotionSystemBlueprint(context.model, context.runtime, axes, context.fixedTimestepSeconds);
    machine = MachineBinding("machine", job.axes[0], job.axes[1], job.axes[2], rapid, context.channels,
      {positionTolerance: 1e-4});
    machine.setRapidsAtFeed(true);
    printer = PrinterBinding(job.extruder,
      job.filamentDiameter,
      job.gearRadius,
      job.maxFlow,
      job.rampLength,
      pressureAdvanceOverride ?? job.pressureAdvance,
      job.pressureAdvanceWindow);
    final shaping = job.shaping;
    if (applyShaping && shaping != null) {
      final soft = materia.robot.model.DriveLoads.of(context.model, null, [for (shaper in shaping) shaper.axis]);
      final hard = materia.robot.model.DriveLoads.stiffest(context.model, null, [for (shaper in shaping) shaper.axis]);
      for (shaper in shaping) {
        final shaped = InputShaper.named(shaper.kind, shaper.frequency, shaper.damping);
        for (load in soft) {
          if (load.axis == shaper.axis && load.stiffness > 0 && load.mass > 0) {
            final upper = [for (candidate in hard) if (candidate.axis == load.axis) candidate][0];
            final lowerHz = Math.sqrt(load.stiffness / load.mass) / (2 * Math.PI);
            final upperHz = Math.sqrt(upper.stiffness / upper.mass) / (2 * Math.PI);
            if (shaped.impulses.residualBound(lowerHz, upperHz, shaper.damping)
              > 0.2) {
              throw 'Fixed shaper for ${shaper.axis} does not cover physical travel: $lowerHz..$upperHz Hz';
            }
          }
        }
        printer.shapers.set(shaper.axis, shaped);
      }
    }
    machine.setPrinter(printer);
    binding = ToolpathMotionBinding(machine, blueprint, null, null, null, timing);
  }
}
