package bimkit.geometry;

import bimkit.BimError;
import bimkit.BimSchema;
import bimkit.HostRelationship;
import bimkit.WallLayers;
import bimkit.WallRole;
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
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.DefinitionOutputFeature;
import cadkit.parametric.features.LevelBoxFeature;
import cadkit.parametric.features.ToolCollectionFeature;

/** Recompute hook handles registered on a CadKit document by `LiveModel`. */
typedef CadProjectionHooks = {
  final before:Int;
  final after:Int;
}

/** Internal BIM projection mechanics directly over `cadkit.parametric.Document`. */
internal class CadProjection {
  public static function installHooks(cad:Document):CadProjectionHooks {
    cad.setImplicitOutputEnabled(false);
    final before = cad.addBeforeRecomputeHook(() -> validateAllOpenings(cad));
    final after = cad.addAfterRecomputeHook(() -> synchronizeLevelPlacements(cad));
    synchronizeHostPlacementAuthority(cad);
    return {before: before, after: after};
  }

  public static function removeHooks(cad:Document, hooks:CadProjectionHooks):Void {
    cad.removeBeforeRecomputeHook(hooks.before);
    cad.removeAfterRecomputeHook(hooks.after);
  }

  public static function recomputeAfterReplay(cad:Document):Void {
    synchronizeHostPlacementAuthority(cad);
    cad.recompute();
  }

