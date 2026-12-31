package materia.machine.foam.ui;

import materia.machine.sim.runtime.ProcessJobs.WireCutJobCarrier;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.ui.CncCapabilities.CncListedProgram;
import materia.process.foam.WireCutJob;

/** Typed runtime capability carrying a generated or programmatic `WireCutJob` hot-wire cutting job. */
final class WireCutJobCapability implements WireCutJobCarrier implements CncListedProgram {
  public static inline final KIND = "wire-cut-job-program";

  public function new(public final job:WireCutJob) {}

  public function wireCutJobValue():WireCutJob return job;

  public function programSource():Null<String> return job.specification?.program?.source;
  public function programTitle():String return "WIRE PROGRAM";
  public function printed():Bool return false;
  public function skippedNotice():Null<String> return null;

  public static function of(surface:Null<MachineDocumentSurface>):Null<WireCutJob> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? WireCutJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}
