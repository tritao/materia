package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.MateriaProjectRunner;
import app.project.ProjectDocumentSession;
import app.ui.EditorScene.EditorSceneObject;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.ElementId;
import cadkit.parametric.InstanceElement;
import machinekit.document.MachineKitRecipes;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Focused generated-project persistence check for editable MachineKit recipes. */
class MachineKitRecipeProjectTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function occurrence(document:cadkit.parametric.Document, id:String):Null<InstanceElement> {
    for (element in document.allElements()) {
      if (element.kind == "instance") {
        var property = element.property("machinekit.occurrence");
        if (property != null && property.value == id) return cast(element, InstanceElement);
      }
    }
    return null;
  }

  static function json(text:String):JsonObject {
    var obj = Json.parse(text).unwrap().asObject();
    if (obj == null) throw "Expected JSON object";
    return obj;
  }

  static function jsonText(value:JsonObject):String return Json.print(JsonValue.Object(value));

  static function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
    var fields:Array<JsonField> = [];
    var replaced = false;
    for (f in obj) {
      if (f.name == name) {
        fields.push(new JsonField(name, value));
        replaced = true;
      } else {
        fields.push(f);
      }
    }
    if (!replaced) fields.push(new JsonField(name, value));
    return JsonObject.of(fields);
  }

  static function definitionIdOf(root:JsonObject, occurrenceId:String):String {
    var elements = root.array("elements");
    if (elements != null) {
      for (entry in elements) {
        var element = entry.asObject();
        if (element == null || element.string("kind") != "instance") continue;
        var properties = element.array("properties");
        if (properties != null) {
          for (propEntry in properties) {
            var property = propEntry.asObject();
            if (property != null && property.string("name") == "machinekit.occurrence"
              && property.string("value") == occurrenceId) {
              var defId = element.string("definition");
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
    var targetId = definitionIdOf(root, occurrenceId);
    var definitions = root.array("definitions");
    if (definitions == null) throw "Missing definitions";
    var next:Array<JsonValue> = [];
    var found = false;
    for (entry in definitions) {
      var definition = entry.asObject();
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
    var inputs = definition.array("inputs");
    if (inputs == null) throw "Missing definition inputs";
    var next:Array<JsonValue> = [];
    var found = false;
    for (entry in inputs) {
      var input = entry.asObject();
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
    var root = updateDefinition(json(text), occurrenceId,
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
    var diagnostics:Array<String> = [];
    var result = MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
    check(hasDiagnostic(diagnostics, diagnostic), 'reconciliation reports "$diagnostic"');
    var loaded = DocumentCodec.decode(result.text);
    loaded.close();
    return result.text;
  }

  static function reconciliationRegressions(sourceText:String):Void {
    var changedSource = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6000"), false);
    var diagnostics:Array<String> = [];
    var result = MachineKitRecipes.reconcile(changedSource, sourceText, diagnostics);
    var loaded = DocumentCodec.decode(result.text);
    check(Present.of(occurrence(loaded, "bearingB")).resolvedToken("designation") == "6000",
      "source default changes replace an untouched saved default");
    loaded.close();

    var changedAgain = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6001"), false);
    var userEdit = changedDefault(sourceText, "bearingB", "designation", JsonValue.Text("6000"), true);
    diagnostics = [];
    result = MachineKitRecipes.reconcile(changedAgain, userEdit, diagnostics);
    loaded = DocumentCodec.decode(result.text);
    check(Present.of(occurrence(loaded, "bearingB")).resolvedToken("designation") == "6000",
      "an explicitly edited default wins over a later source change");
    loaded.close();

    var savedDocument = DocumentCodec.decode(sourceText);
    var firstScrew:InstanceElement = Present.of(occurrence(savedDocument, "screw1"));
    var secondScrew:InstanceElement = Present.of(occurrence(savedDocument, "screw2"));
    var secondLength = secondScrew.resolved("length");
    var newLength = firstScrew.resolved("length") + 2;
    firstScrew.makeUnique("screw1 saved length");
    savedDocument.definition(firstScrew.definitionId).setUserEditedDefault("length", newLength);
    var uniqueSavedText = DocumentCodec.encode(savedDocument);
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

    var newInputSource = updateDefinition(json(sourceText), "bearingB", def -> {
      var inputs = (def.array("inputs") ?? []).copy();
      inputs.push(JsonValue.Object(JsonObject.of([
        new JsonField("name", JsonValue.Text("newClearance")),
        new JsonField("kind", JsonValue.Text("length")),
        new JsonField("unit", JsonValue.Text("mm")),
        new JsonField("value", JsonValue.Number(0.25)),
        new JsonField("allowedValues", JsonValue.Null),
        new JsonField("editedByUser", JsonValue.Bool(false))
      ])));
      withField(def, "inputs", JsonValue.List(inputs));
    });
    assertReconciledLoads(jsonText(newInputSource), sourceText, "new input \"newClearance\"");

    var removedInputSaved = updateDefinition(json(sourceText), "bearingB", def -> {
      var inputs = (def.array("inputs") ?? []).copy();
      inputs.push(JsonValue.Object(JsonObject.of([
        new JsonField("name", JsonValue.Text("obsoleteClearance")),
        new JsonField("kind", JsonValue.Text("length")),
        new JsonField("unit", JsonValue.Text("mm")),
        new JsonField("value", JsonValue.Number(0.25)),
        new JsonField("allowedValues", JsonValue.Null),
        new JsonField("editedByUser", JsonValue.Bool(false))
      ])));
      withField(def, "inputs", JsonValue.List(inputs));
    });
    assertReconciledLoads(sourceText, jsonText(removedInputSaved), "obsoleteClearance");

    var droppedRowSource = updateDefinition(json(sourceText), "bearingB",
      def -> updateInput(def, "designation", input -> {
        var allowed = [for (v in (input.array("allowedValues") ?? [])) if (v.asText() != "608") v];
        withField(withField(input, "allowedValues", JsonValue.List(allowed)), "value", JsonValue.Text("6000"));
      }));
    assertReconciledLoads(jsonText(droppedRowSource), sourceText, "is no longer valid");
  }

  static function removeToolInputs(projectText:String):String {
    var project = json(projectText);
    var savedText = project.string("recipeDocument");
    if (savedText == null) throw "Missing recipeDocument";
    var saved = json(savedText);
    var definitions = saved.array("definitions") ?? [];
    var removed = 0;
    var nextDefs:Array<JsonValue> = [];
    for (entry in definitions) {
      var definition = entry.asObject();
      if (definition == null) {
        nextDefs.push(entry);
        continue;
      }
      var inputs = definition.array("inputs") ?? [];
      var kept:Array<JsonValue> = [];
      for (inputEntry in inputs) {
        var input = inputEntry.asObject();
        var name = input?.string("name");
        if (name != null && name.startsWith("tool_")) removed++;
        else kept.push(inputEntry);
      }
      nextDefs.push(JsonValue.Object(withField(definition, "inputs", JsonValue.List(kept))));
    }
    check(removed > 0, "saved recipe fixture contains typed tool inputs");
    var updatedSaved = withField(saved, "definitions", JsonValue.List(nextDefs));
    return jsonText(withField(project, "recipeDocument", JsonValue.Text(jsonText(updatedSaved))));
  }

  /** A rebuild that fails in an edit, undo or redo leaves both histories on the same step, so trying again works. */
  static function failedRefreshRegressions(sourceManifest:String, generated:GeneratedAssemblyScene):Void {
    // A manifest of its own can go missing without touching the checkout; it runs the same generator.
    var manifest = "/tmp/materia-machinekit-replay-" + std.process.Environment.id() + ".project.hxon";
    var generator = Present.of(std.fs.Path.of(sourceManifest).parent()).join("haxeon.toml").toString();
    var source = std.fs.Files.readText(sourceManifest).unwrap();
    var text = source.replace('manifest = "haxeon.toml"', 'manifest = "' + generator + '"');
    check(text != source, "the copied manifest names the generator by its full path");
    std.fs.Files.writeText(manifest, text).unwrap();
    var session = new ProjectDocumentSession();
    try {
      session.openGeneratedScene(generated.objects,
        manifest,
        generated.geometryBySnapshot,
        generated.assemblyDefinition,
        generated.assemblyState,
        generated.localCentersByDefinition,
        generated.metresPerUnit,
        generated.physical,
        generated.recipeDocument);
      var target:InstanceElement = Present.of(occurrence(Present.of(session.recipeDocument), "bearingB"));
      // The bearings differ in outside diameter; mesh keys also change between equal rebuilds.
      function size():Float {
        var shown = Present.of(session.scene.object("project:bearingB"));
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
      var original = target.resolvedToken("designation"), originalSize = size();
      session.applyRecipeEdit("First bearing", () -> target.setTypedOverride("designation", "6000"));
      var firstSize = size();
      session.applyRecipeEdit("Second bearing", () -> target.setTypedOverride("designation", "6001"));
      var secondSize = size();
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
        session.applyRecipeEdit("Refused bearing", () -> target.setTypedOverride("designation", original));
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
    var manifest = tests.TestPaths.of("manufacturing/machinekit/examples/materia.project.hxon");
    var generated = MateriaProjectRunner.loadProject(manifest);
    check(generated.recipeDocument != null, "generated preview carries a recipe document");
    reconciliationRegressions(Present.of(generated.recipeDocument));
    failedRefreshRegressions(manifest, generated);
    var session = new ProjectDocumentSession();
    var destination = "/tmp/materia-machinekit-recipe-" + std.process.Environment.id() + ".materia.json";
    var tracePath = destination + ".reconcile-trace";
    try {
      session.openGeneratedScene(generated.objects,
        manifest,
        generated.geometryBySnapshot,
        generated.assemblyDefinition,
        generated.assemblyState,
        generated.localCentersByDefinition,
        generated.metresPerUnit,
        generated.physical,
        generated.recipeDocument);
      final recipe = session.recipeDocument ?? throw new Exception("Missing generated recipe");
      var bearing = occurrence(recipe, "bearingB");
      check(bearing != null, "bearing instance is editable");
      var target:InstanceElement = Present.of(bearing);
      var beforeObject = session.scene.object("project:bearingB");
      check(beforeObject != null, "bearing appears in the generated scene");
      var beforeObjectValue:EditorSceneObject = Present.of(beforeObject);
      var before = beforeObjectValue.meshSnapshot;
      session.applyRecipeEdit("Change bearing", () -> target.setTypedOverride("designation", "6000"));
      check(target.resolvedToken("designation") == "6000", "app edits the bearing designation");
      var afterObject = session.scene.object("project:bearingB");
      var afterObjectValue:EditorSceneObject = Present.of(afterObject);
      check(afterObjectValue.meshSnapshot != before, "app refreshes geometry after a recipe edit");
      session.save(destination);
      check(std.fs.Files.readText(destination).unwrap().contains("recipeDocument"),
        "saved project retains the editable recipe document");
      // Simulate a project saved before typed tool inputs were added. Reconciliation
      // must preserve its existing edits and leave new definition inputs at defaults.
      std.fs.Files.writeText(destination, removeToolInputs(std.fs.Files.readText(destination).unwrap())).unwrap();
      session.open(destination);
      final reopened = session.recipeDocument ?? throw new Exception("Missing reopened recipe");
      var persisted = occurrence(reopened, "bearingB")?.resolvedToken("designation") == "6000";
      check(persisted, "reopened project retains edited dimensions");
      var project = json(std.fs.Files.readText(destination).unwrap());
      var savedRecipeText = project.string("recipeDocument");
      if (savedRecipeText == null) throw "Missing recipeDocument";
      var saved = json(savedRecipeText);
      var elements = saved.array("elements") ?? [];
      var bearingA:Null<JsonObject> = null;
      var kept:Array<JsonValue> = [];
      for (entry in elements) {
        var record = entry.asObject();
        if (record == null) {
          kept.push(entry);
          continue;
        }
        var name = record.string("name");
        if (name == "ring") continue; // The current source now has an extra part.
        if (name == "bearingA") bearingA = record;
        if (name == "bearingB") record = withField(record, "name", JsonValue.Text("bearingA"));
        kept.push(JsonValue.Object(record));
      }
      check(bearingA != null, "test bearing source exists");
      var orphanBase:JsonObject = Present.of(bearingA);
      var orphanProps:Array<JsonValue> = [];
      for (propEntry in (orphanBase.array("properties") ?? [])) {
        var prop = propEntry.asObject();
        if (prop != null && prop.string("name") == "machinekit.occurrence")
          orphanProps.push(JsonValue.Object(withField(prop, "value", JsonValue.Text("removed-from-source"))));
        else orphanProps.push(propEntry);
      }
      var orphan = withField(withField(withField(orphanBase, "id", JsonValue.Text(new ElementId().value)), "name",
        JsonValue.Text("removed-from-source")), "properties", JsonValue.List(orphanProps));
      kept.push(JsonValue.Object(orphan));
      var savedWithOrphan = withField(saved, "elements", JsonValue.List(kept));
      std.fs.Files.writeText(destination,
        jsonText(withField(project, "recipeDocument", JsonValue.Text(jsonText(savedWithOrphan))))).unwrap();
      session.open(destination);
      final reconciled = session.recipeDocument ?? throw new Exception("Missing reconciled recipe");
      check(occurrence(reconciled, "bearingB")?.resolvedToken("designation") == "6000",
        "duplicate names preserve edits through occurrence IDs");
      check(occurrence(Present.of(reconciled), "ring") != null,
        "new source part stays editable after loading older saved recipes");
      check(occurrence(reconciled, "removed-from-source") == null && session.staleEdits().length > 0,
        "removed source part produces a diagnostic");
      check(hasDiagnostic(session.staleEdits(), "no longer exists in source"),
        "removed from source diagnostic reaches the app");
      var dupKept:Array<JsonValue> = [];
      for (entry in kept) {
        var record = entry.asObject();
        if (record != null && record.string("kind") == "instance" && record.string("name") == "bearingA") {
          var nextProps:Array<JsonValue> = [];
          for (propEntry in (record.array("properties") ?? [])) {
            var prop = propEntry.asObject();
            if (prop != null && prop.string("name") == "machinekit.occurrence" && prop.string("value") == "bearingB")
              nextProps.push(JsonValue.Object(withField(prop, "value", JsonValue.Text("bearingA"))));
            else nextProps.push(propEntry);
          }
          dupKept.push(JsonValue.Object(withField(record, "properties", JsonValue.List(nextProps))));
        } else {
          dupKept.push(entry);
        }
      }
      var savedDup = withField(saved, "elements", JsonValue.List(dupKept));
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
