package app.workbench;

import materia.machine.ui.RecipeDocuments;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.artifacts.MachineArtifacts;
import app.headless.ProjectLibrary.ContributedProjects;
import app.headless.ProjectLibrary;
import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.viewport.ModalPointPickInput;
import app.core.editor.viewport.ViewportXrayInput;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchRegistry;
import hobber.ui.HobberEditorExtension;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.BimEditorExtension;
import materia.cabinetry.ui.CabinetryCncExtension;
import materia.cad.ui.CadEditorExtension;
import materia.extensions.MateriaExtensions;
import materia.framing.ui.FramingEditorExtension;
import materia.human.ui.HumanEditorExtension;
import materia.machine.ui.MachineEditorExtension;
import materia.machine.ui.MachineEditorExtension.EnclosureGuardEditorExtension;
import materia.machine.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.sim.blueprint.ui.AssemblyEditorExtension;
import materia.sim.ui.SimulationEditorExtension;

/**
 * Composes the workbenches each document ships with (same on desktop and browser).
 */
class BuiltinWorkbenches {
  /**
   * Build the standard immutable `EditorPluginBundle` for an editor host instance. The workbenches keep the order of
   * these extensions, which is also the order simulations start their session providers in: machines before missions.
   */
  public static function defaultBundle():EditorPluginBundle {
    return EditorPluginBundle.empty()
      .withViewportInputHandler(() -> ViewportXrayInput())
      .withViewportInputHandler(() -> ModalPointPickInput())
      .withExtensions([
        CadEditorExtension(),
        AssemblyEditorExtension(MateriaExtensions.createBuiltin),
        MachineEditorExtension(),
        SimulationEditorExtension(carrier -> (carrier as? WireCutJobCapability)?.job),
        BimEditorExtension(),
        FramingEditorExtension(),
        EnclosureGuardEditorExtension(),
        HobberEditorExtension(),
        HumanEditorExtension(),
        InspectionCameraExtension(),
        CabinetryCncExtension()
      ]);
  }

  /** Loading and materializing the projects of the built-in composition. */
  public static function projects():ProjectLibrary
    return ContributedProjects(MachineArtifacts(), SceneArtifactValidators.all(),
      RecipeDocuments.materializerReconciler());

  /** Registers the default workbenches in the order of `defaultBundle`. */
  public static function registerDefaults(registry:WorkbenchRegistry):Void {
    for (bench in standard().all()) registry.register(bench);
  }

  public static function standard():WorkbenchRegistry return defaultBundle().createWorkbenches();

  /** Object kinds contributed by the built-in workbenches (used to prime `ObjectKindRegistry`). */
  public static function defaultObjectKindProviders():Array<ObjectKindProvider>
    return WorkbenchObjectKinds.collect(standard());

  /** New instances of the document-local workbenches each building document has. */
  public static function architecture(state:ArchitectureSession):Array<Workbench>
    return defaultBundle().createWorkbenchesFor(state);
}
