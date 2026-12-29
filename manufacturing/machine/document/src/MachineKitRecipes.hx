package materia.machine.document;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionConnectorEvaluator;
import materia.cad.parametric.DefinitionEvaluator;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.Placement;
import materia.cad.parametric.PlacementFrames;
import materia.cad.parametric.UnitConversion;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.ToolSpec;
import materia.project.FileAccess;
import materia.project.JsonText;
import std.thread.Guarded;

private class MachineKitRecipeCache {
  public final evaluators:Map<String, MachineKitRecipeEvaluator> = [];
  public final components:Map<String, {
    key:String,
    component:MachineComponent
  }> = [];
  public final watchedDocuments:Map<String, Bool> = [];

  public function new() {}
}

/** CadKit evaluator registration for editable MachineKit single-part recipes. */
class MachineKitRecipes {
  /** Guards the shared caches. Held only to look up or change them: components are built, and documents read, without it. */
  @:processWide("evaluators, components, and watched documents, guarded")
  static final cache = Guarded(MachineKitRecipeCache());

  public static function register():Void {
    // Recorded parts' histories use MachineKit's own feature types.
    materia.machine.structural.CastingFeatureTypes.register();
    for (type in MachineKitComponents.defaultRegistry().all()) {
      final evaluator = evaluatorFor(type);
      DefinitionEvaluatorRegistry.register(type.id, evaluator, evaluator);
    }
  }

  /** The one evaluator of `type`: registering it again is then a no-op. */
  static function evaluatorFor(type:ComponentType):MachineKitRecipeEvaluator {
    return cache.with(c -> {
      var evaluator = c.evaluators.get(type.id);
      if (evaluator == null) {
        evaluator = MachineKitRecipeEvaluator(type);
        c.evaluators.set(type.id, evaluator);
      }
      evaluator;
    });
  }

  /** Encode an in-memory project recipe `Document` back to its persisted JSON snapshot string. */
  public static function encode(document:Document):String return DocumentCodec.encode(document);

  /**
   * Decode a recipe document a project generated. A recipe whose component type lives in that project, not in this
   * process, is hosted by the project: running the project gives its geometry and refuses its bad inputs.
   */
  public static function decode(text:String, ?registry:ComponentRegistry):Document {
    register();
    final recipes = DocumentCodec.definitionRecipes(text);
    return DocumentCodec.decode(text, false, true, document -> {
      for (id in recipes) {
        if (registry != null) {
          if (registry.has(id)) bind(document, registry.byId(id));
          else if (typeOrNull(id) != null || !DefinitionEvaluatorRegistry.isRegistered(id))
            throw 'Unavailable assembly recipe $id';
        } else {
          final type = typeOrNull(id);
          if (type != null) bind(document, type);
          else if (!DefinitionEvaluatorRegistry.isRegistered(id)) {
            final hosted = ProjectHostedRecipe();
            document.bindEvaluator(id, hosted, hosted);
          }
        }
      }
    });
  }

  /** Keep selection local even when the host supplies a different implementation of a built-in ID. */
  public static function bind(document:Document, type:ComponentType):Void {
    final existing = document.boundEvaluator(type.id) as? MachineKitRecipeEvaluator;
    if (existing != null && existing.type == type) return;
    // Legacy documents decoded through plain CadKit can already use the identical global evaluator.
    if (existing == null && document.boundEvaluator(type.id) == null
      && document.allDefinitions().exists(definition -> definition.recipe == type.id)
      && typeOrNull(type.id) == type) {
      return;
    }
    final evaluator = MachineKitRecipeEvaluator(type);
    document.bindEvaluator(type.id, evaluator, evaluator);
  }

  public static function instanceType(instance:InstanceElement):Null<ComponentType> {
    final id = instance.document.definition(instance.definitionId).recipe;
    // Linked CAD subgraphs have their own evaluator and no mechanical recipe.
    if (id == Definition.SubgraphRecipe) return null;
    final local = instance.document.boundEvaluator(id);
    if (local == null) return typeOrNull(id);
    return (local as? MachineKitRecipeEvaluator)?.type;
  }

