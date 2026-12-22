package bimkit;

import bimkit.IfcStepWriter.IfcBoxDimensions;
import bimkit.IfcStepWriter.IfcFillingPlacement;
import bimkit.IfcStepWriter.IfcPsetOwner;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentId;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Feature;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PersistentReference;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.Relationship;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.LevelBoxFeature;

/** IFC4 placement, opening/filling, dimension extraction, and box representation helpers for `Ifc4Document`. */
@:allow(bimkit)
class IfcPlacementBuilder {
  static inline var OpeningOverlap:Float = 1.0;

  static function prepareHostedPlacements(doc:Ifc4Document):Void {
    var relationships = doc.document.allRelationships();
    relationships.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    var hostedOpenings = new Map<String, Bool>();
    for (relationship in relationships) {
      if (relationship.typeName != BimSchema.Hosts) continue;
      var opening = doc.document.element(relationship.source.elementId);
      if (hostedOpenings.exists(opening.id.value)) throw new BimError("IFC opening has more than one host: "
        + opening.id.value);
      hostedOpenings.set(opening.id.value, true);
    }
    for (element in doc.document.allElements()) {
      var classification = doc.elementClass(element);
      if (classification == null || classification == BimSchema.Project
        || doc.elementEntityType(classification) == null || hostedOpenings.exists(element.id.value)) continue;
      doc.productPlacements.set(element.id.value,
        addLocalPlacement(doc, productPlacementPlane(doc, element, classification)));
    }
    for (relationship in relationships) {
      if (relationship.typeName != BimSchema.Hosts) continue;
      doc.validateLocalEndpoints(relationship);
      var opening = doc.document.element(relationship.source.elementId);
      var wall = doc.document.element(relationship.target.elementId);
      var openingClass = doc.elementClass(opening);
      if ((openingClass != BimSchema.Window && openingClass != BimSchema.Door) || doc.elementClass(wall)
        != BimSchema.Wall) throw new BimError("IFC host relationship must connect a Window or Door to a Wall: "
        + relationship.id.value);
      var wallPlacement = doc.productPlacements.get(wall.id.value);
      if (wallPlacement == null) throw new BimError("IFC host wall has no product placement: " + wall.id.value);
      var localOpening = new Plane(new Vector(lengthProperty(relationship, "along"), -OpeningOverlap,
        lengthProperty(relationship, "sill")),
        Vector.X(),
        Vector.Z());
      var openingPlacement = addLocalPlacementRelative(doc, wallPlacement, localOpening);
      doc.openingPlacements.set(relationship.id.value, openingPlacement);
      var localFilling = new Plane(new Vector(0, OpeningOverlap, 0), Vector.X(), Vector.Z());
      var fillingPlacement = addLocalPlacementRelative(doc, openingPlacement, localFilling);
      doc.fillingPlacements.set(opening.id.value, new IfcFillingPlacement(fillingPlacement));
    }
  }

