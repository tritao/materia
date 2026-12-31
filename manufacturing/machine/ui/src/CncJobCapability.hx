package materia.machine.ui;

import materia.machine.sim.runtime.ProcessJobs.CncJobCarrier;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.toolpath.motion.CncJob;

/** Typed runtime capability carrying a generated or programmatic `CncJob` on a document session. */
final class CncJobCapability implements CncJobCarrier {
  public static inline final KIND = "cnc-job";

  public function new(public final job:CncJob) {}

  public function cncJobValue():CncJob return job;

  public static function of(surface:Null<MachineDocumentSurface>):Null<CncJob> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? CncJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}