  public static function typeOrNull(id:String):Null<ComponentType> {
    for (type in MachineKitComponents.defaultRegistry().all()) {
      if (type.id == id) return type;
    }
    return null;
  }

  static function setOptional(values:ComponentValues, name:String, inner:ComponentParameterType, text:String):Void {
    final decoded = JsonText.parse(text, 'parameter $name');
    if (decoded == Null) {
      values.setUnset(name);
      return;
    }
    switch inner {
      case Scalar | Length | Angle:
        final num = decoded.asNumber();
        if (num == null) throw 'Expected numeric optional recipe input "$name"';
        values.setNumber(name, num);
      case Text | Choice(_) | CatalogDesignation(_):
        final str = decoded.asText();
        if (str == null) throw 'Expected text optional recipe input "$name"';
        values.setToken(name, str);
      case _:
        throw 'Unsupported optional recipe input "$name"';
    }
  }

  public static function component(instance:InstanceElement):MachineComponent {
    final type = instanceType(instance);
    if (type == null) throw 'Instance is not a MachineKit recipe: ${instance.id.value}';
    return componentFor(instance, type);
  }

  /** Geometry and connectors share the evaluator's bound recipe. */
  internal static function componentFor(instance:InstanceElement, type:ComponentType):MachineComponent {
    final documentIdentity = '${instance.document.runtimeIdentity()}';
    watchDocument(instance.document, documentIdentity);
    final identity = documentIdentity + ":" + instance.id.value;
    final key = instance.document.resolvedInputKey(instance);
    final cached = cachedComponent(identity, key);
    if (cached != null) return cached;
    final values = ComponentValues();
    for (parameter in type.parameters()) {
      final raw = instance.resolvedValue(parameter.name);
      switch parameter.type {
        case Optional(inner):
          setOptional(values, parameter.name, inner, raw.toText());
        case Scalar | Length | Angle:
          values.setNumber(parameter.name, raw.toFloat());
        case Count:
          values.setInteger(parameter.name, raw.toInt());
        case Bool:
          values.setBoolean(parameter.name, raw.toBool());
        case Text | Choice(_) | CatalogDesignation(_):
          values.setToken(parameter.name, raw.toText());
      }
    }
    return keepComponent(identity, key, type.create(values));
  }

  /** The component kept for an instance, if it was built from the same inputs. */
  static function cachedComponent(identity:String, key:String):Null<MachineComponent> {
    return cache.with(c -> {
      final cached = c.components.get(identity);
      cached != null && cached.key == key ? cached.component : null;
    });
  }

  /** Keeps `built` for an instance, unless another thread kept one from the same inputs first: the kept one. */
  static function keepComponent(identity:String, key:String, built:MachineComponent):MachineComponent {
    return cache.with(c -> {
      final cached = c.components.get(identity);
      if (cached != null && cached.key == key) return cached.component;
      c.components.set(identity, {key: key, component: built});
      built;
    });
  }

  /** Release cached recipe objects owned by a document that is being closed. */
  public static function forget(document:Document):Void {
    if (document == null) return;
    cache.withVoid(c -> dropComponents(c, '${document.runtimeIdentity()}'));
  }

  /** Drops the cached components of one document; called inside `cache.withVoid`. */
  static function dropComponents(c:MachineKitRecipeCache, documentIdentity:String):Void {
    final prefix = documentIdentity + ":";
    final stale = [for (identity in c.components.keys()) if (identity.startsWith(prefix)) identity];
    for (identity in stale) c.components.remove(identity);
  }

