package bimkit;

import std.Observable;

import bimkit.BimDoorDefinition;
import bimkit.BimWindowDefinition;
import bimkit.IfcExporter;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Definition;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentId;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementKind;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Feature;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PersistentReference;
import cadkit.parametric.Placement;
import cadkit.parametric.PlacementChange;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.Relationship;
import cadkit.parametric.RelationshipId;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.DefinitionOutputFeature;
import cadkit.parametric.features.LevelBoxFeature;
import cadkit.parametric.features.ToolCollectionFeature;

/** BIM roles and hosting relationships layered over an ordinary CadKit document. */
class BimDocument implements Observable implements std.Disposable {
  public final cad:Document;

  private var beforeHookId:Int = 0;
  private var afterHookId:Int = 0;

  public function new(?cad:Document) {
    this.cad = cad == null ? new Document(null, false) : cad;
    this.cad.setImplicitOutputEnabled(false);
    beforeHookId = this.cad.addBeforeRecomputeHook(validateAllOpenings);
    afterHookId = this.cad.addAfterRecomputeHook(synchronizeLevelPlacements);
    synchronizeHostPlacementAuthority();
  }

  public function createWindowDefinition(name:String,
      width:Float, height:Float, frameThickness:Float, depth:Float):Definition return BimWindowDefinition.create(cad,
    name,
    width,
    height,
    frameThickness,
    depth);

  public function createDoorDefinition(name:String,
      width:Float, height:Float, depth:Float):Definition return BimDoorDefinition.create(cad,
    name,
    width,
    height,
    depth);

  /** Export the supported BIM subset as an IFC4 STEP file. */
  public function exportIfc(?timestamp:String):String return IfcExporter.encode(cad, timestamp);

  public function saveIfc(path:String, ?timestamp:String):Void IfcExporter.save(cad, path, timestamp);

  public function createWindow(name:String, definition:Definition):InstanceElement {
    return createOpeningInstance(name, definition, BimSchema.WindowType, BimSchema.Window, "Window");
  }

  public function createDoor(name:String, definition:Definition):InstanceElement {
    return createOpeningInstance(name, definition, BimSchema.DoorType, BimSchema.Door, "Door");
  }

