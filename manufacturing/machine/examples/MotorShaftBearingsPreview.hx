import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.ComponentDetail;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.LengthUnit;
import std.bytes.Bytes;

/** Materia project entrypoint for the MachineKit motor/shaft/bearing assembly. */
class MotorShaftBearingsPreview {
  /** Editable document for every registered part occurrence in the example. */
  public static function document():Document {
    final result = Document();
    final example = MotorShaftBearings();
    final definitions = Map<String, materia.cad.parametric.Definition>();
    for (entry in example.components()) {
      final recipe = entry.component.type;
      if (recipe == null) continue;
      final identity = recipe.key(entry.component.values());
      var definition = definitions.get(identity);
      if (definition == null) {
        definition = MachineKitDocuments.define(result, recipe, entry.component.values());
        definitions.set(identity, definition);
      }
      final instance = result.createInstance(entry.id, definition);
      instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", entry.id));
    }
    return result;
  }

  /** A saved document can be edited and passed back to rebuild the viewport. */
  public static function preview(?savedDocument:String):Bytes {
    MachineKitRecipes.register();
    final editable = document();
    try {
      final diagnostics:Array<String> = [];
      if (savedDocument != null) {
        MachineKitRecipes.reconcileDocument(editable, savedDocument, diagnostics);
      }
      final result = previewDocument(editable, diagnostics);
      MachineKitRecipes.forget(editable);
      editable.close();
      return result;
    } catch (error:Exception) {
      MachineKitRecipes.forget(editable);
      editable.close();
      throw error;
    }
  }

  static function previewDocument(editable:Document, diagnostics:Array<String>):Bytes {
    final example = MotorShaftBearings();
    final instances = Map<String, InstanceElement>();
    for (element in editable.allElements()) {
      if (element.kind == "instance") {
        final instance = cast(element, InstanceElement);
        final identity = instance.property("machinekit.occurrence");
        final id:String = identity == null ? instance.name : cast(identity.value, String);
        if (instances.exists(id)) throw 'Duplicate MachineKit occurrence "$id"';
        instances.set(id, instance);
      }
    }
    final model = example.assembly(instances);
    final parts:Array<SceneArtifactPart> = [];
    final definitionByOccurrence = Map<String, String>();
    final definitionByIdentity = Map<String, String>();
    for (entry in example.components()) {
      final instance = instances.get(entry.id);
      final identity = if (instance == null) {
        entry.component.designation;
      } else {
        final component = MachineKitRecipes.component(instance);
        final recipe = component.type;
        if (recipe == null) throw 'Missing recipe type for "${entry.id}"';
        instance.definitionId.value + ":" + recipe.key(component.values());
      };
      var definitionId = definitionByIdentity.get(identity);
      if (definitionId == null) {
        definitionId = entry.id;
        definitionByIdentity.set(identity, definitionId);
        if (instance == null) {
          parts.push(AssemblyPreview.part(definitionId,
            entry.component.designation,
            entry.component.geometry(ComponentDetail.Preview),
            entry.component.materialId));
        } else {
          final component = MachineKitRecipes.component(instance);
          parts.push(AssemblyPreview.part(definitionId,
            component.designation,
            Part(editable.definitionOutput(instance, "body").cloneShape()),
            component.materialId));
        }
      }
      definitionByOccurrence.set(entry.id, definitionId);
    }
    for (bearingId in ["bearingA", "bearingB"]) {
      final shieldId = bearingId + "-shields";
      model.add(shieldId);
      model.connector(shieldId, "front", AssemblyFrames.axial(0, 0, 0));
      model.mate(shieldId + "-seat", "fixed", bearingId, "front", shieldId, "front");
      definitionByOccurrence.set(shieldId, "bearingA-shields");
      if (bearingId == "bearingA") {
        parts.push(AssemblyPreview.part(shieldId,
          example.bearing.designation + " shields",
          example.bearing.shieldGeometry(),
          "black-oxide"));
      }
    }
    final definition = model.definition("motor-shaft-bearings");
    final state = model.initialState("motor-shaft-bearings").record();
    AssemblyPreview.shareDefinitions(definition, definitionByOccurrence);
    return SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: LengthUnit.metresPerUnit("mm"),
      parts: parts,
      assemblyDefinition: definition,
      assemblyState: state,
      recipeDocument: DocumentCodec.encode(editable),
      recipeDiagnostics: diagnostics
    });
  }

}

function main():Void {
  final scene = SceneArtifact.decode(MotorShaftBearingsPreview.preview());
  final definition = scene.assemblyDefinition;
  if (scene.parts.length != 8
    || definition == null || definition.occurrences.length != 13) {
    throw "Bearing preview has missing render regions";
  }
  for (part in scene.parts) {
    if (part.materialId == null || part.materialDensity == null || part.materialDensity <= 0
      || part.materialSpec == null || part.volume == null || part.volume <= 0 || part.centerOfMass == null
      || part.inertia
      == null || part.inertia.length != 9) {
      throw 'Bearing preview has no resolved material for "${part.id}"';
    }
  }
  var shield:Null<SceneArtifactPart> = null;
  for (part in scene.parts) {
    if (part.id == "bearingA-shields") shield = part;
  }
  if (shield == null || shield.appearance == null
    || shield.appearance.finish != "black-oxide") {
    throw "Bearing preview has no shared shield finish";
  }
  for (bearingId in ["bearingA", "bearingB"]) {
    final shieldId = bearingId + "-shields";
    var attached = false;
    var shared = false;
    for (joint in definition.joints) {
      if (joint.parent == bearingId && joint.child == shieldId) attached = true;
    }
    for (occurrence in definition.occurrences) {
      if (occurrence.id == shieldId
        && occurrence.definition == "bearingA-shields") {
        shared = true;
      }
    }
    if (!attached || !shared) throw 'Bearing shield "$shieldId" does not share its geometry';
  }
  println('Generated ${scene.parts.length} preview regions');
}