  public static function toolValues(definition:Definition, instance:InstanceElement, tool:ToolSpec):ComponentValues {
    final values = tool.defaults();
    final inputNames:Map<String, Bool> = [];
    for (input in definition.inputs()) inputNames.set(input.name, true);
    for (parameter in tool.parameters()) {
      final name = ToolSpec.inputName(tool.name, parameter.name);
      if (!inputNames.exists(name)) throw 'Recipe tool input "$name" is missing';
      final raw = instance.resolvedValue(name);
      switch parameter.type {
        case Optional(inner):
          setOptional(values, parameter.name, inner, raw.toText());
        case Scalar | Length | Angle:
          values.setNumber(parameter.name, raw.toFloat());
        case Count:
          values.setInteger(parameter.name, raw.toInt());
        case Bool:
          values.setBoolean(parameter.name, raw.toBool());
        case Text | Choice(_) | CatalogDesignation(_):
          values.setToken(parameter.name, raw.toText());
      }
    }
    return tool.resolve(values);
  }

  /** Merge explicit saved edits onto freshly generated recipe definitions. */
  public static function reconcile(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } {
    register();
    final fresh = decode(freshText);
    defer fresh.close();
    final changed = reconcileDocument(fresh, savedText, diagnostics);
    final text = DocumentCodec.encode(fresh);
    return {text: text, changed: changed};
  }

