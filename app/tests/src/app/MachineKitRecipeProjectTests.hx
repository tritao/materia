package app;

import app.project.ProjectDocumentSession;
import app.scene.EditorScene.EditorSceneObject;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.ElementId;
import materia.cad.parametric.InstanceElement;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ui.ExtrusionFrameEditing;
import materia.machine.extrusion.ui.RecipeDocuments;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Focused generated-project persistence check for editable MachineKit recipes. */
class MachineKitRecipeProjectTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function occurrence(document:materia.cad.parametric.Document, id:String):Null<InstanceElement> {
    for (element in document.allElements()) {
      if (element.kind == "instance") {
        final property = element.property("machinekit.occurrence");
        if (property != null && property.value == id) return cast(element, InstanceElement);
      }
    }
    return null;
  }

  static function json(text:String):JsonObject {
    final obj = Json.parse(text).unwrap().asObject();
    if (obj == null) throw "Expected JSON object";
    return obj;
  }

  static function jsonText(value:JsonObject):String return Json.print(JsonValue.Object(value));

  static function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
    final fields:Array<JsonField> = [];
    var replaced = false;
    for (f in obj) {
      if (f.name == name) {
        fields.push(JsonField(name, value));
        replaced = true;
      } else {
        fields.push(f);
      }
    }
    if (!replaced) fields.push(JsonField(name, value));
    return JsonObject.of(fields);
  }

  static function definitionIdOf(root:JsonObject, occurrenceId:String):String {
    final elements = root.array("elements");
    if (elements != null) {
      for (entry in elements) {
        final element = entry.asObject();
        if (element == null || element.string("kind") != "instance") continue;
        final properties = element.array("properties");
        if (properties != null) {
          for (propEntry in properties) {
            final property = propEntry.asObject();
            if (property != null && property.string("name") == "machinekit.occurrence"
              && property.string("value") == occurrenceId) {
              final defId = element.string("definition");
              if (defId != null) return defId;
            }
          }
        }
      }
    }
    throw 'Recipe occurrence "$occurrenceId" not found in saved document';
  }

  static function updateDefinition(root:JsonObject, occurrenceId:String,
      transform:(JsonObject) -> JsonObject):JsonObject {
    final targetId = definitionIdOf(root, occurrenceId);
    final definitions = root.array("definitions");
    if (definitions == null) throw "Missing definitions";
    final next:Array<JsonValue> = [];
    var found = false;
    for (entry in definitions) {
      final definition = entry.asObject();
      if (definition != null && definition.string("id") == targetId) {
        next.push(JsonValue.Object(transform(definition)));
        found = true;
      } else {
        next.push(entry);
      }
    }
    if (!found) throw 'Definition "$targetId" not found in saved document';
    return withField(root, "definitions", JsonValue.List(next));
  }

  static function updateInput(definition:JsonObject, name:String, transform:(JsonObject) -> JsonObject):JsonObject {
    final inputs = definition.array("inputs");
    if (inputs == null) throw "Missing definition inputs";
    final next:Array<JsonValue> = [];
    var found = false;
    for (entry in inputs) {
      final input = entry.asObject();
      if (input != null && input.string("name") == name) {
        next.push(JsonValue.Object(transform(input)));
        found = true;
      } else {
        next.push(entry);
      }
    }
    if (!found) throw 'Input "$name" not found in saved definition';
    return withField(definition, "inputs", JsonValue.List(next));
  }

  static function changedDefault(text:String,
      occurrenceId:String, name:String, value:JsonValue, editedByUser:Bool):String {
    final root = updateDefinition(json(text), occurrenceId,
      def -> updateInput(def, name,
      input -> withField(withField(input, "value", value), "editedByUser", JsonValue.Bool(editedByUser))));
    return jsonText(root);
  }

  static function countDiagnostic(diagnostics:Array<String>, fragment:String):Int {
    var count = 0;
    for (diagnostic in diagnostics) {
      if (diagnostic.contains(fragment)) count++;
    }
    return count;
  }

  static function hasDiagnostic(diagnostics:ReadonlyArray<String>, fragment:String):Bool {
    for (diagnostic in diagnostics) {
      if (diagnostic.contains(fragment)) return true;
    }
    return false;
  }

  static function assertReconciledLoads(freshText:String, savedText:String, diagnostic:String):String {
    final diagnostics:Array<String> = [];
    final result = MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
    check(hasDiagnostic(diagnostics, diagnostic), 'reconciliation reports "$diagnostic"');
    final loaded = DocumentCodec.decode(result.text);
    loaded.close();
    return result.text;
  }

  static function reconciliationRegressions(sourceText:String):Void {
    final changedSource = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6000"), false);
    var diagnostics:Array<String> = [];
    var result = MachineKitRecipes.reconcile(changedSource, sourceText, diagnostics);
    var loaded = DocumentCodec.decode(result.text);
    check(Present.of(occurrence(loaded, "bearingB")).resolvedToken("designation") == "6000",
      "source default changes replace an untouched saved default");
    loaded.close();

    final changedAgain = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6001"), false);
    final userEdit = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6000"), true);
    diagnostics = [];
    result = MachineKitRecipes.reconcile(changedAgain, userEdit, diagnostics);
    loaded = DocumentCodec.decode(result.text);
    check(Present.of(occurrence(loaded, "bearingB")).resolvedToken("designation") == "6000",
      "an explicitly edited default wins over a later source change");
    loaded.close();

    final savedDocument = DocumentCodec.decode(sourceText);
    var firstScrew:InstanceElement = Present.of(occurrence(savedDocument, "screw1"));
    var secondScrew:InstanceElement = Present.of(occurrence(savedDocument, "screw2"));
    final secondLength = secondScrew.resolved("length");
    final newLength = firstScrew.resolved("length") + 2;
    firstScrew.makeUnique("screw1 saved length");
    savedDocument.definition(firstScrew.definitionId).setUserEditedDefault("length", newLength);
    final uniqueSavedText = DocumentCodec.encode(savedDocument);
    savedDocument.close();
    diagnostics = [];
    result = MachineKitRecipes.reconcile(sourceText, uniqueSavedText, diagnostics);
    loaded = DocumentCodec.decode(result.text);
    firstScrew = Present.of(occurrence(loaded, "screw1"));
    secondScrew = Present.of(occurrence(loaded, "screw2"));
    check(firstScrew.resolved("length") == newLength && secondScrew.resolved("length") == secondLength
      && firstScrew.definitionId.value != secondScrew.definitionId.value,
      "a makeUnique length edit remains isolated to screw1 after reload");
    loaded.close();

    final newInputSource = updateDefinition(json(sourceText), "bearingB", def -> {
      final inputs = (def.array("inputs") ?? []).copy();
      inputs.push(JsonValue.Object(JsonObject.of([
        JsonField("name", JsonValue.Text("newClearance")),
        JsonField("kind", JsonValue.Text("length")),
        JsonField("unit", JsonValue.Text("mm")),
        JsonField("value", JsonValue.Number(0.25)),
        JsonField("allowedValues", JsonValue.Null),
        JsonField("editedByUser", JsonValue.Bool(false))
      ])));
      withField(def, "inputs", JsonValue.List(inputs));
    });
    assertReconciledLoads(jsonText(newInputSource), sourceText, "new input \"newClearance\"");

    final removedInputSaved = updateDefinition(json(sourceText), "bearingB", def -> {
      final inputs = (def.array("inputs") ?? []).copy();
      inputs.push(JsonValue.Object(JsonObject.of([
        JsonField("name", JsonValue.Text("obsoleteClearance")),
        JsonField("kind", JsonValue.Text("length")),
        JsonField("unit", JsonValue.Text("mm")),
        JsonField("value", JsonValue.Number(0.25)),
        JsonField("allowedValues", JsonValue.Null),
        JsonField("editedByUser", JsonValue.Bool(false))
      ])));
      withField(def, "inputs", JsonValue.List(inputs));
    });
    assertReconciledLoads(sourceText, jsonText(removedInputSaved), "obsoleteClearance");

    final droppedRowSource = updateDefinition(json(sourceText), "bearingB",
      def -> updateInput(def, "designation", input -> {
        final allowed = [for (v in (input.array("allowedValues") ?? [])) if (v.asText() != "608") v];
        withField(withField(input, "allowedValues", JsonValue.List(allowed)), "value", JsonValue.Text("6000"));
      }));
    assertReconciledLoads(jsonText(droppedRowSource), sourceText, "is no longer valid");
  }

  static function removeToolInputs(projectText:String):String {
    final project = json(projectText);
    final savedText = project.string("recipeDocument");
    if (savedText == null) throw "Missing recipeDocument";
    final saved = json(savedText);
    final definitions = saved.array("definitions") ?? [];
    var removed = 0;
    final nextDefs:Array<JsonValue> = [];
    for (entry in definitions) {
      final definition = entry.asObject();
      if (definition == null) {
        nextDefs.push(entry);
        continue;
      }
      final inputs = definition.array("inputs") ?? [];
      final kept:Array<JsonValue> = [];
      for (inputEntry in inputs) {
        final input = inputEntry.asObject();
        final name = input?.string("name");
        if (name != null && name.startsWith("tool_")) removed++;
        else kept.push(inputEntry);
      }
      nextDefs.push(JsonValue.Object(withField(definition, "inputs", JsonValue.List(kept))));
    }
    check(removed > 0, "saved recipe fixture contains typed tool inputs");
    final updatedSaved = withField(saved, "definitions", JsonValue.List(nextDefs));
    return jsonText(withField(project, "recipeDocument", JsonValue.Text(jsonText(updatedSaved))));
  }

  /** A rebuild that fails in an edit, undo or redo leaves both histories on the same step, so trying again works. */
  static function failedRefreshRegressions(sourceManifest:String, generated:MachineScene):Void {
    // A manifest of its own can go missing without touching the checkout; it runs the same generator.
    final manifest = "/tmp/materia-machinekit-replay-" + std.process.Environment.id() + ".project.hxon";
    final generator = Present.of(std.fs.Path.of(sourceManifest).parent()).join("haxeon.toml").toString();
    final source = std.fs.Files.readText(sourceManifest).unwrap();
    final text = source.replace('manifest = "haxeon.toml"', 'manifest = "' + generator + '"');
    check(text != source, "the copied manifest names the generator by its full path");
    std.fs.Files.writeText(manifest, text).unwrap();
    final session = ProjectDocumentSession();
    try {
      session.openGeneratedScene(generated.objects, {
        manifestPath: manifest,
        geometryBySnapshot: generated.geometryBySnapshot,
        assemblyDefinition: generated.assemblyDefinition,
        assemblyState: generated.assemblyState,
        localCentersByDefinition: generated.localCentersByDefinition,
        metresPerUnit: generated.metresPerUnit,
        physical: generated.physical,
        recipeText: generated.recipeDocument
      });
      final target:InstanceElement = Present.of(occurrence(Present.of(RecipeDocuments.of(session)), "bearingB"));
      // The bearings differ in outside diameter; mesh keys also change between equal rebuilds.
      function size():Float {
        final shown = Present.of(session.scene.object("project:bearingB"));
        return Math.max(shown.width, Math.max(shown.height, shown.depth));
      }
      function expectState(designation:String, shown:Float, undoable:Int, redoable:Int, label:String):Void {
        check(target.resolvedToken("designation") == designation,
          '$label: the recipe has ${target.resolvedToken("designation")}, not $designation');
        check(Math.abs(size() - shown) < 1e-6, '$label: the scene shows the recipe');
        check(session.document.history.undoCount == undoable && session.document.history.redoCount == redoable,
          '$label: the editor history is on the same step');
      }
      function expectFailure(action:() -> Void, label:String):Void {
        std.fs.Files.delete(manifest).unwrap();
        var failure:Null<String> = null;
        try action() catch (error:Exception) failure = '$error';
        std.fs.Files.writeText(manifest, text).unwrap();
        check(failure != null && failure.contains(manifest), '$label reports the missing project: $failure');
      }
      final original = target.resolvedToken("designation");
      final originalSize = size();
      ExtrusionFrameEditing.require(session).applyRecipeEdit("First bearing",
        () -> target.setTypedOverride("designation", "6000"));
      final firstSize = size();
      ExtrusionFrameEditing.require(session).applyRecipeEdit("Second bearing",
        () -> target.setTypedOverride("designation", "6001"));
      final secondSize = size();
      check(firstSize > originalSize + 1e-3 && secondSize > firstSize + 1e-3,
        "each edit shows its own bearing");

      expectFailure(() -> {
        session.document.undo();
      }, "a failed undo");
      expectState("6001", secondSize, 2, 0, "after a failed undo");
      check(session.document.undo(), "the undo can be tried again");
      expectState("6000", firstSize, 1, 1, "after the second undo attempt");

      expectFailure(() -> {
        session.document.redo();
      }, "a failed redo");
      expectState("6000", firstSize, 1, 1, "after a failed redo");

      // A refused edit keeps the redo entry, so redo must still bring back the second bearing.
      expectFailure(() -> {
        ExtrusionFrameEditing.require(session).applyRecipeEdit("Refused bearing",
          () -> target.setTypedOverride("designation", original));
      }, "a failed edit");
      expectState("6000", firstSize, 1, 1, "after a failed edit");
      check(session.document.redo(), "the redo can be tried again");
      expectState("6001", secondSize, 2, 0, "after the second redo attempt");

      check(session.document.undo() && session.document.undo(), "both edits undo");
      expectState(original, originalSize, 0, 2, "after undoing everything");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(manifest).isOk()) std.fs.Files.delete(manifest).unwrap();
      throw error;
    }
    session.dispose();
    std.fs.Files.delete(manifest).unwrap();
  }

  public static function main():Int {
    final manifest = tests.TestPaths.of("manufacturing/machine/examples/materia.project.hxon");
    final generated = MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    check(generated.recipeDocument != null, "generated preview carries a recipe document");
    reconciliationRegressions(Present.of(generated.recipeDocument));
    failedRefreshRegressions(manifest, generated);
    final session = ProjectDocumentSession();
    final destination = "/tmp/materia-machinekit-recipe-" + std.process.Environment.id() + ".materia.json";
    final tracePath = destination + ".reconcile-trace";
    try {
      session.openGeneratedScene(generated.objects, {
        manifestPath: manifest,
        geometryBySnapshot: generated.geometryBySnapshot,
        assemblyDefinition: generated.assemblyDefinition,
        assemblyState: generated.assemblyState,
        localCentersByDefinition: generated.localCentersByDefinition,
        metresPerUnit: generated.metresPerUnit,
        physical: generated.physical,
        recipeText: generated.recipeDocument
      });
      final recipe = RecipeDocuments.of(session) ?? throw Exception("Missing generated recipe");
      final bearing = occurrence(recipe, "bearingB");
      check(bearing != null, "bearing instance is editable");
      final target:InstanceElement = Present.of(bearing);
      final beforeObject = session.scene.object("project:bearingB");
      check(beforeObject != null, "bearing appears in the generated scene");
      final beforeObjectValue:EditorSceneObject = Present.of(beforeObject);
      final before = beforeObjectValue.meshSnapshot;
      ExtrusionFrameEditing.require(session).applyRecipeEdit("Change bearing",
        () -> target.setTypedOverride("designation", "6000"));
      check(target.resolvedToken("designation") == "6000", "app edits the bearing designation");
      final afterObject = session.scene.object("project:bearingB");
      final afterObjectValue:EditorSceneObject = Present.of(afterObject);
      check(afterObjectValue.meshSnapshot != before, "app refreshes geometry after a recipe edit");
      session.save(destination);
      check(std.fs.Files.readText(destination).unwrap().contains("recipeDocument"),
        "saved project retains the editable recipe document");
      // Simulate a project saved before typed tool inputs were added. Reconciliation
      // must preserve its existing edits and leave new definition inputs at defaults.
      std.fs.Files.writeText(destination, removeToolInputs(std.fs.Files.readText(destination).unwrap())).unwrap();
      session.open(destination);
      final reopened = RecipeDocuments.of(session) ?? throw Exception("Missing reopened recipe");
      final persisted = occurrence(reopened, "bearingB")?.resolvedToken("designation") == "6000";
      check(persisted, "reopened project retains edited dimensions");
      final project = json(std.fs.Files.readText(destination).unwrap());
      final savedRecipeText = project.string("recipeDocument");
      if (savedRecipeText == null) throw "Missing recipeDocument";
      final saved = json(savedRecipeText);
      final elements = saved.array("elements") ?? [];
      var bearingA:Null<JsonObject> = null;
      final kept:Array<JsonValue> = [];
      for (entry in elements) {
        var record = entry.asObject();
        if (record == null) {
          kept.push(entry);
          continue;
        }
        final name = record.string("name");
        if (name == "ring") continue; // The current source now has an extra part.
        if (name == "bearingA") bearingA = record;
        if (name == "bearingB") record = withField(record, "name", JsonValue.Text("bearingA"));
        kept.push(JsonValue.Object(record));
      }
      check(bearingA != null, "test bearing source exists");
      final orphanBase:JsonObject = Present.of(bearingA);
      final orphanProps:Array<JsonValue> = [];
      for (propEntry in (orphanBase.array("properties") ?? [])) {
        final prop = propEntry.asObject();
        if (prop != null && prop.string("name") == "machinekit.occurrence")
          orphanProps.push(JsonValue.Object(withField(prop, "value", JsonValue.Text("removed-from-source"))));
        else orphanProps.push(propEntry);
      }
      final orphan = withField(withField(withField(orphanBase, "id", JsonValue.Text(ElementId().value)), "name",
        JsonValue.Text("removed-from-source")), "properties", JsonValue.List(orphanProps));
      kept.push(JsonValue.Object(orphan));
      final savedWithOrphan = withField(saved, "elements", JsonValue.List(kept));
      std.fs.Files.writeText(destination,
        jsonText(withField(project, "recipeDocument", JsonValue.Text(jsonText(savedWithOrphan))))).unwrap();
      session.open(destination);
      final reconciled = RecipeDocuments.of(session) ?? throw Exception("Missing reconciled recipe");
      check(occurrence(reconciled, "bearingB")?.resolvedToken("designation") == "6000",
        "duplicate names preserve edits through occurrence IDs");
      check(occurrence(Present.of(reconciled), "ring") != null,
        "new source part stays editable after loading older saved recipes");
      check(occurrence(reconciled, "removed-from-source") == null && session.staleEdits().length > 0,
        "removed source part produces a diagnostic");
      check(hasDiagnostic(session.staleEdits(), "no longer exists in source"),
        "removed from source diagnostic reaches the app");
      final dupKept:Array<JsonValue> = [];
      for (entry in kept) {
        final record = entry.asObject();
        if (record != null && record.string("kind") == "instance" && record.string("name") == "bearingA") {
          final nextProps:Array<JsonValue> = [];
          for (propEntry in (record.array("properties") ?? [])) {
            final prop = propEntry.asObject();
            if (prop != null && prop.string("name") == "machinekit.occurrence" && prop.string("value") == "bearingB")
              nextProps.push(JsonValue.Object(withField(prop, "value", JsonValue.Text("bearingA"))));
            else nextProps.push(propEntry);
          }
          dupKept.push(JsonValue.Object(withField(record, "properties", JsonValue.List(nextProps))));
        } else {
          dupKept.push(entry);
        }
      }
      final savedDup = withField(saved, "elements", JsonValue.List(dupKept));
      std.fs.Files.writeText(destination,
        jsonText(withField(project, "recipeDocument", JsonValue.Text(jsonText(savedDup))))).unwrap();
      var duplicateRejected = false;
      try session.open(destination) catch (_:Exception) duplicateRejected = true;
      check(duplicateRejected, "duplicate occurrence IDs are rejected on load");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(destination).isOk()) std.fs.Files.delete(destination).unwrap();
      if (std.fs.Files.metadata(tracePath).isOk()) std.fs.Files.delete(tracePath).unwrap();
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(destination).isOk()) std.fs.Files.delete(destination).unwrap();
    if (std.fs.Files.metadata(tracePath).isOk()) std.fs.Files.delete(tracePath).unwrap();
    return 0;
  }
}
