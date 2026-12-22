package cadkit.parametric;

import std.Observable;

import cadkit.Operation;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.parametric.ChangeSet;
import cadkit.parametric.DatumChanges.LevelElevationChange;
import cadkit.parametric.DatumChanges.ReferencePlaneChange;
import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionChanges.DefinitionCreateChange;
import cadkit.parametric.DefinitionChanges.DefinitionDefaultChange;
import cadkit.parametric.DefinitionChanges.DefinitionPropertyChange;
import cadkit.parametric.DefinitionChanges.InstanceDefinitionChange;
import cadkit.parametric.DefinitionChanges.InstanceOverrideChange;
import cadkit.parametric.DefinitionId;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.DocumentId;
import cadkit.parametric.Element;
import cadkit.parametric.ElementChanges.ElementCreateChange;
import cadkit.parametric.ElementChanges.ElementNameChange;
import cadkit.parametric.ElementChanges.ElementOutputChange;
import cadkit.parametric.ElementChanges.ElementPropertyChange;
import cadkit.parametric.ElementChanges.ElementRemoveChange;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementKind;
import cadkit.parametric.ElementReference;
import cadkit.parametric.EvaluationCancelled;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.ExpressionValue;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureActiveChange;
import cadkit.parametric.FeatureId;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.LevelElement;
import cadkit.parametric.NamedParameterChange;
import cadkit.parametric.OutputSelectionChange;
import cadkit.parametric.ParameterExpression;
import cadkit.parametric.ParameterExpressionChange;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import cadkit.parametric.Placement;
import cadkit.parametric.RecomputeError.RecomputeOutcomeError;
import cadkit.parametric.PlacementChange;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.ReferencePlaneElement;
import cadkit.parametric.Relationship;
import cadkit.parametric.RelationshipChanges.RelationshipCreateChange;
import cadkit.parametric.RelationshipChanges.RelationshipEndpointsChange;
import cadkit.parametric.RelationshipChanges.RelationshipPropertyChange;
import cadkit.parametric.RelationshipChanges.RelationshipRemoveChange;
import cadkit.parametric.RelationshipId;
import cadkit.parametric.TopologyReferenceUpdate;
import cadkit.parametric.Transaction;
import cadkit.parametric.UnitConversion;
import spatialkit.LengthUnit;

/** Haxeon-owned parametric feature document. */
class Document implements Observable {
  private static var nextToken:Int = 1;

  private var nextId:Int;

  public final id:DocumentId;
  public final lengthUnit:String;
  public final metresPerUnit:Float;

  private final elements:DocumentIndex<Element>;
  private var issuedElementIds:Map<String, Bool>;
  /** How many ids this document has issued (see `issue`). */
  private var issuedIdCount:Int = 0;
  private final dimensions:Array<NamedParameter>;
  private final definitions:DocumentIndex<Definition>;
  private final definitionCache:Map<String, Shape>;
  private final issuedDefinitionIds:Map<String, Bool>;
  private final relationships:DocumentIndex<Relationship>;
  private var issuedRelationshipIds:Map<String, Bool>;

  public var definitionEvaluationCount(default, null):Int;
  public var implicitOutputEnabled(default, null):Bool;
  public var recomputeAttemptCount(default, null):Int;
  public var lastRecomputeSeconds(default, null):Float;
  public var lastRecomputeFeatureCount(default, null):Int;
  public var lastSketchSolveSeconds(default, null):Float;
  public var lastSketchSolveCount(default, null):Int;
  public var lastSketchProfileSeconds(default, null):Float;

  private var updatingNamedParameter:Bool;
  private var selectedOutput:Null<Feature>;
  private var closed:Bool;
  private final token:Int;
  private final features:Array<Feature>;
  private var byId:Map<Int, Feature>;
  private var activeTransaction:Null<Transaction>;
  private final undoStack:Array<ChangeSet>;
  private final redoStack:Array<ChangeSet>;
  private final beforeHooks:Array<{id:Int, callback:Void->Void}>;
  private final afterHooks:Array<{id:Int, callback:Void->Void}>;
  private final closeHooks:Array<Void->Void>;
  private var nextHookId:Int;

  public var lastRemapReport(default, null):TopologyRemapReport;

  /** Legacy single callback, retained as a compatibility adapter. Prefer hook registration. */
  public var beforeRecompute:Null<Void->Void>;

  /** Legacy single callback, retained as a compatibility adapter. Prefer hook registration. */
  public var afterRecompute:Null<Void->Void>;

  /** Checked between feature evaluations and by cooperative sketch solving. */
  public var evaluationCancellationCheck:Null<Void->Bool>;

  public function new(?id:DocumentId, implicitOutputEnabled:Bool = true, lengthUnit:String = "mm") {
    this.id = id == null ? new DocumentId() : id;
    this.lengthUnit = lengthUnit;
    this.metresPerUnit = LengthUnit.metresPerUnit(lengthUnit);
    this.implicitOutputEnabled = implicitOutputEnabled;
    token = nextToken;
    nextToken++;
    nextId = 1;
    dimensions = [];
    definitions = new DocumentIndex<Definition>();
    definitionCache = new Map();
    issuedDefinitionIds = new Map();
    relationships = new DocumentIndex<Relationship>();
    issuedRelationshipIds = new Map();
    definitionEvaluationCount = 0;
    recomputeAttemptCount = 0;
    lastRecomputeSeconds = 0;
    lastRecomputeFeatureCount = 0;
    lastSketchSolveSeconds = 0;
    lastSketchSolveCount = 0;
    lastSketchProfileSeconds = 0;
    elements = new DocumentIndex<Element>();
    issuedElementIds = new Map<String, Bool>();
    updatingNamedParameter = false;
    selectedOutput = null;
    closed = false;
    features = [];
    byId = new Map<Int, Feature>();
    activeTransaction = null;
    undoStack = [];
    redoStack = [];
    beforeHooks = [];
    afterHooks = [];
    closeHooks = [];
    nextHookId = 1;
    lastRemapReport = new TopologyRemapReport();
    beforeRecompute = null;
    afterRecompute = null;
    evaluationCancellationCheck = null;
  }

  public function createDefinition(name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>):Definition {
    var result = installDefinition(new DefinitionId(issue("definition", issuedDefinitionIds)), name, recipe, inputs,
      outputs);
    recordDocumentChange(new DefinitionCreateChange(this, result, definitions.length - 1));
    return result;
  }

