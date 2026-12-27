import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.TypedProperty;
import machinekit.assembly.AssemblyPreview;
import machinekit.document.MachineKitDocuments;
import machinekit.document.MachineKitRecipes;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Editable recipe instances use Materia's existing Inspector and undo history. */
class ExtrusionFramePreview {
  public static function preview(?savedDocument:String):Bytes {
    machinekit.extrusion.ExtrusionComponents.registerDefault();
    var frame = new ExtrusionFrame();
    var doc = new Document();
    try {
      for (entry in frame.components()) {
        var recipe = entry.component.type;
        if (recipe == null) throw 'Missing recipe type for "${entry.id}"';
        var definition = MachineKitDocuments.define(doc, recipe, entry.component.values());
        var instance = doc.createInstance(entry.id, definition);
        instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", entry.id));
      }
      var diagnostics = [
        "Extrusion interfaces await drawing verification. Internal sections, mass and stiffness are approximate."
      ];
      if (savedDocument != null) MachineKitRecipes.reconcileDocument(doc, savedDocument, diagnostics);
      var overrides = new Map<String, machinekit.component.MachineComponent>();
      for (element in doc.allElements()) {
        if (element.kind == "instance") {
          var instance = cast(element, cadkit.parametric.InstanceElement);
          overrides.set(instance.name, MachineKitRecipes.component(instance));
        }
      }
      frame = new ExtrusionFrame(overrides);
      var baseScene = AssemblyPreview.scene(frame, "extrusion-frame");
      var scene:materia.project.SceneArtifact.SceneArtifactData = {
        sheets: baseScene.sheets,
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
      var result = SceneArtifact.encode(scene);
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
    var scene = SceneArtifact.decode(preview());
    if (scene.assemblyDefinition == null || scene.assemblyDefinition.occurrences.length != 15)
      throw "Extrusion frame has missing parts";
    println("Extrusion frame: 15 parts with editable recipes");
  }
}
