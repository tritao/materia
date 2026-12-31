package materia.machine.printing.ui;

import materia.machine.process.printing.PrintSessionProvider;
import materia.machine.sim.runtime.ProcessJobs.PrintJobCarrier;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.ui.CncCapabilities.CncListedProgram;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Typed runtime capability carrying a generated or programmatic `SceneArtifactPrinting` print job. */
final class PrintJobCapability implements PrintJobCarrier implements CncListedProgram {
  public static inline final KIND = "print-job-program";

  public function new(public final job:SceneArtifactPrinting) {}

  public function printJobValue():SceneArtifactPrinting return job;

  public function programSource():Null<String> return job.source;
  public function programTitle():String return "SIMULATED PRINT";
  public function printed():Bool return true;
  public function skippedNotice():Null<String> return PrintSessionProvider.SKIPPED;

  public static function of(surface:Null<MachineDocumentSurface>):Null<SceneArtifactPrinting> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? PrintJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}
