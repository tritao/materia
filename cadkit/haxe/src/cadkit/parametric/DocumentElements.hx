package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.parametric.DatumChanges.LevelElevationChange;
import cadkit.parametric.DatumChanges.ReferencePlaneChange;
import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionChanges.DefinitionPropertyChange;
import cadkit.parametric.Element;
import cadkit.parametric.ElementChanges.ElementCreateChange;
import cadkit.parametric.ElementChanges.ElementNameChange;
import cadkit.parametric.ElementChanges.ElementOutputChange;
import cadkit.parametric.ElementChanges.ElementPropertyChange;
import cadkit.parametric.ElementChanges.ElementRemoveChange;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementKind;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Feature;
import cadkit.parametric.LevelElement;
import cadkit.parametric.ParametricError;
import cadkit.parametric.Placement;
import cadkit.parametric.PlacementChange;
import cadkit.parametric.ReferencePlaneElement;

/** Element, datum, placement hierarchy, property, and reference validation helpers for `Document`. */
class DocumentElements {
  public static function createElement(doc:Document, name:String, output:Feature):Element {
    var identity = new ElementId(doc.issue("element", doc.issuedElementIds));
    var result = installElement(doc, name, output, identity);
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function createObject(doc:Document, name:String):Element {
    var result = installObject(doc, name, doc.newElementId());
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function installObject(doc:Document, name:String, id:ElementId):Element {
    doc.ensureOpen();
    var result = new Element(doc, id, name, ElementKind.Object);
    installRecord(doc, result);
    return result;
  }

  public static function installElement(doc:Document, name:String, output:Feature, id:ElementId):Element {
    doc.ensureOpen();
    validateElementName(name);
    validateElementOutput(doc, output);
    if (doc.issuedElementIds.exists(id.value)) throw new ParametricError("duplicate or previously issued element ID: "
      + id.value);
    var result = new Element(doc, id, name, "geometry", output);
    var nextElements = doc.elements.copy();
    nextElements.push(result);
    doc.elements = nextElements;
    var nextElementsById = Document.copyStringMap(doc.elementsById);
    nextElementsById.set(id.value, result);
    doc.elementsById = nextElementsById;
    doc.issuedElementIds.set(id.value, true);
    return result;
  }

  public static function createLevel(doc:Document,
      name:String,
      elevation:Float,
      offset:Float = 0,
      ?relativeTo:ElementReference):LevelElement {
    if (relativeTo != null) resolveElement(doc, relativeTo, "level");
    var id = doc.newElementId();
    var result = new LevelElement(doc, id, name, elevation, offset, relativeTo);
    installRecord(doc, result);
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function createReferencePlane(doc:Document, name:String, plane:Plane):ReferencePlaneElement {
    var id = doc.newElementId();
    var result = new ReferencePlaneElement(doc, id, name, plane);
    installRecord(doc, result);
    doc.recordDocumentChange(new ElementCreateChange(doc, result, doc.elements.length - 1));
    return result;
  }

  public static function installLevel(doc:Document,
      name:String,
      id:ElementId,
      elevation:Float,
      offset:Float = 0,
      ?relativeTo:ElementReference):LevelElement {
    if (relativeTo != null) resolveElement(doc, relativeTo, "level");
    var result = new LevelElement(doc, id, name, elevation, offset, relativeTo);
    installRecord(doc, result);
    return result;
  }

  public static function installReferencePlane(doc:Document,
      name:String,
      id:ElementId,
      plane:Plane):ReferencePlaneElement {
    var result = new ReferencePlaneElement(doc, id, name, plane);
    installRecord(doc, result);
    return result;
  }

  public static function installRecord(doc:Document, result:Element):Void {
    validateElementName(result.name);
    if (doc.issuedElementIds.exists(result.id.value))
      throw new ParametricError("duplicate or previously issued element ID: " + result.id.value);
    var nextElements = doc.elements.copy();
    nextElements.push(result);
    doc.elements = nextElements;
    var nextElementsById = Document.copyStringMap(doc.elementsById);
    nextElementsById.set(result.id.value, result);
    doc.elementsById = nextElementsById;
    doc.issuedElementIds.set(result.id.value, true);
  }

  public static function setLevelElevation(doc:Document, level:LevelElement, value:Float):Void {
    validateOwnedElement(doc, level);
    if (!Math.isFinite(value)) throw new ParametricError("level elevation must be finite");
    var old = level.elevation;
    if (old == value) return;
    level.restoreElevation(value);
    doc.recordDocumentChange(new LevelElevationChange(level, old, value));
  }

  public static function setReferencePlane(doc:Document, datum:ReferencePlaneElement, value:Plane):Void {
    validateOwnedElement(doc, datum);
    var old = datum.plane;
    datum.restorePlane(value);
    doc.recordDocumentChange(new ReferencePlaneChange(datum, old, value));
  }

  public static function worldPlacement(doc:Document, element:Element):Placement {
    validateOwnedElement(doc, element);
    return resolvePlacement(doc, element, new Map<String, Bool>());
  }

  static function resolvePlacement(doc:Document, element:Element, visiting:Map<String, Bool>):Placement {
    if (visiting.exists(element.id.value)) throw new ParametricError("placement parent cycle: " + element.id.value);
    visiting.set(element.id.value, true);
    var result = element.localPlacement;
    if (element.placementParent != null) {
      var parent = resolveElement(doc, element.placementParent);
      if (!isPlaceable(parent)) throw new ParametricError("incompatible placement parent kind: " + parent.kind);
      result = resolvePlacement(doc, parent, visiting).compose(result);
    }
    visiting.remove(element.id.value);
    return result;
  }

  public static function setElementPlacement(doc:Document, element:Element, value:Placement):Void {
    validateOwnedElement(doc, element);
    if (element.placementDerived) throw new ParametricError("element placement is derived: " + element.id.value);
    if (!isPlaceable(element)) throw new ParametricError("element kind does not support placement: " + element.kind);
    var old = element.localPlacement;
    if (old == value) return;
    restoreElementPlacement(doc, element, value, element.placementParent);
    doc.recordDocumentChange(new PlacementChange(doc,
      element,
      old,
      element.placementParent,
      value,
      element.placementParent));
  }

  public static function reparentElement(doc:Document,
      element:Element,
      parent:Null<ElementReference>,
      preserveWorld:Bool):Void {
    validateOwnedElement(doc, element);
    if (element.placementDerived) throw new ParametricError("element placement is derived: " + element.id.value);
    if (!isPlaceable(element)) throw new ParametricError("element kind does not support placement parents: "
      + element.kind);
    validatePlacementParent(doc, element, parent);
    var oldParent = element.placementParent;
    var oldLocal = element.localPlacement;
    var world = worldPlacement(doc, element);
    var next = oldLocal;
    if (preserveWorld) {
      var parentWorld = parent == null ? Placement.identity() : worldPlacement(doc, resolveElement(doc, parent));
      next = parentWorld.inverse().compose(world);
    }
    restoreElementPlacement(doc, element, next, parent);
    doc.recordDocumentChange(new PlacementChange(doc, element, oldLocal, oldParent, next, parent));
  }

  static function isPlaceable(element:Element):Bool return element.kind == ElementKind.Geometry
    || element.kind == ElementKind.Instance || element.kind == ElementKind.Object;

  static function validatePlacementParent(doc:Document, element:Element, parent:Null<ElementReference>):Void {
    var cursor = parent;
    var seen = new Map<String, Bool>();
    while (cursor != null) {
      var candidate = resolveElement(doc, cursor);
      if (!isPlaceable(candidate)) throw new ParametricError("incompatible placement parent kind: " + candidate.kind);
      if (candidate == element) throw new ParametricError("placement parent cycle: " + element.id.value);
      if (seen.exists(candidate.id.value)) throw new ParametricError("placement parent cycle: " + candidate.id.value);
      seen.set(candidate.id.value, true);
      cursor = candidate.placementParent;
    }
  }

  public static function restoreElementPlacement(doc:Document,
      element:Element,
      value:Placement,
      parent:Null<ElementReference>):Void {
    element.restorePlacement(value, parent);
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(element.id.value));
  }

  public static function duplicateElement(doc:Document, source:Element, ?name:String):Element {
    validateOwnedElement(doc, source);
    if (source.kind == ElementKind.Object) {
      var result = createObject(doc, name == null ? source.name + " copy" : name);
      result.restorePlacement(source.localPlacement, null);
      for (property in source.properties()) result.restoreProperty(property.name, property);
      return result;
    }
    if (source.output == null) throw new ParametricError("datum duplication requires its typed API");
    return createElement(doc, name == null ? source.name + " copy" : name, cast source.output);
  }

  public static function removeElement(doc:Document, id:ElementId):Void {
    var target = doc.element(id);
    var index = doc.elements.indexOf(target);
    restoreElementRemoval(doc, target);
    doc.recordDocumentChange(new ElementRemoveChange(doc, target, index));
  }

  public static function renameElement(doc:Document, target:Element, name:String):Void {
    validateOwnedElement(doc, target);
    validateElementName(name);
    if (target.name == name) return;
    var previous = target.name;
    target.restoreName(name);
    doc.recordDocumentChange(new ElementNameChange(target, previous, name));
  }

  public static function setElementOutput(doc:Document, target:Element, output:Feature):Void {
    validateOwnedElement(doc, target);
    validateElementOutput(doc, output);
    var previous = target.output;
    if (previous == null) throw new ParametricError("element has no feature output: " + target.id.value);
    if (previous == output) return;
    target.restoreOutput(output);
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ElementNode(target.id.value));
    doc.recordDocumentChange(new ElementOutputChange(target, previous, output));
  }

  public static function resolveElement(doc:Document, reference:ElementReference, ?expectedKind:String):Element {
    var state = reference.state(doc, expectedKind);
    if (state
      != "resolved") throw new ParametricError("element reference is " + state + ": " + reference.elementId.value);
    return doc.element(reference.elementId);
  }

  public static function levelElevation(doc:Document, reference:ElementReference):Float {
    return resolveLevel(doc, reference, new Map<String, Bool>());
  }

  static function resolveLevel(doc:Document, reference:ElementReference, visiting:Map<String, Bool>):Float {
    var level:LevelElement = cast resolveElement(doc, reference, "level");
    if (visiting.exists(level.id.value)) throw new ParametricError("level reference cycle: " + level.id.value);
    visiting.set(level.id.value, true);
    var value = level.elevation + level.offset;
    if (level.relativeTo != null) value += resolveLevel(doc, level.relativeTo, visiting);
    visiting.remove(level.id.value);
    return value;
  }

  public static function restoreElementInsertion(doc:Document, element:Element, index:Int):Void {
    if (element.document != doc
      || doc.elementsById.exists(element.id.value)) throw new ParametricError("cannot restore element: "
      + element.id.value);
    var insertion = index < 0 ? 0 : (index > doc.elements.length ? doc.elements.length : index);
    var nextElements = doc.elements.copy();
    nextElements.insert(insertion, element);
    doc.elements = nextElements;
    var nextElementsById = Document.copyStringMap(doc.elementsById);
    nextElementsById.set(element.id.value, element);
    doc.elementsById = nextElementsById;
    doc.datumChanged(element);
  }

  public static function restoreElementRemoval(doc:Document, element:Element):Void {
    validateOwnedElement(doc, element);
    validateNoElementPropertyReferences(doc, element);
    doc.datumChanged(element);
    element.clearPlacedShape();
    var nextElements = doc.elements.copy();
    nextElements.remove(element);
    doc.elements = nextElements;
    var nextElementsById = Document.copyStringMap(doc.elementsById);
    nextElementsById.remove(element.id.value);
    doc.elementsById = nextElementsById;
  }

  public static function setElementProperty(doc:Document, target:Element, property:TypedProperty):Void {
    validateOwnedElement(doc, target);
    validateProperty(property);
    validatePropertyReferences(doc, property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    doc.recordDocumentChange(new ElementPropertyChange(doc, target, property.name, before, property));
  }

  public static function removeElementProperty(doc:Document, target:Element, name:String):Void {
    validateOwnedElement(doc, target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    doc.recordDocumentChange(new ElementPropertyChange(doc, target, name, before, null));
  }

  public static function restoreElementProperty(doc:Document,
      target:Element,
      name:String,
      value:Null<TypedProperty>):Void {
    validateOwnedElement(doc, target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      validatePropertyReferences(doc, value);
    }
    target.restoreProperty(name, value);
  }

  public static function setDefinitionProperty(doc:Document, target:Definition, property:TypedProperty):Void {
    validateOwnedDefinition(doc, target);
    validateProperty(property);
    validatePropertyReferences(doc, property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    doc.recordDocumentChange(new DefinitionPropertyChange(doc, target, property.name, before, property));
  }

  public static function removeDefinitionProperty(doc:Document, target:Definition, name:String):Void {
    validateOwnedDefinition(doc, target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    doc.recordDocumentChange(new DefinitionPropertyChange(doc, target, name, before, null));
  }

  public static function restoreDefinitionProperty(doc:Document,
      target:Definition,
      name:String,
      value:Null<TypedProperty>):Void {
    validateOwnedDefinition(doc, target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      validatePropertyReferences(doc, value);
    }
    target.restoreProperty(name, value);
  }

  public static function validateProperty(property:TypedProperty):Void {
    if (property == null) throw new ParametricError("property must not be null");
    if (property.name == null
      || property.name.trim() == "") throw new ParametricError("property name must not be empty");
  }

  public static function validateOwnedDefinition(doc:Document, definition:Definition):Void {
    if (definition == null || definition.document != doc || doc.definitionsById.get(definition.id.value)
      != definition) throw new ParametricError("definition belongs to another document or has been removed");
  }

  public static function validatePropertyReferences(doc:Document, property:TypedProperty):Void {
    if (!(property.value is PersistentReference)) return;
    var reference:PersistentReference = cast property.value;
    if (reference.documentId != doc.id.value) return;
    switch reference.targetType {
      case PersistentReference.ElementTarget:
        if (doc.elementsById.get(reference.targetId)
          == null) throw new ParametricError("property references a missing element: " + reference.targetId);
      case PersistentReference.DefinitionTarget:
        if (doc.definitionsById.get(reference.targetId)
          == null) throw new ParametricError("property references a missing definition: " + reference.targetId);
      case PersistentReference.FeatureTarget:
        var featureId = (switch Int.parse(reference.targetId.trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (featureId == null || doc.byId.get(featureId)
          == null) throw new ParametricError("property references a missing feature: " + reference.targetId);
      default:
        throw new ParametricError("unsupported property reference target: " + reference.targetType);
    }
  }

  public static function validatePersistentReferences(doc:Document):Void {
    for (element in doc.elements) for (property in element.properties()) {
      validateProperty(property);
      validatePropertyReferences(doc, property);
    }
    for (definition in doc.definitions) for (property in definition.properties()) {
      validateProperty(property);
      validatePropertyReferences(doc, property);
    }
    for (relationship in doc.relationships) {
      DocumentRelationships.validateRelationshipEndpoint(doc, relationship.source);
      DocumentRelationships.validateRelationshipEndpoint(doc, relationship.target);
      for (property in relationship.properties()) {
        validateProperty(property);
        validatePropertyReferences(doc, property);
      }
    }
  }

  static function validateNoElementPropertyReferences(doc:Document, target:Element):Void {
    for (element in doc.elements) {
      if (element == target) continue;
      if (element.placementParent != null
        && element.placementParent.documentId.value == doc.id.value
        && element.placementParent.elementId.value == target.id.value)
        throw new ParametricError("element is still referenced as a placement parent: " + target.id.value);
      for (property in element.properties()) if (propertyReferencesElement(doc, property,
        target.id.value)) throw new ParametricError("element is still referenced by property "
        + property.name + ": " + target.id.value);
      if (element.kind == ElementKind.Level) {
        var level:LevelElement = cast element;
        if (level.relativeTo != null
          && level.relativeTo.documentId.value == doc.id.value && level.relativeTo.elementId.value
          == target.id.value) throw new ParametricError("element is still referenced by a level: " + target.id.value);
      }
    }
    for (definition in doc.definitions) for (property in definition.properties()) if (propertyReferencesElement(doc,
      property,
      target.id.value)) throw new ParametricError("element is still referenced by definition property "
      + property.name + ": " + target.id.value);
    for (relationship in doc.relationships) {
      if (relationship.source.documentId.value == doc.id.value
        && relationship.source.elementId.value == target.id.value)
        throw new ParametricError("element is still the source of relationship " + relationship.id.value);
      if (relationship.target.documentId.value == doc.id.value
        && relationship.target.elementId.value == target.id.value)
        throw new ParametricError("element is still the target of relationship " + relationship.id.value);
      for (property in relationship.properties()) if (propertyReferencesElement(doc, property,
        target.id.value)) throw new ParametricError("element is still referenced by relationship property "
        + property.name + ": " + target.id.value);
    }
    for (feature in doc.features) if (feature.active) for (reference in feature.elementReferences())
      if (reference.documentId.value == doc.id.value && reference.elementId.value
      == target.id.value) throw new ParametricError("element is still referenced by feature "
      + feature.id.toInt() + ": " + target.id.value);
  }

  static function propertyReferencesElement(doc:Document, property:TypedProperty, elementId:String):Bool {
    if (!(property.value is PersistentReference)) return false;
    var reference:PersistentReference = cast property.value;
    return reference.documentId == doc.id.value
      && reference.targetType == PersistentReference.ElementTarget && reference.targetId == elementId;
  }

  public static function validateOwnedElement(doc:Document, element:Element):Void {
    if (element == null || element.document != doc || doc.elementsById.get(element.id.value)
      != element) throw new ParametricError("element belongs to another document or has been removed");
  }

  static function validateElementName(name:String):Void {
    if (name == null || name.trim() == "") throw new ParametricError("element name must not be empty");
  }

  static function validateElementOutput(doc:Document, output:Feature):Void {
    if (output == null || output.document != doc || doc.featureById(output.id.toInt())
      != output) throw new ParametricError("element output belongs to another document");
  }
}