  public static function createProject(cad:Document, name:String):Element {
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", BimSchema.Project, BimSchema.ElementClass));
      if (tx != null) tx.commit();
      return result;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function createSite(cad:Document, name:String, projectId:ElementId):Element
    return createAggregatedObject(cad, name, BimSchema.Site, projectId, BimSchema.Project);

  public static function createBuilding(cad:Document, name:String, siteId:ElementId):Element
    return createAggregatedObject(cad, name, BimSchema.Building, siteId, BimSchema.Site);

  public static function createStorey(cad:Document, name:String, buildingId:ElementId,
      ?baseLevel:ElementReference, ?topLevel:ElementReference):Element {
    validateStoreyLevels(cad, baseLevel, topLevel);
    return createAggregatedObject(cad, name, BimSchema.Storey, buildingId, BimSchema.Building, storey -> {
      if (baseLevel != null) storey.setProperty(TypedProperty.elementReference(BimSchema.BaseLevel, baseLevel));
      if (topLevel != null) storey.setProperty(TypedProperty.elementReference(BimSchema.TopLevel, topLevel));
    });
  }

  public static function createSpace(cad:Document, name:String, storeyId:ElementId):Element {
    final storey = cad.element(storeyId);
    if (bimClass(storey) != BimSchema.Storey) throw new BimError("expected a Storey container: " + storeyId.value);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", BimSchema.Space, BimSchema.ElementClass));
      cad.createRelationship(BimSchema.Contains,
        new ElementReference(cad.id, storeyId),
        new ElementReference(cad.id, result.id));
      if (tx != null) tx.commit();
      return result;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function createSlab(cad:Document, name:String, width:Float, depth:Float, thickness:Float):Element
    return createBox(cad, name, BimSchema.Slab, width, depth, thickness);

  public static function createBeam(cad:Document, name:String, sizeX:Float, sizeY:Float, depth:Float):Element
    return createBox(cad, name, BimSchema.Beam, sizeX, sizeY, depth);

  public static function createColumn(cad:Document, name:String, width:Float, depth:Float, height:Float):Element
    return createBox(cad, name, BimSchema.Column, width, depth, height);

  public static function createWall(cad:Document, name:String, length:Float, thickness:Float, height:Float):Element {
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final body = cad.add(BlockFeature.corner(length, thickness, height));
      cad.trackFeatureCreation(body);
      final wall = cad.createElement(name, body);
      installWall(cad, wall.id, body);
      if (tx != null) cad.recompute();
      if (tx != null) tx.commit();
      return wall;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  static function createBox(cad:Document, name:String, kind:String, width:Float, depth:Float, height:Float):Element {
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final body = cad.add(BlockFeature.corner(width, depth, height));
      cad.trackFeatureCreation(body);
      final member = cad.createElement(name, body);
      member.setProperty(TypedProperty.token("bim.class", kind, BimSchema.ElementClass));
      if (tx != null) cad.recompute();
      if (tx != null) tx.commit();
      return member;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  static function createAggregatedObject(cad:Document, name:String, classification:String, parentId:ElementId,
      parentClass:String, ?configure:Element->Void):Element {
    final parent = cad.element(parentId);
    if (bimClass(parent) != parentClass)
      throw new BimError("expected " + parentClass + " aggregate parent: " + parentId.value);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final result = cad.createObject(name);
      result.setProperty(TypedProperty.token("bim.class", classification, BimSchema.ElementClass));
      if (configure != null) configure(result);
      cad.createRelationship(BimSchema.Aggregates,
        new ElementReference(cad.id, parentId),
        new ElementReference(cad.id, result.id));
      if (tx != null) tx.commit();
      return result;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function addToStorey(cad:Document, storeyId:ElementId, elementId:ElementId):Relationship {
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final result = stageAddToStorey(cad, storeyId, elementId);
      if (tx != null) tx.commit();
      return result;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function stageAddToStorey(cad:Document, storeyId:ElementId, elementId:ElementId):Relationship {
    if (!cad.hasActiveTransaction()) throw new BimError("containment requires an active transaction");
    final storey = cad.element(storeyId);
    final child = cad.element(elementId);
    if (bimClass(storey) != BimSchema.Storey || !isContainable(bimClass(child)))
      throw new BimError("bim.contains requires a Storey and a spatial BIM element");
    if (storeyId.value == elementId.value) throw new BimError("a Storey cannot contain itself");
    ensureNoSpatialParent(cad, elementId, BimSchema.Contains);
    return cad.createRelationship(BimSchema.Contains,
      new ElementReference(cad.id, storeyId),
      new ElementReference(cad.id, elementId));
  }

  public static function stageRemoveSlab(cad:Document, id:ElementId):Void stageRemoveMember(cad, id, BimSchema.Slab);
  public static function stageRemoveStair(cad:Document, id:ElementId):Void stageRemoveMember(cad, id, BimSchema.Stair);
  public static function stageRemoveRoof(cad:Document, id:ElementId):Void stageRemoveMember(cad, id, BimSchema.Roof);
  public static function stageRemoveBeam(cad:Document, id:ElementId):Void stageRemoveMember(cad, id, BimSchema.Beam);
  public static function stageRemoveColumn(cad:Document, id:ElementId):Void
    stageRemoveMember(cad, id, BimSchema.Column);

  static function stageRemoveMember(cad:Document, id:ElementId, kind:String):Void {
    if (!cad.hasActiveTransaction() || bimClass(cad.element(id)) != kind)
      throw new BimError('$kind removal requires a $kind and an active transaction');
    removeContainmentFor(cad, id);
    cad.removeElement(id);
  }

  public static function removeSpace(cad:Document, elementId:ElementId):Void {
    if (bimClass(cad.element(elementId)) != BimSchema.Space)
      throw new BimError("element is not a Space: " + elementId.value);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      removeContainmentFor(cad, elementId);
      cad.removeElement(elementId);
      if (tx != null) tx.commit();
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function removeSpatialContainer(cad:Document, elementId:ElementId):Void {
    final element = cad.element(elementId);
    final classification = bimClass(element);
    if (classification != BimSchema.Project && classification != BimSchema.Site
      && classification != BimSchema.Building && classification != BimSchema.Storey)
      throw new BimError("element is not a BIM spatial container: " + elementId.value);
    for (relationship in cad.relationshipsForElement(elementId)) if ((relationship.typeName == BimSchema.Aggregates
      || relationship.typeName == BimSchema.Contains)
      && relationship.source.documentId.value == cad.id.value && relationship.source.elementId.value == elementId.value)
      throw new BimError("spatial container still has children: " + elementId.value);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      for (relationship in cad.relationshipsForElement(elementId)) if ((relationship.typeName == BimSchema.Aggregates
        || relationship.typeName == BimSchema.Contains) && relationship.target.documentId.value == cad.id.value
        && relationship.target.elementId.value == elementId.value) cad.removeRelationship(relationship.id);
      cad.removeElement(elementId);
      if (tx != null) tx.commit();
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function stageLevelWall(cad:Document, name:String, length:Float, thickness:Float,
      base:ElementReference, top:ElementReference, baseOffset:Float = 0, topOffset:Float = 0):Element {
    if (!cad.hasActiveTransaction()) throw new BimError("wall creation requires an active transaction");
    final body = cad.add(new LevelBoxFeature(length, thickness, base, top, baseOffset, topOffset));
    cad.trackFeatureCreation(body);
    final wall = cad.createElement(name, body);
    installWall(cad, wall.id, body);
    return wall;
  }

  public static function installWall(cad:Document, elementId:ElementId, uncutOutput:Feature):Void {
    final element = cad.element(elementId);
    if (element.kind != "geometry" || uncutOutput.document != cad)
      throw new BimError("invalid wall role reference: " + elementId.value);
    if (element.property("bim.class") != null)
      throw new BimError("duplicate or conflicting BIM class: " + elementId.value);
    element.setProperty(TypedProperty.token("bim.class", "wall", "bim.element-class"));
    element.setProperty(TypedProperty.featureReference("bim.authoredFeature",
      PersistentReference.feature(cad, uncutOutput.id)));
  }

  public static function installProfileWall(cad:Document, id:ElementId, body:Feature, length:Float, depth:Float,
      height:Float):Void {
    installWall(cad, id, body);
    final element = cad.element(id);
    element.setProperty(TypedProperty.text("bim.profileWall", "polygon"));
    element.setProperty(TypedProperty.quantity("bim.profile.length", QuantityKind.Length, length, "mm"));
    element.setProperty(TypedProperty.quantity("bim.profile.thickness", QuantityKind.Length, depth, "mm"));
    element.setProperty(TypedProperty.quantity("bim.profile.height", QuantityKind.Length, height, "mm"));
  }

  public static function stageRemoveWall(cad:Document, wallId:ElementId):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("wall removal requires an active transaction");
    wallRole(cad, wallId);
    if (openingsForWall(cad, wallId).length != 0) throw new BimError("wall still hosts openings: " + wallId.value);
    for (element in cad.allElements()) if (element.placementParent != null
      && element.placementParent.elementId.value == wallId.value)
      throw new BimError("wall still has placement child: " + element.id.value);
    removeContainmentFor(cad, wallId);
    cad.removeElement(wallId);
  }

  public static function wallRole(cad:Document, id:ElementId):WallRole {
    final element = cad.element(id);
    final classification = element.property("bim.class");
    final authored = element.property("bim.authoredFeature");
    if (classification == null || classification.type != TypedProperty.TypeToken
      || classification.tokenDomain != "bim.element-class" || classification.value != "wall"
      || authored == null || authored.type != TypedProperty.TypeFeatureReference)
      throw new BimError("element is not a hosted wall: " + id.value);
    final reference = authored.value.asReference();
    if (reference.documentId != cad.id.value || reference.targetType != PersistentReference.FeatureTarget)
      throw new BimError("wall authored feature reference is invalid: " + id.value);
    final featureId = switch Int.parse(reference.targetId.trim()) {
      case Ok(v): v;
      case Err(_): null;
    };
    final feature = featureId == null ? null : cad.featureById(featureId);
    if (feature == null) throw new BimError("wall authored feature is unresolved: " + id.value);
    if (element.property("bim.profileWall")?.value == "polygon") {
      function dimension(key:String):Float {
        final field = element.property("bim.profile." + key);
        if (field == null || field.type != QuantityKind.Length || field.unit != "mm")
          throw new BimError("Missing wall profile " + key);
        return field.value.asFloat();
      }
      return new WallRole(id, feature, {
        length: dimension("length"),
        thickness: dimension("thickness"),
        height: dimension("height")
      });
    }
    return new WallRole(id, feature);
  }

  public static function allWallRoles(cad:Document):Array<WallRole> {
    final result:Array<WallRole> = [];
    for (element in cad.allElements()) {
      final classification = element.property("bim.class");
      if (classification != null && classification.value == "wall") result.push(wallRole(cad, element.id));
    }
    result.sort((a, b) -> std.Comparison.compare(a.elementId.value, b.elementId.value));
    return result;
  }

  public static function stageWallExtension(cad:Document, wallId:ElementId, extension:Null<Feature>):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("wall extension requires an active transaction");
    final role = wallRole(cad, wallId);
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
    final layers = WallLayers.detach(cad, wall);
    if (wall.output == role.uncutOutput) wall.setOutput(output);
    wall.setProperty(TypedProperty.featureReference("bim.authoredFeature",
      PersistentReference.feature(cad, output.id)));
    rebuildWall(cad, wallId);
    WallLayers.restore(cad, wall, layers);
    if (role.extension != null) cad.setFeatureActive(role.uncutOutput, false);
  }

  public static function createWindow(cad:Document, name:String, definition:Definition):InstanceElement
    return createOpeningInstance(cad, name, definition, BimSchema.WindowType, BimSchema.Window, "Window");

  public static function createDoor(cad:Document, name:String, definition:Definition):InstanceElement
    return createOpeningInstance(cad, name, definition, BimSchema.DoorType, BimSchema.Door, "Door");

  static function createOpeningInstance(cad:Document, name:String, definition:Definition, expectedType:String,
      elementClass:String, label:String):InstanceElement {
    if (definition.document != cad) throw new BimError(label + " definition belongs to another document");
    final typeClass = definition.property("bim.class");
    if (typeClass == null || typeClass.type != TypedProperty.TypeToken
      || typeClass.tokenDomain != BimSchema.DefinitionClass || typeClass.value != expectedType)
      throw new BimError("definition is not a BIM " + label + " Type: " + definition.id.value);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final result = cad.createInstance(name, definition);
      result.setProperty(TypedProperty.token("bim.class", elementClass, BimSchema.ElementClass));
      if (tx != null) tx.commit();
      return result;
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      throw error;
    }
  }

  public static function hostOpening(cad:Document, opening:InstanceElement, wallId:ElementId, along:Float,
      sill:Float):Void {
    if (hostRelationshipForOpening(cad, opening.id) != null)
      throw new BimError("opening is already hosted: " + opening.id.value);
    applyHosting(cad, opening, new HostRelationship(opening.id, wallId, along, sill, "opening",
      opening.localPlacement, opening.placementParent, opening.overrideValue("depth")));
  }

  public static function stageOpeningDimension(cad:Document, opening:InstanceElement, name:String, mm:Float):Void {
    if (!cad.hasActiveTransaction() || opening.document != cad
      || hostRelationshipForOpening(cad, opening.id) == null)
      throw new BimError("hosted opening edit requires an active transaction");
    if (name != "width" && name != "height" && name != "depth" && name != "frameThickness")
      throw new BimError("unknown opening dimension " + name);
    final def = cad.definition(opening.definitionId);
    if (!def.inputs().exists(i -> i.name == name)) return;
    if (opening.resolved(name) == mm) return;
    final input = def.input(name);
    final value = input.normalize(mm, "mm");
    final previous = opening.typedOverrideValue(name);
    cad.recordDocumentChange(new cadkit.parametric.DefinitionChanges.InstanceOverrideChange(cad, opening,
      name, previous, value));
    cad.restoreInstanceOverride(opening, name, value);
  }

  public static function stageOpeningPosition(cad:Document, openingId:ElementId, along:Float, sill:Float):Void {
    if (!cad.hasActiveTransaction()) throw new BimError("opening edit requires an active transaction");
    final relation = hostRelationshipForOpening(cad, openingId);
    if (relation == null) throw new BimError("opening is not hosted: " + openingId.value);
    final old = toHostRelationship(cad, relation);
    if (old.along == along && old.sill == sill) return;
    final element = cad.element(openingId);
    final placement = new Placement(new Plane(new Vector(along, 0, sill), Vector.X(), Vector.Z()));
    final parent = element.placementParent;
    final previous = element.localPlacement;
    relation.setProperty(TypedProperty.quantity("along", QuantityKind.Length, along, "mm"));
    relation.setProperty(TypedProperty.quantity("sill", QuantityKind.Length, sill, "mm"));
    cad.restoreElementPlacement(element, placement, parent);
    cad.recordDocumentChange(new PlacementChange(cad, element, previous, parent, placement, parent));
    rebuildWall(cad, old.wallId);
  }

  public static function removeOpening(cad:Document, openingId:ElementId):Void {
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      if (hostRelationshipForOpening(cad, openingId) != null) unhostInTransaction(cad, openingId);
      removeContainmentFor(cad, openingId);
      cad.removeElement(openingId);
      if (tx != null) cad.recompute();
      if (tx != null) tx.commit();
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      synchronizeHostPlacementAuthority(cad);
      throw error;
    }
  }

  public static function relationship(cad:Document, openingId:ElementId):HostRelationship {
    final result = hostRelationshipForOpening(cad, openingId);
    if (result == null) throw new BimError("opening is not hosted: " + openingId.value);
    return toHostRelationship(cad, result);
  }

  public static function openingsForWall(cad:Document, wallId:ElementId):Array<HostRelationship> {
    final result:Array<HostRelationship> = [];
    for (rel in cad.allRelationships()) if (rel.typeName == "bim.host"
      && rel.target.documentId.value == cad.id.value && rel.target.elementId.value == wallId.value)
      result.push(toHostRelationship(cad, rel));
    result.sort((a, b) -> std.Comparison.compare(a.openingId.value, b.openingId.value));
    return result;
  }

  public static function allRelationships(cad:Document):Array<HostRelationship> {
    final result:Array<HostRelationship> = [];
    for (rel in cad.allRelationships()) if (rel.typeName == "bim.host")
      result.push(toHostRelationship(cad, rel));
    result.sort((a, b) -> std.Comparison.compare(a.openingId.value, b.openingId.value));
    return result;
  }

  static function hostRelationshipForOpening(cad:Document, openingId:ElementId):Null<Relationship> {
    for (rel in cad.relationshipsForElement(openingId)) if (rel.typeName == "bim.host"
      && rel.source.documentId.value == cad.id.value && rel.source.elementId.value == openingId.value)
      return rel;
    return null;
  }

  static function toHostRelationship(cad:Document, relationship:Relationship):HostRelationship {
    if (relationship.source.documentId.value != cad.id.value || relationship.target.documentId.value != cad.id.value)
      throw new BimError("BIM host relationship endpoints must belong to the same document");
    final openingId = relationship.source.elementId;
    final wallId = relationship.target.elementId;
    wallRole(cad, wallId);
    final unhostPlacementProperty = relationship.property("unhostPlacement");
    final outputProperty = relationship.property("output");
    if (unhostPlacementProperty == null || unhostPlacementProperty.type != TypedProperty.TypePlacement
      || outputProperty == null || outputProperty.type != TypedProperty.TypeToken
      || outputProperty.tokenDomain != "bim.host-output")
      throw new BimError("BIM host relationship metadata is incomplete: " + relationship.id.value);
    var parent:Null<ElementReference> = null;
    final parentProperty = relationship.property("unhostParent");
    if (parentProperty != null) {
      if (parentProperty.type != TypedProperty.TypeElementReference)
        throw new BimError("BIM host relationship parent metadata is invalid");
      final parentReference = parentProperty.value.asReference();
      parent = new ElementReference(new DocumentId(parentReference.documentId),
        new ElementId(parentReference.targetId));
    }
    var depth:Null<Float> = null;
    final depthProperty = relationship.property("unhostDepth");
    if (depthProperty != null) {
      if (depthProperty.type != QuantityKind.Length || depthProperty.unit != "mm")
        throw new BimError("BIM host relationship depth metadata is invalid");
      depth = depthProperty.value.asFloat();
    }
    return new HostRelationship(openingId, wallId, hostLength(relationship, "along"), hostLength(relationship, "sill"),
      outputProperty.value.asString(), unhostPlacementProperty.value.asPlacement(), parent, depth);
  }

  static function hostLength(relationship:Relationship, name:String):Float {
    final property = relationship.property(name);
    if (property == null || property.type != QuantityKind.Length || property.unit != "mm")
      throw new BimError("BIM host relationship length metadata is invalid: " + name);
    return property.value.asFloat();
  }

  static function storeHostRelationship(relationship:Relationship, value:HostRelationship):Void {
    relationship.setProperty(TypedProperty.quantity("along", QuantityKind.Length, value.along, "mm"));
    relationship.setProperty(TypedProperty.quantity("sill", QuantityKind.Length, value.sill, "mm"));
    relationship.setProperty(TypedProperty.token("output", value.outputName, "bim.host-output"));
    relationship.setProperty(TypedProperty.placement("unhostPlacement", value.unhostPlacement));
    if (value.unhostParent == null) relationship.removeProperty("unhostParent");
    else relationship.setProperty(TypedProperty.elementReference("unhostParent", value.unhostParent));
    if (value.unhostDepth == null) relationship.removeProperty("unhostDepth");
    else relationship.setProperty(TypedProperty.quantity("unhostDepth", QuantityKind.Length, value.unhostDepth, "mm"));
  }

  static function unhostInTransaction(cad:Document, openingId:ElementId):Void {
    final relation = relationship(cad, openingId);
    final coreRelationship = hostRelationshipForOpening(cad, openingId);
    if (coreRelationship == null) throw new BimError("opening is not hosted: " + openingId.value);
    final opening = cad.element(openingId) as? InstanceElement
      ?? throw new BimError("opening is not an instance: " + openingId.value);
    cad.removeRelationship(coreRelationship.id);
    opening.restorePlacementDerived(false);
    if (relation.unhostDepth == null) opening.removeOverride("depth");
    else opening.setOverride("depth", relation.unhostDepth);
    final hostedPlacement = opening.localPlacement;
    final hostedParent = opening.placementParent;
    cad.restoreElementPlacement(opening, relation.unhostPlacement, relation.unhostParent);
    cad.recordDocumentChange(new PlacementChange(cad, opening, hostedPlacement, hostedParent,
      relation.unhostPlacement, relation.unhostParent));
    rebuildWall(cad, relation.wallId);
  }

  static function applyHosting(cad:Document, opening:InstanceElement, next:HostRelationship):Void {
    final target = wallRole(cad, next.wallId);
    validateOpening(cad, opening, target, next, false);
    var coreRelationship = hostRelationshipForOpening(cad, opening.id);
    final before = coreRelationship == null ? null : toHostRelationship(cad, coreRelationship);
    final tx = cad.hasActiveTransaction() ? null : cad.beginTransaction();
    try {
      final source = new ElementReference(cad.id, opening.id);
      final parent = new ElementReference(cad.id, target.elementId);
      if (opening.property("bim.class") == null)
        opening.setProperty(TypedProperty.token("bim.class", BimSchema.Window, BimSchema.ElementClass));
      if (coreRelationship == null) coreRelationship = cad.createRelationship("bim.host", source, parent);
      else cad.setRelationshipEndpoints(coreRelationship, source, parent);
      storeHostRelationship(coreRelationship, next);
      opening.restorePlacementDerived(true);
      final oldPlacement = opening.localPlacement;
      final oldParent = opening.placementParent;
      final newPlacement = new Placement(new Plane(new Vector(next.along, 0, next.sill), Vector.X(), Vector.Z()));
      cad.restoreElementPlacement(opening, newPlacement, parent);
      cad.recordDocumentChange(new PlacementChange(cad, opening, oldPlacement, oldParent, newPlacement, parent));
      opening.setOverride("depth", target.thickness);
      if (before != null && before.wallId.value != next.wallId.value) rebuildWall(cad, before.wallId);
      rebuildWall(cad, next.wallId);
      if (tx != null) cad.recompute();
      if (tx != null) tx.commit();
    } catch (error:Exception) {
      if (tx != null) tx.cancel();
      synchronizeHostPlacementAuthority(cad);
      throw error;
    }
  }

  static function validateOpening(cad:Document, opening:InstanceElement, wall:WallRole, candidate:HostRelationship,
      checkDepth:Bool = true):Void {
    if (!Math.isFinite(candidate.along) || !Math.isFinite(candidate.sill))
      throw new BimError("host coordinates must be finite for opening " + opening.id.value);
    final definition = cad.definition(opening.definitionId);
    if (definition.output(candidate.outputName).purpose != "tool")
      throw new BimError("definition output is not a tool: " + candidate.outputName);
    final width = opening.resolved("width");
    final height = opening.resolved("height");
    final parent = opening.placementParent;
    final plane = opening.localPlacement.location.plane;
    final origin = plane.origin;
    if (checkDepth && (parent == null || parent.documentId.value != cad.id.value
      || parent.elementId.value != wall.elementId.value || !opening.placementDerived
      || Math.abs(origin.x - candidate.along) > 1e-7 || Math.abs(origin.y) > 1e-7
      || Math.abs(origin.z - candidate.sill) > 1e-7 || Math.abs(plane.xDirection.x - 1) > 1e-7
      || Math.abs(plane.xDirection.y) > 1e-7 || Math.abs(plane.xDirection.z) > 1e-7
      || Math.abs(plane.normal.x) > 1e-7 || Math.abs(plane.normal.y) > 1e-7
      || Math.abs(plane.normal.z - 1) > 1e-7))
      throw new BimError("opening " + opening.id.value + " placement does not match its host coordinates");
    if (checkDepth && Math.abs(opening.resolved("depth") - wall.thickness) > 1e-7)
      throw new BimError("opening " + opening.id.value + " depth does not match wall " + wall.elementId.value);
    if (candidate.along < 0 || candidate.sill < 0 || candidate.along + width > wall.length
      || candidate.sill + height > wall.height)
      throw new BimError("opening " + opening.id.value + " lies outside wall " + wall.elementId.value);
    for (other in openingsForWall(cad, wall.elementId)) {
      if (other.openingId.value == opening.id.value) continue;
      final otherInstance = cad.element(other.openingId) as? InstanceElement
        ?? throw new BimError("hosted opening is not an instance: " + other.openingId.value);
      if (candidate.along < other.along + otherInstance.resolved("width")
        && other.along < candidate.along + width
        && candidate.sill < other.sill + otherInstance.resolved("height")
        && other.sill < candidate.sill + height)
        throw new BimError("opening " + opening.id.value + " overlaps opening " + other.openingId.value);
    }
  }

  static function validateAllOpenings(cad:Document):Void {
    for (wall in allWallRoles(cad)) {
      cad.element(wall.elementId);
      wall.height;
    }
    for (rel in allRelationships(cad)) {
      final opening = cad.element(rel.openingId) as? InstanceElement
        ?? throw new BimError("hosted opening is not an instance: " + rel.openingId.value);
      validateOpening(cad, opening, wallRole(cad, rel.wallId), rel);
    }
  }

  public static function synchronizeHostPlacementAuthority(cad:Document):Void {
    final hosted = new Map<String, Bool>();
    for (rel in cad.allRelationships()) if (rel.typeName == "bim.host" && rel.source.documentId.value == cad.id.value) {
      hosted.set(rel.source.elementId.value, true);
      final value = toHostRelationship(cad, rel);
      final opening = cad.element(value.openingId);
      opening.restorePlacementDerived(true);
      final plane = opening.localPlacement.location.plane;
      final desired = new Placement(new Plane(new Vector(value.along, 0, value.sill), Vector.X(), Vector.Z()));
      if (opening.placementParent == null || opening.placementParent.documentId.value != cad.id.value
        || opening.placementParent.elementId.value != value.wallId.value
        || plane.origin.x != value.along || plane.origin.y != 0 || plane.origin.z != value.sill
        || plane.xDirection.x != 1 || plane.xDirection.y != 0 || plane.xDirection.z != 0
        || plane.normal.x != 0 || plane.normal.y != 0 || plane.normal.z != 1)
        cad.restoreElementPlacement(opening, desired, new ElementReference(cad.id, value.wallId));
    }
    for (element in cad.allElements()) {
      if (element.kind != "instance") continue;
      final classification = element.property("bim.class");
      final isBimOpening = classification != null
        && (classification.value == "window" || classification.value == "door");
      if (isBimOpening) element.restorePlacementDerived(hosted.exists(element.id.value));
    }
  }

  static function synchronizeLevelPlacements(cad:Document):Void {
    synchronizeHostPlacementAuthority(cad);
    for (wall in allWallRoles(cad)) if (wall.levelBody != null) {
      final element = cad.element(wall.elementId);
      final origin = element.localPlacement.location.plane.origin;
      final desired = wall.baseElevation();
      if (origin.z != desired) cad.restoreElementPlacement(element,
        new Placement(new Plane(new Vector(origin.x, origin.y, desired),
        element.localPlacement.location.plane.xDirection,
        element.localPlacement.location.plane.normal)),
        element.placementParent);
    }
  }

  static function rebuildWall(cad:Document, wallId:ElementId):Void {
    final role = wallRole(cad, wallId);
    final wall = cad.element(wallId);
    final layers = WallLayers.detach(cad, wall);
    var oldCut:Null<BooleanFeature> = null;
    final currentOutput = wall.output;
    if (currentOutput != null && currentOutput != role.uncutOutput)
      oldCut = currentOutput as? BooleanFeature
        ?? throw new BimError("Expected boolean cut feature on wall: " + wallId.value);
    if (oldCut != null) {
      final oldCollection = oldCut.second as? ToolCollectionFeature
        ?? throw new BimError("Expected tool collection on wall cut: " + wallId.value);
      cad.setFeatureActive(oldCut, false);
      cad.setFeatureActive(oldCollection, false);
      for (tool in oldCollection.tools) cad.setFeatureActive(tool, false);
    }
    final hosted = openingsForWall(cad, wallId);
    if (hosted.length == 0) {
      wall.setOutput(role.uncutOutput);
      WallLayers.restore(cad, wall, layers);
      return;
    }
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    for (rel in hosted) {
      final reference = new ElementReference(cad.id, rel.openingId);
      final tool = cad.add(new DefinitionOutputFeature(reference, rel.outputName));
      cad.trackFeatureCreation(tool);
      tools.push(tool);
      labels.push(rel.openingId.value);
    }
    final collection = cad.add(new ToolCollectionFeature(tools, labels));
    cad.trackFeatureCreation(collection);
    final cut = cad.add(new BooleanFeature(role.uncutOutput, collection, BooleanOperation.Cut));
    cad.trackFeatureCreation(cut);
    wall.setOutput(cut);
    WallLayers.restore(cad, wall, layers);
  }

  static function validateStoreyLevels(cad:Document, baseLevel:Null<ElementReference>,
      topLevel:Null<ElementReference>):Void {
    if (baseLevel != null) cad.resolveElement(baseLevel, ElementKind.Level);
    if (topLevel != null) cad.resolveElement(topLevel, ElementKind.Level);
    if (baseLevel != null && topLevel != null && cad.levelElevation(topLevel) <= cad.levelElevation(baseLevel))
      throw new BimError("Storey top Level must be above its base Level");
  }

  static function bimClass(element:Element):String {
    final property = element.property("bim.class");
    if (property == null || property.type != TypedProperty.TypeToken || property.tokenDomain != BimSchema.ElementClass)
      return "";
    return property.value.asString();
  }

  static function isContainable(classification:String):Bool
    return classification == BimSchema.Space || classification == BimSchema.Wall
      || classification == BimSchema.Column || classification == BimSchema.Beam
      || classification == BimSchema.Stair || classification == BimSchema.Roof
      || classification == BimSchema.Window || classification == BimSchema.Door
      || classification == BimSchema.Slab;

  static function ensureNoSpatialParent(cad:Document, childId:ElementId, relationshipType:String):Void {
    for (rel in cad.relationshipsForElement(childId)) if (rel.typeName == relationshipType
      && rel.target.documentId.value == cad.id.value && rel.target.elementId.value == childId.value)
      throw new BimError("BIM spatial object already has a " + relationshipType + " parent: " + childId.value);
  }

  static function removeContainmentFor(cad:Document, elementId:ElementId):Void {
    for (rel in cad.relationshipsForElement(elementId)) if (rel.typeName == BimSchema.Contains
      && rel.target.documentId.value == cad.id.value && rel.target.elementId.value == elementId.value)
      cad.removeRelationship(rel.id);
  }
}
