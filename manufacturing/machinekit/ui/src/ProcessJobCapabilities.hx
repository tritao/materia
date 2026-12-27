package machinekit.ui;

import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import machinekit.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.project.SceneArtifact.SceneArtifactPrinting;
import processkit.foam.WireCutJob;
import toolpathkit.motion.CncJob;

/** Typed runtime capability carrying a generated or programmatic `CncJob` on a document session. */
final class CncJobCapability implements ExtensionCapability {
  public static inline final KIND = "cnc-job";

  public function new(public final job:CncJob) {}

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
final class PrintJobCapability implements ExtensionCapability {
  public static inline final KIND = "print-job-program";

  public function new(public final job:SceneArtifactPrinting) {}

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
final class WireCutJobCapability implements ExtensionCapability {
  public static inline final KIND = "wire-cut-job-program";

  public function new(public final job:WireCutJob) {}

  public static function of(surface:Null<MachineDocumentSurface>):Null<WireCutJob> {
    if (surface == null) return null;
    for (payload in surface.attachedPayloads()) {
      final matched = payload as? WireCutJobCapability;
      if (matched != null) return matched.job;
    }
    return null;
  }
}