  static function createOpeningRelations(doc:Ifc4Document, relationship:Relationship):Void {
    doc.validateLocalEndpoints(relationship);
    var openingKey = relationship.source.elementId.value;
    var wallKey = relationship.target.elementId.value;
    if (doc.classByElement.get(openingKey) != BimSchema.Window && doc.classByElement.get(openingKey)
      != BimSchema.Door) throw new BimError("IFC host source must be a Window or Door: " + relationship.id.value);
    if (doc.classByElement.get(wallKey)
      != BimSchema.Wall) throw new BimError("IFC host target must be a Wall: " + relationship.id.value);
    var instance:InstanceElement = cast doc.document.element(relationship.source.elementId);
    var wall = doc.document.element(relationship.target.elementId);
    var along = lengthProperty(relationship, "along");
    var sill = lengthProperty(relationship, "sill");
    var openingPlacement = doc.openingPlacements.get(relationship.id.value);
    if (openingPlacement == null) throw new BimError("IFC host opening placement is missing: " + relationship.id.value);
    var wallDimensions = elementDimensions(doc, wall, BimSchema.Wall);
    var openingDepth = wallDimensions == null ? instanceDimension(instance,
      "depth") + OpeningOverlap * 2 : wallDimensions.depth + OpeningOverlap * 2;
    var width = instanceDimension(instance, "width");
    var height = instanceDimension(instance, "height");
    var shape = addBoxRepresentation(doc, width, openingDepth, height);
    var openingGuid = doc.derivedGlobalId("opening:" + relationship.id.value);
    var openingEntity = doc.step.add("IFCOPENINGELEMENT",
      [
        IfcStepWriter.string(openingGuid),
        "#" + doc.ownerHistory,
        IfcStepWriter.string(instance.name + " Opening"),
        "$",
        "$",
        "#" + openingPlacement,
        "#" + shape,
        "$",
        ".OPENING."
      ]);
    doc.psetOwners.push(new IfcPsetOwner("opening:" + relationship.id.value,
      openingEntity,
      [
        TypedProperty.quantity("along", QuantityKind.Length, along, "mm"),
        TypedProperty.quantity("sill", QuantityKind.Length, sill, "mm"),
        TypedProperty.token("output", tokenProperty(relationship, "output"), BimSchema.HostOutput)
      ]));
    doc.step.add("IFCRELVOIDSELEMENT",
      [
        IfcStepWriter.string(doc.derivedGlobalId("relationship:voids:" + relationship.id.value)),
        "#" + doc.ownerHistory,
        "$",
        "$",
        "#" + doc.productIds.get(wallKey),
        "#" + openingEntity
      ]);
    doc.step.add("IFCRELFILLSELEMENT",
      [
        IfcStepWriter.string(doc.derivedGlobalId("relationship:fills:" + relationship.id.value)),
        "#" + doc.ownerHistory,
        "$",
        "$",
        "#" + openingEntity,
        "#" + doc.productIds.get(openingKey)
      ]);
  }

