package bimkit;

import bimkit.IfcStepWriter.IfcFillingPlacement;
import bimkit.IfcStepWriter.IfcPsetOwner;
import cadkit.parametric.Definition;
import cadkit.parametric.Document;
import cadkit.parametric.Element;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import cadkit.parametric.Relationship;
import cadkit.parametric.TypedProperty;

/** IFC4 STEP document orchestrator invoked by `IfcExporter`. */
@:allow(bimkit)
class Ifc4Document {
  final document:Document;
  final step:IfcStepWriter;
  final productIds:Map<String, Int>;
  final typeIds:Map<String, Int>;
  final classByElement:Map<String, String>;
  final psetOwners:Array<IfcPsetOwner>;
  final openingPlacements:Map<String, Int>;
  final fillingPlacements:Map<String, IfcFillingPlacement>;
  final productPlacements:Map<String, Int>;
  final usedGuids:Map<String, Bool>;
  var ownerHistory:Int;
  var representationContext:Int;
  var projectUnits:Int = 0;

  function new(document:Document) {
    if (document == null) throw new BimError("IFC export needs a CadKit document");
    this.document = document;
    step = new IfcStepWriter();
    productIds = new Map();
    typeIds = new Map();
    classByElement = new Map();
    psetOwners = [];
    openingPlacements = new Map();
    fillingPlacements = new Map();
    productPlacements = new Map();
    usedGuids = new Map();
    ownerHistory = 0;
    representationContext = 0;
  }

  function encode(timestamp:Null<String>):String {
    var fileDate = timestamp == null ? "1970-01-01T00:00:00" : timestamp;
    var ownerHistoryTimestamp = IfcStepWriter.timestampToUnix(fileDate);
    var projects:Array<Element> = [];
    for (element in document.allElements()) if (elementClass(element) == BimSchema.Project) projects.push(element);
    if (projects.length != 1) throw new BimError("IFC4 export requires exactly one BIM Project");

    createOwnerHistory(ownerHistoryTimestamp);
    createProjectUnitsAndContext();
    createProject(projects[0]);
    createTypes();
    IfcPlacementBuilder.prepareHostedPlacements(this);
    createProducts();
    createRelationships();
    createPropertySets();
    return step.render(fileDate);
  }

