package materia.machine.sim.runtime;

import materia.component.extensions.ExtensionCapability;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.toolpath.motion.CncJob;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Runtime capability carrier exposing a `CncJob` to `SimulationProjectHost`. */
interface CncJobCarrier extends ExtensionCapability {
  public function cncJobValue():CncJob;
}

/** Runtime capability carrier exposing a `SceneArtifactPrinting` job to `SimulationProjectHost`. */
interface PrintJobCarrier extends ExtensionCapability {
  public function printJobValue():SceneArtifactPrinting;
}

/** Marker retained for generated job capabilities. The composition root supplies the typed reader. */
interface WireCutJobCarrier extends ExtensionCapability {}

/** The G-code job attached to the project, or null. */
function cncJob(project:SimulationProjectHost):Null<CncJob> {
  for (record in project.attachedContributorRecords()) {
    final carrier = record.payload as? CncJobCarrier;
    if (carrier != null) return carrier.cncJobValue();
  }
  return null;
}

/** The print job attached to the project, or null. */
function printJob(project:SimulationProjectHost):Null<SceneArtifactPrinting> {
  for (record in project.attachedContributorRecords()) {
    final carrier = record.payload as? PrintJobCarrier;
    if (carrier != null) return carrier.printJobValue();
  }
  return null;
}