  private function createOpeningInstance(name:String,
      definition:Definition,
      expectedType:String,
      elementClass:String,
      label:String):InstanceElement {
    if (definition.document != cad) throw new BimError(label + " definition belongs to another document");
    var typeClass = definition.property("bim.class");
    if (typeClass == null || typeClass.type != TypedProperty.TypeToken
      || typeClass.tokenDomain != BimSchema.DefinitionClass || typeClass.value
      != expectedType) throw new BimError("definition is not a BIM " + label + " Type: " + definition.id.value);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      var result = cad.createInstance(name, definition);
      result.setProperty(TypedProperty.token("bim.class", elementClass, BimSchema.ElementClass));
      if (transaction != null) transaction.commit();
      return result;
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  /** Create a BIM project as a generic persistent CadKit object. */
  public function createProject(name:String):Element return createClassifiedObject(name, BimSchema.Project);

  public function createSite(name:String, projectId:ElementId):Element return createAggregatedObject(name,
    BimSchema.Site,
    projectId,
    BimSchema.Project);

  public function createBuilding(name:String, siteId:ElementId):Element return createAggregatedObject(name,
    BimSchema.Building,
    siteId,
    BimSchema.Site);

  public function createStorey(name:String,
      buildingId:ElementId,
      ?baseLevel:ElementReference,
      ?topLevel:ElementReference):Element {
    validateStoreyLevels(baseLevel, topLevel);
    return createAggregatedObject(name, BimSchema.Storey, buildingId, BimSchema.Building, storey -> {
      var base = baseLevel;
      var top = topLevel;
      if (base != null) storey.setProperty(TypedProperty.elementReference(BimSchema.BaseLevel, base));
      if (top != null) storey.setProperty(TypedProperty.elementReference(BimSchema.TopLevel, top));
    });
  }

  public function createSpace(name:String, storeyId:ElementId):Element return createContainedObject(name,
    BimSchema.Space,
    storeyId);

  public function createSlab(name:String, width:Float, depth:Float, thickness:Float):Element
    return createBox(name, BimSchema.Slab, width, depth, thickness);

  public function createBeam(name:String, sizeX:Float, sizeY:Float, depth:Float):Element
    return createBox(name, BimSchema.Beam, sizeX, sizeY, depth);

  public function createColumn(name:String, width:Float, depth:Float, height:Float):Element
    return createBox(name, BimSchema.Column, width, depth, height);

  private function createBox(name:String, kind:String, width:Float, depth:Float, height:Float):Element {
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      var body = cad.add(BlockFeature.corner(width, depth, height));
      cad.trackFeatureCreation(body);
      var member = cad.createElement(name, body);
      member.setProperty(TypedProperty.token("bim.class", kind, BimSchema.ElementClass));
      if (transaction != null) cad.recompute();
      if (transaction != null) transaction.commit();
      return member;
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  /** Remove an empty spatial container and detach its one incoming aggregate edge. */
  public function removeSpatialContainer(elementId:ElementId):Void {
    var element = cad.element(elementId);
    var classification = bimClass(element);
    if (classification != BimSchema.Project
      && classification != BimSchema.Site && classification != BimSchema.Building && classification
      != BimSchema.Storey) throw new BimError("element is not a BIM spatial container: " + elementId.value);
    for (relationship in cad.relationshipsForElement(elementId)) if ((relationship.typeName == BimSchema.Aggregates
      || relationship.typeName == BimSchema.Contains)
      && relationship.source.documentId.value == cad.id.value && relationship.source.elementId.value
      == elementId.value) throw new BimError("spatial container still has children: " + elementId.value);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      removeIncomingSpatialEdges(elementId);
      cad.removeElement(elementId);
      if (transaction != null) transaction.commit();
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  /** Remove a floor panel within the caller's structural transaction. */
  public function stageRemoveSlab(id:ElementId):Void stageRemoveMember(id, BimSchema.Slab);

  public function stageRemoveStair(id:ElementId):Void stageRemoveMember(id, BimSchema.Stair);
  public function stageRemoveRoof(id:ElementId):Void stageRemoveMember(id, BimSchema.Roof);

  public function stageRemoveBeam(id:ElementId):Void stageRemoveMember(id, BimSchema.Beam);

  public function stageRemoveColumn(id:ElementId):Void stageRemoveMember(id, BimSchema.Column);

  private function stageRemoveMember(id:ElementId, kind:String):Void {
    if (!cad.hasActiveTransaction() || bimClass(cad.element(id)) != kind)
      throw new BimError('$kind removal requires a $kind and an active transaction');
    removeContainmentFor(id);
    cad.removeElement(id);
  }

  public function removeSpace(elementId:ElementId):Void {
    if (bimClass(cad.element(elementId))
      != BimSchema.Space) throw new BimError("element is not a Space: " + elementId.value);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      removeContainmentFor(elementId);
      cad.removeElement(elementId);
      if (transaction != null) transaction.commit();
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  private function createClassifiedObject(name:String, classification:String):Element {
    var transaction = cad.beginTransaction();
    try {
      var result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", classification, BimSchema.ElementClass));
      transaction.commit();
      return result;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  private function createAggregatedObject(name:String,
      classification:String,
      parentId:ElementId,
      parentClass:String,
      ?configure:Element->Void):Element {
    var parent = cad.element(parentId);
    if (bimClass(parent)
      != parentClass) throw new BimError("expected " + parentClass + " aggregate parent: " + parentId.value);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      var result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", classification, BimSchema.ElementClass));
      if (configure != null) configure(result);
      cad.createRelationship(BimSchema.Aggregates,
        new ElementReference(cad.id, parentId),
        new ElementReference(cad.id, result.id));
      if (transaction != null) transaction.commit();
      return result;
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  private function createContainedObject(name:String, classification:String, storeyId:ElementId):Element {
    var storey = cad.element(storeyId);
    if (bimClass(storey) != BimSchema.Storey) throw new BimError("expected a Storey container: " + storeyId.value);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      var result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", classification, BimSchema.ElementClass));
      cad.createRelationship(BimSchema.Contains,
        new ElementReference(cad.id, storeyId),
        new ElementReference(cad.id, result.id));
      if (transaction != null) transaction.commit();
      return result;
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  /** Add an existing BIM object directly to a Storey's spatial contents. */
  public function addToStorey(storeyId:ElementId, elementId:ElementId):Relationship {
    var transaction = cad.beginTransaction();
    try {
      var result = stageAddToStorey(storeyId, elementId);
      transaction.commit();
      return result;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function stageAddToStorey(storeyId:ElementId, elementId:ElementId):Relationship {
    if (!cad.hasActiveTransaction()) throw new BimError("containment requires an active transaction");
    var storey = cad.element(storeyId);
    var child = cad.element(elementId);
    if (bimClass(storey) != BimSchema.Storey
      || !isContainable(bimClass(child)))
      throw new BimError("bim.contains requires a Storey and a spatial BIM element");
    if (storeyId.value == elementId.value) throw new BimError("a Storey cannot contain itself");
    ensureNoSpatialParent(elementId, BimSchema.Contains);
    return cad.createRelationship(BimSchema.Contains,
      new ElementReference(cad.id, storeyId),
      new ElementReference(cad.id, elementId));
  }

  public function removeFromStorey(storeyId:ElementId, elementId:ElementId):Void {
    var found:Null<Relationship> = null;
    for (relationship in cad.relationshipsForElement(elementId)) if (relationship.typeName == BimSchema.Contains
      && relationship.source.documentId.value == cad.id.value
      && relationship.source.elementId.value == storeyId.value && relationship.target.documentId.value == cad.id.value
      && relationship.target.elementId.value == elementId.value) {
      found = relationship;
      break;
    }
    if (found
      == null) throw new BimError("element is not contained by Storey " + storeyId.value + ": " + elementId.value);
    var transaction = cad.beginTransaction();
    try {
      cad.removeRelationship(found.id);
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  /** Add an existing child to the spatial aggregate hierarchy. */
  public function aggregate(parentId:ElementId, childId:ElementId):Relationship {
    var parent = cad.element(parentId);
    var child = cad.element(childId);
    if (!canAggregate(bimClass(parent), bimClass(child))) throw new BimError("invalid BIM spatial aggregation: "
      + bimClass(parent) + " -> " + bimClass(child));
    ensureNoSpatialParent(childId, BimSchema.Aggregates);
    var transaction = cad.beginTransaction();
    try {
      var result = cad.createRelationship(BimSchema.Aggregates,
        new ElementReference(cad.id, parentId),
        new ElementReference(cad.id, childId));
      transaction.commit();
      return result;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function setStoreyLevels(storeyId:ElementId, ?baseLevel:ElementReference, ?topLevel:ElementReference):Void {
    var storey = cad.element(storeyId);
    if (bimClass(storey) != BimSchema.Storey) throw new BimError("element is not a Storey: " + storeyId.value);
    validateStoreyLevels(baseLevel, topLevel);
    var transaction = cad.beginTransaction();
    try {
      if (baseLevel == null) storey.removeProperty(BimSchema.BaseLevel);
      else storey.setProperty(TypedProperty.elementReference(BimSchema.BaseLevel, baseLevel));
      if (topLevel == null) storey.removeProperty(BimSchema.TopLevel);
      else storey.setProperty(TypedProperty.elementReference(BimSchema.TopLevel, topLevel));
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function storeyBaseLevel(storeyId:ElementId):Null<ElementReference> return storeyLevel(storeyId,
    BimSchema.BaseLevel);

  public function storeyTopLevel(storeyId:ElementId):Null<ElementReference> return storeyLevel(storeyId,
    BimSchema.TopLevel);

  private function storeyLevel(storeyId:ElementId, propertyName:String):Null<ElementReference> {
    var storey = cad.element(storeyId);
    if (bimClass(storey) != BimSchema.Storey) throw new BimError("element is not a Storey: " + storeyId.value);
    var property = storey.property(propertyName);
    if (property == null) return null;
    if (property.type != TypedProperty.TypeElementReference)
      throw new BimError("Storey level property has the wrong type: " + propertyName);
    var reference = cast(property.value, PersistentReference);
    if (reference.documentId != cad.id.value || reference.targetType
      != PersistentReference.ElementTarget) throw new BimError("Storey level reference is invalid: " + propertyName);
    return new ElementReference(new cadkit.parametric.DocumentId(reference.documentId),
      new ElementId(reference.targetId));
  }

  public function aggregateChildren(parentId:ElementId):Array<Element> return relationshipTargets(parentId,
    BimSchema.Aggregates);

  public function containedElements(storeyId:ElementId):Array<Element> {
    if (bimClass(cad.element(storeyId))
      != BimSchema.Storey) throw new BimError("element is not a Storey: " + storeyId.value);
    return relationshipTargets(storeyId, BimSchema.Contains);
  }

  private function relationshipTargets(sourceId:ElementId, typeName:String):Array<Element> {
    var result:Array<Element> = [];
    for (relationship in cad.relationshipsForElement(sourceId)) if (relationship.typeName == typeName
      && relationship.source.documentId.value == cad.id.value
      && relationship.source.elementId.value == sourceId.value) result.push(cad.element(relationship.target.elementId));
    result.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    return result;
  }

  private function validateStoreyLevels(baseLevel:Null<ElementReference>, topLevel:Null<ElementReference>):Void {
    if (baseLevel != null) cad.resolveElement(baseLevel, ElementKind.Level);
    if (topLevel != null) cad.resolveElement(topLevel, ElementKind.Level);
    if (baseLevel != null && topLevel != null && cad.levelElevation(topLevel)
      <= cad.levelElevation(baseLevel)) throw new BimError("Storey top Level must be above its base Level");
  }

  private function bimClass(element:Element):String {
    var property = element.property("bim.class");
    if (property == null
      || property.type != TypedProperty.TypeToken || property.tokenDomain != BimSchema.ElementClass) return "";
    return (cast property.value:String);
  }

  private function isContainable(classification:String):Bool return classification == BimSchema.Space
    || classification == BimSchema.Wall || classification == BimSchema.Column || classification == BimSchema.Beam
    || classification == BimSchema.Stair || classification == BimSchema.Roof
    || classification == BimSchema.Window || classification == BimSchema.Door || classification == BimSchema.Slab;

  private function canAggregate(parent:String,
      child:String):Bool return (parent == BimSchema.Project && child == BimSchema.Site) || (parent == BimSchema.Site
    && child == BimSchema.Building) || (parent == BimSchema.Building && child == BimSchema.Storey);

  private function ensureNoSpatialParent(childId:ElementId, relationshipType:String):Void {
    for (relationship in cad.relationshipsForElement(childId)) if (relationship.typeName == relationshipType
      && relationship.target.documentId.value == cad.id.value
      && relationship.target.elementId.value == childId.value) throw new BimError("BIM spatial object already has a "
      + relationshipType + " parent: " + childId.value);
  }

  private function removeContainmentFor(elementId:ElementId):Void {
    for (relationship in cad.relationshipsForElement(elementId)) if (relationship.typeName == BimSchema.Contains
      && relationship.target.documentId.value == cad.id.value
      && relationship.target.elementId.value == elementId.value) cad.removeRelationship(relationship.id);
  }

  private function removeIncomingSpatialEdges(elementId:ElementId):Void {
    for (relationship in cad.relationshipsForElement(elementId)) if ((relationship.typeName == BimSchema.Aggregates
      || relationship.typeName == BimSchema.Contains) && relationship.target.documentId.value == cad.id.value
      && relationship.target.elementId.value == elementId.value) cad.removeRelationship(relationship.id);
  }

  public function createWall(name:String, length:Float, thickness:Float, height:Float):Element {
    var transaction = cad.beginTransaction();
    try {
      var body = cad.add(BlockFeature.corner(length, thickness, height));
      cad.trackFeatureCreation(body);
      var wall = cad.createElement(name, body);
      installWall(wall.id, body);
      cad.recompute();
      transaction.commit();
      return wall;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function createLevelWall(name:String,
      length:Float,
      thickness:Float,
      base:ElementReference,
      top:ElementReference,
      baseOffset:Float = 0,
      topOffset:Float = 0):Element {
    var transaction = cad.beginTransaction();
    try {
      var wall = stageLevelWall(name, length, thickness, base, top, baseOffset, topOffset);
      cad.recompute();
      transaction.commit();
      return wall;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  /** Add a wall to an existing transaction. Recompute before committing. */
  public function stageLevelWall(name:String, length:Float, thickness:Float, base:ElementReference,
      top:ElementReference, baseOffset:Float = 0, topOffset:Float = 0):Element {
    if (!cad.hasActiveTransaction()) throw new BimError("wall creation requires an active transaction");
    var body = cad.add(new LevelBoxFeature(length, thickness, base, top, baseOffset, topOffset));
    cad.trackFeatureCreation(body);
    var wall = cad.createElement(name, body);
    installWall(wall.id, body);
    return wall;
  }

  public function installWall(elementId:ElementId, uncutOutput:Feature):Void {
    var element = cad.element(elementId);
    if (element.kind != "geometry"
      || uncutOutput.document != cad) throw new BimError("invalid wall role reference: " + elementId.value);
    var existing = element.property("bim.class");
    if (existing != null) throw new BimError("duplicate or conflicting BIM class: " + elementId.value);
    element.setProperty(TypedProperty.token("bim.class", "wall", "bim.element-class"));
    element.setProperty(TypedProperty.featureReference("bim.authoredFeature",
      PersistentReference.feature(cad, uncutOutput.id)));
  }

  public function wallRole(id:ElementId):WallRole {
    var element = cad.element(id);
    var classification = element.property("bim.class");
    var authored = element.property("bim.authoredFeature");
    if (classification == null || classification.type != TypedProperty.TypeToken || classification.tokenDomain
      != "bim.element-class" || classification.value != "wall" || authored == null || authored.type
      != TypedProperty.TypeFeatureReference) throw new BimError("element is not a hosted wall: " + id.value);
    var reference = cast(authored.value, PersistentReference);
    if (reference.documentId != cad.id.value || reference.targetType != PersistentReference.FeatureTarget)
      throw new BimError("wall authored feature reference is invalid: " + id.value);
    var featureId = (switch Int.parse(reference.targetId.trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    var feature = featureId == null ? null : cad.featureById(featureId);
    if (feature == null) throw new BimError("wall authored feature is unresolved: " + id.value);
    if (element.property("bim.profileWall")?.value == "polygon") {
      function dimension(key:String):Float {
        final field = element.property("bim.profile." + key);
        if (field == null || field.type != QuantityKind.Length || field.unit != "mm")
          throw new BimError("Missing wall profile " + key);
        return (cast field.value:Float);
      }
      return new WallRole(id, feature, {
        length: dimension("length"),
        thickness: dimension("thickness"),
        height: dimension("height")
      });
    }
    return new WallRole(id, feature);
  }

  public function installProfileWall(id:ElementId, body:Feature, length:Float, depth:Float, height:Float):Void {
    installWall(id, body);
    final element = cad.element(id);
    element.setProperty(TypedProperty.text("bim.profileWall", "polygon"));
    element.setProperty(TypedProperty.quantity("bim.profile.length", QuantityKind.Length, length, "mm"));
    element.setProperty(TypedProperty.quantity("bim.profile.thickness", QuantityKind.Length, depth, "mm"));
    element.setProperty(TypedProperty.quantity("bim.profile.height", QuantityKind.Length, height, "mm"));
  }

  public function allWallRoles():Array<WallRole> {
    var result:Array<WallRole> = [];
    for (element in cad.allElements()) {
      var classification = element.property("bim.class");
      if (classification != null && classification.value == "wall") result.push(wallRole(element.id));
    }
    result.sort((a, b) -> std.Comparison.compare(a.elementId.value, b.elementId.value));
    return result;
  }

  public function relationship(openingId:ElementId):HostRelationship {
    var result = hostRelationshipForOpening(openingId);
    if (result == null) throw new BimError("opening is not hosted: " + openingId.value);
    return toHostRelationship(result);
  }

  public function openingsForWall(wallId:ElementId):Array<HostRelationship> {
    var result:Array<HostRelationship> = [];
    for (relationship in cad.allRelationships()) if (relationship.typeName == "bim.host"
      && relationship.target.documentId.value == cad.id.value
      && relationship.target.elementId.value == wallId.value) result.push(toHostRelationship(relationship));
    result.sort((a, b) -> std.Comparison.compare(a.openingId.value, b.openingId.value));
    return result;
  }

  public function allRelationships():Array<HostRelationship> {
    var result:Array<HostRelationship> = [];
    for (relationship in cad.allRelationships()) if (relationship.typeName
      == "bim.host") result.push(toHostRelationship(relationship));
    result.sort((a, b) -> std.Comparison.compare(a.openingId.value, b.openingId.value));
    return result;
  }

  private function hostRelationshipForOpening(openingId:ElementId):Null<Relationship> {
    for (relationship in cad.relationshipsForElement(openingId)) if (relationship.typeName == "bim.host"
      && relationship.source.documentId.value == cad.id.value
      && relationship.source.elementId.value == openingId.value) return relationship;
    return null;
  }

  private function toHostRelationship(relationship:Relationship):HostRelationship {
    if (relationship.source.documentId.value != cad.id.value || relationship.target.documentId.value
      != cad.id.value) throw new BimError("BIM host relationship endpoints must belong to the same document");
    var openingId = relationship.source.elementId;
    var wallId = relationship.target.elementId;
    wallRole(wallId);
    var unhostPlacementProperty = relationship.property("unhostPlacement");
    var outputProperty = relationship.property("output");
    if (unhostPlacementProperty == null || unhostPlacementProperty.type != TypedProperty.TypePlacement
      || outputProperty == null || outputProperty.type != TypedProperty.TypeToken || outputProperty.tokenDomain
      != "bim.host-output") throw new BimError("BIM host relationship metadata is incomplete: "
      + relationship.id.value);
    var parent:Null<ElementReference> = null;
    var parentProperty = relationship.property("unhostParent");
    if (parentProperty != null) {
      if (parentProperty.type
        != TypedProperty.TypeElementReference) throw new BimError("BIM host relationship parent metadata is invalid");
      var parentReference = cast(parentProperty.value, PersistentReference);
      parent = new ElementReference(new DocumentId(parentReference.documentId),
        new ElementId(parentReference.targetId));
    }
    var depthProperty = relationship.property("unhostDepth");
    var depth:Null<Float> = null;
    if (depthProperty != null) {
      if (depthProperty.type != QuantityKind.Length
        || depthProperty.unit != "mm") throw new BimError("BIM host relationship depth metadata is invalid");
      depth = (cast depthProperty.value:Float);
    }
    return new HostRelationship(openingId,
      wallId,
      hostLength(relationship, "along"),
      hostLength(relationship, "sill"),
      (cast outputProperty.value:String),
      cast(unhostPlacementProperty.value, Placement),
      parent,
      depth);
  }

  private function hostLength(relationship:Relationship, name:String):Float {
    var property = relationship.property(name);
    if (property == null || property.type != QuantityKind.Length
      || property.unit != "mm") throw new BimError("BIM host relationship length metadata is invalid: " + name);
    return (cast property.value:Float);
  }

  private function storeHostRelationship(relationship:Relationship, value:HostRelationship):Void {
    relationship.setProperty(TypedProperty.quantity("along", QuantityKind.Length, value.along, "mm"));
    relationship.setProperty(TypedProperty.quantity("sill", QuantityKind.Length, value.sill, "mm"));
    relationship.setProperty(TypedProperty.token("output", value.outputName, "bim.host-output"));
    relationship.setProperty(TypedProperty.placement("unhostPlacement", value.unhostPlacement));
    if (value.unhostParent == null) relationship.removeProperty("unhostParent");
    else relationship.setProperty(TypedProperty.elementReference("unhostParent", value.unhostParent));
    if (value.unhostDepth == null) relationship.removeProperty("unhostDepth");
    else relationship.setProperty(TypedProperty.quantity("unhostDepth", QuantityKind.Length, value.unhostDepth, "mm"));
  }

  private function synchronizeHostPlacementAuthority():Void {
    var hosted = new Map<String, Bool>();
    for (relationship in cad.allRelationships()) if (relationship.typeName == "bim.host"
      && relationship.source.documentId.value == cad.id.value) {
      hosted.set(relationship.source.elementId.value, true);
      var value = toHostRelationship(relationship);
      var opening = cad.element(value.openingId);
      opening.restorePlacementDerived(true);
      var plane = opening.localPlacement.location.plane;
      var desired = new Placement(new Plane(new Vector(value.along, 0, value.sill), Vector.X(), Vector.Z()));
      if (opening.placementParent == null || opening.placementParent.documentId.value != cad.id.value
        || opening.placementParent.elementId.value != value.wallId.value
        || plane.origin.x != value.along || plane.origin.y != 0
        || plane.origin.z != value.sill || plane.xDirection.x != 1 || plane.xDirection.y != 0 || plane.xDirection.z != 0
        || plane.normal.x != 0 || plane.normal.y != 0 || plane.normal.z != 1) cad.restoreElementPlacement(opening,
        desired,
        new ElementReference(cad.id, value.wallId));
    }
    for (element in cad.allElements()) {
      if (element.kind != "instance") continue;
      var classification = element.property("bim.class");
      var isBimOpening = classification != null && (classification.value == "window" || classification.value == "door");
      if (isBimOpening) element.restorePlacementDerived(hosted.exists(element.id.value));
    }
  }

  public function hostOpening(opening:InstanceElement, wallId:ElementId, along:Float, sill:Float):Void {
    if (hostRelationshipForOpening(opening.id)
      != null) throw new BimError("opening is already hosted: " + opening.id.value);
    applyHosting(opening,
      new HostRelationship(opening.id,
      wallId,
      along,
      sill,
      "opening",
      opening.localPlacement,
      opening.placementParent,
      opening.overrideValue("depth")));
  }

  public function rehostOpening(openingId:ElementId, wallId:ElementId, along:Float, sill:Float):Void {
    var opening = cast(cad.element(openingId), InstanceElement);
    var old = relationship(openingId);
    applyHosting(opening,
      new HostRelationship(openingId,
      wallId,
      along,
      sill,
      old.outputName,
      old.unhostPlacement,
      old.unhostParent,
      old.unhostDepth));
  }

  public function moveOpening(openingId:ElementId, along:Float, sill:Float):Void {
    var old = relationship(openingId);
    rehostOpening(openingId, old.wallId, along, sill);
  }

  /** Stage a numeric opening input in mm. Multiple openings may need a new depth
   * together, so check host constraints at the mandatory final recompute. */
  public function stageOpeningDimension(opening:InstanceElement, name:String, mm:Float):Void {
    if (!cad.hasActiveTransaction() || opening.document != cad || hostRelationshipForOpening(opening.id) == null)
      throw new BimError("hosted opening edit requires an active transaction");
    if (name != "width" && name != "height" && name != "depth" && name != "frameThickness")
      throw new BimError("unknown opening dimension " + name);
    if (opening.resolved(name) == mm) return;
    var input = cad.definition(opening.definitionId).input(name);
    var value = input.normalize(mm, "mm");
    var previous = opening.typedOverrideValue(name);
    cad.recordDocumentChange(new cadkit.parametric.DefinitionChanges.InstanceOverrideChange(cad, opening,
      name, previous, value));
    cad.restoreInstanceOverride(opening, name, value);
  }

  /** Move an existing opening within its host in a caller-owned transaction.
   * Recompute before committing to validate all opening positions together. */
  public function stageOpeningPosition(openingId:ElementId, along:Float, sill:Float):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("opening edit requires an active transaction");
    var relation = hostRelationshipForOpening(openingId);
    if (relation == null) throw new BimError("opening is not hosted: " + openingId.value);
    var old = toHostRelationship(relation);
    if (old.along == along && old.sill == sill) return;
    var element = cad.element(openingId);
    var placement = new Placement(new Plane(new Vector(along, 0, sill), Vector.X(), Vector.Z()));
    var parent = element.placementParent;
    var previous = element.localPlacement;
    relation.setProperty(TypedProperty.quantity("along", QuantityKind.Length, along, "mm"));
    relation.setProperty(TypedProperty.quantity("sill", QuantityKind.Length, sill, "mm"));
    cad.restoreElementPlacement(element, placement, parent);
    cad.recordDocumentChange(new PlacementChange(cad, element, previous, parent, placement, parent));
    rebuildWall(old.wallId);
  }

  /** Resize a wall and synchronize the opening tools' through-wall depth atomically. */
  public function resizeWall(wallId:ElementId, length:Float, thickness:Float, ?height:Float):Void {
    var role = wallRole(wallId);
    if (role.body == null && role.levelBody == null) throw new BimError("Resize a polygon wall by editing its corners");
    var transaction = cad.beginTransaction();
    try {
      var body = role.body;
      if (body != null) {
        body.x.set(length);
        body.y.set(thickness);
        if (height != null) body.z.set(height);
      } else {
        if (height != null) throw new BimError("level-driven wall height follows its levels");
        var levelBody = role.levelBody;
        if (levelBody == null) throw new BimError("wall is missing its body feature");
        levelBody.width.set(length);
        levelBody.depth.set(thickness);
      }
      for (relationship in openingsForWall(wallId)) {
        var opening = cast(cad.element(relationship.openingId), InstanceElement);
        opening.setOverride("depth", thickness);
      }
      cad.recompute();
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function unhostOpening(openingId:ElementId):Void {
    var transaction = cad.beginTransaction();
    try {
      unhostInTransaction(openingId);
      cad.recompute();
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      synchronizeHostPlacementAuthority();
      throw error;
    }
  }

  /** Remove an opening and its host relation in one undoable edit. */
  public function removeOpening(openingId:ElementId):Void {
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      if (hostRelationshipForOpening(openingId) != null) unhostInTransaction(openingId);
      removeContainmentFor(openingId);
      cad.removeElement(openingId);
      if (transaction != null) cad.recompute();
      if (transaction != null) transaction.commit();
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      synchronizeHostPlacementAuthority();
      throw error;
    }
  }

  /** A wall with openings must be emptied explicitly before deletion. */
  public function removeWall(wallId:ElementId):Void {
    var transaction = cad.beginTransaction();
    try {
      stageRemoveWall(wallId);
      cad.recompute();
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function stageRemoveWall(wallId:ElementId):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("wall removal requires an active transaction");
    wallRole(wallId);
    if (openingsForWall(wallId).length != 0) throw new BimError("wall still hosts openings: " + wallId.value);
    for (element in cad.allElements()) if (element.placementParent != null && element.placementParent.elementId.value
      == wallId.value) throw new BimError("wall still has placement child: " + element.id.value);
    removeContainmentFor(wallId);
    cad.removeElement(wallId);
  }

  private function unhostInTransaction(openingId:ElementId):Void {
    var relation = relationship(openingId);
    var coreRelationship = hostRelationshipForOpening(openingId);
    if (coreRelationship == null) throw new BimError("opening is not hosted: " + openingId.value);
    var opening = cast(cad.element(openingId), InstanceElement);
    cad.removeRelationship(coreRelationship.id);
    opening.restorePlacementDerived(false);
    if (relation.unhostDepth == null) opening.removeOverride("depth");
    else opening.setOverride("depth", relation.unhostDepth);
    var hostedPlacement = opening.localPlacement;
    var hostedParent = opening.placementParent;
    cad.restoreElementPlacement(opening, relation.unhostPlacement, relation.unhostParent);
    cad.recordDocumentChange(new PlacementChange(cad,
      opening,
      hostedPlacement,
      hostedParent,
      relation.unhostPlacement,
      relation.unhostParent));
    rebuildWall(relation.wallId);
  }

  private function applyHosting(opening:InstanceElement, next:HostRelationship):Void {
    var target = wallRole(next.wallId);
    validateOpening(opening, target, next, false);
    var coreRelationship = hostRelationshipForOpening(opening.id);
    var before = coreRelationship == null ? null : toHostRelationship(coreRelationship);
    var transaction = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      var source = new ElementReference(cad.id, opening.id);
      var parent = new ElementReference(cad.id, target.elementId);
      if (opening.property("bim.class") == null) opening.setProperty(TypedProperty.token("bim.class",
        BimSchema.Window,
        BimSchema.ElementClass));
      if (coreRelationship == null) coreRelationship = cad.createRelationship("bim.host", source, parent);
      else cad.setRelationshipEndpoints(coreRelationship, source, parent);
      storeHostRelationship(coreRelationship, next);
      opening.restorePlacementDerived(true);
      var oldPlacement = opening.localPlacement;
      var oldParent = opening.placementParent;
      var newParent = parent;
      var newPlacement = new Placement(new Plane(new Vector(next.along, 0, next.sill), Vector.X(), Vector.Z()));
      cad.restoreElementPlacement(opening, newPlacement, newParent);
      cad.recordDocumentChange(new PlacementChange(cad, opening, oldPlacement, oldParent, newPlacement, newParent));
      opening.setOverride("depth", target.thickness);
      if (before != null && before.wallId.value != next.wallId.value) rebuildWall(before.wallId);
      rebuildWall(next.wallId);
      if (transaction != null) cad.recompute();
      if (transaction != null) transaction.commit();
    } catch (error:Exception) {
      if (transaction != null) transaction.cancel();
      synchronizeHostPlacementAuthority();
      throw error;
    }
  }

  private function validateOpening(opening:InstanceElement,
      wall:WallRole,
      candidate:HostRelationship,
      checkDepth:Bool = true):Void {
    if (!Math.isFinite(candidate.along)
      || !Math.isFinite(candidate.sill)) throw new BimError("host coordinates must be finite for opening "
      + opening.id.value);
    var definition = cad.definition(opening.definitionId);
    if (definition.output(candidate.outputName).purpose
      != "tool") throw new BimError("definition output is not a tool: " + candidate.outputName);
    var width = opening.resolved("width");
    var height = opening.resolved("height");
    var parent = opening.placementParent;
    var plane = opening.localPlacement.location.plane;
    var origin = plane.origin;
    if (checkDepth && (parent == null || parent.documentId.value != cad.id.value || parent.elementId.value
      != wall.elementId.value || !opening.placementDerived || Math.abs(origin.x - candidate.along) > 1e-7
      || Math.abs(origin.y) > 1e-7 || Math.abs(origin.z - candidate.sill) > 1e-7
      || Math.abs(plane.xDirection.x - 1) > 1e-7 || Math.abs(plane.xDirection.y) > 1e-7 || Math.abs(plane.xDirection.z)
      > 1e-7 || Math.abs(plane.normal.x) > 1e-7 || Math.abs(plane.normal.y) > 1e-7 || Math.abs(plane.normal.z - 1)
      > 1e-7)) throw new BimError("opening " + opening.id.value + " placement does not match its host coordinates");
    if (checkDepth && Math.abs(opening.resolved("depth") - wall.thickness)
      > 1e-7) throw new BimError("opening " + opening.id.value + " depth does not match wall " + wall.elementId.value);
    if (candidate.along < 0 || candidate.sill < 0 || candidate.along + width > wall.length || candidate.sill + height
      > wall.height) throw new BimError("opening " + opening.id.value + " lies outside wall " + wall.elementId.value);
    for (other in openingsForWall(wall.elementId)) {
      if (other.openingId.value == opening.id.value) continue;
      var otherInstance = cast(cad.element(other.openingId), InstanceElement);
      if (candidate.along < other.along + otherInstance.resolved("width") && other.along < candidate.along + width
        && candidate.sill < other.sill + otherInstance.resolved("height") && other.sill < candidate.sill
        + height) throw new BimError("opening " + opening.id.value + " overlaps opening " + other.openingId.value);
    }
  }

  private function validateAllOpenings():Void {
    for (wall in allWallRoles()) {
      cad.element(wall.elementId);
      wall.height;
    }
    for (relationship in allRelationships()) {
      var element = cad.element(relationship.openingId);
      if (element.kind
        != "instance") throw new BimError("hosted opening is not an instance: " + relationship.openingId.value);
      var opening = cast(element, InstanceElement);
      validateOpening(opening, wallRole(relationship.wallId), relationship);
    }
  }

  private function synchronizeLevelPlacements():Void {
    synchronizeHostPlacementAuthority();
    for (wall in allWallRoles()) if (wall.levelBody != null) {
      var element = cad.element(wall.elementId);
      var origin = element.localPlacement.location.plane.origin;
      var desired = wall.baseElevation();
      if (origin.z != desired) cad.restoreElementPlacement(element,
        new Placement(new Plane(new Vector(origin.x, origin.y, desired),
        element.localPlacement.location.plane.xDirection,
        element.localPlacement.location.plane.normal)),
        element.placementParent);
    }
  }

  /** Keep the authored datum box and all hosted opening relationships alive.
      An extension is a wall-local solid owned by the caller. */
  public function stageWallExtension(wallId:ElementId, extension:Null<Feature>):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("wall extension requires an active transaction");
    final role = wallRole(wallId);
    final body = role.levelBody;
    if (body == null) throw new BimError("wall extension needs a level wall");
    if (role.extension == extension) return;
    final wall = cad.element(wallId);
    var output:Feature = body;
    if (extension != null) {
      if (extension.document != cad) throw new BimError("wall extension belongs to another document");
      output = cad.add(new BooleanFeature(body, extension, Fuse));
      cad.trackFeatureCreation(output);
    }
    final layers = WallLayers.detach(this, wall);
    if (wall.output == role.uncutOutput) wall.setOutput(output);
    wall.setProperty(TypedProperty.featureReference("bim.authoredFeature",
      PersistentReference.feature(cad, output.id)));
    rebuildWall(wallId);
    WallLayers.restore(this, wall, layers);
    if (role.extension != null) cad.setFeatureActive(role.uncutOutput, false);
  }

  private function rebuildWall(wallId:ElementId):Void {
    var role = wallRole(wallId);
    var wall = cad.element(wallId);
    final layers = WallLayers.detach(this, wall);
    var oldCut:Null<BooleanFeature> = null;
    var currentOutput = wall.output;
    if (currentOutput != null && currentOutput != role.uncutOutput) oldCut = cast(currentOutput, BooleanFeature);
    if (oldCut != null) {
      var oldCollection = cast(oldCut.second, ToolCollectionFeature);
      cad.setFeatureActive(oldCut, false);
      cad.setFeatureActive(oldCollection, false);
      for (tool in oldCollection.tools) cad.setFeatureActive(tool, false);
    }
    var hosted = openingsForWall(wallId);
    if (hosted.length == 0) {
      wall.setOutput(role.uncutOutput);
      WallLayers.restore(this, wall, layers);
      return;
    }
    var tools:Array<Feature> = [];
    var labels:Array<String> = [];
    for (relationship in hosted) {
      var reference = new ElementReference(cad.id, relationship.openingId);
      var tool = cad.add(new DefinitionOutputFeature(reference, relationship.outputName));
      cad.trackFeatureCreation(tool);
      tools.push(tool);
      labels.push(relationship.openingId.value);
    }
    var collection = cad.add(new ToolCollectionFeature(tools, labels));
    cad.trackFeatureCreation(collection);
    var cut = cad.add(new BooleanFeature(role.uncutOutput, collection, BooleanOperation.Cut));
    cad.trackFeatureCreation(cut);
    wall.setOutput(cut);
    WallLayers.restore(this, wall, layers);
  }

  public function installRelationship(value:HostRelationship):Void {
    if (hostRelationshipForOpening(value.openingId)
      != null) throw new BimError("duplicate host relationship: " + value.openingId.value);
    var opening = cad.element(value.openingId);
    if (opening.kind != "instance") throw new BimError("hosted opening is not an instance: " + value.openingId.value);
    wallRole(value.wallId);
    var relation = cad.installRelationship(new RelationshipId(),
      "bim.host",
      new ElementReference(cad.id, value.openingId),
      new ElementReference(cad.id, value.wallId));
    if (opening.property("bim.class") == null) opening.restoreProperty("bim.class",
      TypedProperty.token("bim.class", BimSchema.Window, BimSchema.ElementClass));
    storeHostRelationship(relation, value);
    opening.restorePlacementDerived(true);
    cad.restoreElementPlacement(opening,
      new Placement(new Plane(new Vector(value.along, 0, value.sill), Vector.X(), Vector.Z())),
      new ElementReference(cad.id, value.wallId));
  }

  /** Placement authority is derived from host relationships after undo, redo or transaction cancellation. */
  public function recomputeAfterReplay():Void {
    synchronizeHostPlacementAuthority();
    cad.recompute();
  }

  public function undo():Bool {
    var result = cad.undo();
    if (result) recomputeAfterReplay();
    return result;
  }

  public function redo():Bool {
    var result = cad.redo();
    if (result) recomputeAfterReplay();
    return result;
  }

  public function close():Void {
    cad.removeBeforeRecomputeHook(beforeHookId);
    cad.removeAfterRecomputeHook(afterHookId);
    cad.close();
  }

  public function dispose():Void {
    close();
  }
}
