package app.desktop;

import app.workbench.EditorComposition;
import app.workbench.EditorCompositions;
import app.workbench.InspectionCameraExtension;

import materia.machine.sim.ui.SetupScriptRegistry;
import materia.machine.sim.ui.ScriptOwnership;
import materia.machine.sim.ui.EditorShellSimulation;
import materia.machine.sim.ui.MachineSimulationEditorExtension;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.machine.ui.CncJobCapability;
import materia.machine.artifacts.MachineJobs;
import materia.machine.foam.ui.FoamEditorExtension;
import materia.machine.foam.ui.WireCutJobCapability;
import materia.machine.pressbrake.ui.PressBrakeEditorExtension;
import materia.machine.printing.ui.PrintingEditorExtension;
import materia.machine.printing.ui.PrintJobCapability;
import materia.machine.screwdriving.ui.ScrewdrivingEditorExtension;
import materia.machine.welding.ui.WeldingEditorExtension;
import materia.human.ui.HumanLaunchContributor;
import materia.project.scene.ScriptOwnershipRecord;
import haxeon.ui.editing.EditorDocument;
import app.headless.GeneratedAssemblyScene.GeneratedScene;
import app.core.ui.ShellSimulation;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.project.ScriptedDocument;
import app.core.project.DocumentSessionSurface;
import materia.machine.extrusion.ui.RecipeDocuments;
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
import materia.building.ui.AecBuildingExtension;
import materia.cabinetry.ui.CabinetryCncExtension;
import materia.cabinetry.ui.CabinetryEditorExtension;
import materia.cad.ui.CadEditorExtension;
import materia.extensions.MateriaExtensions;
import materia.framing.ui.FramingEditorExtension;
import materia.human.ui.HumanEditorExtension;
import materia.machine.stock.ui.StockSimulationEditorExtension;
import materia.machine.ui.MachineEditorExtension;
import materia.machine.extrusion.ui.ExtrusionArtifacts;
import materia.machine.extrusion.ui.ExtrusionEditorExtension;
import materia.sim.blueprint.presentation.ui.PresentationEditorExtension;
import materia.sim.blueprint.ui.AssemblyEditorExtension;
import materia.sim.ui.SimulationEditorExtension;

/**
 * Composes the workbenches each document ships with (same on desktop and browser).
 */
class BuiltinWorkbenches {
  /** Makes these workbenches the composition of this program's editors; every entry point calls it first. */
  public static function install():Void EditorCompositions.install(BuiltinComposition());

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
        PresentationEditorExtension(),
        StockSimulationEditorExtension(),
        MachineEditorExtension(),
        ExtrusionEditorExtension(extrusionArtifacts()),
        SimulationEditorExtension(),
        MachineSimulationEditorExtension(),
        // The processes, in the order their simulation sessions and domain contributors start.
        PressBrakeEditorExtension(),
        ScrewdrivingEditorExtension(),
        WeldingEditorExtension(),
        PrintingEditorExtension(),
        FoamEditorExtension(),
        BimEditorExtension(),
        AecBuildingExtension(),
        FramingEditorExtension(),
        CabinetryEditorExtension(),
        HobberEditorExtension(),
        HumanEditorExtension(),
        InspectionCameraExtension(),
        CabinetryCncExtension()
      ]);
  }

  /** What the extrusion editor builds its frames with. */
  static function extrusionArtifacts():ExtrusionArtifacts
    return ExtrusionArtifacts(MachineArtifacts(), SceneArtifactValidators.validation());

  /** Loading and materializing the projects of the built-in composition. */
  public static function projects():ProjectLibrary
    return ContributedProjects(MachineArtifacts(), SceneArtifactValidators.all(),
      RecipeDocuments.materializerReconciler(extrusionArtifacts()));

  /** The simulation the shell builds, steps and presents its documents with. */
  public static function shellSimulation(plugins:EditorPluginBundle, backgroundPacing:Bool):ShellSimulation {
    final runtime = MachineSimulationEditorExtension.createSimulation(plugins);
    runtime.backgroundPacing = backgroundPacing;
    return EditorShellSimulation(runtime, CncJobCapability.of);
  }

  /** A document owned by the setup script `reference`, with any saved overrides. */
  public static function scriptedDocument(reference:String, ?record:ScriptOwnershipRecord,
      ?document:EditorDocument):ScriptedDocument
    return ScriptOwnership(reference, record, document);

  public static function setupScripts():Array<String> return SetupScriptRegistry.references();

  /** Attaches the machine jobs that a generated project carries. */
  public static function attachGeneratedJobs(session:DocumentSessionSurface, generated:GeneratedScene):Void {
    final contributors = SessionContributors(session);
    final cnc = MachineJobs.cncJob(generated);
    if (cnc != null) _ = contributors.attachCapability(CncJobCapability.KIND, CncJobCapability(cnc));
    final printing = MachineJobs.printJob(generated);
    if (printing != null) _ = contributors.attachCapability(PrintJobCapability.KIND, PrintJobCapability(printing));
    final wire = MachineJobs.wireJob(generated);
    if (wire != null) _ = contributors.attachCapability(WireCutJobCapability.KIND, WireCutJobCapability(wire));
  }

  public static function hasProjectVariants(session:DocumentSessionSurface):Bool {
    final variants = ProjectVariantSessions.of(session);
    return variants != null && variants.availableVariants.length > 0;
  }

  /** Opens a saved worker example and steps or starts its simulation. */
  public static function enableWorkerDemo(host:LaunchHost, advanceTicks:Int, realtime:Bool, document:String):Void
    HumanLaunchContributor.enableWorkerDemo(host, advanceTicks, realtime, document);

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

/** `BuiltinWorkbenches` as the editor shell takes it. */
private class BuiltinComposition implements EditorComposition {
  public function new() {}

  public function defaultBundle():EditorPluginBundle return BuiltinWorkbenches.defaultBundle();

  public function projects():ProjectLibrary return BuiltinWorkbenches.projects();

  public function shellSimulation(plugins:EditorPluginBundle, backgroundPacing:Bool):ShellSimulation
    return BuiltinWorkbenches.shellSimulation(plugins, backgroundPacing);

  public function scriptedDocument(reference:String, record:Null<ScriptOwnershipRecord>,
      document:Null<EditorDocument>):ScriptedDocument
    return BuiltinWorkbenches.scriptedDocument(reference, record, document);

  public function setupScripts():Array<String> return BuiltinWorkbenches.setupScripts();

  public function attachGeneratedJobs(session:DocumentSessionSurface, generated:GeneratedScene):Void
    BuiltinWorkbenches.attachGeneratedJobs(session, generated);

  public function hasProjectVariants(session:DocumentSessionSurface):Bool
    return BuiltinWorkbenches.hasProjectVariants(session);

  public function enableWorkerDemo(host:LaunchHost, advanceTicks:Int, realtime:Bool, document:String):Void
    BuiltinWorkbenches.enableWorkerDemo(host, advanceTicks, realtime, document);
}