  static function elementDimensions(doc:Ifc4Document, element:Element, classification:String):Null<IfcBoxDimensions> {
    if (classification == BimSchema.Wall) {
      var property = element.property("bim.authoredFeature");
      if (property == null || property.type
        != TypedProperty.TypeFeatureReference) throw new BimError("IFC Wall is missing its authored feature reference: "
        + element.id.value);
      var reference:PersistentReference = cast property.value;
      if (reference.documentId != doc.document.id.value || reference.targetType != PersistentReference.FeatureTarget)
        throw new BimError("IFC Wall has an invalid authored feature reference: " + element.id.value);
      var featureId = (switch Int.parse(reference.targetId.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      var feature = featureId == null ? null : doc.document.featureById(featureId);
      return feature == null ? null : featureDimensions(doc, feature);
    }
    if (classification == BimSchema.Slab) return element.output == null ? null : featureDimensions(doc, element.output);
    if (classification == BimSchema.Window
      || classification == BimSchema.Door) return new IfcBoxDimensions(instanceDimension(element, "width"),
      instanceDimension(element, "depth"),
      instanceDimension(element, "height"));
    return null;
  }

  static function featureDimensions(doc:Ifc4Document, feature:Feature):Null<IfcBoxDimensions> {
    if ((feature is BlockFeature)) {
      var box:BlockFeature = cast feature;
      // An IFC box extrudes from the element's origin, so only a block that starts there is one.
      if (box.align.join(",") != [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN].join(",")) return null;
      return new IfcBoxDimensions(box.x.value, box.y.value, box.z.value);
    }
    if ((feature is LevelBoxFeature)) {
      var box:LevelBoxFeature = cast feature;
      return new IfcBoxDimensions(box.width.value, box.depth.value, box.height(doc.document));
    }
    return null;
  }

  static function instanceDimension(element:Element, name:String):Float {
    if (!(element is InstanceElement))
      throw new BimError("IFC " + name + " requires a typed BIM instance: " + element.id.value);
    var instance:InstanceElement = cast element;
    try {
      return instance.resolved(name);
    } catch (_:Exception) {
      throw new BimError("IFC opening type is missing its " + name + " input: " + element.name);
    }
  }

  static function lengthProperty(relationship:Relationship, name:String):Float {
    var property = relationship.property(name);
    if (property == null || property.type != QuantityKind.Length
      || property.unit != "mm") throw new BimError("IFC host relationship has an invalid "
      + name + " property: " + relationship.id.value);
    return cast property.value;
  }

  static function tokenProperty(relationship:Relationship, name:String):String {
    var property = relationship.property(name);
    if (property == null
      || property.type != TypedProperty.TypeToken) throw new BimError("IFC host relationship has an invalid "
      + name + " property: " + relationship.id.value);
    return cast property.value;
  }

  static function addLocalPlacement(doc:Ifc4Document, plane:Plane):Int {
    return doc.step.add("IFCLOCALPLACEMENT", ["$", "#" + addAxisPlacement(doc, plane)]);
  }

  static function addLocalPlacementRelative(doc:Ifc4Document, parent:Int, plane:Plane):Int {
    return doc.step.add("IFCLOCALPLACEMENT", ["#" + parent, "#" + addAxisPlacement(doc, plane)]);
  }

  static function productPlacementPlane(doc:Ifc4Document, element:Element, classification:String):Plane {
    var plane = doc.document.worldPlacement(element).location.plane;
    if (classification != BimSchema.Storey) return plane;
    var elevation = storeyElevation(doc, element);
    if (elevation == null) return plane;
    return new Plane(new Vector(plane.origin.x, plane.origin.y, elevation), plane.xDirection, plane.normal);
  }

  static function storeyElevation(doc:Ifc4Document, element:Element):Null<Float> {
    var property = element.property(BimSchema.BaseLevel);
    if (property == null) return null;
    if (property.type != TypedProperty.TypeElementReference)
      throw new BimError("IFC Storey base Level reference is invalid: " + element.id.value);
    var reference:PersistentReference = cast property.value;
    if (reference.targetType != PersistentReference.ElementTarget || reference.documentId != doc.document.id.value)
      throw new BimError("IFC Storey base Level reference belongs to another document: " + element.id.value);
    return doc.document.levelElevation(new ElementReference(new DocumentId(reference.documentId),
      new ElementId(reference.targetId)));
  }

  static function addAxisPlacement(doc:Ifc4Document, plane:Plane):Int {
    var point = doc.step.add("IFCCARTESIANPOINT",
      ["(" + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.x, "mm")) + ","
      + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.y, "mm")) + ","
      + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.z, "mm")) + ")"]);
    var axis = addDirection(doc, plane.normal);
    var reference = addDirection(doc, plane.xDirection);
    return doc.step.add("IFCAXIS2PLACEMENT3D", ["#" + point, "#" + axis, "#" + reference]);
  }

  static function addDirection(doc:Ifc4Document, vector:Vector):Int return doc.step.add("IFCDIRECTION",
    ["(" + IfcStepWriter.real(vector.x) + "," + IfcStepWriter.real(vector.y) + "," + IfcStepWriter.real(vector.z)
    + ")"]);

  static function addBoxRepresentation(doc:Ifc4Document, width:Float, depth:Float, height:Float):Int {
    if (!Math.isFinite(width) || !Math.isFinite(depth) || !Math.isFinite(height) || width <= 0
      || depth <= 0 || height <= 0) throw new BimError("IFC swept box dimensions must be finite and positive");
    var origin = doc.step.add("IFCCARTESIANPOINT", ["(0.,0.)"]);
    var profilePlacement = doc.step.add("IFCAXIS2PLACEMENT2D", ["#" + origin, "$"]);
    var profile = doc.step.add("IFCRECTANGLEPROFILEDEF",
      [
        ".AREA.",
        "$",
        "#" + profilePlacement,
        IfcStepWriter.real(IfcStepWriter.toMeters(width, "mm")),
        IfcStepWriter.real(IfcStepWriter.toMeters(depth, "mm"))
      ]);
    var up = doc.step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    var solid = doc.step.add("IFCEXTRUDEDAREASOLID",
      ["#" + profile, "$", "#" + up, IfcStepWriter.real(IfcStepWriter.toMeters(height, "mm"))]);
    var representation = doc.step.add("IFCSHAPEREPRESENTATION",
      [
        "#" + doc.representationContext,
        IfcStepWriter.string("Body"),
        IfcStepWriter.string("SweptSolid"),
        "(#" + solid + ")"
      ]);
    return doc.step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }
}
