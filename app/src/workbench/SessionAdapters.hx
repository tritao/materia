package app.workbench;

import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.persistence.SceneCodec.SensorRecordSource;
import app.project.ProjectDocumentSession;
import haxeon.ui.editing.EditorDocument;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.MachineArtifacts.SavedRecipeReconciler;
import materia.machine.ui.ProcessJobCapabilities;
import materia.machine.ui.RecipeDocuments;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.ui.EditorMachineDocument;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/**
 * Per-session domain surface bindings for one `ProjectDocumentSession`.
 */
class SessionSurfaces {
  public final contributors:SessionContributors;
  public final machine:EditorMachineDocument;
  public var simulation:SimulationProjectHost {
    get return session.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");
  }

  public function new(final session:ProjectDocumentSession) {
    contributors = SessionContributors(session);
    machine = EditorMachineDocument(session, () -> contributors.attachedPayloads());
  }

  /** The state the composed extensions keep with `document`, such as its sensors. */
  public function createDocumentState(document:EditorDocument, ?records:Any, empty:Bool = false):DocumentBoundState
    return session.lifecycle.createDocumentState(document, records, empty);

  /** That state as scene files store it, or null. */
  public function documentRecords():Null<SensorRecordSource> {
    final found = session.lifecycle.documentRecords(session);
    return found == null ? null : {records: () -> found};
  }

  public function recipeReconciler():SavedRecipeReconciler return RecipeDocuments.materializerReconciler();

  /** Attaches the machine jobs that a generated project carries. */
  public function attachGeneratedJobs(generated:MachineScene):Void
    ProcessJobCapabilities.attachGenerated((kind, capability) -> _ = contributors.attachCapability(kind, capability),
      generated);
}
