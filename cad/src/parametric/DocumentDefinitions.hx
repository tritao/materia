package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.parametric.DefinitionChanges.DefinitionCreateChange;
import materia.cad.parametric.DefinitionChanges.DefinitionDefaultChange;
import materia.cad.parametric.DefinitionChanges.InstanceDefinitionChange;
import materia.cad.parametric.DefinitionChanges.InstanceOverrideChange;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.ElementChanges.ElementCreateChange;
import std.json.JsonValue;

/** Definition, subgraph, instance, cache-key, default, and override helpers for `Document`. */
class DocumentDefinitions {
  public static function createDefinition(doc:Document,
      name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>):Definition {
    final result = installDefinition(doc, DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      recipe, inputs, outputs);
    doc.recordDocumentChange(DefinitionCreateChange(doc, result, doc.definitions.length - 1));
    return result;
  }

  public static function createSubgraphDefinition(doc:Document,
      name:String,
      graph:Document,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      inputBindings:Map<String, String>,
      outputFeatures:Map<String, Int>):Definition {
    doc.ensureOpen();
    if (graph == null || graph == doc
      || graph.isClosed()) {
      throw ParametricError("definition subgraph must be a separate open document");
    }
    if (inputs == null || outputs == null || inputBindings == null
      || outputFeatures == null) {
      throw ParametricError("definition subgraph ports must not be null");
    }

    final inputNames = Map<String, Bool>();
    final boundParameters = Map<String, Bool>();
    for (input in inputs) {
      inputNames.set(input.name, true);
      final parameterName = inputBindings.get(input.name);
      if (parameterName == null) throw ParametricError("definition input has no subgraph binding: " + input.name);
      if (boundParameters.exists(parameterName)) {
        throw ParametricError("subgraph parameter is bound to more than one definition input: "
          + parameterName);
      }
      final parameter = graph.parameter(parameterName);
      if (parameter.kind != input.kind)
        throw ParametricError("definition input type does not match subgraph parameter: " + input.name);
      if (parameter.expression
        != null) {
        throw ParametricError("definition input cannot bind an expression parameter: " + parameterName);
      }
      boundParameters.set(parameterName, true);
    }
    for (bindingName in inputBindings.keys()) {
      if (!inputNames.exists(bindingName))
        throw ParametricError("subgraph binding references an unknown definition input: " + bindingName);
    }

    final outputNames = Map<String, Bool>();
    for (output in outputs) {
      outputNames.set(output.name, true);
      final featureId = outputFeatures.get(output.name);
      if (featureId == null) throw ParametricError("definition output has no subgraph feature: " + output.name);
      final feature = graph.featureById(featureId);
      if (feature == null
        || !feature.active) {
        throw ParametricError("definition output feature is missing or inactive: "
          + output.name);
      }
    }
    for (outputName in outputFeatures.keys()) {
      if (!outputNames.exists(outputName))
        throw ParametricError("subgraph output references an unknown definition output: " + outputName);
    }

    var primaryGeometry = false;
    for (output in outputs) {
      if (output.purpose == DefinitionOutput.Geometry) primaryGeometry = true;
    }
    if (!primaryGeometry) throw ParametricError("subgraph definition requires a geometry output");

    final subgraph = DefinitionSubgraph(DocumentCodec.encode(graph), inputBindings, outputFeatures);
    final result = installDefinition(doc, DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      Definition.SubgraphRecipe, inputs, outputs,
      subgraph);
    doc.recordDocumentChange(DefinitionCreateChange(doc, result, doc.definitions.length - 1));
    return result;
  }

  public static function installDefinition(doc:Document,
      id:DefinitionId,
      name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      ?subgraph:DefinitionSubgraph):Definition {
    if (doc.issuedDefinitionIds.exists(id.value))
      throw ParametricError("duplicate or previously issued definition ID: " + id.value);
    if ((recipe == Definition.SubgraphRecipe)
      != (subgraph != null)) {
      throw ParametricError("feature subgraph recipe and graph payload do not match");
    }
    final result = Definition(doc, id, name, recipe, inputs, outputs, subgraph);
    doc.definitions.push(id.value, result);
    doc.issuedDefinitionIds.set(id.value, true);
    return result;
  }