  /** Reconcile in place when the caller already owns a fresh generated document. */
  public static function reconcileDocument(fresh:Document,
      savedText:String,
      diagnostics:Array<String>):Bool {
    register();
    final tracePath =
      (#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_RECONCILE_TRACE") #end);
    if (tracePath != null && tracePath != "") {
      final previous = std.fs.Files.metadata(tracePath).isOk() ? FileAccess.readText(tracePath) : "";
      FileAccess.writeText(tracePath, previous + "reconcile\n");
    }
    var saved:Document;
    saved = decode(savedText);
    defer saved.close();
    final freshInstances = recipeInstances(fresh);
    final savedInstances = recipeInstances(saved);
    final originalValues:Map<String, String> = Map();
    for (id => value in freshInstances) originalValues.set(id, resolvedInputSignature(value));
    final entries:Array<RecipeReconcileEntry> = [];
    for (id => value in savedInstances) {
      final prior = value;
      final current = freshInstances.get(id);
      if (current == null) {
        diagnostics.push('Saved recipe occurrence "$id" no longer exists in source');
        continue;
      }
      final oldDefinition = saved.definition(prior.definitionId);
      final definition = fresh.definition(current.definitionId);
      if (oldDefinition.recipe != definition.recipe) {
        diagnostics.push('Saved recipe occurrence "$id" changed type in source');
        continue;
      }
      entries.push({id: id,
        prior: prior, current: current, oldDefinition: oldDefinition, freshDefinition: definition});
    }

    // Keep the largest saved group on the source definition. Any saved groups
    // split off with makeUnique() get their own fresh definition as well.
    final groups:Map<String, Array<RecipeReconcileEntry>> = Map();
    final groupsByFreshDefinition:Map<String, Array<String>> = Map();
    final freshOccurrenceCounts:Map<String, Int> = Map();
    for (instance in freshInstances) {
      freshOccurrenceCounts.set(instance.definitionId.value,
        (freshOccurrenceCounts.get(instance.definitionId.value) ?? 0) + 1);
    }
    for (entry in entries) {
      final groupKey = entry.freshDefinition.id.value + ":" + entry.oldDefinition.id.value;
      var group = groups.get(groupKey);
      if (group == null) {
        group = [];
        groups.set(groupKey, group);
        var freshGroups = groupsByFreshDefinition.get(entry.freshDefinition.id.value);
        if (freshGroups == null) {
          freshGroups = [];
          groupsByFreshDefinition.set(entry.freshDefinition.id.value, freshGroups);
        }
        freshGroups.push(groupKey);
      }
      group.push(entry);
    }

    final targetDefinitions:Map<String, Definition> = Map();
    for (freshDefinitionId => freshGroups in groupsByFreshDefinition) {
      var retainedGroup:Null<String> = null;
      var retainedSize = -1;
      var matchedCount = 0;
      for (groupKey in freshGroups) {
        final matchedGroup = groups.get(groupKey);
        if (matchedGroup == null) continue;
        final size = matchedGroup.length;
        matchedCount += size;
        if (size > retainedSize) {
          retainedSize = size;
          retainedGroup = groupKey;
        }
      }
      if (matchedCount != freshOccurrenceCounts.get(freshDefinitionId)) retainedGroup = null;
      for (groupKey in freshGroups) {
        final group = groups.get(groupKey);
        if (group == null || group.length == 0) continue;
        var target = group[0].freshDefinition;
        if (groupKey != retainedGroup) {
          target = group[0].current.makeUnique(group[0].current.name + " saved definition");
          for (index in 1...group.length) fresh.restoreInstanceDefinition(group[index].current, target.id);
        }
        targetDefinitions.set(groupKey, target);
      }
    }

    final processedDefaults:Map<String, Bool> = Map();
    for (entry in entries) {
      final groupKey = entry.freshDefinition.id.value + ":" + entry.oldDefinition.id.value;
      final definition = targetDefinitions.get(groupKey);
      if (definition == null) continue;
      final freshInputs:Map<String, DefinitionInput> = Map();
      for (input in definition.inputs()) freshInputs.set(input.name, input);

      if (!processedDefaults.exists(groupKey)) {
        processedDefaults.set(groupKey, true);
        final oldInputs:Map<String, DefinitionInput> = Map();
        for (input in entry.oldDefinition.inputs()) oldInputs.set(input.name, input);
        for (input in definition.inputs()) {
          final oldInput = oldInputs.get(input.name);
          if (oldInput == null) {
            diagnostics.push('Saved recipe definition for "${entry.id}" has new input "${input.name}" in source; using its new default');
            continue;
          }
          if (oldInput.kind != input.kind) {
            diagnostics.push('Saved input "${input.name}" on "${entry.id}" changed type in source');
            continue;
          }
          final value:DefinitionValue = input.isNumeric()
            ? UnitConversion.fromCanonical(oldInput.defaultValue.toFloat(),
            input.kind, input.unit) : oldInput.defaultValue;
          try input.normalize(value, input.unit) catch (error:Exception) {
            diagnostics.push('Saved input "${input.name}" on "${entry.id}" is no longer valid: ${error}');
            continue;
          }
          if (oldInput.editedByUser) definition.setUserEditedTypedDefault(input.name, value);
        }
        for (oldInput in entry.oldDefinition.inputs()) {
          if (!freshInputs.exists(oldInput.name))
            diagnostics.push('Saved input "${oldInput.name}" on "${entry.id}" was removed from source');
        }
      }

      for (name in entry.prior.overrideNames()) {
        final input = freshInputs.get(name);
        if (input == null) {
          diagnostics.push('Saved override "$name" on "${entry.id}" was removed from source');
          continue;
        }
        final oldInput = entry.oldDefinition.input(name);
        if (oldInput.kind != input.kind) {
          diagnostics.push('Saved override "$name" on "${entry.id}" changed type in source');
          continue;
        }
        var value = entry.prior.typedOverrideValue(name);
        if (value == null) continue;
        if (input.isNumeric()) value = UnitConversion.fromCanonical(value.toFloat(), input.kind, input.unit);
        final normalized = try input.normalize(value, input.unit) catch (error:Exception) {
          diagnostics.push('Saved override "$name" on "${entry.id}" is no longer valid: ${error}');
          continue;
        }
        if (entry.current.typedOverrideValue(name) == normalized) continue;
        entry.current.setTypedOverride(name, value);
      }
    }

    var changed = false;
    for (entry in entries) {
      if (originalValues.get(entry.id) != resolvedInputSignature(entry.current)) changed = true;
    }
    return changed;
  }

  static function recipeInstances(document:Document):Map<String, InstanceElement> {
    final result = Map<String, InstanceElement>();
    for (instance in document.allElements()) {
      if (instance is InstanceElement) {
        if (instanceType(instance) == null
          && !(document.boundEvaluator(document.definition(instance.definitionId).recipe) is ProjectHostedRecipe)) {
          continue;
        }
        final property = instance.property("machinekit.occurrence");
        final id:String = property?.value?.asString() ?? instance.name;
        if (id == null || id == "" || result.exists(id)) throw 'Duplicate or empty MachineKit occurrence "$id"';
        result.set(id, instance);
      }
    }
    return result;
  }

  static function resolvedInputSignature(instance:InstanceElement):String {
    final definition = instance.document.definition(instance.definitionId);
    final values:Array<{name:String, value:Null<Any>}> = [
      for (input in definition.inputs()) {name: input.name, value: instance.resolvedValue(input.name)}
    ];
    return materia.project.CanonicalJson.write({recipe: definition.recipe, values: values});
  }

  static function watchDocument(document:Document, identity:String):Void {
    if (!startWatching(identity)) return;
    document.onClose(() -> {
      cache.withVoid(c -> {
        dropComponents(c, identity);
        c.watchedDocuments.remove(identity);
      });
    });
  }

  /** Whether the document was not watched yet; it is from now on. */
  static function startWatching(identity:String):Bool {
    return cache.with(c -> {
      if (c.watchedDocuments.exists(identity)) return false;
      c.watchedDocuments.set(identity, true);
      true;
    });
  }

}

private typedef RecipeReconcileEntry = {
  var id:String;
  var prior:InstanceElement;
  var current:InstanceElement;
  var oldDefinition:Definition;
  var freshDefinition:Definition;
}

private class MachineKitRecipeEvaluator implements DefinitionEvaluator implements DefinitionConnectorEvaluator {
  public final type:ComponentType;

