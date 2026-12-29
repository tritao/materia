import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionEvaluator;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Element;
import materia.cad.parametric.ElementKind;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.PersistentReference;
import materia.cad.parametric.Placement;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import materia.cad.parametric.features.BlockFeature;

private class TypedPropertyBoxEvaluator implements DefinitionEvaluator {
  public function new() {}

  public function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    if (output != "body") throw "unexpected test definition output";
    final size = instance.resolved("size");
    return Shape.box(size, size, size);
  }
}

class TypedPropertySmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function property(element:Element, name:String):TypedProperty {
    final result = element.property(name);
    if (result == null) throw "missing test property: " + name;
    return result;
  }

  static function definitionProperty(definition:Definition, name:String):TypedProperty {
    final result = definition.property(name);
    if (result == null) throw "missing test definition property: " + name;
    return result;
  }

  public static function run():Void {
    DefinitionEvaluatorRegistry.register("cadkit.test.typed-property", TypedPropertyBoxEvaluator());
    final document = Document();
    final target = document.createObject("Target");
    final source = document.createObject("Source");
    check(target.kind == ElementKind.Object && target.output == null,
      "generic persistent objects have no geometry output");
    source.setPlacement(Placement(Plane(Vector(10, 20, 30), Vector.X(), Vector.Z())));
    final placed = document.worldPlacement(source).location.plane.origin;
    check(placed.x == 10 && placed.y == 20 && placed.z == 30, "generic persistent objects support placement");

    final feature = document.add(BlockFeature.corner(2, 3, 4));
    final definition = document.createDefinition("Typed property type",
      "cadkit.test.typed-property",
      [DefinitionInput("size", ParameterKind.Length, "mm", 10)],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    definition.setProperty(TypedProperty.text("bim.class", "window-type"));
    definition.setProperty(TypedProperty.token("bim.fireRating", "EI60", "bim.fire-rating"));

    source.setProperty(TypedProperty.boolean("bim.loadBearing", true));
    source.setProperty(TypedProperty.integer("ifc.sequence", 17));
    source.setProperty(TypedProperty.text("label", "South opening"));
    source.setProperty(TypedProperty.token("bim.class", "window", "bim.element-class"));
    source.setProperty(TypedProperty.quantity("bim.width", QuantityKind.Length, 1800, "mm"));
    source.setProperty(TypedProperty.quantity("bim.area", QuantityKind.Area, 1.62, "m2"));
    source.setProperty(TypedProperty.quantity("bim.orientation", QuantityKind.Angle, 90, "deg"));
    source.setProperty(TypedProperty.quantity("bim.volume", QuantityKind.Volume, 0.03, "m3"));
    source.setProperty(TypedProperty.quantity("bim.factor", QuantityKind.Scalar, 0.75, "1"));
    source.setProperty(TypedProperty.elementReference("domain.target", ElementReference(document.id, target.id)));
    source.setProperty(TypedProperty.definitionReference("domain.type",
      PersistentReference.definition(document, definition.id)));
    source.setProperty(TypedProperty.featureReference("domain.authored",
      PersistentReference.feature(document, feature.id)));
    source.setProperty(TypedProperty.placement("domain.placement", source.localPlacement));
    source.setProperty(TypedProperty("ifc.Pset_Custom.UnknownMeasure",
      "ifc.positive-length",
      {wrappedValue: 4.5},
      null,
      null,
      {propertySet: "Pset_Custom", sourceType: "IfcPositiveLengthMeasure"}));

    final transaction = document.beginTransaction();
    source.setProperty(TypedProperty.integer("ifc.sequence", 18));
    transaction.commit();
    check(property(source, "ifc.sequence").value == 18, "property update commits");
    check(document.undo() && property(source, "ifc.sequence").value == 17, "property update undo");
    check(document.redo() && property(source, "ifc.sequence").value == 18, "property update redo");

    var failed = false;
    try document.removeElement(target.id) catch (_:Exception) failed = true;
    check(failed, "element deletion rejects unresolved property references");

    final instance = document.createInstance("Window instance", definition);
    final unique = instance.makeUnique();
    check(definitionProperty(unique, "bim.class").value == "window-type", "makeUnique copies definition properties");

    final text = DocumentCodec.encode(document);
    final clone = DocumentCodec.decode(text, true, false);
    final clonedSource = clone.element(source.id);
    final clonedRef = cast(property(clonedSource, "domain.target").value, PersistentReference);
    check(clone.id.value != document.id.value
      && clonedRef.documentId == clone.id.value && clonedRef.targetId == target.id.value,
      "cloning remaps same-document property references");
    final clonedTypeRef = cast(property(clonedSource, "domain.type").value, PersistentReference);
    final clonedFeatureRef = cast(property(clonedSource, "domain.authored").value, PersistentReference);
    check(clonedTypeRef.documentId == clone.id.value && clonedTypeRef.targetId == definition.id.value
      && clonedFeatureRef.documentId == clone.id.value && clonedFeatureRef.targetId == '${feature.id.toInt()}',
      "definition and feature references clone with their document");
    final opaque = property(clonedSource, "ifc.Pset_Custom.UnknownMeasure");
    final opaqueMeta = DocumentCodec.toJsonValue(opaque.metadata).asObject();
    final opaqueVal = DocumentCodec.toJsonValue(opaque.value).asObject();
    check(opaque.type == "ifc.positive-length" && opaqueMeta != null
      && opaqueMeta.string("sourceType") == "IfcPositiveLengthMeasure" && opaqueVal != null
      && opaqueVal.number("wrappedValue") == 4.5,
      "unknown property schemas round-trip with type metadata");
    final clonedDefinitionProperty = clone.definition(unique.id).property("bim.class");
    check(clonedDefinitionProperty != null, "definition properties round-trip");
    clone.close();

    final reopened = DocumentCodec.decode(text, false, false);
    check(property(reopened.element(source.id), "bim.width").unit == "mm", "quantity unit round-trips");
    reopened.close();
    document.close();
  }
}
