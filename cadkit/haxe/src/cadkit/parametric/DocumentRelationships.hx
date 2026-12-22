package cadkit.parametric;

import cadkit.parametric.ElementId;
import cadkit.parametric.ElementReference;
import cadkit.parametric.ParametricError;
import cadkit.parametric.Relationship;
import cadkit.parametric.RelationshipChanges.RelationshipCreateChange;
import cadkit.parametric.RelationshipChanges.RelationshipEndpointsChange;
import cadkit.parametric.RelationshipChanges.RelationshipPropertyChange;
import cadkit.parametric.RelationshipChanges.RelationshipRemoveChange;
import cadkit.parametric.RelationshipId;

/** Relationship CRUD, endpoint updates, and relationship property helpers for `Document`. */
class DocumentRelationships {
  public static function createRelationship(doc:Document,
      typeName:String,
      source:ElementReference,
      target:ElementReference):Relationship {
    var result = installRelationship(doc, doc.newRelationshipId(), typeName, source, target);
    doc.recordDocumentChange(new RelationshipCreateChange(doc, result, doc.relationships.length - 1));
    return result;
  }

  public static function installRelationship(doc:Document,
      id:RelationshipId,
      typeName:String,
      source:ElementReference,
      target:ElementReference):Relationship {
    doc.ensureOpen();
    if (id == null) throw new ParametricError("relationship ID must not be null");
    validateRelationshipEndpoint(doc, source);
    validateRelationshipEndpoint(doc, target);
    if (doc.issuedRelationshipIds.exists(id.value))
      throw new ParametricError("duplicate or previously issued relationship ID: " + id.value);
    var result = new Relationship(doc, id, typeName, source, target);
    var nextRelationships = doc.relationships.copy();
    nextRelationships.push(result);
    doc.relationships = nextRelationships;
    var nextRelationshipsById = Document.copyStringMap(doc.relationshipsById);
    nextRelationshipsById.set(id.value, result);
    doc.relationshipsById = nextRelationshipsById;
    doc.issuedRelationshipIds.set(id.value, true);
    return result;
  }

  public static function relationshipsForElement(doc:Document, id:ElementId):Array<Relationship> {
    doc.ensureOpen();
    return [for (relationship in doc.relationships) if ((relationship.source.documentId.value == doc.id.value
      && relationship.source.elementId.value == id.value) || (relationship.target.documentId.value == doc.id.value
      && relationship.target.elementId.value == id.value)) relationship];
  }

  public static function removeRelationship(doc:Document, id:RelationshipId):Void {
    var target = doc.relationship(id);
    var index = doc.relationships.indexOf(target);
    restoreRelationshipRemoval(doc, target);
    doc.recordDocumentChange(new RelationshipRemoveChange(doc, target, index));
  }

  public static function restoreRelationshipInsertion(doc:Document, relationship:Relationship, index:Int):Void {
    if (relationship == null || relationship.document != doc
      || doc.relationshipsById.exists(relationship.id.value)) throw new ParametricError("cannot restore relationship");
    validateRelationshipEndpoint(doc, relationship.source);
    validateRelationshipEndpoint(doc, relationship.target);
    var insertion = index < 0 ? 0 : (index > doc.relationships.length ? doc.relationships.length : index);
    var nextRelationships = doc.relationships.copy();
    nextRelationships.insert(insertion, relationship);
    doc.relationships = nextRelationships;
    var nextRelationshipsById = Document.copyStringMap(doc.relationshipsById);
    nextRelationshipsById.set(relationship.id.value, relationship);
    doc.relationshipsById = nextRelationshipsById;
    for (property in relationship.properties()) DocumentElements.validatePropertyReferences(doc, property);
  }

  public static function restoreRelationshipRemoval(doc:Document, relationship:Relationship):Void {
    validateOwnedRelationship(doc, relationship);
    var nextRelationships = doc.relationships.copy();
    nextRelationships.remove(relationship);
    doc.relationships = nextRelationships;
    var nextRelationshipsById = Document.copyStringMap(doc.relationshipsById);
    nextRelationshipsById.remove(relationship.id.value);
    doc.relationshipsById = nextRelationshipsById;
  }

  public static function setRelationshipEndpoints(doc:Document,
      relationship:Relationship,
      source:ElementReference,
      target:ElementReference):Void {
    validateOwnedRelationship(doc, relationship);
    validateRelationshipEndpoint(doc, source);
    validateRelationshipEndpoint(doc, target);
    var beforeSource = relationship.source;
    var beforeTarget = relationship.target;
    if (sameElementReference(beforeSource, source) && sameElementReference(beforeTarget, target)) return;
    relationship.restoreEndpoints(source, target);
    doc.recordDocumentChange(new RelationshipEndpointsChange(doc,
      relationship, beforeSource, beforeTarget, source, target));
  }

  public static function restoreRelationshipEndpoints(doc:Document,
      relationship:Relationship,
      source:ElementReference,
      target:ElementReference):Void {
    validateOwnedRelationship(doc, relationship);
    validateRelationshipEndpoint(doc, source);
    validateRelationshipEndpoint(doc, target);
    relationship.restoreEndpoints(source, target);
  }

  static function sameElementReference(first:ElementReference,
      second:ElementReference):Bool return first != null && second != null
    && first.documentId.value == second.documentId.value && first.elementId.value == second.elementId.value;

  static function validateOwnedRelationship(doc:Document, relationship:Relationship):Void {
    if (relationship == null || relationship.document != doc || doc.relationshipsById.get(relationship.id.value)
      != relationship) throw new ParametricError("relationship belongs to another document or has been removed");
  }

  public static function validateRelationshipEndpoint(doc:Document, reference:ElementReference):Void {
    if (reference == null) throw new ParametricError("relationship endpoint must not be null");
    if (reference.documentId.value == doc.id.value && doc.elementsById.get(reference.elementId.value)
      == null) throw new ParametricError("relationship endpoint is unresolved: " + reference.elementId.value);
  }

  public static function setRelationshipProperty(doc:Document, target:Relationship, property:TypedProperty):Void {
    validateOwnedRelationship(doc, target);
    DocumentElements.validateProperty(property);
    DocumentElements.validatePropertyReferences(doc, property);
    var before = target.property(property.name);
    if (property.sameValue(before)) return;
    target.restoreProperty(property.name, property);
    doc.recordDocumentChange(new RelationshipPropertyChange(doc, target, property.name, before, property));
  }

  public static function removeRelationshipProperty(doc:Document, target:Relationship, name:String):Void {
    validateOwnedRelationship(doc, target);
    var before = target.property(name);
    if (before == null) return;
    target.restoreProperty(name, null);
    doc.recordDocumentChange(new RelationshipPropertyChange(doc, target, name, before, null));
  }

  public static function restoreRelationshipProperty(doc:Document,
      target:Relationship,
      name:String,
      value:Null<TypedProperty>):Void {
    validateOwnedRelationship(doc, target);
    if (value != null) {
      if (value.name != name) throw new ParametricError("property key and value name do not match");
      DocumentElements.validatePropertyReferences(doc, value);
    }
    target.restoreProperty(name, value);
  }
}
