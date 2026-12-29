import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Editable recipe instances use Materia's existing Inspector and undo history. */
class ExtrusionFramePreview {
  public static function preview(?savedDocument:String):Bytes {
    materia.machine.extrusion.ExtrusionComponents.registerDefault();
    var frame = ExtrusionFrame();
    final doc = Document();
    try {
      for (entry in frame.components()) {
        final recipe = entry.component.type;
        if (recipe == null) throw 'Missing recipe type for "${entry.id}"';
        final definition = MachineKitDocuments.define(doc, recipe, entry.component.values());
        final instance = doc.createInstance(entry.id, definition);
        instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", entry.id));
      }
      final diagnostics = [
        "Extrusion interfaces await drawing verification. Internal sections, mass and stiffness are approximate."
      ];
      if (savedDocument != null) MachineKitRecipes.reconcileDocument(doc, savedDocument, diagnostics);
      final overrides = Map<String, materia.machine.component.MachineComponent>();
      for (element in doc.allElements()) {
        if (element.kind == "instance") {
          final instance = cast(element, materia.cad.parametric.InstanceElement);
          overrides.set(instance.name, MachineKitRecipes.component(instance));
        }
      }
      frame = ExtrusionFrame(overrides);
      final baseScene = AssemblyPreview.scene(frame, "extrusion-frame");
      final scene:materia.project.SceneArtifact.SceneArtifactData = {
        extensions: baseScene.extensions,
        lengthUnit: baseScene.lengthUnit,
        metresPerUnit: baseScene.metresPerUnit,
        parts: baseScene.parts,
        assemblyDefinition: baseScene.assemblyDefinition,
        assemblyState: baseScene.assemblyState,
        presentation: baseScene.presentation,
        recipeDocument: DocumentCodec.encode(doc),
        recipeDiagnostics: diagnostics,
        machining: baseScene.machining,
        mobileBase: baseScene.mobileBase,
        missions: baseScene.missions,
        robotTools: baseScene.robotTools,
        robotSensors: baseScene.robotSensors,
        machineMotion: baseScene.machineMotion,
        controllers: baseScene.controllers,
        signals: baseScene.signals,
        project: baseScene.project,
        printing: baseScene.printing,
        wireCutting: baseScene.wireCutting
      };
      final result = SceneArtifact.encode(scene);
      MachineKitRecipes.forget(doc);
      doc.close();
      return result;
    } catch (error:Exception) {
      MachineKitRecipes.forget(doc);
      doc.close();
      throw error;
    }
  }

  static function main():Void {
    final scene = SceneArtifact.decode(preview());
    if (scene.assemblyDefinition == null || scene.assemblyDefinition.occurrences.length != 15)
      throw "Extrusion frame has missing parts";
    println("Extrusion frame: 15 parts with editable recipes");
  }
}
