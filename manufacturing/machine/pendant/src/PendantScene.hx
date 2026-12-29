package materia.machine.pendant;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.project.SceneArtifact.SceneArtifactData;

/**
 * The reference pendant as a scene: geometry from the recorded steps, which the source map lists, and an editable recipe
 * for the case's size. `savedDocument` is the recipe as the editor last saved it; its values win over the defaults, so
 * editing the plate's inputs in the Inspector regenerates the whole pendant.
 */
class PendantScene {
  /** The occurrence whose Inspector carries the case's inputs. */
  public static inline final RECIPE_OCCURRENCE:String = "case/plate";

  /**
   * The pendant of a machine: `machine` is the scene's root and the pendant is included in it under `PendantMachine.ACCESSORY` at
   * `pose`, serving `operator` (or, without one, the profile derived from the machine's joints) and jogging the machine's joints
   * (see `PendantMachine.attachedTo`).
   */
  public static function attach(root:MachineAssembly,
      pose:AssemblyFrame,
      ?savedDocument:String,
      ?operator:materia.machine.operator.OperatorProfile,
      ?axisJoints:Map<String, String>):SceneArtifactData {
    return build(savedDocument, PendantMachine.attachedTo(root, operator, axisJoints), root, pose);
  }

  /** The pendant alone, or (with `root` and `pose`) included in the machine `root`; `machine` says whose pendant it is. */
  public static function build(?savedDocument:String,
      ?machine:PendantMachine,
      ?root:MachineAssembly,
      ?pose:AssemblyFrame):SceneArtifactData {
    final prefix = machine?.prefix ?? "";
    final recipeOccurrence = prefix + RECIPE_OCCURRENCE;
    materia.machine.hmi.HmiComponents.registerDefault();
    PendantComponents.registerDefault();
    MachineKitRecipes.register();
    final recipe = Document();
    try {
      final definition = MachineKitDocuments.define(recipe, PendantCasePlate.recipeType());
      final instance = recipe.createInstance(recipeOccurrence, definition);
      instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", recipeOccurrence));
      final diagnostics:Array<String> = [];
      if (savedDocument != null) MachineKitRecipes.reconcileDocument(recipe, savedDocument, diagnostics);
      final size:PendantSize = {
        width: instance.resolved("width"),
        height: instance.resolved("height"),
        thickness: instance.resolved("thickness"),
        wall: instance.resolved("wall"),
        depth: instance.resolved("depth")
      };
      final problems = ReferencePendant.layout(size, false, machine).problems();
      if (problems.length > 0) throw "The pendant does not fit its controls: " + problems.join("; ");
      var assembly = ReferencePendant.assembly(ReferencePendant.pendantCase(size, false, machine));
      if (root != null) {
        root.include(PendantMachine.ACCESSORY, assembly, pose);
        assembly = root;
      }
      final scene = AssemblyPreview.scene(assembly, root == null ? "pendant" : "machine-with-pendant");
      final assemblyDefinition = scene.assemblyDefinition;
      if (assemblyDefinition == null) throw "Pendant scene did not build an assembly definition";
      final updated:SceneArtifactData = {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: scene.assemblyState,
        presentation: PendantPresentation.build(assemblyDefinition, prefix),
        recipeDocument: DocumentCodec.encode(recipe),
        recipeDiagnostics: diagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing,
        wireCutting: scene.wireCutting
      };
      MachineKitRecipes.forget(recipe);
      recipe.close();
      return updated;
    } catch (error:Exception) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
      throw error;
    }
  }
}
