package cadkit.parametric;

import std.Observable;

import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.parametric.ChangeSet;
import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionId;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.DocumentId;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementReference;
import cadkit.parametric.EvaluationCancelled;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureActiveChange;
import cadkit.parametric.FeatureId;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.LevelElement;
import cadkit.parametric.OutputSelectionChange;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import cadkit.parametric.Placement;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.RecomputeError.RecomputeOutcomeError;
import cadkit.parametric.ReferencePlaneElement;
import cadkit.parametric.Relationship;
import cadkit.parametric.RelationshipId;
import cadkit.parametric.Transaction;
import spatialkit.LengthUnit;
import std.collections.ReadonlyArray;
import std.json.JsonValue;

/** Haxeon-owned parametric feature document. */
@:allow(cadkit.parametric) class Document implements Observable implements std.Disposable {
  /** Documents are made on several threads, and caches key their entries by this token. */
  static final nextToken = new std.thread.AtomicInt(1);

  private var nextId:Int;

  public final id:DocumentId;
  public final lengthUnit:String;
  public final metresPerUnit:Float;

  /** Copy-on-write membership preserves observable reads across edits and history restoration. */
  private final elements:DocumentIndex<Element>;
  private var issuedElementIds:Map<String, Bool>;
  /** How many ids this document has issued (see `issue`). */
  private var issuedIdCount:Int = 0;
  private final dimensions:Array<NamedParameter>;
  private final definitions:DocumentIndex<Definition>;
  private final definitionCache:Map<String, Shape>;
  private final issuedDefinitionIds:Map<String, Bool>;
  /** Session-only evaluators scoped to this document; never saved (see `bindEvaluator`). */
  private final localEvaluators:Map<String, {
    evaluator:DefinitionEvaluator,
    connectors:Null<DefinitionConnectorEvaluator>
  }> = new Map();
  private final relationships:DocumentIndex<Relationship>;
  private var issuedRelationshipIds:Map<String, Bool>;

  public private(set) var definitionEvaluationCount:Int;
  public private(set) var implicitOutputEnabled:Bool;
  public private(set) var recomputeAttemptCount:Int;
  public private(set) var lastRecomputeSeconds:Float;
  public private(set) var lastRecomputeFeatureCount:Int;
  public private(set) var lastSketchSolveSeconds:Float;
  public private(set) var lastSketchSolveCount:Int;
  public private(set) var lastSketchProfileSeconds:Float;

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

  public private(set) var lastRemapReport:TopologyRemapReport;

  /** Legacy single callback, retained as a compatibility adapter. Prefer hook registration. */
  public var beforeRecompute:Null<Void->Void>;

  /** Legacy single callback, retained as a compatibility adapter. Prefer hook registration. */
  public var afterRecompute:Null<Void->Void>;

  /** Checked between feature evaluations and by cooperative sketch solving. */
  public var evaluationCancellationCheck:Null<Void->Bool>;

  /** Group name given to features added while it is set; authoring metadata for history views. */
  public var currentGroup:String = "";

  /** The features that have names, by name (`nameFeature`). */
  private var featuresByName:Map<String, Feature> = new Map();

  /**
   * Session view state, never saved or undone: while it is not -1, features after this index are left out of
   * recompute and the document shows the last active feature at or before it. See `rollTo`.
   */
  public private(set) var rollbackIndex:Int = -1;

  public function new(?id:DocumentId, implicitOutputEnabled:Bool = true, lengthUnit:String = "mm") {
    this.id = id == null ? new DocumentId() : id;
    this.lengthUnit = lengthUnit;
    this.metresPerUnit = LengthUnit.metresPerUnit(lengthUnit);
    this.implicitOutputEnabled = implicitOutputEnabled;
    token = nextToken.fetchAdd(1);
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
      outputs:Array<DefinitionOutput>):Definition return DocumentDefinitions.createDefinition(this, name, recipe,
    inputs,
    outputs);

  /**
   * Evaluate `recipe` in this document with `evaluator` and `connectors` instead of the registered pair; without
   * `connectors` the recipe has none here. Bind before installing definitions so cached geometry and connector dispatch always agree.
   */
  public function bindEvaluator(recipe:String,
      evaluator:DefinitionEvaluator,
      ?connectors:DefinitionConnectorEvaluator):Void {
    if (recipe == null
      || recipe.trim() == "") throw new ParametricError("definition recipe name must not be empty");
    if (evaluator == null) throw new ParametricError("definition evaluator must not be null");
    var existing = localEvaluators.get(recipe);
    if (existing == null) {
      for (definition in allDefinitions()) if (definition.recipe == recipe)
        throw new ParametricError("bind evaluator before defining recipe: " + recipe);
      localEvaluators.set(recipe, {evaluator: evaluator, connectors: connectors});
    } else if (existing.evaluator != evaluator || existing.connectors != connectors)
      throw new ParametricError("definition evaluator is already bound in this document: " + recipe);
  }

  /** The evaluator bound to `recipe` in this document, or null; registered evaluators are not returned. */
  public function boundEvaluator(recipe:String):Null<DefinitionEvaluator> {
    var bound = localEvaluators.get(recipe);
    return bound == null ? null : bound.evaluator;
  }

  /** Snapshot a feature document as a reusable, input-bound, named-output definition. */
  public function createSubgraphDefinition(name:String,
      graph:Document,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      inputBindings:Map<String, String>,
      outputFeatures:Map<String, Int>):Definition return DocumentDefinitions.createSubgraphDefinition(this, name,
    graph, inputs, outputs, inputBindings, outputFeatures);

  public function installDefinition(id:DefinitionId,
      name:String,
      recipe:String,
      inputs:Array<DefinitionInput>,
      outputs:Array<DefinitionOutput>,
      ?subgraph:DefinitionSubgraph):Definition return DocumentDefinitions.installDefinition(this, id, name, recipe,
    inputs, outputs, subgraph);

  public function restoreDefinitionRemoval(definition:Definition):Void
    DocumentDefinitions.restoreDefinitionRemoval(this, definition);

  public function restoreDefinitionInsertion(definition:Definition, index:Int):Void
    DocumentDefinitions.restoreDefinitionInsertion(this, definition, index);

  public function definition(id:DefinitionId):Definition {
    var result = definitions.get(id.value);
    if (result == null) throw new ParametricError("unresolved definition: " + id.value);
    return result;
  }

  /** Retire an unused definition and preserve its order on undo. */
  public function removeUnusedDefinition(target:Definition):Bool {
    DocumentElements.validateOwnedDefinition(this, target);
    for (instance in elements) if (instance is InstanceElement) {
      if (instance.definitionId.value == target.id.value) return false;
    }
    final index = definitions.indexOf(target);
    restoreDefinitionRemoval(target);
    recordDocumentChange(new DefinitionChanges.DefinitionRemoveChange(this, target, index));
    return true;
  }

  public function allDefinitions():Array<Definition> return definitions.snapshot();

  public function createInstance(name:String, definition:Definition, ?placement:Placement):InstanceElement
    return DocumentDefinitions.createInstance(this, name, definition, placement);

  public function installInstance(name:String,
      id:ElementId, definitionId:DefinitionId, overrides:Map<String, JsonValue>):InstanceElement
    return DocumentDefinitions.installInstance(this, name, id, definitionId, overrides);

  public function duplicateInstance(source:InstanceElement, ?name:String):InstanceElement
    return DocumentDefinitions.duplicateInstance(this, source, name);

  /** Detach one instance from its shared definition without changing its element identity. */
  public function makeInstanceUnique(instance:InstanceElement, ?definitionName:String):Definition
    return DocumentDefinitions.makeInstanceUnique(this, instance, definitionName);

  /** Restore an instance's definition and published shape for undo/redo. */
  public function restoreInstanceDefinition(instance:InstanceElement, definitionId:DefinitionId):Void
    DocumentDefinitions.restoreInstanceDefinition(this, instance, definitionId);

  /** The same resolved-input key used by the definition geometry cache. */
  public function resolvedInputKey(instance:InstanceElement):String return DocumentDefinitions.instanceKey(this,
    instance, definition(instance.definitionId).primaryGeometryOutput().name);

  @:borrowed public function definitionOutput(instance:InstanceElement, output:String):Shape
    return DocumentDefinitions.definitionOutput(this, instance, output);

  public function setDefinitionDefault(definition:Definition, name:String, value:Float, ?unit:String):Void
    DocumentDefinitions.setDefinitionDefault(this, definition, name, value, unit, false);

  public function setDefinitionDefaultTyped(definition:Definition, name:String, value:DefinitionValue):Void
    DocumentDefinitions.setDefinitionDefaultTyped(this, definition, name, value, false);

  public function setUserEditedDefinitionDefault(definition:Definition, name:String, value:Float, ?unit:String):Void
    DocumentDefinitions.setDefinitionDefault(this, definition, name, value, unit, true);

  public function setUserEditedDefinitionDefaultTyped(definition:Definition, name:String, value:DefinitionValue):Void
    DocumentDefinitions.setDefinitionDefaultTyped(this, definition, name, value, true);

  public function restoreDefinitionDefault(definition:Definition,
      name:String,
      value:DefinitionValue,
      revision:Int,
      editedByUser:Bool):Void {
    definition.restoreDefault(name, value, revision, editedByUser);
    DocumentDefinitions.refreshDefinition(this, definition);
  }

  public function setInstanceOverride(instance:InstanceElement, name:String, value:Float, ?unit:String):Void
    DocumentDefinitions.setInstanceOverride(this, instance, name, value, unit);

  public function setInstanceOverrideTyped(instance:InstanceElement, name:String, value:DefinitionValue):Void
    DocumentDefinitions.setInstanceOverrideTyped(this, instance, name, value);

  public function removeInstanceOverride(instance:InstanceElement, name:String):Void
    DocumentDefinitions.removeInstanceOverride(this, instance, name);

  public function restoreInstanceOverride(instance:InstanceElement, name:String, value:Null<DefinitionValue>):Void
    DocumentDefinitions.restoreInstanceOverride(this, instance, name, value);

  public function createElement(name:String, output:Feature):Element
    return DocumentElements.createElement(this, name, output);

  /** Create an addressable, placeable object that does not publish feature geometry. */
  public function createObject(name:String):Element return DocumentElements.createObject(this, name);

  /** Codec path for a geometry-free persistent object. */
  public function installObject(name:String, id:ElementId):Element
    return DocumentElements.installObject(this, name, id);

  /** Codec path: installs a persisted record without creating undo history. */
  public function installElement(name:String, output:Feature, id:ElementId):Element
    return DocumentElements.installElement(this, name, output, id);

  public function createLevel(name:String,
      elevation:Float, offset:Float = 0, ?relativeTo:ElementReference):LevelElement
    return DocumentElements.createLevel(this, name, elevation, offset, relativeTo);

  public function createReferencePlane(name:String, plane:Plane):ReferencePlaneElement
    return DocumentElements.createReferencePlane(this, name, plane);

  /** Create a persistent typed edge between two elements owned by this document. */
  public function createRelationship(typeName:String, source:ElementReference, target:ElementReference):Relationship
    return DocumentRelationships.createRelationship(this, typeName, source, target);

  /** Codec path for a persisted relationship. */
  public function installRelationship(id:RelationshipId,
      typeName:String,
      source:ElementReference,
      target:ElementReference):Relationship
    return DocumentRelationships.installRelationship(this, id, typeName, source, target);

  private function newRelationshipId():RelationshipId return new RelationshipId(issue("relationship",
    issuedRelationshipIds));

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

  public function relationshipsForElement(id:ElementId):Array<Relationship>
    return DocumentRelationships.relationshipsForElement(this, id);

  public function removeRelationship(id:RelationshipId):Void DocumentRelationships.removeRelationship(this, id);

  public function restoreRelationshipInsertion(relationship:Relationship, index:Int):Void
    DocumentRelationships.restoreRelationshipInsertion(this, relationship, index);

  public function restoreRelationshipRemoval(relationship:Relationship):Void
    DocumentRelationships.restoreRelationshipRemoval(this, relationship);

  public function setRelationshipEndpoints(relationship:Relationship,
      source:ElementReference, target:ElementReference):Void
    DocumentRelationships.setRelationshipEndpoints(this, relationship, source, target);

  public function restoreRelationshipEndpoints(relationship:Relationship,
      source:ElementReference,
      target:ElementReference):Void
    DocumentRelationships.restoreRelationshipEndpoints(this, relationship, source, target);

  public function setRelationshipProperty(target:Relationship, property:TypedProperty):Void
    DocumentRelationships.setRelationshipProperty(this, target, property);

  public function removeRelationshipProperty(target:Relationship, name:String):Void
    DocumentRelationships.removeRelationshipProperty(this, target, name);

  public function restoreRelationshipProperty(target:Relationship, name:String, value:Null<TypedProperty>):Void
    DocumentRelationships.restoreRelationshipProperty(this, target, name, value);

  public function installLevel(name:String,
      id:ElementId,
      elevation:Float,
      offset:Float = 0,
      ?relativeTo:ElementReference):LevelElement
    return DocumentElements.installLevel(this, name, id, elevation, offset, relativeTo);

  public function installReferencePlane(name:String, id:ElementId, plane:Plane):ReferencePlaneElement
    return DocumentElements.installReferencePlane(this, name, id, plane);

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

  public function setLevelElevation(level:LevelElement, value:Float):Void
    DocumentElements.setLevelElevation(this, level, value);

  public function setReferencePlane(datum:ReferencePlaneElement, value:Plane):Void
    DocumentElements.setReferencePlane(this, datum, value);

  public function datumChanged(datum:Element):Void
    DocumentRecompute.invalidateFrom(this, DependencyNode.ElementNode(datum.id.value));

  public function worldPlacement(element:Element):Placement return DocumentElements.worldPlacement(this, element);

  public function setElementPlacement(element:Element, value:Placement):Void
    DocumentElements.setElementPlacement(this, element, value);

  public function reparentElement(element:Element, parent:Null<ElementReference>, preserveWorld:Bool):Void
    DocumentElements.reparentElement(this, element, parent, preserveWorld);

  public function restoreElementPlacement(element:Element, value:Placement, parent:Null<ElementReference>):Void
    DocumentElements.restoreElementPlacement(this, element, value, parent);

  public function duplicateElement(source:Element, ?name:String):Element
    return DocumentElements.duplicateElement(this, source, name);

  public function removeElement(id:ElementId):Void DocumentElements.removeElement(this, id);

  public function renameElement(target:Element, name:String):Void DocumentElements.renameElement(this, target, name);

  public function setElementOutput(target:Element, output:Feature):Void
    DocumentElements.setElementOutput(this, target, output);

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

  public function resolveElement(reference:ElementReference, ?expectedKind:String):Element
    return DocumentElements.resolveElement(this, reference, expectedKind);

  public function levelElevation(reference:ElementReference):Float
    return DocumentElements.levelElevation(this, reference);

  public function restoreElementInsertion(element:Element, index:Int):Void
    DocumentElements.restoreElementInsertion(this, element, index);

  public function restoreElementRemoval(element:Element):Void DocumentElements.restoreElementRemoval(this, element);

  public function setElementProperty(target:Element, property:TypedProperty):Void
    DocumentElements.setElementProperty(this, target, property);

  public function removeElementProperty(target:Element, name:String):Void
    DocumentElements.removeElementProperty(this, target, name);

  public function restoreElementProperty(target:Element, name:String, value:Null<TypedProperty>):Void
    DocumentElements.restoreElementProperty(this, target, name, value);

  public function setDefinitionProperty(target:Definition, property:TypedProperty):Void
    DocumentElements.setDefinitionProperty(this, target, property);

  public function removeDefinitionProperty(target:Definition, name:String):Void
    DocumentElements.removeDefinitionProperty(this, target, name);

  public function restoreDefinitionProperty(target:Definition, name:String, value:Null<TypedProperty>):Void
    DocumentElements.restoreDefinitionProperty(this, target, name, value);

  /** Codec verification after every referenced document record has been installed. */
  public function validatePersistentReferences():Void DocumentElements.validatePersistentReferences(this);

  /** The tag the faces `feature` makes carry: its name, or `f<id>` when it has none. */
  public static function tagOf(feature:Feature):String return feature.name != ""
    ? feature.name : "f" + feature.id.toInt();

  /** `feature`'s tag, for a face name handed out before the document is evaluated: the step cannot be renamed after this. */
  public static function faceTag(feature:Feature):String {
    @:privateAccess feature.tagIssued = true;
    return tagOf(feature);
  }

  /** The feature whose faces carry `tag` (`tagOf`): the one of that name, or `f<id>`'s; null when there is none. */
  @:borrowed public function featureByTag(tag:String):Null<Feature> return DocumentRecompute.featureByTag(this, tag);

  /** Whether `name` is taken in this document. */
  public function hasFeatureNamed(name:String):Bool return featuresByName.exists(name);

  /**
   * Give `feature` the name its faces are tagged with: lower-case letters, digits and `. _ -`, starting with a letter or
   * digit, unique within the document, and never `f` and a number (the tag of a step with no name).
   */
  public function nameFeature(feature:Feature, name:String):Void DocumentRecompute.nameFeature(this, feature, name);

  /** Attaches a feature to the document, which closes it, and returns the same feature. */
  @:borrowed public function add<T:Feature>(feature:T):T {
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

  public function isClosed():Bool return closed;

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

  public function defineParameter(name:String, value:Float):NamedParameter
    return defineTypedParameter(name, value, ParameterKind.Scalar, "1");

  public function defineTypedParameter(name:String, value:Float, kind:String, unit:String):NamedParameter
    return DocumentParameters.defineTypedParameter(this, name, value, kind, unit);

  public function defineExpression(name:String, kind:String, unit:String, source:String):NamedParameter
    return DocumentParameters.defineExpression(this, name, kind, unit, source);

  public function setExpression(name:String, source:String):Void
    DocumentParameters.installParameterExpression(this, name, source, true);

  /** Codec path: install persisted expression structure without creating undo history. */
  public function installExpression(name:String, source:String):Void
    DocumentParameters.installParameterExpression(this, name, source, false);

  public function parameter(name:String):NamedParameter {
    ensureOpen();
    for (value in dimensions) if (value.name == name) return value;
    throw new ParametricError("unknown named parameter: " + name);
  }

  public function namedParameters():ReadonlyArray<NamedParameter> {
    ensureOpen();
    return dimensions;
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
  @:borrowed public function displayedFeature():Null<Feature> {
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
  @:borrowed public function displayedShape():Shape {
    var feature = displayedFeature();
    var shape = feature == null ? null : feature.currentShape();
    if (shape == null) throw new ParametricError("displayed feature has not been evaluated");
    return shape;
  }

  @:borrowed public function outputFeatureOrNull():Null<Feature> {
    ensureOpen();
    if (selectedOutput != null && selectedOutput.active) return selectedOutput;
    if (!implicitOutputEnabled) return null;
    for (index in 0...features.length) {
      var feature = features[features.length - index - 1];
      if (feature.active) return feature;
    }
    return null;
  }

  @:borrowed public function outputFeature():Feature {
    var result = outputFeatureOrNull();
    if (result == null) throw new ParametricError("document has no output feature");
    return result;
  }

  /** Borrow the last successfully committed output. Recompute dirty edits explicitly. */
  @:borrowed public function result():Shape {
    var shape = outputFeature().currentShape();
    if (shape == null) throw new ParametricError("document output has not been evaluated");
    return shape;
  }

  /** Internal Parameter.set routing. Validate every bound slot before touching any value. */
  public function setNamedParameter(parameter:Parameter, next:Float):Bool
    return DocumentParameters.setNamedParameter(this, parameter, next);

  public function setStandaloneNamedParameter(parameter:NamedParameter, next:Float):Void
    DocumentParameters.setStandaloneNamedParameter(this, parameter, next);

  public function expressionValue(parameter:NamedParameter):Float
    return DocumentParameters.expressionValue(this, parameter);

  /** Every topology reference that needs a person's decision: ambiguous, unresolved or deleted (TN5). */
  public function brokenReferences():Array<TopologyReference> return DocumentRecompute.brokenReferences(this);

  public function featureCount():Int return features.length;

  @:borrowed public function featureAt(index:Int):Feature {
    if (index < 0 || index >= features.length) throw new ParametricError("feature index is out of range");
    return features[index];
  }

  @:borrowed public function featureById(featureId:Int):Null<Feature> return byId.get(featureId);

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

  public function removeBeforeRecomputeHook(hookId:Int):Bool return DocumentRecompute.removeHook(beforeHooks, hookId);

  public function removeAfterRecomputeHook(hookId:Int):Bool return DocumentRecompute.removeHook(afterHooks, hookId);

  /** Non-throwing variant of `recompute`, returning the resulting topology remap report. */
  public function tryRecompute():Result<TopologyRemapReport, RecomputeOutcomeError> {
    try {
      DocumentRecompute.recomputeCore(this);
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

  public function isEvaluationCancelled():Bool return evaluationCancellationCheck != null
    && evaluationCancellationCheck();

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

  public function dispose():Void {
    close();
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
    if (activeTransaction != transaction) throw new ParametricError("transaction does not belong to this document");
    activeTransaction = null;
    if (transaction.changes.length == 0 && transaction.documentChanges.length == 0) return;
    undoStack.push(new ChangeSet(transaction.changes.copy(), transaction.documentChanges.copy()));
    redoStack.truncate(0);
  }

  public function cancelTransaction(transaction:Transaction):Void {
    if (activeTransaction != transaction) throw new ParametricError("transaction does not belong to this document");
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
    DocumentRecompute.discardCancelledFeatures(this, transaction.initialFeatureCount);
  }

  public function invalidate(feature:Feature):Void
    DocumentRecompute.invalidateFrom(this, DependencyNode.FeatureNode(feature.id.toInt()));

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
      DocumentRecompute.propagate(this, pending);
      throw error;
    }
    stagedInvalidations = null;
    DocumentRecompute.propagate(this, pending);
  }
}

/** Ordered membership with ID lookup. Every mutation changes length, so both
    lookup and enumeration can track that field without copying the index.
    Keep the observable write before mutation so rejected writes leave storage intact. */
private class DocumentIndex<T> implements Observable {
  final ordered:Array<T> = [];
  final byId:Map<String, T> = [];
  public private(set) var length:Int = 0;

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