  function createOwnerHistory(creationTimestamp:String):Void {
    var organization = step.add("IFCORGANIZATION",
      ["$", IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit BIM export"), "$", "$"]);
    var person = step.add("IFCPERSON", ["$", "$", IfcStepWriter.string("CadKit"), "$", "$", "$", "$", "$"]);
    var user = step.add("IFCPERSONANDORGANIZATION", ["#" + person, "#" + organization, "$"]);
    var application = step.add("IFCAPPLICATION",
      ["#" + organization, IfcStepWriter.string("1"), IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit")]);
    ownerHistory = step.add("IFCOWNERHISTORY",
      ["#" + user, "#" + application, "$", ".ADDED.", "$", "$", "$", creationTimestamp]);
  }

  function createProjectUnitsAndContext():Void {
    var length = step.add("IFCSIUNIT", ["*", ".LENGTHUNIT.", "$", ".METRE."]);
    var area = step.add("IFCSIUNIT", ["*", ".AREAUNIT.", "$", ".SQUARE_METRE."]);
    var volume = step.add("IFCSIUNIT", ["*", ".VOLUMEUNIT.", "$", ".CUBIC_METRE."]);
    var angle = step.add("IFCSIUNIT", ["*", ".PLANEANGLEUNIT.", "$", ".RADIAN."]);
    var units = step.add("IFCUNITASSIGNMENT", ["(#" + length + ",#" + area + ",#" + volume + ",#" + angle + ")"]);
    var world = IfcPlacementBuilder.addAxisPlacement(this, Placement.identity().location.plane);
    representationContext = step.add("IFCGEOMETRICREPRESENTATIONCONTEXT",
      ["$", IfcStepWriter.string("Model"), "3", "1.E-5", "#" + world, "$"]);
    projectUnits = units;
  }

  function createProject(project:Element):Void {
    var properties = project.properties();
    var globalId = rootGlobalId("element:" + project.id.value, properties);
    var name = IfcStepWriter.string(project.name);
    var entity = step.add("IFCPROJECT",
      [
        IfcStepWriter.string(globalId),
        "#" + ownerHistory,
        name,
        "$",
        "$",
        name,
        "$",
        "(#" + representationContext + ")",
        "#" + projectUnits
      ]);
    productIds.set(project.id.value, entity);
    classByElement.set(project.id.value, BimSchema.Project);
    addPsetOwner("element:" + project.id.value, entity, properties);
  }

  function createTypes():Void {
    var definitions = document.allDefinitions();
    definitions.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (definition in definitions) {
      var classification = definitionClass(definition);
      if (classification != BimSchema.WindowType && classification != BimSchema.DoorType) continue;
      var globalId = rootGlobalId("definition:" + definition.id.value, definition.properties());
      var propertySets = IfcPropertyWriter.createPropertySetEntities(this,
        "definition:" + definition.id.value, definition.properties(), false);
      var common = [
        IfcStepWriter.string(globalId),
        "#" + ownerHistory,
        IfcStepWriter.string(definition.name),
        "$",
        "$",
        propertySets.length == 0 ? "$" : IfcStepWriter.idSet(propertySets),
        "$",
        "$",
        "$"
      ];
      var entity:Int;
      if (classification == BimSchema.WindowType) {
        entity = step.add("IFCWINDOWTYPE", common.concat([".WINDOW.", ".NOTDEFINED.", ".T.", "$"]));
      } else {
        entity = step.add("IFCDOORTYPE", common.concat([".DOOR.", ".NOTDEFINED.", ".T.", "$"]));
      }
      typeIds.set(definition.id.value, entity);
    }
  }

  function createProducts():Void {
    var elements = document.allElements();
    elements.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (element in elements) {
      var classification = elementClass(element);
      if (classification == null || classification == BimSchema.Project) continue;
      var ifcType = elementEntityType(classification);
      if (ifcType == null) continue;
      var globalId = rootGlobalId("element:" + element.id.value, element.properties());
      var filling = fillingPlacements.get(element.id.value);
      var placement = filling == null ? productPlacements.get(element.id.value) : filling.placement;
      if (placement == null) throw new BimError("IFC product placement is missing: " + element.id.value);
      var dimensions = IfcPlacementBuilder.elementDimensions(this, element, classification);
      var representation = dimensions == null ? "$" : "#" + IfcPlacementBuilder.addBoxRepresentation(this,
        dimensions.width,
        dimensions.depth,
        dimensions.height);
      var args:Array<String> = [
        IfcStepWriter.string(globalId),
        "#" + ownerHistory,
        IfcStepWriter.string(element.name),
        "$",
        "$",
        "#" + placement,
        representation
      ];
      switch classification {
        case BimSchema.Site:
          args = args.concat([IfcStepWriter.string(element.name), ".ELEMENT.", "$", "$", "$", "$", "$"]);
        case BimSchema.Building:
          args = args.concat([IfcStepWriter.string(element.name), ".ELEMENT.", "$", "$", "$"]);
        case BimSchema.Storey:
          var elevation = IfcPlacementBuilder.storeyElevation(this, element);
          args = args.concat([
            IfcStepWriter.string(element.name),
            ".ELEMENT.",
            elevation == null ? "$" : IfcStepWriter.real(IfcStepWriter.toMeters(cast elevation, "mm"))
          ]);
        case BimSchema.Space:
          args = args.concat([IfcStepWriter.string(element.name), ".ELEMENT.", ".SPACE.", "$"]);
        case BimSchema.Wall:
          args = args.concat(["$", ".STANDARD."]);
        case BimSchema.Slab:
          args = args.concat(["$", ".FLOOR."]);
        case BimSchema.Window:
          args = args.concat([
            "$",
            IfcStepWriter.realOrNull(IfcPlacementBuilder.instanceDimension(element, "height")),
            IfcStepWriter.realOrNull(IfcPlacementBuilder.instanceDimension(element, "width")),
            ".WINDOW.",
            ".NOTDEFINED.",
            "$"
          ]);
        case BimSchema.Door:
          args = args.concat([
            "$",
            IfcStepWriter.realOrNull(IfcPlacementBuilder.instanceDimension(element, "height")),
            IfcStepWriter.realOrNull(IfcPlacementBuilder.instanceDimension(element, "width")),
            ".DOOR.",
            ".NOTDEFINED.",
            "$"
          ]);
        default:
          continue;
      }
      var entity = step.add(ifcType, args);
      productIds.set(element.id.value, entity);
      classByElement.set(element.id.value, classification);
      addPsetOwner("element:" + element.id.value, entity, element.properties());
    }
  }

  function createRelationships():Void {
    var aggregateChildren = new Map<String, Array<Int>>();
    var aggregateKeys = new Map<String, String>();
    var containedElements = new Map<String, Array<Int>>();
    var containmentKeys = new Map<String, String>();
    var spatialParents = new Map<String, String>();
    for (relationship in document.allRelationships()) {
      if (relationship.typeName != BimSchema.Aggregates && relationship.typeName != BimSchema.Contains) continue;
      validateLocalEndpoints(relationship);
      var sourceKey = relationship.source.elementId.value;
      var targetKey = relationship.target.elementId.value;
      var sourceClass = classByElement.get(sourceKey);
      var targetClass = classByElement.get(targetKey);
      if (sourceClass == null
        || targetClass == null) throw new BimError("IFC export found an unresolved BIM spatial relationship: "
        + relationship.id.value);
      if (spatialParents.exists(targetKey)) throw new BimError("IFC export found multiple spatial parents for element: "
        + targetKey);
      spatialParents.set(targetKey, sourceKey);
      if (relationship.typeName == BimSchema.Aggregates || targetClass == BimSchema.Space) {
        var validAggregate = (sourceClass == BimSchema.Project && targetClass == BimSchema.Site)
          || (sourceClass == BimSchema.Site && targetClass == BimSchema.Building) || (sourceClass == BimSchema.Building
          && targetClass == BimSchema.Storey) || (sourceClass == BimSchema.Storey && targetClass == BimSchema.Space);
        if (!validAggregate) throw new BimError("IFC export found an invalid spatial aggregate: "
          + sourceClass + " -> " + targetClass);
        var children = aggregateChildren.get(sourceKey);
        if (children == null) {
          children = [];
          aggregateChildren.set(sourceKey, children);
          aggregateKeys.set(sourceKey, "relationship:aggregates:" + sourceKey);
        }
        children.push(cast productIds.get(targetKey));
      } else {
        if (sourceClass != BimSchema.Storey || (targetClass != BimSchema.Wall
          && targetClass != BimSchema.Window && targetClass != BimSchema.Door && targetClass != BimSchema.Slab))
          throw new BimError("IFC spatial containment requires a Storey and a physical BIM element: "
            + relationship.id.value);
        var children = containedElements.get(sourceKey);
        if (children == null) {
          children = [];
          containedElements.set(sourceKey, children);
          containmentKeys.set(sourceKey, "relationship:contains:" + sourceKey);
        }
        children.push(cast productIds.get(targetKey));
      }
    }
    for (sourceKey in IfcStepWriter.sortedKeys(aggregateChildren)) {
      var related = aggregateChildren.get(sourceKey);
      var key = aggregateKeys.get(sourceKey);
      if (related == null || key == null) continue;
      related.sort((a, b) -> a - b);
      step.add("IFCRELAGGREGATES",
        [
          IfcStepWriter.string(derivedGlobalId(key)),
          "#" + ownerHistory,
          "$",
          "$",
          "#" + productIds.get(sourceKey),
          IfcStepWriter.idSet(related)
        ]);
    }
    for (sourceKey in IfcStepWriter.sortedKeys(containedElements)) {
      var related = containedElements.get(sourceKey);
      var key = containmentKeys.get(sourceKey);
      if (related == null || key == null) continue;
      related.sort((a, b) -> a - b);
      step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE",
        [
          IfcStepWriter.string(derivedGlobalId(key)),
          "#" + ownerHistory,
          "$",
          "$",
          IfcStepWriter.idSet(related),
          "#" + productIds.get(sourceKey)
        ]);
    }

    var relationships = document.allRelationships();
    relationships.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (relationship in relationships) if (relationship.typeName
      == BimSchema.Hosts) IfcPlacementBuilder.createOpeningRelations(this, relationship);

    var instancesByDefinition = new Map<String, Array<Int>>();
    for (element in document.allElements()) {
      var instance:Null<InstanceElement> = (element is InstanceElement) ? cast element : null;
      if (instance == null || !productIds.exists(element.id.value)) continue;
      var definition = document.definition(instance.definitionId);
      var classification = definitionClass(definition);
      if (classification != BimSchema.WindowType && classification
        != BimSchema.DoorType) throw new BimError("BIM opening instance does not reference a supported IFC type: "
        + element.id.value);
      var typeEntity = typeIds.get(definition.id.value);
      if (typeEntity == null) throw new BimError("IFC type is missing for BIM instance: " + element.id.value);
      var related = instancesByDefinition.get(definition.id.value);
      if (related == null) {
        related = [];
        instancesByDefinition.set(definition.id.value, related);
      }
      related.push(cast productIds.get(element.id.value));
    }
    for (definitionId in IfcStepWriter.sortedKeys(instancesByDefinition)) {
      var related:Array<Int> = cast instancesByDefinition.get(definitionId);
      related.sort((a, b) -> a - b);
      step.add("IFCRELDEFINESBYTYPE",
        [
          IfcStepWriter.string(derivedGlobalId("relationship:type:" + definitionId)),
          "#" + ownerHistory,
          "$",
          "$",
          IfcStepWriter.idSet(related),
          "#" + typeIds.get(definitionId)
        ]);
    }
  }

  function createPropertySets():Void {
    for (owner in psetOwners) IfcPropertyWriter.createPropertySetEntities(this,
      owner.key, owner.properties, true, owner.entityId);
  }

  function addPsetOwner(key:String,
      entityId:Int, properties:Array<TypedProperty>):Void psetOwners.push(new IfcPsetOwner(key,
    entityId,
    properties));

  function elementClass(element:Element):Null<String> {
    var property = element.property("bim.class");
    if (property == null) return null;
    if (property.type != TypedProperty.TypeToken || property.tokenDomain
      != BimSchema.ElementClass) throw new BimError("BIM element class property is invalid: " + element.id.value);
    return cast property.value;
  }

  function definitionClass(definition:Definition):Null<String> {
    var property = definition.property("bim.class");
    if (property == null) return null;
    if (property.type != TypedProperty.TypeToken || property.tokenDomain != BimSchema.DefinitionClass)
      throw new BimError("BIM definition class property is invalid: " + definition.id.value);
    return cast property.value;
  }

  function elementEntityType(classification:String):Null<String> {
    return switch classification {
      case BimSchema.Site:
        "IFCSITE";
      case BimSchema.Building:
        "IFCBUILDING";
      case BimSchema.Storey:
        "IFCBUILDINGSTOREY";
      case BimSchema.Space:
        "IFCSPACE";
      case BimSchema.Wall:
        "IFCWALL";
      case BimSchema.Slab:
        "IFCSLAB";
      case BimSchema.Window:
        "IFCWINDOW";
      case BimSchema.Door:
        "IFCDOOR";
      default:
        null;
    };
  }

  function validateLocalEndpoints(relationship:Relationship):Void {
    if (relationship.source.documentId.value != document.id.value || relationship.target.documentId.value != document.id
      .value) throw new BimError("IFC BIM relationships must stay within one document: " + relationship.id.value);
  }

  function rootGlobalId(key:String, properties:Array<TypedProperty>):String {
    for (property in properties) if (property.name == BimSchema.GlobalId) {
      if ((property.type != TypedProperty.TypeText && property.type != TypedProperty.TypeToken)
        || !IfcStepWriter.validIfcGuid('${property.value}'))
        throw new BimError("bim.globalId must be a valid 22-character IFC GUID");
      return registerGuid('${property.value}');
    }
    return derivedGlobalId(key);
  }

  function derivedGlobalId(key:String):String return registerGuid(IfcStepWriter.ifcGuid(document.id.value + "|" + key));

  function registerGuid(value:String):String {
    if (!IfcStepWriter.validIfcGuid(value)) throw new BimError("IFC GlobalId is not a valid compressed GUID: " + value);
    if (usedGuids.exists(value)) throw new BimError("duplicate IFC GlobalId: " + value);
    usedGuids.set(value, true);
    return value;
  }
}
