import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.TypedProperty;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.machine.milling.MillSpindleDrivePart;
import materia.project.SceneArtifact;

/** Exercise the actual saved-document preview callback, rather than only a recipe factory. */
class MillMotorPreviewChecks {
  public static function main():Void {
    materia.machine.milling.MillingComponents.registerDefault();
    MachineKitRecipes.register();
    final c = MillMotorStudy.context();
    final document = Document();
    final selected = MillMotorStudy.selection(c.frame, "ELM2M-2000LB130F-H", 80, 25);
    final definition = MachineKitDocuments.define(document,
      MillSpindleDrivePart.recipeType(),
      MillMotorStudy.selection(c.frame).values());
    // The editor marks definition defaults as user edits; unedited old source
    // defaults are intentionally replaced by fresh source during reconciliation.
    definition.setUserEditedTypedDefault("motor", "ELM2M-2000LB130F-H");
    definition.setUserEditedTypedDefault("motorTeeth", 80);
    definition.setUserEditedTypedDefault("spindleTeeth", 25);
    definition.setUserEditedTypedDefault("faceZ", selected.face());
    final instance = document.createInstance("spindle/motorCarrier", definition);
    instance.restoreProperty("machinekit.occurrence",
      TypedProperty.text("machinekit.occurrence", "spindle/motorCarrier"));
    final saved = DocumentCodec.encode(document);
    MachineKitRecipes.forget(document);
    document.close();
    final fresh = Document();
    final freshDefinition = MachineKitDocuments.define(fresh,
      MillSpindleDrivePart.recipeType(),
      MillMotorStudy.selection(c.frame).values());
    final freshInstance = fresh.createInstance("spindle/motorCarrier", freshDefinition);
    final messages:Array<String> = [];
    freshInstance.restoreProperty("machinekit.occurrence",
      TypedProperty.text("machinekit.occurrence", "spindle/motorCarrier"));
    MachineKitRecipes.reconcileDocument(fresh, saved, messages);
    final rebuilt = MachineKitRecipes.component(freshInstance);
    if (rebuilt.values().token("motor")
      != "ELM2M-2000LB130F-H") {
      throw "Motor recipe reconciliation failed: " + materia.project.CanonicalJson.write({
        values: rebuilt.values().token("motor"),
        messages: messages
      });
    }
    MachineKitRecipes.forget(fresh);
    fresh.close();
    println("Drive recipe reconciliation passed before rendering");
    if (std.process.Environment.variable("MILL_MOTOR_RECIPE_ONLY") == "1") return;
    final bytes = MillMotorStudy.preview(saved);
    final scene = SceneArtifact.decode(bytes);
    var found = false;
    for (part in scene.parts) {
      if (part.name == "ELM2M-2000LB130F-H") found = true;
    }
    if (!found) {
      throw "Saved motor selection did not rebuild the visible model: "
        + materia.project.CanonicalJson
        .write([for (p in scene.parts) if (p.id.contains("motor") || p.name.contains("ELM")) {
          id: p.id, name: p.name
        }]);
    }
    final assemblyDefinition = scene.assemblyDefinition;
    final recipeDocument = scene.recipeDocument;
    if (assemblyDefinition == null || recipeDocument == null || scene.recipeDiagnostics == null
      || scene.recipeDiagnostics.length == 0) {
      throw "Editable preview lost its recipe or engineering findings";
    }
    final state = AssemblyState(assemblyDefinition);
    state.setJoint("spindle/rotor-turn", 3.2);
    state.forwardKinematics();
    if (Math.abs(state.joint("spindle/motor-turn") - 1) > 1e-8) throw "Preview lost edited pulley ratio";
    final reopened = DocumentCodec.decode(recipeDocument, false, false);
    var retained = false;
    for (element in reopened.allElements()) {
      if (element.kind == "instance") {
        final editable = cast(element, InstanceElement);
        final part = MachineKitRecipes.component(editable);
        if (part.values().token("motor") == "ELM2M-2000LB130F-H") retained = true;
      }
    }
    MachineKitRecipes.forget(reopened);
    reopened.close();
    if (!retained) throw "Returned document lost selected motor";
    final output = std.process.Environment.variable("MILL_MOTOR_PREVIEW_OUTPUT");
    if (output != null) std.fs.Files.write(output, bytes).unwrap();
    println('Editable mill preview: ${scene.parts.length} render parts; motor, ratio and recipe round-trip passed');
  }
}
