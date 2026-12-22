package bimkit;

import cadkit.parametric.DocumentCodec;
import cadkit.parametric.PersistentReference;
import cadkit.parametric.Placement;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.UnitConversion;
import std.json.Json;

/** IFC4 property set grouping and nominal value serialization for `Ifc4Document`. */
@:allow(bimkit)
class IfcPropertyWriter {
  static function createPropertySetEntities(doc:Ifc4Document,
      ownerKey:String,
      properties:Array<TypedProperty>,
      relateByProperties:Bool,
      ?ownerEntityId:Int):Array<Int> {
    var result:Array<Int> = [];
    var groups = groupProperties(properties);
    for (propertySetName in IfcStepWriter.sortedKeys(groups)) {
      var values = groups.get(propertySetName);
      if (values == null) continue;
      var propertyIds:Array<Int> = [];
      var usedNames = new Map<String, Bool>();
      for (property in values) {
        var propertyName = propertyOutputName(property);
        if (usedNames.exists(propertyName)) propertyName = property.name.replace(".", "_");
        usedNames.set(propertyName, true);
        var nominal = propertyNominalValue(property);
        if (nominal == null) continue;
        propertyIds.push(doc.step.add("IFCPROPERTYSINGLEVALUE",
          [IfcStepWriter.string(propertyName), "$", nominal, "$"]));
      }
      if (propertyIds.length == 0) continue;
      var pset = doc.step.add("IFCPROPERTYSET",
        [
          IfcStepWriter.string(doc.derivedGlobalId("pset:" + ownerKey + ":" + propertySetName)),
          "#" + doc.ownerHistory,
          IfcStepWriter.string(propertySetName),
          "$",
          IfcStepWriter.idSet(propertyIds)
        ]);
      result.push(pset);
      if (relateByProperties) {
        if (ownerEntityId == null) throw new BimError("IFC occurrence property set has no owning entity");
        doc.step.add("IFCRELDEFINESBYPROPERTIES",
          [
            IfcStepWriter.string(doc.derivedGlobalId("relationship:pset:" + ownerKey + ":" + propertySetName)),
            "#" + doc.ownerHistory,
            "$",
            "$",
            "(#" + ownerEntityId + ")",
            "#" + pset
          ]);
      }
    }
    return result;
  }

  static function groupProperties(properties:Array<TypedProperty>):Map<String, Array<TypedProperty>> {
    var result = new Map<String, Array<TypedProperty>>();
    for (property in properties) {
      if (isInternalProperty(property.name)) continue;
      var propertySetName = propertySetFor(property);
      var values = result.get(propertySetName);
      if (values == null) {
        values = [];
        result.set(propertySetName, values);
      }
      values.push(property);
    }
    for (values in result) values.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    return result;
  }

  static function propertySetFor(property:TypedProperty):String {
    var meta = property.metadata == null ? null : DocumentCodec.toJsonValue(property.metadata).asObject();
    var name = meta == null ? null : meta.string("propertySet");
    if (name != null && name.trim() != "") return name;
    if (property.name.startsWith("ifc.Pset_")) {
      var separator = property.name.indexOf(".", 4);
      if (separator >= 0) return property.name.substring(4, separator);
    }
    return "CadKitProperties";
  }

  static function propertyOutputName(property:TypedProperty):String {
    var setName = propertySetFor(property);
    var meta = property.metadata == null ? null : DocumentCodec.toJsonValue(property.metadata).asObject();
    var metadataSet = meta == null ? null : meta.string("propertySet");
    if (metadataSet == setName) return IfcStepWriter.afterLastDot(property.name);
    if (property.name.startsWith("ifc." + setName + ".")) return IfcStepWriter.afterLastDot(property.name);
    return property.name;
  }

  static function propertyNominalValue(property:TypedProperty):Null<String> {
    var value:Dynamic = property.value;
    var meta = property.metadata == null ? null : DocumentCodec.toJsonValue(property.metadata).asObject();
    var sourceType = meta == null ? null : meta.string("sourceType");
    if (value != null && !(value is Bool) && !(value is Int) && !(value is Float) && !(value is String)
      && !(value is Array) && !(value is PersistentReference) && !(value is Placement)) {
      var valueObj = DocumentCodec.toJsonValue(value).asObject();
      if (valueObj != null && valueObj.has("wrappedValue")) {
        var wrapped = valueObj.field("wrappedValue");
        value = wrapped == null ? null : DocumentCodec.fromJson(wrapped);
      }
    }
    if (sourceType != null
      && std.regex.Regex.compile("^Ifc[A-Za-z0-9]+$").unwrap().isMatch(sourceType)) return sourceType.toUpperCase()
      + "(" + rawStepValue(value) + ")";
    return switch property.type {
      case TypedProperty.TypeBoolean:
        "IFCBOOLEAN(" + (value == true ? ".T." : ".F.") + ")";
      case TypedProperty.TypeInteger:
        "IFCINTEGER(" + '$value' + ")";
      case TypedProperty.TypeText:
        "IFCTEXT(" + IfcStepWriter.string('$value') + ")";
      case TypedProperty.TypeToken:
        "IFCLABEL(" + IfcStepWriter.string('$value') + ")";
      case QuantityKind.Scalar:
        "IFCREAL(" + IfcStepWriter.real(cast value) + ")";
      case QuantityKind.Length:
        "IFCLENGTHMEASURE(" + IfcStepWriter.real(IfcStepWriter.toMeters(cast value, property.unit)) + ")";
      case QuantityKind.Angle:
        var unit = property.unit;
        if (unit == null) throw new BimError("IFC angle value is missing its unit");
        "IFCPLANEANGLEMEASURE("
          + IfcStepWriter.real(UnitConversion.toCanonical(cast value, QuantityKind.Angle, unit)) + ")";
      case QuantityKind.Area:
        "IFCAREAMEASURE(" + IfcStepWriter.real(IfcStepWriter.toSquareMeters(cast value, property.unit)) + ")";
      case QuantityKind.Volume:
        "IFCVOLUMEMEASURE(" + IfcStepWriter.real(IfcStepWriter.toCubicMeters(cast value, property.unit)) + ")";
      case TypedProperty.TypeElementReference,
        TypedProperty.TypeDefinitionReference, TypedProperty.TypeFeatureReference:
        var reference:PersistentReference = cast value;
        "IFCIDENTIFIER("
          + IfcStepWriter.string(reference.targetType + ":" + reference.documentId + ":" + reference.targetId) + ")";
      case TypedProperty.TypePlacement:
        null;
      default:
        "IFCTEXT(" + IfcStepWriter.string(jsonString(value)) + ")";
    };
  }

  static function rawStepValue(value:Dynamic):String {
    if (value == null) return "$";
    if ((value is Bool)) return value == true ? ".T." : ".F.";
    if ((value is Int) || (value is Float)) return IfcStepWriter.real(cast value);
    if ((value is String)) return IfcStepWriter.string(cast value);
    return IfcStepWriter.string(jsonString(value));
  }

  static function jsonString(value:Dynamic):String return Json.print(DocumentCodec.toJsonValue(value));

  static function isInternalProperty(name:String):Bool {
    return name == "bim.class"
      || name == "bim.authoredFeature" || name == "bim.element-class" || name == "bim.definition-class"
      || name == BimSchema.GlobalId || name == BimSchema.BaseLevel || name == BimSchema.TopLevel;
  }
}