  /** Snapshot a feature document as a reusable, input-bound, named-output definition. */
  public function createSubgraphDefinition(name:String,
      graph:Document,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      inputBindings:Map<String, String>,
      outputFeatures:Map<String, Int>):Definition {
    ensureOpen();
    if (graph == null || graph == this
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
    var result = installDefinition(new DefinitionId(issue("definition", issuedDefinitionIds)), name,
      Definition.SubgraphRecipe, inputs, outputs,
      subgraph);
    recordDocumentChange(new DefinitionCreateChange(this, result, definitions.length - 1));
    return result;
  }

  public function installDefinition(id:DefinitionId,
      name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      ?subgraph:DefinitionSubgraph):Definition {
    if (issuedDefinitionIds.exists(id.value)) throw new ParametricError("duplicate or previously issued definition ID: "
      + id.value);
    if ((recipe == Definition.SubgraphRecipe)
      != (subgraph != null)) throw new ParametricError("feature subgraph recipe and graph payload do not match");
    var result = new Definition(this, id, name, recipe, inputs, outputs, subgraph);
    definitions.push(id.value, result);
    issuedDefinitionIds.set(id.value, true);
    return result;
  }

  /** Retire an unused definition and preserve its order on undo. */
  public function removeUnusedDefinition(target:Definition):Bool {
    validateOwnedDefinition(target);
    for (element in elements) if (element.kind == "instance") {
      final instance:InstanceElement = cast element;
      if (instance.definitionId.value == target.id.value) return false;
    }
    final index = definitions.indexOf(target);
    restoreDefinitionRemoval(target);
    recordDocumentChange(new DefinitionChanges.DefinitionRemoveChange(this, target, index));
    return true;
  }

  public function restoreDefinitionRemoval(definition:Definition):Void {
    definitions.remove(definition.id.value, definition);
  }

  public function restoreDefinitionInsertion(definition:Definition, index:Int):Void {
    if (definitions.exists(definition.id.value)) throw new ParametricError("definition is already registered");
    definitions.insert(definition.id.value, index, definition);
  }

  public function definition(id:DefinitionId):Definition {
    var result = definitions.get(id.value);
    if (result == null) throw new ParametricError("unresolved definition: " + id.value);
    return result;
  }

  public function allDefinitions():Array<Definition> return definitions.snapshot();

  public function createInstance(name:String, definition:Definition, ?placement:Placement):InstanceElement {
    if (definition.document != this) throw new ParametricError("definition belongs to another document");
    definition.primaryGeometryOutput();
    var id = newElementId();
    var result = new InstanceElement(this, id, name, definition.id);
    if (placement != null) result.restorePlacement(placement, null);
    installRecord(result);
    result.restoreDirectShape(resolveInstanceShape(result));
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  public function installInstance(name:String,
      id:ElementId, definitionId:DefinitionId, overrides:Map<String, Dynamic>):InstanceElement {
    definition(definitionId).primaryGeometryOutput();
    var result = new InstanceElement(this, id, name, definitionId);
    for (key in overrides.keys()) {
      var input = definition(definitionId).input(key);
      result.restoreOverride(key,
        input.normalize(overrides.get(key), input.isNumeric() ? UnitConversion.canonicalUnit(input.kind) : input.unit));
    }
    installRecord(result);
    result.restoreDirectShape(resolveInstanceShape(result));
    return result;
  }

  public function duplicateInstance(source:InstanceElement, ?name:String):InstanceElement {
    validateOwnedElement(source);
    var overrides = new Map<String, Dynamic>();
    for (key in source.overrideNames()) overrides.set(key, source.typedOverrideValue(key));
    var result = installInstance(name == null ? source.name + " copy" : name,
      newElementId(),
      source.definitionId,
      overrides);
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  /** Detach one instance from its shared definition without changing its element identity. */
  public function makeInstanceUnique(instance:InstanceElement, ?definitionName:String):Definition {
    validateOwnedElement(instance);
    var source = definition(instance.definitionId);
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
    var unique = installDefinition(new DefinitionId(issue("definition", issuedDefinitionIds)), name, source.recipe,
      inputs, outputs, subgraph);
    for (property in source.properties()) unique.restoreProperty(property.name, property);
    var previousDefinition = instance.definitionId;
    try {
      restoreInstanceDefinition(instance, unique.id);
    } catch (error:Exception) {
      restoreDefinitionRemoval(unique);
      throw error;
    }
    recordDocumentChange(new DefinitionCreateChange(this, unique, definitions.length - 1));
    recordDocumentChange(new InstanceDefinitionChange(this, instance, previousDefinition, unique.id));
    return unique;
  }

  /** Restore an instance's definition and published shape for undo/redo. */
  public function restoreInstanceDefinition(instance:InstanceElement, definitionId:DefinitionId):Void {
    validateOwnedElement(instance);
    var nextDefinition = definition(definitionId);
    nextDefinition.primaryGeometryOutput();
    var previousDefinition = instance.definitionId;
    if (previousDefinition.value == definitionId.value) return;
    instance.restoreDefinitionId(definitionId);
    var nextShape:Shape;
    try {
      nextShape = resolveInstanceShape(instance);
    } catch (error:Exception) {
      instance.restoreDefinitionId(previousDefinition);
      throw error;
    }
    instance.restoreDirectShape(nextShape);
  }

  private function instanceKey(instance:InstanceElement, output:String):String {
    var definition = definition(instance.definitionId);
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
      for (element in elements) if (element.kind == "instance") {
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
          + "," + frame.z + "," + frame.qx + "," + frame.qy + "," + frame.qz + "," + frame.qw + ":" + instanceKey(child,
          this.definition(child.definitionId).primaryGeometryOutput().name));
      }
    }
    return parts.join("|");
  }

  /** The same resolved-input key used by the definition geometry cache. */
  public function resolvedInputKey(instance:InstanceElement):String return instanceKey(instance,
    definition(instance.definitionId).primaryGeometryOutput().name);

  private function resolveInstanceShape(instance:InstanceElement):Shape {
    var definition = definition(instance.definitionId);
    return definitionOutput(instance, definition.primaryGeometryOutput().name);
  }

  public function definitionOutput(instance:InstanceElement, output:String):Shape {
    validateOwnedElement(instance);
    var key = instanceKey(instance, output);
    var known = definitionCache.get(key);
    if (known != null) return known;
    var result = evaluateDefinition(definition(instance.definitionId), instance, output);
    definitionCache.set(key, result);
    return result;
  }

  private function evaluateDefinition(definition:Definition, instance:InstanceElement, output:String):Shape {
    definitionEvaluationCount++;
    return DefinitionEvaluatorRegistry.evaluate(definition, instance, output);
  }

  private function refreshDefinition(definition:Definition):Void {
    var staged:Array<{instance:InstanceElement, shape:Shape}> = [];
    for (element in elements) if (element.kind == "instance") {
      var instance:InstanceElement = cast element;
      if (instance.definitionId.value == definition.id.value) staged.push({
        instance: instance,
        shape: resolveInstanceShape(instance)
      });
    }
    for (value in staged) value.instance.restoreDirectShape(value.shape);
    invalidateFrom(DependencyNode.DefinitionNode(definition.id.value));
  }

  public function setDefinitionDefault(definition:Definition, name:String, value:Float, ?unit:String):Void {
    var input = definition.input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    setDefinitionDefaultCanonical(definition, name, input.normalize(value, unit == null ? input.unit : unit), false);
  }

  public function setDefinitionDefaultTyped(definition:Definition, name:String, value:Dynamic):Void {
    var input = definition.input(name);
    setDefinitionDefaultCanonical(definition, name, input.normalize(value, input.unit), false);
  }

  public function setUserEditedDefinitionDefault(definition:Definition, name:String, value:Float, ?unit:String):Void {
    var input = definition.input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    setDefinitionDefaultCanonical(definition, name, input.normalize(value, unit == null ? input.unit : unit), true);
  }

  public function setUserEditedDefinitionDefaultTyped(definition:Definition, name:String, value:Dynamic):Void {
    var input = definition.input(name);
    setDefinitionDefaultCanonical(definition, name, input.normalize(value, input.unit), true);
  }

  private function setDefinitionDefaultCanonical(definition:Definition,
      name:String, canonical:Dynamic, userEdited:Bool):Void {
    var input = definition.input(name);
    var before = input.defaultValue;
    var beforeEditedByUser = input.editedByUser;
    var afterEditedByUser = beforeEditedByUser || userEdited;
    var revision = definition.revision;
    if (before == canonical) return;
    definition.restoreDefault(name, canonical, revision + 1, afterEditedByUser);
    try {
      runBeforeRecomputeHooks();
      refreshDefinition(definition);
    } catch (e:Exception) {
      definition.restoreDefault(name, before, revision, beforeEditedByUser);
      throw e;
    }
    recordDocumentChange(new DefinitionDefaultChange(this,
      definition,
      name,
      before,
      beforeEditedByUser,
      revision,
      canonical,
      afterEditedByUser,
      revision + 1));
  }

  public function restoreDefinitionDefault(definition:Definition,
      name:String,
      value:Dynamic,
      revision:Int,
      editedByUser:Bool):Void {
    definition.restoreDefault(name, value, revision, editedByUser);
    refreshDefinition(definition);
  }

  public function setInstanceOverride(instance:InstanceElement, name:String, value:Float, ?unit:String):Void {
    validateOwnedElement(instance);
    var input = definition(instance.definitionId).input(name);
    if (!input.isNumeric()) throw new ParametricError("definition input is not numeric: " + name);
    setInstanceOverrideCanonical(instance, name, input.normalize(value, unit == null ? input.unit : unit));
  }

  public function setInstanceOverrideTyped(instance:InstanceElement, name:String, value:Dynamic):Void {
    validateOwnedElement(instance);
    var input = definition(instance.definitionId).input(name);
    setInstanceOverrideCanonical(instance, name, input.normalize(value, input.unit));
  }

  private function setInstanceOverrideCanonical(instance:InstanceElement, name:String, canonical:Dynamic):Void {
    var before = instance.typedOverrideValue(name);
    instance.restoreOverride(name, canonical);
    try {
      runBeforeRecomputeHooks();
      instance.restoreDirectShape(resolveInstanceShape(instance));
    } catch (e:Exception) {
      instance.restoreOverride(name, before);
      throw e;
    }
    invalidateFrom(DependencyNode.ElementNode(instance.id.value));
    recordDocumentChange(new InstanceOverrideChange(this, instance, name, before, canonical));
  }

  public function removeInstanceOverride(instance:InstanceElement, name:String):Void {
    validateOwnedElement(instance);
    var before = instance.typedOverrideValue(name);
    if (before == null) return;
    instance.restoreOverride(name, null);
    try {
      runBeforeRecomputeHooks();
      instance.restoreDirectShape(resolveInstanceShape(instance));
    } catch (error:Exception) {
      instance.restoreOverride(name, before);
      throw error;
    }
    invalidateFrom(DependencyNode.ElementNode(instance.id.value));
    recordDocumentChange(new InstanceOverrideChange(this, instance, name, before, null));
  }

  public function restoreInstanceOverride(instance:InstanceElement, name:String, value:Dynamic):Void {
    instance.restoreOverride(name, value);
    instance.restoreDirectShape(resolveInstanceShape(instance));
    invalidateFrom(DependencyNode.ElementNode(instance.id.value));
  }

  public function createElement(name:String, output:Feature):Element {
    var identity = new ElementId(issue("element", issuedElementIds));
    var result = installElement(name, output, identity);
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  /** Create an addressable, placeable object that does not publish feature geometry. */
  public function createObject(name:String):Element {
    var result = installObject(name, newElementId());
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  /** Codec path for a geometry-free persistent object. */
  public function installObject(name:String, id:ElementId):Element {
    ensureOpen();
    var result = new Element(this, id, name, ElementKind.Object);
    installRecord(result);
    return result;
  }

  /** Codec path: installs a persisted record without creating undo history. */
  public function installElement(name:String, output:Feature, id:ElementId):Element {
    ensureOpen();
    validateElementName(name);
    validateElementOutput(output);
    if (issuedElementIds.exists(id.value)) throw new ParametricError("duplicate or previously issued element ID: "
      + id.value);
    var result = new Element(this, id, name, "geometry", output);
    elements.push(id.value, result);
    issuedElementIds.set(id.value, true);
    return result;
  }

  public function createLevel(name:String,
      elevation:Float, offset:Float = 0, ?relativeTo:ElementReference):LevelElement {
    if (relativeTo != null) resolveElement(relativeTo, "level");
    var id = newElementId();
    var result = new LevelElement(this, id, name, elevation, offset, relativeTo);
    installRecord(result);
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  public function createReferencePlane(name:String, plane:Plane):ReferencePlaneElement {
    var id = newElementId();
    var result = new ReferencePlaneElement(this, id, name, plane);
    installRecord(result);
    recordDocumentChange(new ElementCreateChange(this, result, elements.length - 1));
    return result;
  }

  /** Create a persistent typed edge between two elements owned by this document. */
  public function createRelationship(typeName:String, source:ElementReference, target:ElementReference):Relationship {
    var result = installRelationship(newRelationshipId(), typeName, source, target);
    recordDocumentChange(new RelationshipCreateChange(this, result, relationships.length - 1));
    return result;
  }

  /** Codec path for a persisted relationship. */
  public function installRelationship(id:RelationshipId,
      typeName:String,
      source:ElementReference,
      target:ElementReference):Relationship {
    ensureOpen();
    if (id == null) throw new ParametricError("relationship ID must not be null");
    validateRelationshipEndpoint(source);
    validateRelationshipEndpoint(target);
    if (issuedRelationshipIds.exists(id.value))
      throw new ParametricError("duplicate or previously issued relationship ID: " + id.value);
    var result = new Relationship(this, id, typeName, source, target);
    relationships.push(id.value, result);
    issuedRelationshipIds.set(id.value, true);
    return result;
  }

  private function newRelationshipId():RelationshipId {
    return new RelationshipId(issue("relationship", issuedRelationshipIds));
  }

  public function relationship(id:RelationshipId):Relationship {
    ensureOpen();
    var result = relationships.get(id.value);
    if (result == null) throw new ParametricError("unresolved relationship: " + id.value);
    return result;
  }

  public function findRelationship(id:RelationshipId):Null<Relationship> {
    ensureOpen();
    return relationships.get(id.value);
  }

  public function allRelationships():Array<Relationship> {
    ensureOpen();
    return relationships.snapshot();
  }

  public function relationshipCount():Int {
    ensureOpen();
    return relationships.length;
  }

  public function relationshipsForElement(id:ElementId):Array<Relationship> {
    ensureOpen();
    return [for (relationship in relationships) if ((relationship.source.documentId.value == this.id.value
      && relationship.source.elementId.value == id.value) || (relationship.target.documentId.value == this.id.value
      && relationship.target.elementId.value == id.value)) relationship];
  }

  public function removeRelationship(id:RelationshipId):Void {
    var target = relationship(id);
    var index = relationships.indexOf(target);
    restoreRelationshipRemoval(target);
    recordDocumentChange(new RelationshipRemoveChange(this, target, index));
  }

  public function restoreRelationshipInsertion(relationship:Relationship, index:Int):Void {
    if (relationship == null || relationship.document != this
      || relationships.exists(relationship.id.value)) throw new ParametricError("cannot restore relationship");
    validateRelationshipEndpoint(relationship.source);
    validateRelationshipEndpoint(relationship.target);
    var insertion = index < 0 ? 0 : (index > relationships.length ? relationships.length : index);
    relationships.insert(relationship.id.value, insertion, relationship);
    for (property in relationship.properties()) validatePropertyReferences(property);
  }

  public function restoreRelationshipRemoval(relationship:Relationship):Void {
    validateOwnedRelationship(relationship);
    relationships.remove(relationship.id.value, relationship);
  }

  public function setRelationshipEndpoints(relationship:Relationship,
      source:ElementReference, target:ElementReference):Void {
    validateOwnedRelationship(relationship);
    validateRelationshipEndpoint(source);
    validateRelationshipEndpoint(target);
    var beforeSource = relationship.source;
    var beforeTarget = relationship.target;
    if (sameElementReference(beforeSource, source) && sameElementReference(beforeTarget, target)) return;
    relationship.restoreEndpoints(source, target);
    recordDocumentChange(new RelationshipEndpointsChange(this,
      relationship, beforeSource, beforeTarget, source, target));
  }

  public function restoreRelationshipEndpoints(relationship:Relationship,
      source:ElementReference,
      target:ElementReference):Void {
    validateOwnedRelationship(relationship);
    validateRelationshipEndpoint(source);
    validateRelationshipEndpoint(target);
    relationship.restoreEndpoints(source, target);
  }

  private function sameElementReference(first:ElementReference,
      second:ElementReference):Bool return first != null && second != null
    && first.documentId.value == second.documentId.value && first.elementId.value == second.elementId.value;

  private function validateOwnedRelationship(relationship:Relationship):Void {
    if (relationship == null || relationship.document != this || relationships.get(relationship.id.value)
      != relationship) throw new ParametricError("relationship belongs to another document or has been removed");
  }

  private function validateRelationshipEndpoint(reference:ElementReference):Void {
    if (reference == null) throw new ParametricError("relationship endpoint must not be null");
    if (reference.documentId.value == id.value && elements.get(reference.elementId.value)
      == null) throw new ParametricError("relationship endpoint is unresolved: " + reference.elementId.value);
  }

  public function setRelationshipProperty(target:Relationship, property:TypedProperty):Void {
    validateOwnedRelationship(target);
    validateProperty(property);
    validatePropertyReferences(property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    recordDocumentChange(new RelationshipPropertyChange(this, target, property.name, before, property));
  }

  public function removeRelationshipProperty(target:Relationship, name:String):Void {
    validateOwnedRelationship(target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    recordDocumentChange(new RelationshipPropertyChange(this, target, name, before, null));
  }

  public function restoreRelationshipProperty(target:Relationship, name:String, value:Null<TypedProperty>):Void {
    validateOwnedRelationship(target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      validatePropertyReferences(value);
    }
    target.restoreProperty(name, value);
  }

  public function installLevel(name:String,
      id:ElementId,
      elevation:Float,
      offset:Float = 0,
      ?relativeTo:ElementReference):LevelElement {
    if (relativeTo != null) resolveElement(relativeTo, "level");
    var result = new LevelElement(this, id, name, elevation, offset, relativeTo);
    installRecord(result);
    return result;
  }

  public function installReferencePlane(name:String, id:ElementId, plane:Plane):ReferencePlaneElement {
    var result = new ReferencePlaneElement(this, id, name, plane);
    installRecord(result);
    return result;
  }

  private function newElementId():ElementId return new ElementId(issue("element", issuedElementIds));

  /**
   * A new `kind` id, numbered by how many ids this document has issued, skipping any in `issued`: the same steps recorded
   * give the same ids, so a recording saves to the same text every time. Ids are unique within their document; a reference
   * from another document names the document too (`PersistentReference`).
   */
  private function issue(kind:String, issued:Map<String, Bool>):String {
    var value = "";
    do value = kind + "-" + std.text.Format.hex(++issuedIdCount).toUpperCase() while (issued.exists(value));
    return value;
  }

  private function installRecord(result:Element):Void {
    validateElementName(result.name);
    if (issuedElementIds.exists(result.id.value))
      throw new ParametricError("duplicate or previously issued element ID: " + result.id.value);
    elements.push(result.id.value, result);
    issuedElementIds.set(result.id.value, true);
  }

  public function setLevelElevation(level:LevelElement, value:Float):Void {
    validateOwnedElement(level);
    if (!Math.isFinite(value)) throw new ParametricError("level elevation must be finite");
    var old = level.elevation;
    if (old == value) return;
    level.restoreElevation(value);
    recordDocumentChange(new LevelElevationChange(level, old, value));
  }

  public function setReferencePlane(datum:ReferencePlaneElement, value:Plane):Void {
    validateOwnedElement(datum);
    var old = datum.plane;
    datum.restorePlane(value);
    recordDocumentChange(new ReferencePlaneChange(datum, old, value));
  }

  public function datumChanged(datum:Element):Void {
    invalidateFrom(DependencyNode.ElementNode(datum.id.value));
  }

  public function worldPlacement(element:Element):Placement {
    validateOwnedElement(element);
    return resolvePlacement(element, new Map<String, Bool>());
  }

  private function resolvePlacement(element:Element, visiting:Map<String, Bool>):Placement {
    if (visiting.exists(element.id.value)) throw new ParametricError("placement parent cycle: " + element.id.value);
    visiting.set(element.id.value, true);
    var result = element.localPlacement;
    if (element.placementParent != null) {
      var parent = resolveElement(element.placementParent);
      if (!isPlaceable(parent)) throw new ParametricError("incompatible placement parent kind: " + parent.kind);
      result = resolvePlacement(parent, visiting).compose(result);
    }
    visiting.remove(element.id.value);
    return result;
  }

  public function setElementPlacement(element:Element, value:Placement):Void {
    validateOwnedElement(element);
    if (element.placementDerived) throw new ParametricError("element placement is derived: " + element.id.value);
    if (!isPlaceable(element)) throw new ParametricError("element kind does not support placement: " + element.kind);
    var old = element.localPlacement;
    if (old == value) return;
    restoreElementPlacement(element, value, element.placementParent);
    recordDocumentChange(new PlacementChange(this,
      element,
      old,
      element.placementParent,
      value,
      element.placementParent));
  }

  public function reparentElement(element:Element, parent:Null<ElementReference>, preserveWorld:Bool):Void {
    validateOwnedElement(element);
    if (element.placementDerived) throw new ParametricError("element placement is derived: " + element.id.value);
    if (!isPlaceable(element)) throw new ParametricError("element kind does not support placement parents: "
      + element.kind);
    validatePlacementParent(element, parent);
    var oldParent = element.placementParent;
    var oldLocal = element.localPlacement;
    var world = worldPlacement(element);
    var next = oldLocal;
    if (preserveWorld) {
      var parentWorld = parent == null ? Placement.identity() : worldPlacement(resolveElement(parent));
      next = parentWorld.inverse().compose(world);
    }
    restoreElementPlacement(element, next, parent);
    recordDocumentChange(new PlacementChange(this, element, oldLocal, oldParent, next, parent));
  }

  private function isPlaceable(element:Element):Bool return element.kind == ElementKind.Geometry
    || element.kind == ElementKind.Instance || element.kind == ElementKind.Object;

  private function validatePlacementParent(element:Element, parent:Null<ElementReference>):Void {
    var cursor = parent;
    var seen = new Map<String, Bool>();
    while (cursor != null) {
      var candidate = resolveElement(cursor);
      if (!isPlaceable(candidate)) throw new ParametricError("incompatible placement parent kind: " + candidate.kind);
      if (candidate == element) throw new ParametricError("placement parent cycle: " + element.id.value);
      if (seen.exists(candidate.id.value)) throw new ParametricError("placement parent cycle: " + candidate.id.value);
      seen.set(candidate.id.value, true);
      cursor = candidate.placementParent;
    }
  }

  public function restoreElementPlacement(element:Element, value:Placement, parent:Null<ElementReference>):Void {
    element.restorePlacement(value, parent);
    invalidateFrom(DependencyNode.ElementNode(element.id.value));
  }

  public function duplicateElement(source:Element, ?name:String):Element {
    validateOwnedElement(source);
    if (source.kind == ElementKind.Object) {
      var result = createObject(name == null ? source.name + " copy" : name);
      result.restorePlacement(source.localPlacement, null);
      for (property in source.properties()) result.restoreProperty(property.name, property);
      return result;
    }
    if (source.output == null) throw new ParametricError("datum duplication requires its typed API");
    return createElement(name == null ? source.name + " copy" : name, cast source.output);
  }

  public function removeElement(id:ElementId):Void {
    var target = element(id);
    var index = elements.indexOf(target);
    restoreElementRemoval(target);
    recordDocumentChange(new ElementRemoveChange(this, target, index));
  }

  public function renameElement(target:Element, name:String):Void {
    validateOwnedElement(target);
    validateElementName(name);
    if (target.name == name) return;
    var previous = target.name;
    target.restoreName(name);
    recordDocumentChange(new ElementNameChange(target, previous, name));
  }

  public function setElementOutput(target:Element, output:Feature):Void {
    validateOwnedElement(target);
    validateElementOutput(output);
    var previous = target.output;
    if (previous == null) throw new ParametricError("element has no feature output: " + target.id.value);
    if (previous == output) return;
    target.restoreOutput(output);
    invalidateFrom(DependencyNode.ElementNode(target.id.value));
    recordDocumentChange(new ElementOutputChange(target, previous, output));
  }

  public function allElements():Array<Element> {
    ensureOpen();
    return elements.snapshot();
  }

  public function elementCount():Int {
    ensureOpen();
    return elements.length;
  }

  public function elementAt(index:Int):Element {
    ensureOpen();
    if (index < 0 || index >= elements.length) throw new ParametricError("element index is out of range");
    return elements.at(index);
  }

  public function element(id:ElementId):Element {
    ensureOpen();
    var result = elements.get(id.value);
    if (result == null) throw new ParametricError("unresolved element: " + id.value);
    return result;
  }

  public function findElement(id:ElementId):Null<Element> {
    ensureOpen();
    return elements.get(id.value);
  }

  public function resolveElement(reference:ElementReference, ?expectedKind:String):Element {
    var state = reference.state(this, expectedKind);
    if (state
      != "resolved") throw new ParametricError("element reference is " + state + ": " + reference.elementId.value);
    return element(reference.elementId);
  }

  public function levelElevation(reference:ElementReference):Float {
    return resolveLevel(reference, new Map<String, Bool>());
  }

  private function resolveLevel(reference:ElementReference, visiting:Map<String, Bool>):Float {
    var level:LevelElement = cast resolveElement(reference, "level");
    if (visiting.exists(level.id.value)) throw new ParametricError("level reference cycle: " + level.id.value);
    visiting.set(level.id.value, true);
    var value = level.elevation + level.offset;
    if (level.relativeTo != null) value += resolveLevel(level.relativeTo, visiting);
    visiting.remove(level.id.value);
    return value;
  }

  public function restoreElementInsertion(element:Element, index:Int):Void {
    if (element.document != this
      || elements.exists(element.id.value)) throw new ParametricError("cannot restore element: "
      + element.id.value);
    var insertion = index < 0 ? 0 : (index > elements.length ? elements.length : index);
    elements.insert(element.id.value, insertion, element);
    datumChanged(element);
  }

  public function restoreElementRemoval(element:Element):Void {
    validateOwnedElement(element);
    validateNoElementPropertyReferences(element);
    datumChanged(element);
    element.clearPlacedShape();
    elements.remove(element.id.value, element);
  }

  public function setElementProperty(target:Element, property:TypedProperty):Void {
    validateOwnedElement(target);
    validateProperty(property);
    validatePropertyReferences(property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    recordDocumentChange(new ElementPropertyChange(this, target, property.name, before, property));
  }

  public function removeElementProperty(target:Element, name:String):Void {
    validateOwnedElement(target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    recordDocumentChange(new ElementPropertyChange(this, target, name, before, null));
  }

  public function restoreElementProperty(target:Element, name:String, value:Null<TypedProperty>):Void {
    validateOwnedElement(target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      validatePropertyReferences(value);
    }
    target.restoreProperty(name, value);
  }

  public function setDefinitionProperty(target:Definition, property:TypedProperty):Void {
    validateOwnedDefinition(target);
    validateProperty(property);
    validatePropertyReferences(property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    recordDocumentChange(new DefinitionPropertyChange(this, target, property.name, before, property));
  }

  public function removeDefinitionProperty(target:Definition, name:String):Void {
    validateOwnedDefinition(target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    recordDocumentChange(new DefinitionPropertyChange(this, target, name, before, null));
  }

  public function restoreDefinitionProperty(target:Definition, name:String, value:Null<TypedProperty>):Void {
    validateOwnedDefinition(target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      validatePropertyReferences(value);
    }
    target.restoreProperty(name, value);
  }

  private function validateProperty(property:TypedProperty):Void {
    if (property == null) throw new ParametricError("property must not be null");
    if (property.name == null
      || property.name.trim() == "") throw new ParametricError("property name must not be empty");
  }

  private function validateOwnedDefinition(definition:Definition):Void {
    if (definition == null || definition.document != this || definitions.get(definition.id.value)
      != definition) throw new ParametricError("definition belongs to another document or has been removed");
  }

  private function validatePropertyReferences(property:TypedProperty):Void {
    if (!(property.value is PersistentReference)) return;
    var reference:PersistentReference = cast property.value;
    if (reference.documentId != id.value) return;
    switch reference.targetType {
      case PersistentReference.ElementTarget:
        if (elements.get(reference.targetId)
          == null) throw new ParametricError("property references a missing element: " + reference.targetId);
      case PersistentReference.DefinitionTarget:
        if (definitions.get(reference.targetId)
          == null) throw new ParametricError("property references a missing definition: " + reference.targetId);
      case PersistentReference.FeatureTarget:
        var featureId = (switch Int.parse(reference.targetId.trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (featureId == null || byId.get(featureId)
          == null) throw new ParametricError("property references a missing feature: " + reference.targetId);
      default:
        throw new ParametricError("unsupported property reference target: " + reference.targetType);
    }
  }

  /** Codec verification after every referenced document record has been installed. */
  public function validatePersistentReferences():Void {
    for (element in elements) for (property in element.properties()) {
      validateProperty(property);
      validatePropertyReferences(property);
    }
    for (definition in definitions) for (property in definition.properties()) {
      validateProperty(property);
      validatePropertyReferences(property);
    }
    for (relationship in relationships) {
      validateRelationshipEndpoint(relationship.source);
      validateRelationshipEndpoint(relationship.target);
      for (property in relationship.properties()) {
        validateProperty(property);
        validatePropertyReferences(property);
      }
    }
  }

  private function validateNoElementPropertyReferences(target:Element):Void {
    for (element in elements) {
      if (element == target) continue;
      if (element.placementParent != null
        && element.placementParent.documentId.value == id.value && element.placementParent.elementId.value == target.id
        .value) throw new ParametricError("element is still referenced as a placement parent: " + target.id.value);
      for (property in element.properties()) if (propertyReferencesElement(property,
        target.id.value)) throw new ParametricError("element is still referenced by property "
        + property.name + ": " + target.id.value);
      if (element.kind == ElementKind.Level) {
        var level:LevelElement = cast element;
        if (level.relativeTo != null
          && level.relativeTo.documentId.value == id.value && level.relativeTo.elementId.value
          == target.id.value) throw new ParametricError("element is still referenced by a level: " + target.id.value);
      }
    }
    for (definition in definitions) for (property in definition.properties()) if (propertyReferencesElement(property,
      target.id.value)) throw new ParametricError("element is still referenced by definition property "
      + property.name + ": " + target.id.value);
    for (relationship in relationships) {
      if (relationship.source.documentId.value == id.value && relationship.source.elementId.value == target.id.value)
        throw new ParametricError("element is still the source of relationship " + relationship.id.value);
      if (relationship.target.documentId.value == id.value && relationship.target.elementId.value == target.id.value)
        throw new ParametricError("element is still the target of relationship " + relationship.id.value);
      for (property in relationship.properties()) if (propertyReferencesElement(property,
        target.id.value)) throw new ParametricError("element is still referenced by relationship property "
        + property.name + ": " + target.id.value);
    }
    for (feature in features) if (feature.active) for (reference in feature.elementReferences())
      if (reference.documentId.value == id.value && reference.elementId.value
      == target.id.value) throw new ParametricError("element is still referenced by feature "
      + feature.id.toInt() + ": " + target.id.value);
  }

  private function propertyReferencesElement(property:TypedProperty, elementId:String):Bool {
    if (!(property.value is PersistentReference)) return false;
    var reference:PersistentReference = cast property.value;
    return reference.documentId == id.value
      && reference.targetType == PersistentReference.ElementTarget && reference.targetId == elementId;
  }

  private function validateOwnedElement(element:Element):Void {
    if (element == null || element.document != this || elements.get(element.id.value)
      != element) throw new ParametricError("element belongs to another document or has been removed");
  }

  private function validateElementName(name:String):Void {
    if (name == null || name.trim() == "") throw new ParametricError("element name must not be empty");
  }

  private function validateElementOutput(output:Feature):Void {
    if (output == null || output.document != this || featureById(output.id.toInt())
      != output) throw new ParametricError("element output belongs to another document");
  }

  /** Group name given to features added while it is set; authoring metadata for history views. */
  public var currentGroup:String = "";

  /** The features that have names, by name (`nameFeature`). */
  private var featuresByName:Map<String, Feature> = new Map();

  /** The tag the faces `feature` makes carry: its name, or `f<id>` when it has none. */
  public static function tagOf(feature:Feature):String return feature.name != ""
    ? feature.name : "f" + feature.id.toInt();

  /** `feature`'s tag, for a face name handed out before the document is evaluated: the step cannot be renamed after this. */
  public static function faceTag(feature:Feature):String {
    @:privateAccess feature.tagIssued = true;
    return tagOf(feature);
  }

  /** The feature whose faces carry `tag` (`tagOf`): the one of that name, or `f<id>`'s; null when there is none. */
  public function featureByTag(tag:String):Null<Feature> {
    var named = featuresByName.get(tag);
    if (named != null) return named;
    if (!std.regex.Regex.compile("^f[0-9]+$").unwrap().isMatch(tag)) return null;
    var id = (switch Int.parse(tag.substr(1).trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    return id == null ? null : featureById(id);
  }

  /** Whether `name` is taken in this document. */
  public function hasFeatureNamed(name:String):Bool return featuresByName.exists(name);

  /**
   * Give `feature` the name its faces are tagged with: lower-case letters, digits and `. _ -`, starting with a letter or
   * digit, unique within the document, and never `f` and a number (the tag of a step with no name).
   */
  public function nameFeature(feature:Feature, name:String):Void {
    ensureOpen();
    if (feature.document != this) throw new ParametricError("named feature belongs to another document");
    if (feature.name == name) return;
    if (!validFeatureName(name))
      throw new ParametricError('"$name" is not a step name: use lower-case letters, digits and . _ -');
    var holder = featuresByName.get(name);
    if (holder != null) throw new ParametricError('step name "$name" is already used by feature ${holder.id.toInt()}');
    if (feature.tagIssued)
      throw new ParametricError('feature ${tagOf(feature)} is renamed after its faces were named; name it first');
    if (feature.name != "") featuresByName.remove(feature.name);
    @:privateAccess feature.name = name;
    featuresByName.set(name, feature);
  }

  static function validFeatureName(name:String):Bool {
    if (name.length == 0) return false;
    var numbered = name.length > 1 && name.charAt(0) == "f";
    for (i in 0...name.length) {
      var c = name.charCodeAt(i);
      var lower = c >= "a".code && c <= "z".code, digit = c >= "0".code && c <= "9".code;
      if (!lower && !digit && (i == 0 || (c != ".".code && c != "_".code && c != "-".code))) return false;
      if (i > 0 && !digit) numbered = false;
    }
    return !numbered;
  }

  /**
   * Session view state, never saved or undone: while it is not -1, features after this index are left out of
   * recompute and the document shows the last active feature at or before it. See `rollTo`.
   */
  public var rollbackIndex(default, null):Int = -1;

  public function add<T:Feature>(feature:T):T {
    ensureOpen();
    if (feature.document != null) throw new ParametricError("feature is already attached to a document");
    if (rollbackIndex >= 0) throw new ParametricError("roll the timeline forward before adding features");

    for (dependency in feature.dependencyFeatures()) {
      if (dependency.ownerToken != token || dependency.id.toInt() == 0
        || !byId.exists(dependency.id.toInt())) throw new ParametricError("feature dependency is not in this document");
      if (dependency.id.toInt() == feature.id.toInt()
        && feature.id.toInt() != 0) throw new ParametricError("feature cannot depend on itself");
    }

    var featureId = new FeatureId(nextId);
    nextId++;
    feature.attach(this, featureId, token);
    if (feature.group == "") feature.group = currentGroup;
    features.push(feature);
    byId.set(featureId.toInt(), feature);
    return feature;
  }

  /** Retain a new graph node for identity, but deactivate it if its transaction is undone. */
  public function trackFeatureCreation(feature:Feature):Void {
    if (activeTransaction == null || feature.document
      != this) throw new ParametricError("tracked feature creation requires an active document transaction");
    recordDocumentChange(new FeatureActiveChange(feature, false, true));
  }

  public function setFeatureActive(feature:Feature, value:Bool):Void {
    if (activeTransaction == null || feature.document
      != this) throw new ParametricError("feature activation requires an active document transaction");
    if (feature.active == value) return;
    var before = feature.active;
    feature.restoreActive(value);
    recordDocumentChange(new FeatureActiveChange(feature, before, value));
  }

  public function isClosed():Bool {
    return closed;
  }

  /** Runtime-only identity for caches whose lifetime follows this document object. */
  public function runtimeIdentity():Int return token;

  /** Register cleanup for runtime state owned by another layer. */
  public function onClose(callback:Void->Void):Void {
    ensureOpen();
    if (callback == null) throw new ParametricError("document close callback must not be null");
    closeHooks.push(callback);
  }

  private function ensureOpen():Void {
    if (closed) throw new ParametricError("document is closed");
  }

  public function defineParameter(name:String, value:Float):NamedParameter {
    return defineTypedParameter(name, value, ParameterKind.Scalar, "1");
  }

  public function defineTypedParameter(name:String, value:Float, kind:String, unit:String):NamedParameter {
    ensureOpen();
    if (name == null || name.trim() == ""
      || !Math.isFinite(value)) throw new ParametricError("named parameter needs a nonempty name and finite value");
    for (existing in dimensions) if (existing.name
      == name) throw new ParametricError("duplicate named parameter: " + name);
    var validatedKind = ParameterKind.validate(kind);
    var validatedUnit = UnitConversion.validateUnit(validatedKind, unit);
    var result = new NamedParameter(this,
      name,
      UnitConversion.toCanonical(value, validatedKind, validatedUnit),
      validatedKind,
      validatedUnit);
    dimensions.push(result);
    return result;
  }

  public function defineExpression(name:String, kind:String, unit:String, source:String):NamedParameter {
    ensureOpen();
    if (name == null
      || name.trim() == "") throw new ParametricError("named parameter needs a nonempty name");
    for (existing in dimensions) if (existing.name
      == name) throw new ParametricError("duplicate named parameter: " + name);
    var parsed = new ParameterExpression(source);
    for (dependency in parsed.dependencies) {
      if (dependency == name) throw new ParametricError("parameter expression cycle detected: " + name);
      parameter(dependency);
    }
    var validatedKind = ParameterKind.validate(kind);
    var validatedUnit = UnitConversion.validateUnit(validatedKind, unit);
    var result = new NamedParameter(this, name, 0, validatedKind, validatedUnit, parsed);
    dimensions.push(result);
    try {
      var evaluated = expressionValue(result);
      result.synchronize(evaluated);
    } catch (error:Exception) {
      dimensions.pop();
      throw error;
    }
    return result;
  }

  public function setExpression(name:String, source:String):Void {
    installParameterExpression(name, source, true);
  }

  /** Codec path: install persisted expression structure without creating undo history. */
  public function installExpression(name:String, source:String):Void {
    installParameterExpression(name, source, false);
  }

  private function installParameterExpression(name:String, source:String, record:Bool):Void {
    ensureOpen();
    var named = parameter(name);
    var parsed = new ParameterExpression(source);
    for (dependency in parsed.dependencies) parameter(dependency);
    var previous = named.expression;
    var previousValue = named.value;
    named.replaceExpression(parsed);
    var nextValue:Float;
    try {
      nextValue = expressionValue(named);
      named.synchronize(nextValue);
    } catch (error:Exception) {
      named.replaceExpression(previous);
      named.synchronize(previousValue);
      throw error;
    }
    if (record) recordDocumentChange(new ParameterExpressionChange(named, previous, parsed, previousValue, nextValue));
  }

  public function parameter(name:String):NamedParameter {
    ensureOpen();
    for (value in dimensions) if (value.name == name) return value;
    throw new ParametricError("unknown named parameter: " + name);
  }

  public function namedParameters():Array<NamedParameter> {
    ensureOpen();
    return dimensions.copy();
  }

  public function setOutput(feature:Feature):Void {
    ensureOpen();
    if (feature.document != this
      || featureById(feature.id.toInt()) != feature) throw new ParametricError("output belongs to another document");
    selectedOutput = feature;
  }

  /** Control whether the last active feature is the implicit document result. */
  public function setImplicitOutputEnabled(value:Bool):Void {
    ensureOpen();
    implicitOutputEnabled = value;
    if (!value) selectedOutput = null;
  }

  public function setOutputTracked(feature:Null<Feature>):Void {
    if (activeTransaction
      == null) throw new ParametricError("tracked output selection requires an active document transaction");
    var before = selectedOutput;
    if (feature == null) selectedOutput = null;
    else setOutput(feature);
    if (before != feature) recordDocumentChange(new OutputSelectionChange(this, before, feature));
  }

  public function restoreOutputSelection(value:Null<Feature>):Void selectedOutput = value;

  /** Without an explicit selection, the last feature remains the primary output. */
  /**
   * Show the history as it stood after feature `index`, or all of it with -1 (also what the last index means). Features
   * after the marker keep their last shapes and are not evaluated, so call `recompute` afterwards. Edits made while
   * rolled back mark their dependents dirty as usual and are evaluated once the marker moves past them. This is not a
   * document edit: it is not recorded in history and not saved.
   */
  public function rollTo(index:Int):Void {
    ensureOpen();
    if (activeTransaction != null) throw new ParametricError("the timeline cannot move inside a transaction");
    if (index < -1 || index >= features.length) throw new ParametricError("rollback index is out of range");
    rollbackIndex = index == features.length - 1 ? -1 : index;
  }

  /** The feature a view shows: the output, or while rolled back the last active feature at or before the marker. */
  public function displayedFeature():Null<Feature> {
    ensureOpen();
    if (rollbackIndex < 0) return outputFeatureOrNull();
    var index = rollbackIndex;
    while (index >= 0) {
      if (features[index].active) return features[index];
      index--;
    }
    return null;
  }

  /** The shape of `displayedFeature`; it must have been evaluated. */
  public function displayedShape():Shape {
    var feature = displayedFeature();
    var shape = feature == null ? null : feature.currentShape();
    if (shape == null) throw new ParametricError("displayed feature has not been evaluated");
    return shape;
  }

  public function outputFeatureOrNull():Null<Feature> {
    ensureOpen();
    if (selectedOutput != null && selectedOutput.active) return selectedOutput;
    if (!implicitOutputEnabled) return null;
    for (index in 0...features.length) {
      var feature = features[features.length - index - 1];
      if (feature.active) return feature;
    }
    return null;
  }

  public function outputFeature():Feature {
    var result = outputFeatureOrNull();
    if (result == null) throw new ParametricError("document has no output feature");
    return result;
  }

  /** Borrow the last successfully committed output. Recompute dirty edits explicitly. */
  public function result():Shape {
    var shape = outputFeature().currentShape();
    if (shape == null) throw new ParametricError("document output has not been evaluated");
    return shape;
  }

  /** Internal Parameter.set routing. Validate every bound slot before touching any value. */
  public function setNamedParameter(parameter:Parameter, next:Float):Bool {
    ensureOpen();
    if (updatingNamedParameter) return false;
    for (named in dimensions) {
      if (!named.contains(parameter)) continue;
      if (named.expression != null) throw new ParametricError("expression parameters are read-only: " + named.name);
      named.validateCanonical(next);
      var bindings = named.bindings();
      for (binding in bindings) binding.validateValue(next);
      if (named.value == next) return true;
      var ownTransaction = activeTransaction == null ? beginTransaction() : null;
      updatingNamedParameter = true;
      try {
        for (binding in bindings) binding.set(next);
        updatingNamedParameter = false;
      } catch (error:Exception) {
        updatingNamedParameter = false;
        if (ownTransaction != null) ownTransaction.cancel();
        throw error;
      }
      if (ownTransaction != null) ownTransaction.commit();
      return true;
    }
    return false;
  }

  public function setStandaloneNamedParameter(parameter:NamedParameter, next:Float):Void {
    ensureOpen();
    if (parameter.document != this || this.parameter(parameter.name)
      != parameter) throw new ParametricError("named parameter belongs to another document");
    parameter.validateCanonical(next);
    var previous = parameter.value;
    if (previous == next) return;
    parameter.restoreStored(next);
    invalidateFrom(DependencyNode.ParameterNode(parameter.name));
    recordDocumentChange(new NamedParameterChange(parameter, previous, next));
  }

  public function expressionValue(parameter:NamedParameter):Float {
    var visiting = new Map<String, Bool>();
    var cached = new Map<String, ExpressionValue>();
    return evaluateNamed(parameter, visiting, cached).value;
  }

  /** Every topology reference that needs a person's decision: ambiguous, unresolved or deleted (TN5). */
  public function brokenReferences():Array<TopologyReference> {
    var broken:Array<TopologyReference> = [];
    for (feature in features) for (index in 0...feature.topologyReferenceCount()) {
      var reference = feature.topologyReferenceAt(index);
      if (reference.state == ReferenceState.Ambiguous || reference.state == ReferenceState.Unresolved
        || reference.state == ReferenceState.Deleted) broken.push(reference);
    }
    return broken;
  }

  public function featureCount():Int {
    return features.length;
  }

  public function featureAt(index:Int):Feature {
    if (index < 0 || index >= features.length) throw new ParametricError("feature index is out of range");
    return features[index];
  }

  public function featureById(featureId:Int):Null<Feature> {
    return byId.get(featureId);
  }

  /** Register a validation or observer that runs before staged recompute work. */
  public function addBeforeRecomputeHook(callback:Void->Void):Int {
    ensureOpen();
    if (callback == null) throw new ParametricError("before-recompute hook must not be null");
    var hookId = nextHookId++;
    beforeHooks.push({id: hookId, callback: callback});
    return hookId;
  }

  /** Register an observer that runs after recompute publication succeeds. */
  public function addAfterRecomputeHook(callback:Void->Void):Int {
    ensureOpen();
    if (callback == null) throw new ParametricError("after-recompute hook must not be null");
    var hookId = nextHookId++;
    afterHooks.push({id: hookId, callback: callback});
    return hookId;
  }

  public function removeBeforeRecomputeHook(hookId:Int):Bool return removeHook(beforeHooks, hookId);

  public function removeAfterRecomputeHook(hookId:Int):Bool return removeHook(afterHooks, hookId);

  private function removeHook(hooks:Array<{id:Int, callback:Void->Void}>, hookId:Int):Bool {
    for (index in 0...hooks.length) if (hooks[index].id == hookId) {
      hooks.splice(index, 1);
      return true;
    }
    return false;
  }

  private function runBeforeRecomputeHooks():Void {
    var failure:Null<Exception> = null;
    if (beforeRecompute != null) try beforeRecompute() catch (error:Exception) failure = error;
    for (hook in beforeHooks.copy()) try hook.callback() catch (error:Exception) if (failure == null) failure = error;
    if (failure != null) throw failure;
  }

  private function runAfterRecomputeHooks():Void {
    var failure:Null<Exception> = null;
    if (afterRecompute != null) try afterRecompute() catch (error:Exception) failure = error;
    for (hook in afterHooks.copy()) try hook.callback() catch (error:Exception) if (failure == null) failure = error;
    if (failure != null) throw failure;
  }

  /** `result` with what `feature` created tagged by its name, or its id when it has none (`tagOf`). */
  static function stampNames(feature:Feature, result:EvaluationResult, context:EvaluationContext):EvaluationResult {
    var inputs:Array<Shape> = [];
    try {
      for (dependency in feature.dependencyFeatures()) if (dependency.active) inputs.push(context.shape(dependency));
      return result.stamped(tagOf(feature), inputs);
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
  }

  /** Non-throwing variant of `recompute`, returning the resulting topology remap report. */
  public function tryRecompute():Result<TopologyRemapReport, RecomputeOutcomeError> {
    try {
      recomputeCore();
      return Ok(lastRemapReport);
    } catch (error:RecomputeError) {
      return Err(FeatureFailed(error));
    } catch (error:EvaluationCancelled) {
      return Err(Cancelled(error));
    } catch (error:ParametricError) {
      return Err(InvalidDocument(error));
    } catch (error:Exception) {
      return Err(ObserverFailed(error));
    }
  }

  public function recompute():Void {
    switch tryRecompute() {
      case Ok(_):
      case Err(FeatureFailed(error)): throw error;
      case Err(Cancelled(error)): throw error;
      case Err(InvalidDocument(error)): throw error;
      case Err(ObserverFailed(error)): throw error;
    }
  }

  private function recomputeCore():Void {
    ensureOpen();
    if (stagedInvalidations != null) throw new ParametricError("finish staging before recomputing");
    var started = std.time.Clock.unixTime();
    var context = new EvaluationContext(this);
    var order:Array<Feature>;
    try {
      runBeforeRecomputeHooks();
      context.checkCancelled();
      synchronizeExpressions();
      order = topologicalOrder();
    } catch (error:Exception) {
      recordRecomputeMetrics(started, 0, context);
      throw error;
    }
    var stagedFeatures:Array<Feature> = [];
    var stagedResults:Array<EvaluationResult> = [];
    var stagedByFeature:Map<Int, EvaluationResult> = new Map();
    var stagedTopologyUpdates:Array<TopologyReferenceUpdate> = [];
    var preparedRemapReport = new TopologyRemapReport();
    var retiredFeatureShapes:Array<Shape> = [];
    var retiredOperations:Array<Operation> = [];
    var retiredReferences:Array<Shape> = [];
    var retiredElements:Array<Shape> = [];
    var evaluatedFeatureCount = 0;
    var current:Null<Feature> = null;
    var previousStates:Map<Int, Array<Int>> = new Map();
    for (feature in features) {
      var generations:Array<Int> = [];
      for (index in 0...feature.topologyReferenceCount()) {
        var reference = feature.topologyReferenceAt(index);
        generations.push(reference.stateGeneration());
      }
      previousStates.set(feature.id.toInt(), generations);
    }

    try {
      for (feature in order) {
        context.checkCancelled();
        current = feature;
        if (!feature.active || !feature.dirty) continue;

        evaluatedFeatureCount++;
        var result:EvaluationResult = stampNames(feature, feature.evaluate(context), context);
        stagedFeatures.push(feature);
        stagedResults.push(result);
        stagedByFeature.set(feature.id.toInt(), result);
        context.stage(feature, result);
      }
      context.checkCancelled();

      for (feature in stagedFeatures) {
        current = feature;
        var updates = feature.prepareTopologyRemaps(stagedByFeature);
        for (update in updates) {
          stagedTopologyUpdates.push(update);
          preparedRemapReport.add(update.state, update.method);
        }
      }
      for (feature in stagedFeatures) {
        if (feature.shape != null) retiredFeatureShapes.push(feature.shape);
        if (feature.provenance != null) retiredOperations.push(feature.provenance);
      }
      for (update in stagedTopologyUpdates) {
        var previous = update.skipped ? null : update.reference.currentShape();
        if (previous != null) retiredReferences.push(previous);
      }
      for (element in elements) {
        var previous = element.cachedPlacedShape();
        if (previous != null) retiredElements.push(previous);
      }
      for (update in stagedTopologyUpdates) update.reference.validateRemapUpdate(update);
      context.checkCancelled();
    } catch (error:Exception) {
      for (feature in features) feature.discardEvaluation();
      lastRemapReport = new TopologyRemapReport();
      var recomputeError:Null<RecomputeError> = null;
      if (current != null) {
        recomputeError = new RecomputeError(current.id, error);
        if (recomputeError.referenceState != null) lastRemapReport.add(recomputeError.referenceState);
      }
      if (recomputeError == null || recomputeError.referenceState == null) {
        for (feature in features) {
          var generations = previousStates.get(feature.id.toInt());
          if (generations != null) lastRemapReport.merge(feature.topologyReferenceReport(generations));
        }
      }
      for (index in 0...stagedResults.length) {
        var reverse = stagedResults.length - index - 1;
        stagedResults[reverse].dispose();
      }
      for (update in stagedTopologyUpdates) try update.dispose() catch (_:Exception) {}
      recordRecomputeMetrics(started, evaluatedFeatureCount, context);
      if ((error is EvaluationCancelled)) throw error;
      if (recomputeError != null) throw recomputeError;
      throw error;
    }

    // Everything that can allocate, resolve topology, or report a model error
    // is prepared. The following section only swaps document-owned references.
    for (index in 0...stagedFeatures.length) stagedFeatures[index].install(stagedResults[index]);
    for (feature in stagedFeatures) feature.commitEvaluation();
    for (update in stagedTopologyUpdates) update.reference.publishRemap(update);
    for (element in elements) element.commitOutput();
    lastRemapReport = preparedRemapReport;
    for (shape in retiredFeatureShapes) try shape.close() catch (_:Exception) {}
    for (operation in retiredOperations) try operation.close() catch (_:Exception) {}
    for (shape in retiredReferences) try shape.close() catch (_:Exception) {}
    for (shape in retiredElements) try shape.close() catch (_:Exception) {}
    recordRecomputeMetrics(started, evaluatedFeatureCount, context);

    // Publication succeeded. Observer failures are reported to the caller, but cannot
    // roll back or dispose resources that are now owned by committed features.
    runAfterRecomputeHooks();
  }

  public function isEvaluationCancelled():Bool return evaluationCancellationCheck != null
    && evaluationCancellationCheck();

  private function recordRecomputeMetrics(started:Float, evaluated:Int, context:EvaluationContext):Void {
    recomputeAttemptCount++;
    lastRecomputeSeconds = Math.max(0, std.time.Clock.unixTime() - started);
    lastRecomputeFeatureCount = evaluated;
    lastSketchSolveSeconds = context.sketchSolveSeconds;
    lastSketchSolveCount = context.sketchSolveCount;
    lastSketchProfileSeconds = context.sketchProfileSeconds;
  }

  private function synchronizeExpressions():Void {
    var visiting = new Map<String, Bool>();
    var cached = new Map<String, ExpressionValue>();
    var staged:Array<{parameter:NamedParameter, value:Float}> = [];
    for (named in dimensions) {
      if (named.expression == null) continue;
      var value = evaluateNamed(named, visiting, cached).value;
      named.validateSynchronized(value);
      staged.push({parameter: named, value: value});
    }
    for (entry in staged) entry.parameter.synchronize(entry.value);
  }

  private function evaluateNamed(named:NamedParameter,
      visiting:Map<String, Bool>, cached:Map<String, ExpressionValue>):ExpressionValue {
    var known = cached.get(named.name);
    if (known != null) return known;
    if (visiting.exists(named.name)) throw new ParametricError("parameter expression cycle detected: " + named.name);
    visiting.set(named.name, true);
    var result:ExpressionValue;
    if (named.expression == null) {
      result = new ExpressionValue(named.value, named.kind);
    } else {
      result = named.expression.evaluate((dependency:String) -> {
        return evaluateNamed(parameter(dependency), visiting, cached);
      });
      if (result.kind != named.kind) throw new ParametricError("expression for "
        + named.name + " produces " + result.kind + ", expected " + named.kind);
      if (named.kind == ParameterKind.Count && result.value
        != result.value.toInt()) throw new ParametricError("count expression must produce an integer: " + named.name);
    }
    visiting.remove(named.name);
    cached.set(named.name, result);
    return result;
  }

  public function beginTransaction():Transaction {
    ensureOpen();
    if (activeTransaction != null) throw new ParametricError("nested transactions are not supported");
    activeTransaction = new Transaction(this);
    return activeTransaction;
  }

  public function hasActiveTransaction():Bool return activeTransaction != null;

  public function undo():Bool {
    if (activeTransaction != null) throw new ParametricError("finish the active transaction first");
    if (undoStack.length == 0) return false;

    var changes = undoStack.pop();
    if (changes == null) return false;
    for (index in 0...changes.documentChanges.length) {
      var reverse = changes.documentChanges.length - index - 1;
      changes.documentChanges[reverse].undo();
    }
    for (index in 0...changes.changes.length) {
      var reverse = changes.changes.length - index - 1;
      changes.changes[reverse].parameter.restore(changes.changes[reverse].oldValue);
    }
    redoStack.push(changes);
    return true;
  }

  public function redo():Bool {
    if (activeTransaction != null) throw new ParametricError("finish the active transaction first");
    if (redoStack.length == 0) return false;

    var changes = redoStack.pop();
    if (changes == null) return false;
    for (change in changes.changes) change.parameter.restore(change.newValue);
    for (change in changes.documentChanges) change.redo();
    undoStack.push(changes);
    return true;
  }

  /** Discard local undo records when an enclosing editor owns project history. */
  public function clearHistory():Void {
    ensureOpen();
    if (activeTransaction != null) throw new ParametricError("finish the active transaction before clearing history");
    undoStack.truncate(0);
    redoStack.truncate(0);
  }

  public function close():Void {
    if (closed) return;
    for (callback in closeHooks) callback();
    closeHooks.truncate(0);
    if (activeTransaction != null) activeTransaction.cancel();
    for (feature in features) feature.close();
    features.truncate(0);
    byId = new Map<Int, Feature>();
    dimensions.truncate(0);
    definitions.clear();
    for (element in elements) element.clearPlacedShape();
    relationships.clear();
    issuedRelationshipIds = new Map<String, Bool>();
    beforeHooks.truncate(0);
    afterHooks.truncate(0);
    for (shape in definitionCache) shape.close();
    elements.clear();
    issuedElementIds = new Map<String, Bool>();
    undoStack.truncate(0);
    redoStack.truncate(0);
    beforeRecompute = null;
    afterRecompute = null;
    selectedOutput = null;
    closed = true;
  }

  public function recordParameterChange(parameter:Parameter, oldValue:Float):Void {
    if (activeTransaction != null) {
      activeTransaction.record(parameter, oldValue);
      return;
    }

    var change = new ParameterChange(parameter, oldValue, parameter.value);
    undoStack.push(new ChangeSet([change]));
    redoStack.truncate(0);
  }

  public function recordDocumentChange(change:DocumentChange):Void {
    if (activeTransaction != null) {
      activeTransaction.recordDocumentChange(change);
      return;
    }
    undoStack.push(new ChangeSet([], [change]));
    redoStack.truncate(0);
  }

  public function commitTransaction(transaction:Transaction):Void {
    if (activeTransaction == null || activeTransaction.identity
      != transaction.identity) throw new ParametricError("transaction does not belong to this document");
    activeTransaction = null;
    if (transaction.changes.length == 0 && transaction.documentChanges.length == 0) return;
    undoStack.push(new ChangeSet(transaction.changes.copy(), transaction.documentChanges.copy()));
    redoStack.truncate(0);
  }

  public function cancelTransaction(transaction:Transaction):Void {
    if (activeTransaction == null || activeTransaction.identity
      != transaction.identity) throw new ParametricError("transaction does not belong to this document");
    activeTransaction = null;
    for (index in 0...transaction.documentChanges.length) {
      var reverse = transaction.documentChanges.length - index - 1;
      transaction.documentChanges[reverse].undo();
    }
    for (index in 0...transaction.changes.length) {
      var reverse = transaction.changes.length - index - 1;
      var change = transaction.changes[reverse];
      change.parameter.restore(change.oldValue);
    }
    discardCancelledFeatures(transaction.initialFeatureCount);
  }

  private function discardCancelledFeatures(start:Int):Void {
    for (index in start...features.length) if (features[index].active) return;
    if (selectedOutput != null && selectedOutput.id.toInt() > start) return;
    for (element in elements) if (element.output != null && element.output.id.toInt() > start) return;
    for (index in 0...start) for (dependency in features[index].dependencies()) if (dependency.toInt() > start) return;
    while (features.length > start) {
      var feature = features.pop();
      if (feature == null) throw new ParametricError("missing cancelled feature");
      byId.remove(feature.id.toInt());
      feature.close();
    }
    nextId = start + 1;
  }

  public function invalidate(feature:Feature):Void {
    invalidateFrom(DependencyNode.FeatureNode(feature.id.toInt()));
  }

  @:unobservable private var stagedInvalidations:Null<Array<DependencyNode>>;

  /**
   * Collect mutations in an active transaction and traverse their combined reverse
   * dependencies once against the resulting graph. The callback is write-only.
   * Finish staging before reading derived geometry or recomputing. On failure,
   * drain pending roots before handing control back to the transaction owner.
   */
  public function batchInvalidations(stage:Void->Void):Void {
    if (activeTransaction == null || stagedInvalidations != null)
      throw new ParametricError("invalidation batching requires a single active transaction");
    final pending:Array<DependencyNode> = [];
    stagedInvalidations = pending;
    try stage() catch (error:Exception) {
      stagedInvalidations = null;
      propagate(pending);
      throw error;
    }
    stagedInvalidations = null;
    propagate(pending);
  }

  private function invalidateFrom(source:DependencyNode):Void {
    final pending = stagedInvalidations;
    if (pending == null) propagate([source]);
    else pending.push(source);
  }

  private function propagate(pending:Array<DependencyNode>):Void {
    if (pending.length == 0) return;
    var index = new DependencyIndex(this);
    var visited = new Map<String, Bool>();
    var cursor = 0;
    while (cursor < pending.length) {
      var current = pending[cursor++];
      var currentKey = DependencyIndex.key(current);
      if (visited.exists(currentKey)) continue;
      visited.set(currentKey, true);

      switch (current) {
        case FeatureNode(featureId):
          var feature = featureById(featureId);
          if (feature != null) feature.dirty = true;
        case ElementNode(elementId):
          var element = findElement(new ElementId(elementId));
          if (element != null) element.clearPlacedShape();
        case DefinitionNode(_), ParameterNode(_):
      }

      for (dependent in index.dependents(current)) pending.push(dependent);
    }
  }

  private function topologicalOrder():Array<Feature> {
    var order:Array<Feature> = [];
    var visiting = new Map<Int, Bool>();
    var visited = new Map<Int, Bool>();
    var limit = rollbackIndex < 0 ? features.length : rollbackIndex + 1;
    for (index in 0...limit) if (features[index].active) visit(features[index], visiting, visited, order);
    return order;
  }

  private function visit(feature:Feature, visiting:Map<Int, Bool>, visited:Map<Int, Bool>, order:Array<Feature>):Void {
    var key = feature.id.toInt();
    if (visited.exists(key)) return;
    if (visiting.exists(key)) throw new ParametricError("feature dependency cycle detected");

    visiting.set(key, true);
    for (dependency in feature.dependencies()) {
      var dependencyFeature = byId.get(dependency.toInt());
      if (dependencyFeature == null) throw new ParametricError("feature dependency is missing");
      if (!dependencyFeature.active) throw new ParametricError("active feature depends on an inactive feature");
      visit(dependencyFeature, visiting, visited, order);
    }
    visiting.remove(key);
    visited.set(key, true);
    order.push(feature);
  }
}

/** Ordered membership with ID lookup. Every mutation changes length, so both
    lookup and enumeration can track that field without copying the index.
    Keep the observable write before mutation so rejected writes leave storage intact. */
private class DocumentIndex<T> implements Observable {
  final ordered:Array<T> = [];
  final byId:Map<String, T> = [];
  public var length(default, null):Int = 0;

  public function new() {}

  public function get(id:String):Null<T> return length == 0 ? null : byId.get(id);
  public function exists(id:String):Bool return length != 0 && byId.exists(id);
  public function snapshot():Array<T> return ordered.slice(0, length);
  public function iterator():Iterator<T> return (length == 0 ? [] : ordered).iterator();
  public function indexOf(value:T):Int return ordered.indexOf(value);
  public function at(index:Int):T return ordered[index];

  public function push(id:String, value:T):Void {
    length++;
    ordered.push(value);
    byId.set(id, value);
  }

  public function insert(id:String, index:Int, value:T):Void {
    length++;
    ordered.insert(index, value);
    byId.set(id, value);
  }

  public function remove(id:String, value:T):Void {
    if (!byId.exists(id)) return;
    length--;
    ordered.remove(value);
    byId.remove(id);
  }

  public function clear():Void {
    length = 0;
    ordered.truncate(0);
    byId.clear();
  }
}
