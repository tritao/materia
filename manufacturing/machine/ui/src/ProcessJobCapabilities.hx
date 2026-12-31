package materia.machine.ui;

import materia.component.extensions.ExtensionCapability;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.process.foam.WireCutJob;
import materia.sim.runtime.SimulationHostSurface.CncJobCarrier;
import materia.sim.runtime.SimulationHostSurface.PrintJobCarrier;
import materia.sim.runtime.SimulationHostSurface.WireCutJobCarrier;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.toolpath.motion.CncJob;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Helpers for attaching generated manufacturing process job capabilities to a document session. */
class ProcessJobCapabilities {
  /** Attaches any generated CNC, printing, or hot-wire job carried by `generated`. */
  public static function attachGenerated(attach:(String, ExtensionCapability) -> Void,
      generated:MachineScene):Void {
    final cnc = ProcessJobDecoder.cncJob(generated);
    if (cnc != null) attach(CncJobCapability.KIND, CncJobCapability(cnc));
    final printing = ProcessJobDecoder.printJob(generated);
    if (printing != null) attach(PrintJobCapability.KIND, PrintJobCapability(printing));
    final wire = ProcessJobDecoder.wireJob(generated);
    if (wire != null) attach(WireCutJobCapability.KIND, WireCutJobCapability(wire));
  }
}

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

/** Typed runtime capability carrying a generated or programmatic `SceneArtifactPrinting` print job. */
final class PrintJobCapability implements PrintJobCarrier {
  public static inline final KIND = "print-job-program";

  public function new(public final job:SceneArtifactPrinting) {}

  public function printJobValue():SceneArtifactPrinting return job;

  public static function of(surface:Null<MachineDocumentSurface>):Null<SceneArtifactPrinting> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? PrintJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}

/** Typed runtime capability carrying a generated or programmatic `WireCutJob` hot-wire cutting job. */
final class WireCutJobCapability implements WireCutJobCarrier {
  public static inline final KIND = "wire-cut-job-program";

  public function new(public final job:WireCutJob) {}

  public function wireCutJobValue():WireCutJob return job;

  public static function of(surface:Null<MachineDocumentSurface>):Null<WireCutJob> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? WireCutJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}
