package cadkit.parametric;

import cadkit.Shape;
import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionChanges.DefinitionCreateChange;
import cadkit.parametric.DefinitionChanges.DefinitionDefaultChange;
import cadkit.parametric.DefinitionChanges.InstanceDefinitionChange;
import cadkit.parametric.DefinitionChanges.InstanceOverrideChange;
import cadkit.parametric.DefinitionId;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.ElementChanges.ElementCreateChange;
import cadkit.parametric.ElementId;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.ParametricError;
import cadkit.parametric.UnitConversion;

/** Definition, subgraph, instance, cache-key, default, and override helpers for `Document`. */
class DocumentDefinitions {
  public static function createDefinition(doc:Document,
      name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>):Definition {
    var result = installDefinition(doc, new DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      recipe, inputs, outputs);
    doc.recordDocumentChange(new DefinitionCreateChange(doc, result, doc.definitions.length - 1));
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
      || graph.isClosed()) throw new ParametricError("definition subgraph must be a separate open document");
    if (inputs == null || outputs == null || inputBindings == null
      || outputFeatures == null) throw new ParametricError("definition subgraph ports must not be null");

    var inputNames = new Map<String, Bool>();
    var boundParameters = new Map<String, Bool>();
    for (input in inputs) {
      inputNames.set(input.name, true);
      var parameterName = inputBindings.get(input.name);
      if (parameterName == null) throw new ParametricError("definition input has no subgraph binding: " + input.name);
      if (boundParameters.exists(parameterName))
        throw new ParametricError("subgraph parameter is bound to more than one definition input: "
          + parameterName);
      var parameter = graph.parameter(parameterName);
      if (parameter.kind != input.kind)
        throw new ParametricError("definition input type does not match subgraph parameter: " + input.name);
      if (parameter.expression
        != null) throw new ParametricError("definition input cannot bind an expression parameter: " + parameterName);
      boundParameters.set(parameterName, true);
    }
    for (name in inputBindings.keys()) if (!inputNames.exists(name))
      throw new ParametricError("subgraph binding references an unknown definition input: " + name);

    var outputNames = new Map<String, Bool>();
    for (output in outputs) {
      outputNames.set(output.name, true);
      var featureId = outputFeatures.get(output.name);
      if (featureId == null) throw new ParametricError("definition output has no subgraph feature: " + output.name);
      var feature = graph.featureById(featureId);
      if (feature == null
        || !feature.active) throw new ParametricError("definition output feature is missing or inactive: "
        + output.name);
    }
    for (name in outputFeatures.keys()) if (!outputNames.exists(name))
      throw new ParametricError("subgraph output references an unknown definition output: " + name);

    var primaryGeometry = false;
    for (output in outputs) if (output.purpose == DefinitionOutput.Geometry) primaryGeometry = true;
    if (!primaryGeometry) throw new ParametricError("subgraph definition requires a geometry output");