  public static function restoreDefinitionRemoval(doc:Document, definition:Definition):Void {
    doc.definitions.remove(definition.id.value, definition);
  }

  public static function restoreDefinitionInsertion(doc:Document, definition:Definition, index:Int):Void {
    if (doc.definitions.exists(definition.id.value)) throw ParametricError("definition is already registered");
    doc.definitions.insert(definition.id.value, index, definition);
  }

  public static function createInstance(doc:Document, name:String, definition:Definition,
      ?placement:Placement):InstanceElement {
    if (definition.document != doc) throw ParametricError("definition belongs to another document");
    definition.primaryGeometryOutput();
    final id = doc.newElementId();
    final result = InstanceElement(doc, id, name, definition.id);
    if (placement != null) result.restorePlacement(placement, null);
    DocumentElements.installRecord(doc, result);
    result.restoreDirectShape(resolveInstanceShape(doc, result));
    doc.recordDocumentChange(ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function installInstance(doc:Document,
      name:String,
      id:ElementId,
      definitionId:DefinitionId,
      overrides:Map<String, JsonValue>):InstanceElement {
    doc.definition(definitionId).primaryGeometryOutput();
    final result = InstanceElement(doc, id, name, definitionId);
    for (key => value in overrides) {
      final input = doc.definition(definitionId).input(key);
      final raw = value;
      if (raw == null) continue;
      result.restoreOverride(key,
        input.normalize(DefinitionValue.fromJson(raw),
        input.isNumeric() ? UnitConversion.canonicalUnit(input.kind) : input.unit));
    }
    DocumentElements.installRecord(doc, result);
    result.restoreDirectShape(resolveInstanceShape(doc, result));
    return result;
  }

  public static function duplicateInstance(doc:Document, source:InstanceElement, ?name:String):InstanceElement {
    DocumentElements.validateOwnedElement(doc, source);
    final overrides = Map<String, JsonValue>();
    for (key in source.overrideNames())
      overrides.set(key, DocumentCodec.toJsonValue(source.typedOverrideValue(key)));
    final result = installInstance(doc, name ?? source.name + " copy",
      doc.newElementId(),
      source.definitionId,
      overrides);
    doc.recordDocumentChange(ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function makeInstanceUnique(doc:Document,
      instance:InstanceElement,
      ?definitionName:String):Definition {
    DocumentElements.validateOwnedElement(doc, instance);
    final source = doc.definition(instance.definitionId);
    final inputs:Array<DefinitionInput> = [];
    for (input in source.inputs()) {
      inputs.push(DefinitionInput(input.name,
        input.kind,
        input.unit,
        input.authoredValue(),
        input.allowedValues,
        input.editedByUser));
    }
    final outputs:Array<DefinitionOutput> = [];
    for (output in source.outputs()) outputs.push(DefinitionOutput(output.name, output.purpose));

    var subgraph:Null<DefinitionSubgraph> = null;
    final sourceSubgraph = source.subgraph;
    if (sourceSubgraph != null) {
      final inputBindings = Map<String, String>();
      for (input in source.inputs()) inputBindings.set(input.name, sourceSubgraph.parameterName(input.name));
      final outputFeatures = Map<String, Int>();
      for (output in source.outputs()) outputFeatures.set(output.name, sourceSubgraph.featureId(output.name));
      subgraph = DefinitionSubgraph(sourceSubgraph.graph, inputBindings, outputFeatures);
    }

    final name = definitionName ?? instance.name + " definition";
    final unique = installDefinition(doc, DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      source.recipe, inputs, outputs, subgraph);
    for (property in source.properties()) unique.restoreProperty(property.name, property);
    final previousDefinition = instance.definitionId;
    try {
      restoreInstanceDefinition(doc, instance, unique.id);
    } catch (error:Exception) {
      restoreDefinitionRemoval(doc, unique);
      throw error;
    }
    doc.recordDocumentChange(DefinitionCreateChange(doc, unique, doc.definitions.length - 1));
    doc.recordDocumentChange(InstanceDefinitionChange(doc, instance, previousDefinition, unique.id));
    return unique;
  }

  public static function restoreInstanceDefinition(doc:Document,
      instance:InstanceElement,
      definitionId:DefinitionId):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    final nextDefinition = doc.definition(definitionId);
    nextDefinition.primaryGeometryOutput();
    final previousDefinition = instance.definitionId;
    if (previousDefinition.value == definitionId.value) return;
    instance.restoreDefinitionId(definitionId);
    var nextShape:Shape;
    try {
      nextShape = resolveInstanceShape(doc, instance);
    } catch (error:Exception) {
      instance.restoreDefinitionId(previousDefinition);
      throw error;
    }
    instance.restoreDirectShape(nextShape);
  }

  public static function instanceKey(doc:Document, instance:InstanceElement, output:String):String {
    final definition = doc.definition(instance.definitionId);
    definition.output(output);
    final parts = [definition.id.value, '${definition.revision}', output];
    for (input in definition.inputs()) parts.push(input.name + "=" + '${instance.resolvedValue(input.name)}');
    if (definition.recipe == AssemblyMemberEvaluator.NESTED_RECIPE) {
      final scopeProperty = definition.property("cadkit.assembly.subdefinition");
      final ownerProperty = instance.property("cadkit.assembly.owner");
      if (scopeProperty == null || ownerProperty == null) return parts.join("|");
      final scope = scopeProperty.value.asString();
      final owner = ownerProperty.value.asReference();
      parts.push(owner.targetId);
      final children:Array<InstanceElement> = [];
      for (element in doc.elements) {
        if (element is InstanceElement) {
          final childScope = element.property("cadkit.assembly.scope");
          final childOwner = element.property("cadkit.assembly.owner");
          if (childScope == null || childOwner == null || childScope.value != scope) continue;
          final reference = childOwner.value.asReference();
          if (reference.documentId == owner.documentId
            && reference.targetId == owner.targetId) {
            children.push(element);
          }
        }
      }
      children.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
      for (child in children) {
        final frame = PlacementFrames.toAssemblyFrame(child.localPlacement);
        parts.push(child.id.value + ":" + frame.x + "," + frame.y
          + "," + frame.z + "," + frame.qx + "," + frame.qy + "," + frame.qz + "," + frame.qw + ":" + instanceKey(doc,
          child,
          doc.definition(child.definitionId).primaryGeometryOutput().name));
      }
    }
    return parts.join("|");
  }

  @:borrowed public static function resolveInstanceShape(doc:Document, instance:InstanceElement):Shape {
    final definition = doc.definition(instance.definitionId);
    return definitionOutput(doc, instance, definition.primaryGeometryOutput().name);
  }

  @:borrowed public static function definitionOutput(doc:Document, instance:InstanceElement, output:String):Shape {
    DocumentElements.validateOwnedElement(doc, instance);
    final key = instanceKey(doc, instance, output);
    final known = doc.definitionCache.get(key);
    if (known != null) return known;
    final result = evaluateDefinition(doc, doc.definition(instance.definitionId), instance, output);
    doc.definitionCache.set(key, result);
    return result;
  }

  static function evaluateDefinition(doc:Document,
      definition:Definition,
      instance:InstanceElement,
      output:String):Shape {
    doc.recordDefinitionEvaluation();
    return DefinitionEvaluatorRegistry.evaluate(definition, instance, output);
  }

  public static function refreshDefinition(doc:Document, definition:Definition):Void {
    final staged:Array<{instance:InstanceElement, shape:Shape}> = [];
    for (instance in doc.elements) {
      if (instance is InstanceElement) {
        if (instance.definitionId.value == definition.id.value) {
          staged.push({
            instance: instance,
            shape: resolveInstanceShape(doc, instance)
          });
        }
      }
    }
    for (value in staged) value.instance.restoreDirectShape(value.shape);
    DocumentRecompute.invalidateFrom(doc, DependencyNode.DefinitionNode(definition.id.value));
  }

  public static function setDefinitionDefault(doc:Document,
      definition:Definition,
      name:String,
      value:Float,
      ?unit:String,
      userEdited:Bool):Void {
    final input = definition.input(name);
    if (!input.isNumeric()) throw ParametricError("definition input is not numeric: " + name);
    setDefinitionDefaultCanonical(doc, definition, name,
      input.normalize(value, unit ?? input.unit), userEdited);
  }

  public static function setDefinitionDefaultTyped(doc:Document,
      definition:Definition,
      name:String,
      value:DefinitionValue,
      userEdited:Bool):Void {
    final input = definition.input(name);
    setDefinitionDefaultCanonical(doc, definition, name, input.normalize(value, input.unit), userEdited);
  }

  static function setDefinitionDefaultCanonical(doc:Document,
      definition:Definition,
      name:String,
      canonical:DefinitionValue,
      userEdited:Bool):Void {
    final input = definition.input(name);
    final before = input.defaultValue;
    final beforeEditedByUser = input.editedByUser;
    final afterEditedByUser = beforeEditedByUser || userEdited;
    final revision = definition.revision;
    if (before == canonical) return;
    definition.restoreDefault(name, canonical, revision + 1, afterEditedByUser);
    try {
      DocumentRecompute.runBeforeRecomputeHooks(doc);
      refreshDefinition(doc, definition);
    } catch (e:Exception) {
      definition.restoreDefault(name, before, revision, beforeEditedByUser);
      throw e;
    }
    doc.recordDocumentChange(DefinitionDefaultChange(doc,
      definition,
      name,
      {value: before, editedByUser: beforeEditedByUser, revision: revision},
      {value: canonical, editedByUser: afterEditedByUser, revision: revision + 1}));
  }

  public static function setInstanceOverride(doc:Document,
      instance:InstanceElement,
      name:String,
      value:Float,
      ?unit:String):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    final input = doc.definition(instance.definitionId).input(name);
    if (!input.isNumeric()) throw ParametricError("definition input is not numeric: " + name);
    setInstanceOverrideCanonical(doc, instance, name, input.normalize(value, unit ?? input.unit));
  }

  public static function setInstanceOverrideTyped(doc:Document,
      instance:InstanceElement,
      name:String,
      value:DefinitionValue):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    final input = doc.definition(instance.definitionId).input(name);
    setInstanceOverrideCanonical(doc, instance, name, input.normalize(value, input.unit));
  }

  static function setInstanceOverrideCanonical(doc:Document,
      instance:InstanceElement,
      name:String,
      canonical:DefinitionValue):Void {
    final before = instance.typedOverrideValue(name);
    instance.restoreOverride(name, canonical);
    try {
      DocumentRecompute.runBeforeRecomputeHooks(doc);
      instance.restoreDirectShape(resolveInstanceShape(doc, instance));
    } catch (e:Exception) {
      instance.restoreOverride(name, before);
      throw e;
    }
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(instance.id.value));
    doc.recordDocumentChange(InstanceOverrideChange(doc, instance, name, before, canonical));
  }

  public static function removeInstanceOverride(doc:Document, instance:InstanceElement, name:String):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    final before = instance.typedOverrideValue(name);
    if (before == null) return;
    instance.restoreOverride(name, null);
    try {
      DocumentRecompute.runBeforeRecomputeHooks(doc);
      instance.restoreDirectShape(resolveInstanceShape(doc, instance));
    } catch (error:Exception) {
      instance.restoreOverride(name, before);
      throw error;
    }
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(instance.id.value));
    doc.recordDocumentChange(InstanceOverrideChange(doc, instance, name, before, null));
  }

  public static function restoreInstanceOverride(doc:Document,
      instance:InstanceElement,
      name:String,
      value:Null<DefinitionValue>):Void {
    instance.restoreOverride(name, value);
    instance.restoreDirectShape(resolveInstanceShape(doc, instance));
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(instance.id.value));
  }
}
