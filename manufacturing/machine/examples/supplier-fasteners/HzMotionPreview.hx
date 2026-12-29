import std.bytes.Bytes;
import materia.cad.modeling.AssemblyModel;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.catalog.HzMotionCatalog;
import materia.machine.component.MassProperties;
import materia.machine.motion.HzMotionParts;
import materia.machine.motion.MotorMount;
import materia.machine.component.MassProperties.MassSource;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.assembly.AssemblyFrames as F;

/** Visible drawing catalog and worked Y stack. Unknown masses are isolated to
 * explicit visual estimates here; engineering massProperties() still rejects them.
 */
class HzMotionPreview {
  static function scene(assembly:MachineAssembly, id:String):SceneArtifactData {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final parts:Array<SceneArtifactPart> = [];
    final messages:Array<String> = [
      "HZMotion study: verified BK12-C/BF12/BF15 supplier interfaces; other parts remain drawing geometry.",
      "Catalog/preview is not a manufacturing release or verified motor/drive selection."
    ];
    for (m in assembly.components()) {
      final geometry = m.component.geometry();
      var mass:MassProperties;
      if ((m.component is MotorMount)) {
        final supplier = cast(m.component, MotorMount);
        if (supplier.spec.massKg == null) {
          final physical = geometry.massProperties();
          mass = MassProperties(physical.volume * 1e-9 * 7850, physical.centerOfMass, Computed(Preview));
          messages.push(m.id
            + ": unpublished mass; preview uses a steel-volume estimate only. Engineering mass API rejects this estimate.");
        } else {
          mass = supplier.massProperties();
        }
      } else {
        mass = m.component.massProperties();
      }
      parts.push(AssemblyPreview.part(m.id, m.component.description, geometry, m.component.materialId,
        {massProperties: mass}));
    }
    return {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: model.definition(id),
      recipeDiagnostics: messages
    };
  }
  public static function preview(?savedDocument:String):Bytes {
    MachineKitRecipes.register();
    final document = Document();
    try {
      final assembly = MachineAssembly();
      var i = 0;
      assembly.group("Motion samples");
      for (name in HzMotionCatalog.models()) {
        final component = HzMotionParts.of(name, true);
        final values = component.values();
        final componentType = component.componentType();
        if (componentType == null) throw 'Missing component type for $name';
        final definition = MachineKitDocuments.define(document, componentType, values);
        final instance = document.createInstance('catalog$i', definition);
        instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", 'catalog$i'));
        i++;
      }
      final diagnostics:Array<String> = [];
      if (savedDocument != null) MachineKitRecipes.reconcileDocument(document, savedDocument, diagnostics);
      i = 0;
      for (element in document.allElements()) {
        if (element.kind == "instance") {
          final instance = cast(element, materia.cad.parametric.InstanceElement);
          final component = MachineKitRecipes.component(instance);
          assembly.addComponent('catalog$i', component, F.translation((i % 3) * 160, 0, Math.floor(i / 3) * 180));
          i++;
        }
      }
      var result = scene(assembly, "hzmotion-drawing-catalog");
      result = {
        extensions: result.extensions,
        lengthUnit: result.lengthUnit,
        metresPerUnit: result.metresPerUnit,
        parts: result.parts,
        assemblyDefinition: result.assemblyDefinition,
        assemblyState: result.assemblyState,
        presentation: result.presentation,
        recipeDocument: DocumentCodec.encode(document),
        recipeDiagnostics: result.recipeDiagnostics,
        machining: result.machining,
        mobileBase: result.mobileBase,
        missions: result.missions,
        robotTools: result.robotTools,
        robotSensors: result.robotSensors,
        machineMotion: result.machineMotion,
        controllers: result.controllers,
        signals: result.signals,
        project: result.project,
        printing: result.printing,
        wireCutting: result.wireCutting
      };
      final recipeDiagnostics = result.recipeDiagnostics ?? [];
      for (message in diagnostics) recipeDiagnostics.push(message);
      result.recipeDiagnostics = recipeDiagnostics;
      final bytes = SceneArtifact.encode(result);
      MachineKitRecipes.forget(document);
      document.close();
      return bytes;
    } catch (e:Exception) {
      MachineKitRecipes.forget(document);
      document.close();
      throw e;
    }
  }
  public static function axisPreview():Bytes {
    final result = scene(HzMotionAxis(), "hzmotion-y-drive");
    final recipeDiagnostics = result.recipeDiagnostics ?? [];
    recipeDiagnostics.push("BF12 uses the supplier housing and bearing; its DIN 471 ring is its own part, installed in the groove.");
    recipeDiagnostics.push("Requires the HZMotion 51 mm screw-end profile; existing Vallder 54 mm end is not substituted.");
    recipeDiagnostics.push("Coupling is a reference geometry. Thread engagement, bearing preload, guides and actual mill placement remain unqualified.");
    result.recipeDiagnostics = recipeDiagnostics;
    return SceneArtifact.encode(result);
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT to the repository root";
    final dir = root + "/build/suppliers/hzmotion";
    if (!std.fs.Files.metadata(dir).isOk()) std.fs.Files.createDirectory(dir).unwrap();
    final gallery = preview();
    final decoded = SceneArtifact.decode(gallery);
    final decodedRecipe = decoded.recipeDocument;
    if (decoded.parts.length != HzMotionCatalog.models().length
      || decodedRecipe == null) {
      throw "Catalog preview lost editable parts";
    }
    final reopened = preview(decodedRecipe);
    final second = SceneArtifact.decode(reopened);
    if (second.parts.length != HzMotionCatalog.models().length) throw "Saved catalog reconstruction changed part count";
    final editedDocument = DocumentCodec.decode(decodedRecipe, false, false);
    var edited = false;
    for (element in editedDocument.allElements()) {
      if (element.kind == "instance" && element.name == "catalog1") {
        final instance = cast(element, materia.cad.parametric.InstanceElement);
        final definition = editedDocument.definition(instance.definitionId);
        definition.setUserEditedTypedDefault("model", "M80E-BK15-C");
        definition.setUserEditedTypedDefault("bearingGrade", "C4");
        edited = true;
      }
    }
    if (!edited) throw "Missing editable catalog occurrence";
    final editedSaved = DocumentCodec.encode(editedDocument);
    MachineKitRecipes.forget(editedDocument);
    editedDocument.close();
    final editedScene = SceneArtifact.decode(preview(editedSaved));
    var changed = false;
    for (part in editedScene.parts) {
      if (part.id == "catalog1" && part.name.contains("M80E-BK15-C")) changed = true;
    }
    if (!changed) throw "Saved model selection did not rebuild visible geometry";
    final editedRecipe = editedScene.recipeDocument;
    if (editedRecipe == null) throw "Saved preview lost editable recipe document";
    final returned = DocumentCodec.decode(editedRecipe, false, false);
    var retained = false;
    for (element in returned.allElements()) {
      if (element.kind == "instance" && element.name == "catalog1") {
        final instance = cast(element, materia.cad.parametric.InstanceElement);
        final part = MachineKitRecipes.component(instance);
        if (part.values().token("model") == "M80E-BK15-C" && part.values().token("bearingGrade") == "C4")
          retained = true;
      }
    }
    MachineKitRecipes.forget(returned);
    returned.close();
    if (!retained) throw "Saved preview lost selected model or bearing grade";
    std.fs.Files.write(dir + "/catalog.mtrg", gallery).unwrap();
    std.fs.Files.write(dir + "/y-drive.mtrg", axisPreview()).unwrap();
    println("HZMotion gallery, saved preview and Y-drive artifacts passed");
  }
}