    var subgraph = new DefinitionSubgraph(DocumentCodec.encode(graph), inputBindings, outputFeatures);
    var result = installDefinition(doc, new DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      Definition.SubgraphRecipe, inputs, outputs,
      subgraph);
    doc.recordDocumentChange(new DefinitionCreateChange(doc, result, doc.definitions.length - 1));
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
      throw new ParametricError("duplicate or previously issued definition ID: " + id.value);
    if ((recipe == Definition.SubgraphRecipe)
      != (subgraph != null)) throw new ParametricError("feature subgraph recipe and graph payload do not match");
    var result = new Definition(doc, id, name, recipe, inputs, outputs, subgraph);
    var nextDefinitions = doc.definitions.copy();
    nextDefinitions.push(result);
    doc.definitions = nextDefinitions;
    var nextDefinitionsById = Document.copyStringMap(doc.definitionsById);
    nextDefinitionsById.set(id.value, result);
    doc.definitionsById = nextDefinitionsById;
    doc.issuedDefinitionIds.set(id.value, true);
    return result;
  }

  public static function restoreDefinitionRemoval(doc:Document, definition:Definition):Void {
    var nextDefinitions = doc.definitions.copy();
    nextDefinitions.remove(definition);
    doc.definitions = nextDefinitions;
    var nextDefinitionsById = Document.copyStringMap(doc.definitionsById);
    nextDefinitionsById.remove(definition.id.value);
    doc.definitionsById = nextDefinitionsById;
  }

  public static function restoreDefinitionInsertion(doc:Document, definition:Definition, index:Int):Void {
    if (doc.definitionsById.exists(definition.id.value)) throw new ParametricError("definition is already registered");
    var nextDefinitions = doc.definitions.copy();
    nextDefinitions.insert(index, definition);
    doc.definitions = nextDefinitions;
    var nextDefinitionsById = Document.copyStringMap(doc.definitionsById);
    nextDefinitionsById.set(definition.id.value, definition);
    doc.definitionsById = nextDefinitionsById;
  }

  public static function createInstance(doc:Document, name:String, definition:Definition):InstanceElement {
    if (definition.document != doc) throw new ParametricError("definition belongs to another document");
    definition.primaryGeometryOutput();
    var id = doc.newElementId();
    var result = new InstanceElement(doc, id, name, definition.id);
    DocumentElements.installRecord(doc, result);
    result.restoreDirectShape(resolveInstanceShape(doc, result));
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function installInstance(doc:Document,
      name:String,
      id:ElementId,
      definitionId:DefinitionId,
      overrides:Map<String, Dynamic>):InstanceElement {
    doc.definition(definitionId).primaryGeometryOutput();
    var result = new InstanceElement(doc, id, name, definitionId);
    for (key in overrides.keys()) {
      var input = doc.definition(definitionId).input(key);
      result.restoreOverride(key,
        input.normalize(overrides.get(key), input.isNumeric() ? UnitConversion.canonicalUnit(input.kind) : input.unit));
    }
    DocumentElements.installRecord(doc, result);
    result.restoreDirectShape(resolveInstanceShape(doc, result));
    return result;
  }

  public static function duplicateInstance(doc:Document, source:InstanceElement, ?name:String):InstanceElement {
    DocumentElements.validateOwnedElement(doc, source);
    var overrides = new Map<String, Dynamic>();
    for (key in source.overrideNames()) overrides.set(key, source.typedOverrideValue(key));
    var result = installInstance(doc, name == null ? source.name + " copy" : name,
      doc.newElementId(),
      source.definitionId,
      overrides);
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function makeInstanceUnique(doc:Document,
      instance:InstanceElement,
      ?definitionName:String):Definition {
    DocumentElements.validateOwnedElement(doc, instance);
    var source = doc.definition(instance.definitionId);
    var inputs:Array<DefinitionInput> = [];
    for (input in source.inputs()) inputs.push(new DefinitionInput(input.name,
      input.kind,
      input.unit,
      input.isNumeric() ? UnitConversion.fromCanonical(input.defaultValue, input.kind, input.unit) : input.defaultValue,
      input.allowedValues,
      input.editedByUser));
    var outputs:Array<DefinitionOutput> = [];
    for (output in source.outputs()) outputs.push(new DefinitionOutput(output.name, output.purpose));

    var subgraph:Null<DefinitionSubgraph> = null;
    var sourceSubgraph = source.subgraph;
    if (sourceSubgraph != null) {
      var inputBindings = new Map<String, String>();
      for (input in source.inputs()) inputBindings.set(input.name, sourceSubgraph.parameterName(input.name));
      var outputFeatures = new Map<String, Int>();
      for (output in source.outputs()) outputFeatures.set(output.name, sourceSubgraph.featureId(output.name));
      subgraph = new DefinitionSubgraph(sourceSubgraph.graph, inputBindings, outputFeatures);
    }

    var name = definitionName == null ? instance.name + " definition" : definitionName;
    var unique = installDefinition(doc, new DefinitionId(doc.issue("definition", doc.issuedDefinitionIds)), name,
      source.recipe, inputs, outputs, subgraph);
    for (property in source.properties()) unique.restoreProperty(property.name, property);
    var previousDefinition = instance.definitionId;
    try {
      restoreInstanceDefinition(doc, instance, unique.id);
    } catch (error:Exception) {
      restoreDefinitionRemoval(doc, unique);
      throw error;
    }
    doc.recordDocumentChange(new DefinitionCreateChange(doc, unique, doc.definitions.length - 1));
    doc.recordDocumentChange(new InstanceDefinitionChange(doc, instance, previousDefinition, unique.id));
    return unique;
  }

  public static function restoreInstanceDefinition(doc:Document,
      instance:InstanceElement,
      definitionId:DefinitionId):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    var nextDefinition = doc.definition(definitionId);
    nextDefinition.primaryGeometryOutput();
    var previousDefinition = instance.definitionId;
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
    var definition = doc.definition(instance.definitionId);
    definition.output(output);
    var parts = [definition.id.value, '${definition.revision}', output];
    for (input in definition.inputs()) parts.push(input.name + "=" + '${instance.resolvedValue(input.name)}');
    if (definition.recipe == AssemblyMemberEvaluator.NESTED_RECIPE) {
      var scopeProperty = definition.property("cadkit.assembly.subdefinition");
      var ownerProperty = instance.property("cadkit.assembly.owner");
      if (scopeProperty == null || ownerProperty == null) return parts.join("|");
      var scope:String = cast scopeProperty.value;
      var owner:PersistentReference = cast ownerProperty.value;
      parts.push(owner.targetId);
      var children:Array<InstanceElement> = [];
      for (element in doc.elements) if (element.kind == "instance") {
        var childScope = element.property("cadkit.assembly.scope");
        var childOwner = element.property("cadkit.assembly.owner");
        if (childScope == null || childOwner == null || childScope.value != scope) continue;
        var reference:PersistentReference = cast childOwner.value;
        if (reference.documentId == owner.documentId
          && reference.targetId == owner.targetId) children.push(cast element);
      }
      children.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
      for (child in children) {
        var frame = PlacementFrames.toAssemblyFrame(child.localPlacement);
        parts.push(child.id.value + ":" + frame.x + "," + frame.y
          + "," + frame.z + "," + frame.qx + "," + frame.qy + "," + frame.qz + "," + frame.qw + ":" + instanceKey(doc,
          child,
          doc.definition(child.definitionId).primaryGeometryOutput().name));
      }
    }
    return parts.join("|");
  }

  public static function resolveInstanceShape(doc:Document, instance:InstanceElement):Shape {
    var definition = doc.definition(instance.definitionId);
    return definitionOutput(doc, instance, definition.primaryGeometryOutput().name);
  }

  public static function definitionOutput(doc:Document, instance:InstanceElement, output:String):Shape {
    DocumentElements.validateOwnedElement(doc, instance);
    var key = instanceKey(doc, instance, output);
    var known = doc.definitionCache.get(key);
    if (known != null) return known;
    var result = evaluateDefinition(doc, doc.definition(instance.definitionId), instance, output);
    doc.definitionCache.set(key, result);
    return result;
  }

  static function evaluateDefinition(doc:Document,
      definition:Definition,
      instance:InstanceElement,
      output:String):Shape {
    doc.definitionEvaluationCount++;
    return DefinitionEvaluatorRegistry.evaluate(definition, instance, output);
  }

  public static function refreshDefinition(doc:Document, definition:Definition):Void {
    var staged:Array<{instance:InstanceElement, shape:Shape}> = [];
    for (element in doc.elements) if (element.kind == "instance") {
      var instance:InstanceElement = cast element;
      if (instance.definitionId.value == definition.id.value) staged.push({
        instance: instance,
        shape: resolveInstanceShape(doc, instance)
      });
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
    var input = definition.input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    setDefinitionDefaultCanonical(doc, definition, name,
      input.normalize(value, unit == null ? input.unit : unit), userEdited);
  }

  public static function setDefinitionDefaultTyped(doc:Document,
      definition:Definition,
      name:String,
      value:Dynamic,
      userEdited:Bool):Void {
    var input = definition.input(name);
    setDefinitionDefaultCanonical(doc, definition, name, input.normalize(value, input.unit), userEdited);
  }

  static function setDefinitionDefaultCanonical(doc:Document,
      definition:Definition,
      name:String,
      canonical:Dynamic,
      userEdited:Bool):Void {
    var input = definition.input(name);
    var before = input.defaultValue;
    var beforeEditedByUser = input.editedByUser;
    var afterEditedByUser = beforeEditedByUser || userEdited;
    var revision = definition.revision;
    if (before == canonical) return;
    definition.restoreDefault(name, canonical, revision + 1, afterEditedByUser);
    try {
      DocumentRecompute.runBeforeRecomputeHooks(doc);
      refreshDefinition(doc, definition);
    } catch (e:Exception) {
      definition.restoreDefault(name, before, revision, beforeEditedByUser);
      throw e;
    }
    doc.recordDocumentChange(new DefinitionDefaultChange(doc,
      definition,
      name,
      before,
      beforeEditedByUser,
      revision,
      canonical,
      afterEditedByUser,
      revision + 1));
  }

  public static function setInstanceOverride(doc:Document,
      instance:InstanceElement,
      name:String,
      value:Float,
      ?unit:String):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    var input = doc.definition(instance.definitionId).input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    setInstanceOverrideCanonical(doc, instance, name, input.normalize(value, unit == null ? input.unit : unit));
  }

  public static function setInstanceOverrideTyped(doc:Document,
      instance:InstanceElement,
      name:String,
      value:Dynamic):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    var input = doc.definition(instance.definitionId).input(name);
    setInstanceOverrideCanonical(doc, instance, name, input.normalize(value, input.unit));
  }

  static function setInstanceOverrideCanonical(doc:Document,
      instance:InstanceElement,
      name:String,
      canonical:Dynamic):Void {
    var before = instance.typedOverrideValue(name);
    instance.restoreOverride(name, canonical);
    try {
      DocumentRecompute.runBeforeRecomputeHooks(doc);
      instance.restoreDirectShape(resolveInstanceShape(doc, instance));
    } catch (e:Exception) {
      instance.restoreOverride(name, before);
      throw e;
    }
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(instance.id.value));
    doc.recordDocumentChange(new InstanceOverrideChange(doc, instance, name, before, canonical));
  }

  public static function removeInstanceOverride(doc:Document, instance:InstanceElement, name:String):Void {
    DocumentElements.validateOwnedElement(doc, instance);
    var before = instance.typedOverrideValue(name);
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
    doc.recordDocumentChange(new InstanceOverrideChange(doc, instance, name, before, null));
  }

  public static function restoreInstanceOverride(doc:Document,
      instance:InstanceElement,
      name:String,
      value:Dynamic):Void {
    instance.restoreOverride(name, value);
    instance.restoreDirectShape(resolveInstanceShape(doc, instance));
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(instance.id.value));
  }
}