  public function new(type:ComponentType) this.type = type;

  public function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    final component = MachineKitRecipes.componentFor(instance, type);
    var part:Part;
    if (output == "body") {
      final detail = instance.resolvedToken("detail") == "envelope"
        ? ComponentDetail.Envelope : ComponentDetail.Preview;
      part = component.geometry(detail);
    } else {
      var tool:Null<ToolSpec> = null;
      for (candidate in component.toolSpecs()) {
        if (candidate.name == output) tool = candidate;
      }
      if (tool == null) throw 'Unknown tool "$output" for ${type.id}';
      part = component.tool(output, MachineKitRecipes.toolValues(definition, instance, tool));
    }
    final result = part.shape.cloneShape();
    part.close();
    return result;
  }

  public function connector(definition:Definition, instance:InstanceElement, output:String):Placement {
    final component = MachineKitRecipes.componentFor(instance, type);
    for (connector in component.connectors()) {
      if (connector.name
        == output) {
        return PlacementFrames.fromAssemblyFrame(connector.frame);
      }
    }
    throw 'Unknown connector "$output" for ${type.id}';
  }

  public function connectorNames(definition:Definition,
      instance:InstanceElement):Array<String> return [for (connector in MachineKitRecipes.componentFor(instance, type)
    .connectors()) connector.name];

}

/** A project's own recipe seen from outside the project: no shape and no connectors here. */
private class ProjectHostedRecipe implements DefinitionEvaluator implements DefinitionConnectorEvaluator {
  public function new() {}

  public function evaluate(definition:Definition, instance:InstanceElement,
      output:String):Shape return Shape.compound([]);

  public function connectorNames(definition:Definition, instance:InstanceElement):Array<String> return [];

  public function connector(definition:Definition, instance:InstanceElement, output:String):Placement
    throw 'Recipe "${definition.recipe}" is hosted by its project and has no connectors here';
}
