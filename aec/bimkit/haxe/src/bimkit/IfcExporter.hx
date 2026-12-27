package bimkit;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Definition;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.DocumentId;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Feature;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PersistentReference;
import cadkit.parametric.Placement;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.Relationship;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.UnitConversion;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.LevelBoxFeature;
import cadkit.parametric.features.ToolCollectionFeature;
import std.Int64;
import std.json.Json;
import std.json.JsonValue;
import std.text.StringBuilder;

/** IFC4 STEP export for the BIM object, type, spatial, containment, and hosting subset. */
class IfcExporter {
  /** Stable IFC identity for a caller-owned, globally namespaced object key. */
  public static function guidFor(key:String):String return Ifc4Document.ifcGuid(key);

  public static function encode(document:Document,
      ?timestamp:String, ?wallParts:Map<String, Array<IfcWallPart>>, ?ceilings:Map<String, IfcCeiling>):String
    return new Ifc4Document(document, wallParts ?? [], ceilings ?? []).encode(timestamp);

  public static function save(document:Document, path:String, ?timestamp:String):Void {
    if (path == null || path.trim() == "") throw new BimError("IFC export path must not be empty");
    if (std.fs.Files.writeAtomicText(path, encode(document, timestamp)) is Err(error)) {
      throw new BimError('Could not write IFC file $path: ${error.describe()}');
    }
  }
}

private class Ifc4Document {
  static inline final LengthScale:Float = 0.001;
  static inline final AreaScale:Float = 0.000001;
  static inline final VolumeScale:Float = 0.000000001;
  static inline final OpeningOverlap:Float = 1.0;
  static inline final Alphabet:String = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$";

  final document:Document;
  final ceilings:Map<String, IfcCeiling>;
  final wallParts:Map<String, Array<IfcWallPart>>;
  final rootIds:Map<String, String> = [];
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

  public function new(document:Document, wallParts:Map<String, Array<IfcWallPart>>, ceilings:Map<String, IfcCeiling>) {
    this.ceilings = ceilings;
    if (document == null) throw new BimError("IFC export needs a CadKit document");
    this.document = document;
    this.wallParts = wallParts;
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

  public function encode(timestamp:Null<String>):String {
    final fileDate = timestamp ?? "1970-01-01T00:00:00";
    final ownerHistoryTimestamp = timestampToUnix(fileDate);
    final projects:Array<Element> = [];
    for (element in document.allElements()) {
      if (elementClass(element) == BimSchema.Project) projects.push(element);
    }
    if (projects.length != 1) throw new BimError("IFC4 export requires exactly one BIM Project");

    createOwnerHistory(ownerHistoryTimestamp);
    createProjectUnitsAndContext();
    createProject(projects[0]);
    createTypes();
    prepareHostedPlacements();
    createProducts();
    createWallParts();
    createRelationships();
    createPropertySets();
    return step.render(fileDate);
  }

  function createOwnerHistory(creationTimestamp:String):Void {
    final organization = step.add("IFCORGANIZATION",
      ["$", IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit BIM export"), "$", "$"]);
    final person = step.add("IFCPERSON", ["$", "$", IfcStepWriter.string("CadKit"), "$", "$", "$", "$", "$"]);
    final user = step.add("IFCPERSONANDORGANIZATION", ["#" + person, "#" + organization, "$"]);
    final application = step.add("IFCAPPLICATION",
      ["#" + organization, IfcStepWriter.string("1"), IfcStepWriter.string("CadKit"), IfcStepWriter.string("CadKit")]);
    ownerHistory = step.add("IFCOWNERHISTORY",
      ["#" + user, "#" + application, "$", ".ADDED.", "$", "$", "$", creationTimestamp]);
  }

  static function regex(source:String):std.regex.Regex return switch std.regex.Regex.compile(source) {
    case Ok(compiled): compiled;
    case Err(error): throw new BimError('Invalid pattern "$source": $error');
  };

  static function timestampToUnix(value:String):String {
    final pattern = regex("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})$");
    final rawMatched = pattern.find(value);
    if (rawMatched == null) throw new BimError("IFC timestamp must use YYYY-MM-DDTHH:MM:SS");
    final matched = rawMatched;
    function parseGroup(index:Int):Null<Int> {
      final group = matched.group(index);
      return group == null ? null : (switch Int.parse(group.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
    }
    final year = parseGroup(1);
    final month = parseGroup(2);
    final day = parseGroup(3);
    final hour = parseGroup(4);
    final minute = parseGroup(5);
    final second = parseGroup(6);
    if (year == null || month == null || day == null || hour == null
      || minute == null || second == null || year < 1 || month < 1 || month > 12 || day < 1 || day > daysInMonth(year,
      month) || hour > 23
      || minute > 59 || second > 59) {
      throw new BimError("IFC timestamp contains an invalid calendar date or time");
    }

    // Convert the validated Gregorian date to Unix seconds without local-timezone
    // APIs, so the STEP header and OwnerHistory remain reproducible on every host.
    final adjustedYear:Float = year - (month <= 2 ? 1 : 0);
    final era = Math.floor(adjustedYear / 400);
    final yearOfEra = adjustedYear - era * 400;
    final shiftedMonth = month + (month > 2 ? -3 : 9);
    final dayOfYear = Math.floor((153 * shiftedMonth + 2) / 5) + day - 1;
    final dayOfEra = yearOfEra * 365 + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100) + dayOfYear;
    final daysSinceEpoch = era * 146097 + dayOfEra - 719468;
    final secondsSinceEpoch = daysSinceEpoch * 86400 + hour * 3600 + minute * 60 + second;
    return integerString(secondsSinceEpoch);
  }

  static function daysInMonth(year:Int, month:Int):Int {
    return switch month {
      case 4, 6, 9, 11:
        30;
      case 2:
        (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28;
      default:
        31;
    };
  }

  static function integerString(value:Float):String {
    if (!Math.isFinite(value)
      || value != Math.floor(value)) {
      throw new BimError("IFC timestamp cannot be represented as whole seconds");
    }
    final negative = value < 0;
    var remaining = Math.abs(value);
    var result = "";
    do {
      final quotient = Math.floor(remaining / 10);
      final digit = (remaining - quotient * 10).toInt();
      result = '$digit' + result;
      remaining = quotient;
    } while (remaining >= 1);
    return negative ? "-" + result : result;
  }

  function createProjectUnitsAndContext():Void {
    final length = step.add("IFCSIUNIT", ["*", ".LENGTHUNIT.", "$", ".METRE."]);
    final area = step.add("IFCSIUNIT", ["*", ".AREAUNIT.", "$", ".SQUARE_METRE."]);
    final volume = step.add("IFCSIUNIT", ["*", ".VOLUMEUNIT.", "$", ".CUBIC_METRE."]);
    final angle = step.add("IFCSIUNIT", ["*", ".PLANEANGLEUNIT.", "$", ".RADIAN."]);
    final units = step.add("IFCUNITASSIGNMENT", ["(#" + length + ",#" + area + ",#" + volume + ",#" + angle + ")"]);
    final world = addAxisPlacement(Placement.identity().location.plane);
    representationContext = step.add("IFCGEOMETRICREPRESENTATIONCONTEXT",
      ["$", IfcStepWriter.string("Model"), "3", "1.E-5", "#" + world, "$"]);
    projectUnits = units;
  }

  var projectUnits:Int = 0;

  function createProject(project:Element):Void {
    final properties = project.properties();
    final globalId = rootGlobalId("element:" + project.id.value, properties);
    final name = IfcStepWriter.string(project.name);
    final entity = step.add("IFCPROJECT",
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
    final definitions = document.allDefinitions();
    definitions.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (definition in definitions) {
      final classification = definitionClass(definition);
      if (classification != BimSchema.WindowType && classification != BimSchema.DoorType) continue;
      final globalId = rootGlobalId("definition:" + definition.id.value, definition.properties());
      final propertySets = createPropertySetEntities("definition:" + definition.id.value, definition.properties(),
        false);
      final common = [
        IfcStepWriter.string(globalId),
        "#" + ownerHistory,
        IfcStepWriter.string(definition.name),
        "$",
        "$",
        propertySets.length == 0 ? "$" : idSet(propertySets),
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
    final elements = document.allElements();
    elements.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (element in elements) {
      final classification = elementClass(element);
      if (classification == null || classification == BimSchema.Project) continue;
      var ifcType = elementEntityType(classification);
      if (ifcType == null) continue;
      final globalId = rootGlobalId("element:" + element.id.value, element.properties());
      final filling = fillingPlacements.get(element.id.value);
      final placement = filling == null ? productPlacements.get(element.id.value) : filling.placement;
      if (placement == null) throw new BimError("IFC product placement is missing: " + element.id.value);
      final dimensions = elementDimensions(element, classification);
      final parts = wallParts.get(element.id.value);
      final footing = classification == BimSchema.Slab && parts != null && parts.exists(p -> p.role == "pad-footing");
      if (footing) ifcType = "IFCFOOTING";
      final representation = if (filling == null && parts != null && parts.length > 0) "$"
        else if (filling != null && filling.layeredHost) {
          final openingInstance = element as? InstanceElement
            ?? throw new BimError("IFC joinery filling must be an instance: " + element.id.value);
          "#" + addJoinery(openingInstance);
        } else if (classification == BimSchema.Roof || classification == BimSchema.Stair
          || classification == BimSchema.Column || classification == BimSchema.Beam) "#"
          + addSolidRepresentation(element)
        else if (dimensions == null) "$"
        else "#" + addBoxRepresentation(dimensions.width,
          dimensions.depth,
          dimensions.height, filling != null && filling.layeredHost);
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
          final elevation = storeyElevation(element);
          args = args.concat([
            IfcStepWriter.string(element.name),
            ".ELEMENT.",
            elevation == null ? "$" : real(toMeters(elevation, "mm"))
          ]);
        case BimSchema.Space:
          args = args.concat([IfcStepWriter.string(element.name), ".ELEMENT.", ".SPACE.", "$"]);
        case BimSchema.Wall:
          args = args.concat(["$", ".STANDARD."]);
        case BimSchema.Roof, BimSchema.Stair, BimSchema.Beam, BimSchema.Column:
          args = args.concat(["$", ".NOTDEFINED."]);
        case BimSchema.Slab:
          args = args.concat(["$", footing ? ".PAD_FOOTING." : ".FLOOR."]);
        case BimSchema.Window:
          args = args.concat([
            "$",
            realOrNull(instanceDimension(element, "height")),
            realOrNull(instanceDimension(element, "width")),
            ".WINDOW.",
            ".NOTDEFINED.",
            "$"
          ]);
        case BimSchema.Door:
          args = args.concat([
            "$",
            realOrNull(instanceDimension(element, "height")),
            realOrNull(instanceDimension(element, "width")),
            ".DOOR.",
            ".NOTDEFINED.",
            "$"
          ]);
        default:
          continue;
      }
      final entity = step.add(ifcType, args);
      productIds.set(element.id.value, entity);
      rootIds.set(element.id.value, globalId);
      classByElement.set(element.id.value, classification);
      addPsetOwner("element:" + element.id.value, entity, element.properties());
    }
  }

  function createWallParts():Void {
    final representations:Map<String, Int> = [];
    final materialProducts:Map<String, Array<Int>> = [];
    for (wallKey in sortedKeys(wallParts)) {
      final covering = ceilings.get(wallKey);
      var wall = productIds.get(wallKey);
      final filling = fillingPlacements.get(wallKey);
      var parentPlacement = filling == null ? productPlacements.get(wallKey) : filling.placement;
      var parentId = rootIds.get(wallKey);
      if (covering != null) {
        final storey = productIds.get(covering.storey);
        final datum = productPlacements.get(covering.storey);
        if (storey == null || datum == null || classByElement.get(covering.storey) != BimSchema.Storey || wall != null)
          throw new BimError("Invalid ceiling host " + wallKey);
        parentPlacement = addLocalPlacementRelative(datum, covering.placement);
        parentId = registerGuid(covering.globalId);
        wall = step.add("IFCCOVERING", [
          IfcStepWriter.string(parentId),
          "#" + ownerHistory,
          IfcStepWriter.string(covering.label),
          "$",
          "$",
          "#" + parentPlacement,
          "$",
          IfcStepWriter.string(covering.tag),
          ".CEILING."
        ]);
        step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE", [
          IfcStepWriter.string(derivedGlobalId("ceiling:" + parentId)),
          "#" + ownerHistory,
          "$",
          "$",
          idSet([wall]),
          "#" + storey
        ]);
      }
      if ((covering == null && filling == null && classByElement.get(wallKey) != BimSchema.Wall
        && classByElement.get(wallKey) != BimSchema.Slab
        && classByElement.get(wallKey) != BimSchema.Roof && classByElement.get(wallKey) != BimSchema.Beam
        && classByElement.get(wallKey) != BimSchema.Column)
        || wall == null || parentPlacement == null || parentId == null) {
        throw new BimError("IFC parts require a valid parent wall, filling, slab, beam, column or roof: " + wallKey);
      }
      final children:Array<Int> = [];
      for (part in wallParts.get(wallKey) ?? throw new BimError("Missing parts for " + wallKey)) {
        final guid = registerGuid(part.globalId);
        final placement = addLocalPlacementRelative(parentPlacement, part.placement);
        final cached = part.geometryKey == "" ? null : representations.get(part.geometryKey);
        final representation = cached ?? switch part.geometry {
          case Box(width, depth, height): addBoxRepresentation(width, depth, height);
          case Sweep(outline, length): addProfileRepresentation(outline, length);
          case Tessellation(vertices, triangles): addTessellatedRepresentation(vertices, triangles);
        };
        if (cached == null && part.geometryKey != "") representations.set(part.geometryKey, representation);
        final type = switch part.kind {
          case Dowel(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".DOWEL."};
          case SuspensionRod(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".BOLT."};
          case AnchorBolt(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".ANCHORBOLT."};
          case Rivet(_, _): {entity: "IFCMECHANICALFASTENER", predefined: ".RIVET."};
          case Member: {
            entity: "IFCMEMBER",
            predefined: part.role == "diagonal-brace" ? ".BRACE."
              : part.role == "joist" ? ".USERDEFINED." : ".MEMBER."
          };
          case Stud: {entity: "IFCMEMBER", predefined: ".STUD."};
          case Panel: {entity: "IFCBUILDINGELEMENTPART", predefined: ".USERDEFINED."};
          case Insulation: {entity: "IFCBUILDINGELEMENTPART", predefined: ".INSULATION."};
        };
        final partFields = [
          IfcStepWriter.string(guid), "#" + ownerHistory, IfcStepWriter.string(part.label), "$",
          IfcStepWriter.string(part.role), "#" + placement, "#" + representation,
          IfcStepWriter.string(part.source)
        ];
        switch part.kind {
          case Rivet(diameter, grip) | AnchorBolt(diameter, grip) | SuspensionRod(diameter, grip) | Dowel(diameter,
            grip):
            partFields.push(realOrNull(diameter));
            partFields.push(realOrNull(grip));
          default:
        }
        partFields.push(type.predefined);
        final entity = step.add(type.entity, partFields);
        children.push(entity);
        final properties = [
          TypedProperty.text("ifc.Pset_MateriaPart.Source", part.source),
          TypedProperty.text("ifc.Pset_MateriaPart.Role", part.role)
        ];
        final profile = part.profile;
        final thickness = part.thickness;
        final mark = part.mark;
        if (mark != null) properties.push(TypedProperty.text("ifc.Pset_MateriaPart.Mark", mark));
        if (part.panel != "") properties.push(TypedProperty.text("ifc.Pset_MateriaPart.Panel", part.panel));
        if (profile != null) properties.push(TypedProperty.text("ifc.Pset_MateriaPart.Profile", profile));
        if (thickness != null) {
          properties.push(TypedProperty.quantity("ifc.Pset_MateriaPart.Thickness",
            QuantityKind.Length, thickness, "mm"));
        }
        if (part.trackAngle != 0) {
          properties.push(TypedProperty.quantity("ifc.Pset_MateriaPart.TrackAngle",
            QuantityKind.Angle, part.trackAngle, "rad"));
        }
        if (part.headAngle != 0) {
          properties.push(TypedProperty.quantity("ifc.Pset_MateriaPart.HeadAngle",
            QuantityKind.Angle, part.headAngle, "rad"));
        }
        addPsetOwner("wall-part:" + guid, entity, properties);
        createPartQuantities(part, entity);
        final previous = materialProducts.get(part.material);
        if (previous == null) materialProducts.set(part.material, [entity]);
        else previous.push(entity);
      }
      if (children.length > 0) {
        step.add("IFCRELAGGREGATES", [
          IfcStepWriter.string(registerGuid(ifcGuid("wall-parts:" + parentId))), "#" + ownerHistory, "$", "$",
          "#" + wall, idSet(children)
        ]);
      }
    }
    for (name in sortedKeys(materialProducts)) {
      final material = step.add("IFCMATERIAL", [IfcStepWriter.string(name), "$", "$"]);
      step.add("IFCRELASSOCIATESMATERIAL", [
        IfcStepWriter.string(derivedGlobalId("material:" + name)), "#" + ownerHistory, "$", "$",
        idSet(materialProducts.get(name) ?? throw new BimError("Missing products for " + name)), "#" + material
      ]);
    }
  }

  function createPartQuantities(part:IfcWallPart, entity:Int):Void {
    final quantities:Array<Int> = [];
    function add(kind:String, name:String, value:Null<Float>, scale:Float):Void {
      if (value != null) {
        quantities.push(step.add(kind, [
          IfcStepWriter.string(name), "$", "$", real(value * scale), "$"
        ]));
      }
    }
    add("IFCQUANTITYLENGTH", "Length", part.length, LengthScale);
    add("IFCQUANTITYAREA", "NetArea", part.area, AreaScale);
    add("IFCQUANTITYVOLUME", "NetVolume", part.volume, VolumeScale);
    if (quantities.length == 0) return;
    final set = step.add("IFCELEMENTQUANTITY", [
      IfcStepWriter.string(registerGuid(ifcGuid("wall-part-quantities:" + part.globalId))), "#" + ownerHistory,
      IfcStepWriter.string("Qto_MateriaPart"), "$", "$", idSet(quantities)
    ]);
    step.add("IFCRELDEFINESBYPROPERTIES", [
      IfcStepWriter.string(registerGuid(ifcGuid("wall-part-quantity-relation:" + part.globalId))),
      "#" + ownerHistory, "$", "$", "(#" + entity + ")", "#" + set
    ]);
  }

  function createRelationships():Void {
    final aggregateChildren = new Map<String, Array<Int>>();
    final aggregateKeys = new Map<String, String>();
    final containedElements = new Map<String, Array<Int>>();
    final containmentKeys = new Map<String, String>();
    final spatialParents = new Map<String, String>();
    for (relationship in document.allRelationships()) {
      if (relationship.typeName != BimSchema.Aggregates && relationship.typeName != BimSchema.Contains) continue;
      validateLocalEndpoints(relationship);
      final sourceKey = relationship.source.elementId.value;
      final targetKey = relationship.target.elementId.value;
      final sourceClass = classByElement.get(sourceKey);
      final targetClass = classByElement.get(targetKey);
      if (sourceClass == null
        || targetClass == null) {
        throw new BimError("IFC export found an unresolved BIM spatial relationship: "
          + relationship.id.value);
      }
      if (spatialParents.exists(targetKey)) {
        throw new BimError("IFC export found multiple spatial parents for element: "
          + targetKey);
      }
      spatialParents.set(targetKey, sourceKey);
      if (relationship.typeName == BimSchema.Aggregates || targetClass == BimSchema.Space) {
        final validAggregate = (sourceClass == BimSchema.Project && targetClass == BimSchema.Site)
          || (sourceClass == BimSchema.Site && targetClass == BimSchema.Building) || (sourceClass == BimSchema.Building
          && targetClass == BimSchema.Storey) || (sourceClass == BimSchema.Storey && targetClass == BimSchema.Space);
        if (!validAggregate) {
          throw new BimError("IFC export found an invalid spatial aggregate: "
            + sourceClass + " -> " + targetClass);
        }
        var children = aggregateChildren.get(sourceKey);
        if (children == null) {
          children = [];
          aggregateChildren.set(sourceKey, children);
          aggregateKeys.set(sourceKey, "relationship:aggregates:" + sourceKey);
        }
        final targetId = productIds.get(targetKey);
        if (targetId == null) throw new BimError("IFC spatial aggregate target is missing: " + targetKey);
        children.push(targetId);
      } else {
        if (sourceClass != BimSchema.Storey || (targetClass != BimSchema.Wall
          && targetClass != BimSchema.Window && targetClass != BimSchema.Door && targetClass != BimSchema.Slab
          && targetClass != BimSchema.Roof && targetClass != BimSchema.Stair
          && targetClass != BimSchema.Beam && targetClass != BimSchema.Column)) {
          throw new BimError("IFC spatial containment requires a Storey and a physical BIM element: "
            + relationship.id.value);
        }
        var children = containedElements.get(sourceKey);
        if (children == null) {
          children = [];
          containedElements.set(sourceKey, children);
          containmentKeys.set(sourceKey, "relationship:contains:" + sourceKey);
        }
        final targetId = productIds.get(targetKey);
        if (targetId == null) throw new BimError("IFC spatial containment target is missing: " + targetKey);
        children.push(targetId);
      }
    }
    for (sourceKey in sortedKeys(aggregateChildren)) {
      final related = aggregateChildren.get(sourceKey);
      final key = aggregateKeys.get(sourceKey);
      if (related == null || key == null) continue;
      related.sort((a, b) -> std.Comparison.compare(a, b));
      step.add("IFCRELAGGREGATES",
        [
          IfcStepWriter.string(derivedGlobalId(key)),
          "#" + ownerHistory,
          "$",
          "$",
          "#" + productIds.get(sourceKey),
          idSet(related)
        ]);
    }
    for (sourceKey in sortedKeys(containedElements)) {
      final related = containedElements.get(sourceKey);
      final key = containmentKeys.get(sourceKey);
      if (related == null || key == null) continue;
      related.sort((a, b) -> std.Comparison.compare(a, b));
      step.add("IFCRELCONTAINEDINSPATIALSTRUCTURE",
        [
          IfcStepWriter.string(derivedGlobalId(key)),
          "#" + ownerHistory,
          "$",
          "$",
          idSet(related),
          "#" + productIds.get(sourceKey)
        ]);
    }

    final relationships = document.allRelationships();
    relationships.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    for (relationship in relationships) {
      if (relationship.typeName
        == BimSchema.Hosts) {
        createOpeningRelations(relationship);
      }
    }

    final instancesByDefinition = new Map<String, Array<Int>>();
    for (element in document.allElements()) {
      final instance = element as? InstanceElement;
      if (instance == null || !productIds.exists(element.id.value)) continue;
      final definition = document.definition(instance.definitionId);
      final classification = definitionClass(definition);
      if (classification != BimSchema.WindowType && classification
        != BimSchema.DoorType) {
        throw new BimError("BIM opening instance does not reference a supported IFC type: "
          + element.id.value);
      }
      final typeEntity = typeIds.get(definition.id.value);
      if (typeEntity == null) throw new BimError("IFC type is missing for BIM instance: " + element.id.value);
      var related = instancesByDefinition.get(definition.id.value);
      if (related == null) {
        related = [];
        instancesByDefinition.set(definition.id.value, related);
      }
      final productId = productIds.get(element.id.value);
      if (productId == null) throw new BimError("IFC product is missing for BIM instance: " + element.id.value);
      related.push(productId);
    }
    for (definitionId in sortedKeys(instancesByDefinition)) {
      final related = instancesByDefinition.get(definitionId);
      if (related == null) continue;
      related.sort((a, b) -> std.Comparison.compare(a, b));
      step.add("IFCRELDEFINESBYTYPE",
        [
          IfcStepWriter.string(derivedGlobalId("relationship:type:" + definitionId)),
          "#" + ownerHistory,
          "$",
          "$",
          idSet(related),
          "#" + typeIds.get(definitionId)
        ]);
    }
  }

  function prepareHostedPlacements():Void {
    final relationships = document.allRelationships();
    relationships.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    final hostedOpenings = new Map<String, Bool>();
    for (relationship in relationships) {
      if (relationship.typeName != BimSchema.Hosts) continue;
      final opening = document.element(relationship.source.elementId);
      if (hostedOpenings.exists(opening.id.value)) {
        throw new BimError("IFC opening has more than one host: "
          + opening.id.value);
      }
      hostedOpenings.set(opening.id.value, true);
    }
    for (element in document.allElements()) {
      final classification = elementClass(element);
      if (classification == null || classification == BimSchema.Project
        || elementEntityType(classification) == null || hostedOpenings.exists(element.id.value)) {
        continue;
      }
      productPlacements.set(element.id.value, addLocalPlacement(productPlacementPlane(element, classification)));
    }
    for (relationship in relationships) {
      if (relationship.typeName != BimSchema.Hosts) continue;
      validateLocalEndpoints(relationship);
      final opening = document.element(relationship.source.elementId);
      final wall = document.element(relationship.target.elementId);
      final openingClass = elementClass(opening);
      if ((openingClass != BimSchema.Window && openingClass != BimSchema.Door) || elementClass(wall)
        != BimSchema.Wall) {
        throw new BimError("IFC host relationship must connect a Window or Door to a Wall: "
          + relationship.id.value);
      }
      final wallPlacement = productPlacements.get(wall.id.value);
      if (wallPlacement == null) throw new BimError("IFC host wall has no product placement: " + wall.id.value);
      final gap = cutAllowance(opening, "InstallationGap");
      final bottom = gap + cutAllowance(opening, "CutBelow");
      final localOpening = new Plane(new Vector(lengthProperty(relationship, "along") - gap, -OpeningOverlap,
        lengthProperty(relationship, "sill") - bottom),
        Vector.X(),
        Vector.Z());
      final openingPlacement = addLocalPlacementRelative(wallPlacement, localOpening);
      openingPlacements.set(relationship.id.value, openingPlacement);
      final localFilling = new Plane(new Vector(gap, OpeningOverlap, bottom), Vector.X(), Vector.Z());
      final fillingPlacement = addLocalPlacementRelative(openingPlacement, localFilling);
      final parts = wallParts.get(wall.id.value);
      fillingPlacements.set(opening.id.value,
        new IfcFillingPlacement(fillingPlacement, parts != null && parts.length > 0));
    }
  }

  function createOpeningRelations(relationship:Relationship):Void {
    validateLocalEndpoints(relationship);
    final openingKey = relationship.source.elementId.value;
    final wallKey = relationship.target.elementId.value;
    if (classByElement.get(openingKey) != BimSchema.Window && classByElement.get(openingKey)
      != BimSchema.Door) {
      throw new BimError("IFC host source must be a Window or Door: " + relationship.id.value);
    }
    if (classByElement.get(wallKey)
      != BimSchema.Wall) {
      throw new BimError("IFC host target must be a Wall: " + relationship.id.value);
    }
    final instance = document.element(relationship.source.elementId) as? InstanceElement
      ?? throw new BimError("IFC host source must be an instance: " + relationship.id.value);
    final wall = document.element(relationship.target.elementId);
    final along = lengthProperty(relationship, "along");
    final sill = lengthProperty(relationship, "sill");
    final openingPlacement = openingPlacements.get(relationship.id.value);
    if (openingPlacement == null) throw new BimError("IFC host opening placement is missing: " + relationship.id.value);
    final wallDimensions = elementDimensions(wall, BimSchema.Wall);
    final openingDepth = wallDimensions == null ? instanceDimension(instance,
      "depth") + OpeningOverlap * 2 : wallDimensions.depth + OpeningOverlap * 2;
    final width = instanceDimension(instance, "width");
    final height = instanceDimension(instance, "height");
    final parts = wallParts.get(wallKey);
    final gap = cutAllowance(instance, "InstallationGap");
    final shape = addBoxRepresentation(width + 2 * gap, openingDepth,
      height + 2 * gap + cutAllowance(instance, "CutBelow"), parts != null && parts.length > 0);
    // A hosted instance has exactly one opening. Preserve that identity on re-import.
    final explicitId = instance.property(BimSchema.GlobalId);
    function hostedGuid(role:String):String {
      final id = explicitId;
      if (id == null) return derivedGlobalId(role + ":" + relationship.id.value);
      return registerGuid(ifcGuid("hosted:" + id.value + ":" + role));
    }
    final openingGuid = hostedGuid("opening");
    final openingEntity = step.add("IFCOPENINGELEMENT",
      [
        IfcStepWriter.string(openingGuid),
        "#" + ownerHistory,
        IfcStepWriter.string(instance.name + " Opening"),
        "$",
        "$",
        "#" + openingPlacement,
        "#" + shape,
        "$",
        ".OPENING."
      ]);
    psetOwners.push(new IfcPsetOwner("opening:" + relationship.id.value,
      openingEntity,
      [
        TypedProperty.quantity("along", QuantityKind.Length, along, "mm"),
        TypedProperty.quantity("sill", QuantityKind.Length, sill, "mm"),
        TypedProperty.token("output", tokenProperty(relationship, "output"), BimSchema.HostOutput)
      ]));
    step.add("IFCRELVOIDSELEMENT",
      [
        IfcStepWriter.string(hostedGuid("relationship:voids")),
        "#" + ownerHistory,
        "$",
        "$",
        "#" + productIds.get(wallKey),
        "#" + openingEntity
      ]);
    step.add("IFCRELFILLSELEMENT",
      [
        IfcStepWriter.string(hostedGuid("relationship:fills")),
        "#" + ownerHistory,
        "$",
        "$",
        "#" + openingEntity,
        "#" + productIds.get(openingKey)
      ]);
  }

  function createPropertySets():Void {
    for (owner in psetOwners) createPropertySetEntities(owner.key, owner.properties, true, owner.entityId);
  }

  function createPropertySetEntities(ownerKey:String,
      properties:Array<TypedProperty>,
      relateByProperties:Bool,
      ?ownerEntityId:Int):Array<Int> {
    final result:Array<Int> = [];
    final groups = groupProperties(properties);
    for (propertySetName in sortedKeys(groups)) {
      final values = groups.get(propertySetName);
      if (values == null) continue;
      final propertyIds:Array<Int> = [];
      final usedNames = new Map<String, Bool>();
      for (property in values) {
        var propertyName = propertyOutputName(property);
        if (usedNames.exists(propertyName)) propertyName = property.name.replace(".", "_");
        usedNames.set(propertyName, true);
        final nominal = propertyNominalValue(property);
        if (nominal == null) continue;
        propertyIds.push(step.add("IFCPROPERTYSINGLEVALUE", [IfcStepWriter.string(propertyName), "$", nominal, "$"]));
      }
      if (propertyIds.length == 0) continue;
      final pset = step.add("IFCPROPERTYSET",
        [
          IfcStepWriter.string(derivedGlobalId("pset:" + ownerKey + ":" + propertySetName)),
          "#" + ownerHistory,
          IfcStepWriter.string(propertySetName),
          "$",
          idSet(propertyIds)
        ]);
      result.push(pset);
      if (relateByProperties) {
        if (ownerEntityId == null) throw new BimError("IFC occurrence property set has no owning entity");
        step.add("IFCRELDEFINESBYPROPERTIES",
          [
            IfcStepWriter.string(derivedGlobalId("relationship:pset:" + ownerKey + ":" + propertySetName)),
            "#" + ownerHistory,
            "$",
            "$",
            "(#" + ownerEntityId + ")",
            "#" + pset
          ]);
      }
    }
    return result;
  }

  function addPsetOwner(key:String,
      entityId:Int, properties:Array<TypedProperty>):Void psetOwners.push(new IfcPsetOwner(key,
    entityId,
    properties));

  function groupProperties(properties:Array<TypedProperty>):Map<String, Array<TypedProperty>> {
    final result = new Map<String, Array<TypedProperty>>();
    for (property in properties) {
      if (isInternalProperty(property.name)) continue;
      final propertySetName = propertySetFor(property);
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

  function propertySetFor(property:TypedProperty):String {
    final meta = property.metadata?.asObject();
    final name = meta?.string("propertySet");
    if (name != null && name.trim() != "") return name;
    if (property.name.startsWith("ifc.Pset_")) {
      final split = property.name.removePrefix("ifc.").splitOnce(".");
      if (split != null) return split.before;
    }
    return "CadKitProperties";
  }

  function propertyOutputName(property:TypedProperty):String {
    final setName = propertySetFor(property);
    final meta = property.metadata?.asObject();
    final metadataSet = meta?.string("propertySet");
    if (metadataSet == setName) return afterLastDot(property.name);
    if (property.name.startsWith("ifc." + setName + ".")) return afterLastDot(property.name);
    return property.name;
  }

  function propertyNominalValue(property:TypedProperty):Null<String> {
    final meta = property.metadata?.asObject();
    final sourceType = meta?.string("sourceType");
    final hasSourceType = sourceType != null
      && regex("^Ifc[A-Za-z0-9]+$").isMatch(sourceType);
    final raw = property.value;
    final reference = raw as? PersistentReference;
    if (reference != null) {
      final refText = reference.targetType + ":" + reference.documentId + ":" + reference.targetId;
      if (hasSourceType && sourceType != null) {
        return sourceType.toUpperCase()
          + "(" + IfcStepWriter.string(refText) + ")";
      }
      return "IFCIDENTIFIER(" + IfcStepWriter.string(refText) + ")";
    }
    if ((raw is Placement)) {
      if (hasSourceType && sourceType != null) {
        return sourceType.toUpperCase()
          + "(" + IfcStepWriter.string(jsonString(DocumentCodec.toJsonValue(raw))) + ")";
      }
      return null;
    }
    var value:JsonValue = DocumentCodec.toJsonValue(raw);
    final valueObj = value.asObject();
    if (valueObj != null && valueObj.has("wrappedValue")) {
      final wrapped = valueObj.field("wrappedValue");
      value = wrapped ?? JsonValue.Null;
    }
    if (hasSourceType && sourceType != null) return sourceType.toUpperCase() + "(" + rawStepValue(value) + ")";
    return switch property.type {
      case TypedProperty.TypeBoolean:
        "IFCBOOLEAN(" + (value.asBool() == true ? ".T." : ".F.") + ")";
      case TypedProperty.TypeInteger:
        "IFCINTEGER(" + jsonScalarText(value) + ")";
      case TypedProperty.TypeText:
        "IFCTEXT(" + IfcStepWriter.string(jsonScalarText(value)) + ")";
      case TypedProperty.TypeToken:
        "IFCLABEL(" + IfcStepWriter.string(jsonScalarText(value)) + ")";
      case QuantityKind.Scalar:
        "IFCREAL(" + real(jsonNumber(value, "scalar")) + ")";
      case QuantityKind.Length:
        "IFCLENGTHMEASURE(" + real(toMeters(jsonNumber(value, "length"), property.unit)) + ")";
      case QuantityKind.Angle:
        final unit = property.unit;
        if (unit == null) throw new BimError("IFC angle value is missing its unit");
        "IFCPLANEANGLEMEASURE(" + real(UnitConversion.toCanonical(jsonNumber(value, "angle"),
          QuantityKind.Angle,
          unit)) + ")";
      case QuantityKind.Area:
        "IFCAREAMEASURE(" + real(toSquareMeters(jsonNumber(value, "area"), property.unit)) + ")";
      case QuantityKind.Volume:
        "IFCVOLUMEMEASURE(" + real(toCubicMeters(jsonNumber(value, "volume"), property.unit)) + ")";
      case TypedProperty.TypeElementReference,
        TypedProperty.TypeDefinitionReference, TypedProperty.TypeFeatureReference:
        throw new BimError("IFC reference property value is missing its PersistentReference");
      case TypedProperty.TypePlacement:
        null;
      default:
        "IFCTEXT(" + IfcStepWriter.string(jsonString(value)) + ")";
    };
  }

  static function jsonNumber(value:JsonValue, label:String):Float {
    final numeric = value.asNumber();
    if (numeric == null) throw new BimError('IFC $label value must be numeric');
    return numeric;
  }

  static function jsonScalarText(value:JsonValue):String return switch value {
    case Null: "null";
    case Bool(flag): flag ? "true" : "false";
    case Integer(intValue): '$intValue';
    case Number(floatValue): '$floatValue';
    case Text(text): text;
    case _: jsonString(value);
  };

  function rawStepValue(value:JsonValue):String return switch value {
    case Null: "$";
    case Bool(flag): flag ? ".T." : ".F.";
    case Integer(intValue): real(intValue.toFloat());
    case Number(floatValue): real(floatValue);
    case Text(text): IfcStepWriter.string(text);
    case _: IfcStepWriter.string(jsonString(value));
  };

  static function jsonString(value:JsonValue):String return Json.print(value);

  function isInternalProperty(name:String):Bool {
    return name == "bim.class"
      || name == "bim.authoredFeature" || name == "bim.element-class" || name == "bim.definition-class"
      || name == BimSchema.GlobalId || name == BimSchema.BaseLevel || name == BimSchema.TopLevel;
  }

  function elementClass(element:Element):Null<String> {
    final property = element.property("bim.class");
    if (property == null) return null;
    if (property.type != TypedProperty.TypeToken || property.tokenDomain
      != BimSchema.ElementClass) {
      throw new BimError("BIM element class property is invalid: " + element.id.value);
    }
    return property.value.asString();
  }

  function definitionClass(definition:Definition):Null<String> {
    final property = definition.property("bim.class");
    if (property == null) return null;
    if (property.type != TypedProperty.TypeToken || property.tokenDomain != BimSchema.DefinitionClass)
      throw new BimError("BIM definition class property is invalid: " + definition.id.value);
    return property.value.asString();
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
      case BimSchema.Roof:
        "IFCROOF";
      case BimSchema.Stair:
        "IFCSTAIR";
      case BimSchema.Beam: "IFCBEAM";
      case BimSchema.Column: "IFCCOLUMN";
      case BimSchema.Window:
        "IFCWINDOW";
      case BimSchema.Door:
        "IFCDOOR";
      default:
        null;
    };
  }

  function elementDimensions(element:Element, classification:String):Null<IfcBoxDimensions> {
    if (classification == BimSchema.Wall) {
      final property = element.property("bim.authoredFeature");
      if (property == null || property.type
        != TypedProperty.TypeFeatureReference) {
        throw new BimError("IFC Wall is missing its authored feature reference: "
          + element.id.value);
      }
      final reference = property.value.asReference();
      if (reference.documentId != document.id.value || reference.targetType != PersistentReference.FeatureTarget)
        throw new BimError("IFC Wall has an invalid authored feature reference: " + element.id.value);
      final featureId = (switch Int.parse(reference.targetId.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      final feature = featureId == null ? null : document.featureById(featureId);
      return feature == null ? null : featureDimensions(feature);
    }
    if (classification == BimSchema.Slab) return element.output == null ? null : featureDimensions(element.output);
    if (classification == BimSchema.Window
      || classification == BimSchema.Door) {
      return new IfcBoxDimensions(instanceDimension(element, "width"),
        instanceDimension(element, "depth"),
        instanceDimension(element, "height"));
    }
    return null;
  }

  function featureDimensions(feature:Feature):Null<IfcBoxDimensions> {
    switch feature {
      case box is BlockFeature:
        // An IFC box extrudes from the element's origin, so only a block that starts there is one.
        if (box.align.join(",") != [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN].join(",")) return null;
        return new IfcBoxDimensions(box.x.value, box.y.value, box.z.value);
      case box is LevelBoxFeature:
        return new IfcBoxDimensions(box.width.value, box.depth.value, box.height(document));
      case _:
    }
    return null;
  }

  function cutAllowance(element:Element, key:String):Float {
    final property = element.property("ifc.ArchKit." + key);
    if (property == null) return 0;
    if (property.type != QuantityKind.Length || property.unit != "mm")
      throw new BimError("Invalid opening allowance " + key);
    final value = property.value.asFloat();
    if (!Math.isFinite(value) || value < 0) throw new BimError("Invalid opening allowance " + key);
    return value;
  }

  function instanceDimension(element:Element, name:String):Float {
    final instance = element as? InstanceElement
      ?? throw new BimError("IFC " + name + " requires a typed BIM instance: " + element.id.value);
    try {
      return instance.resolved(name);
    } catch (_:Exception) {
      throw new BimError("IFC opening type is missing its " + name + " input: " + element.name);
    }
  }

  function lengthProperty(relationship:Relationship, name:String):Float {
    final property = relationship.property(name);
    if (property == null || property.type != QuantityKind.Length
      || property.unit != "mm") {
      throw new BimError("IFC host relationship has an invalid "
        + name + " property: " + relationship.id.value);
    }
    return property.value.asFloat();
  }

  function tokenProperty(relationship:Relationship, name:String):String {
    final property = relationship.property(name);
    if (property == null
      || property.type != TypedProperty.TypeToken) {
      throw new BimError("IFC host relationship has an invalid "
        + name + " property: " + relationship.id.value);
    }
    return property.value.asString();
  }

  function validateLocalEndpoints(relationship:Relationship):Void {
    if (relationship.source.documentId.value != document.id.value || relationship.target.documentId.value != document.id
      .value) {
      throw new BimError("IFC BIM relationships must stay within one document: " + relationship.id.value);
    }
  }

  function addLocalPlacement(plane:Plane):Int {
    return step.add("IFCLOCALPLACEMENT", ["$", "#" + addAxisPlacement(plane)]);
  }

  function addLocalPlacementRelative(parent:Int, plane:Plane):Int {
    return step.add("IFCLOCALPLACEMENT", ["#" + parent, "#" + addAxisPlacement(plane)]);
  }

  function productPlacementPlane(element:Element, classification:String):Plane {
    final plane = document.worldPlacement(element).location.plane;
    if (classification != BimSchema.Storey) return plane;
    final elevation = storeyElevation(element);
    if (elevation == null) return plane;
    return new Plane(new Vector(plane.origin.x, plane.origin.y, elevation), plane.xDirection, plane.normal);
  }

  function storeyElevation(element:Element):Null<Float> {
    final property = element.property(BimSchema.BaseLevel);
    if (property == null) return null;
    if (property.type != TypedProperty.TypeElementReference)
      throw new BimError("IFC Storey base Level reference is invalid: " + element.id.value);
    final reference = property.value.asReference();
    if (reference.targetType != PersistentReference.ElementTarget || reference.documentId != document.id.value)
      throw new BimError("IFC Storey base Level reference belongs to another document: " + element.id.value);
    return document.levelElevation(new ElementReference(new DocumentId(reference.documentId),
      new ElementId(reference.targetId)));
  }

  function addAxisPlacement(plane:Plane):Int {
    final point = step.add("IFCCARTESIANPOINT",
      ["(" + real(toMeters(plane.origin.x, "mm")) + "," + real(toMeters(plane.origin.y, "mm")) + ","
      + real(toMeters(plane.origin.z,
      "mm")) + ")"]);
    final axis = addDirection(plane.normal);
    final reference = addDirection(plane.xDirection);
    return step.add("IFCAXIS2PLACEMENT3D", ["#" + point, "#" + axis, "#" + reference]);
  }

  function addDirection(vector:Vector):Int return step.add("IFCDIRECTION",
    ["(" + real(vector.x) + "," + real(vector.y) + "," + real(vector.z) + ")"]);

  function addBoxRepresentation(width:Float, depth:Float, height:Float, fromCorner:Bool = false):Int {
    if (!Math.isFinite(width) || !Math.isFinite(depth) || !Math.isFinite(height) || width <= 0
      || depth <= 0 || height <= 0) {
      throw new BimError("IFC swept box dimensions must be finite and positive");
    }
    final point = fromCorner
      ? "(" + real(width * LengthScale / 2) + "," + real(depth * LengthScale / 2) + ")" : "(0.,0.)";
    final origin = step.add("IFCCARTESIANPOINT", [point]);
    final profilePlacement = step.add("IFCAXIS2PLACEMENT2D", ["#" + origin, "$"]);
    final profile = step.add("IFCRECTANGLEPROFILEDEF",
      [".AREA.", "$", "#" + profilePlacement, real(toMeters(width, "mm")), real(toMeters(depth, "mm"))]);
    return addSweptRepresentation(profile, height);
  }

  function addSweptRepresentation(profile:Int, height:Float):Int {
    final up = step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    final solid = step.add("IFCEXTRUDEDAREASOLID", ["#" + profile, "$", "#" + up, real(toMeters(height, "mm"))]);
    final representation = step.add("IFCSHAPEREPRESENTATION",
      [
        "#" + representationContext,
        IfcStepWriter.string("Body"),
        IfcStepWriter.string("SweptSolid"),
        "(#" + solid + ")"
      ]);
    return step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  function addProfileRepresentation(outline:Array<Vector>, length:Float):Int {
    if (outline.length < 3 || length <= 0) throw new BimError("Invalid IFC swept wall member profile");
    final points = [for (point in outline) step.add("IFCCARTESIANPOINT",
      ["(" + real(point.x * LengthScale) + "," + real(point.y * LengthScale) + ")"])];
    points.push(points[0]);
    final curve = step.add("IFCPOLYLINE", [idList(points)]);
    final profile = step.add("IFCARBITRARYCLOSEDPROFILEDEF", [".AREA.", "$", "#" + curve]);
    return addSweptRepresentation(profile, length);
  }

  // Detailed hosts use corner-based local coordinates. Keep touching frame,
  // glass and hardware solids separate so welding cannot merge their edges.
  function addJoinery(instance:InstanceElement):Int {
    final definition = document.definition(instance.definitionId);
    final shape = document.definitionOutput(instance, definition.primaryGeometryOutput().name);
    final items:Array<Int> = [];
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Solid)) {
      final solid = shape.subshape(CadKit.ShapeKind.Solid, i);
      defer solid.close();
      switch IfcSolidMesh.geometry(solid.tessellate(0.01, 0.1), instance.name) {
        case Tessellation(vertices, triangles): items.push(addTriangulatedFaceSet(vertices, triangles));
        default: throw new BimError("Missing hosted solid");
      }
    }
    if (items.length == 0) throw new BimError("Empty hosted joinery: " + instance.name);
    return addTessellation(items);
  }

  function addSolidRepresentation(element:Element):Int {
    final output = element.output ?? throw new BimError("IFC solid is missing its geometry: " + element.id.value);
    final items:Array<Int> = [];
    function append(feature:Feature):Void {
      final collection = feature as? ToolCollectionFeature;
      if (collection != null) {
        for (tool in collection.tools) append(tool);
        return;
      }
      final shape = feature.currentShape()
        ?? throw new BimError("IFC solid geometry is unevaluated: " + element.id.value);
      switch IfcSolidMesh.geometry(shape.tessellate(0.01, 0.1), element.name) {
        case Tessellation(vertices, triangles): items.push(addTriangulatedFaceSet(vertices, triangles));
        default: throw new BimError("IFC solid requires tessellated geometry");
      }
    }
    append(output);
    return addTessellation(items);
  }

  function addTessellatedRepresentation(vertices:Array<Vector>, triangles:Array<Int>):Int
    return addTessellation([addTriangulatedFaceSet(vertices, triangles)]);

  function addTriangulatedFaceSet(vertices:Array<Vector>, triangles:Array<Int>):Int {
    final coordinates = [for (v in vertices)
      "(" + meshCoordinate(v.x) + "," + meshCoordinate(v.y) + "," + meshCoordinate(v.z) + ")"];
    final points = step.add("IFCCARTESIANPOINTLIST3D", ["(" + coordinates.join(",") + ")"]);
    final indices:Array<String> = [];
    for (triangle in 0...(triangles.length / 3).toInt()) {
      final i = triangle * 3;
      indices.push('(${triangles[i] + 1},${triangles[i + 1] + 1},${triangles[i + 2] + 1})');
    }
    return step.add("IFCTRIANGULATEDFACESET", ["#" + points, "$", ".T.", "(" + indices.join(",") + ")", "$"]);
  }

  function addTessellation(items:Array<Int>):Int {
    final representation = step.add("IFCSHAPEREPRESENTATION",
      ["#" + representationContext, IfcStepWriter.string("Body"), IfcStepWriter.string("Tessellation"), idList(items)]);
    return step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  // Keep the tessellation's sub-micron weld precision in the STEP text.
  static function meshCoordinate(mm:Float):String return real(Math.ffloor(mm * 1e6 + 0.5) / 1e9);

  function rootGlobalId(key:String, properties:Array<TypedProperty>):String {
    for (property in properties) {
      if (property.name == BimSchema.GlobalId) {
        if ((property.type != TypedProperty.TypeText && property.type != TypedProperty.TypeToken)
          || !validIfcGuid('${property.value}')) {
          throw new BimError("bim.globalId must be a valid 22-character IFC GUID");
        }
        return registerGuid('${property.value}');
      }
    }
    return derivedGlobalId(key);
  }

  function derivedGlobalId(key:String):String return registerGuid(ifcGuid(document.id.value + "|" + key));

  function registerGuid(value:String):String {
    if (!validIfcGuid(value)) throw new BimError("IFC GlobalId is not a valid compressed GUID: " + value);
    if (usedGuids.exists(value)) throw new BimError("duplicate IFC GlobalId: " + value);
    usedGuids.set(value, true);
    return value;
  }

  /** A compressed IFC GUID from `key`: the first 128 bits of its SHA-256, as 22 base-64 digits (the first holds two bits). */
  public static function ifcGuid(key:String):String {
    final digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key));
    final alphabet = Alphabet.utf8Bytes();
    final result = new StringBuilder();
    for (character in 0...22) {
      var value = 0;
      for (bit in 0...6) {
        final sourceBit = character * 6 + bit - 4;
        value = value << 1;
        if (sourceBit >= 0 && sourceBit < 128) {
          final byteVal = digest.get(sourceBit >> 3);
          value = value | ((byteVal >> (7 - (sourceBit & 7))) & 1);
        }
      }
      result.appendChar(alphabet.get(value));
    }
    return result.toString();
  }

  static function validIfcGuid(value:String):Bool return value != null
    && regex("^[0-3][0-9A-Za-z_$]{21}$").isMatch(value);

  static function toMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC length value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Length, unit) * LengthScale;
  }

  static function toSquareMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC area value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Area, unit) * AreaScale;
  }

  static function toCubicMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC volume value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Volume, unit) * VolumeScale;
  }

  static function realOrNull(value:Float):String return real(toMeters(value, "mm"));

  static function real(value:Float):String {
    if (!Math.isFinite(value)) throw new BimError("IFC numeric value must be finite");
    var result = '$value';
    if (!result.contains(".") && !result.contains("e") && !result.contains("E")) result += ".";
    return result.replace("e", "E").replace("e+", "E+");
  }

  static function idList(values:Array<Int>):String return "(" + [for (value in values) "#" + value].join(",") + ")";

  static function idSet(values:Array<Int>):String {
    final unique:Array<String> = [];
    final seen = new Map<Int, Bool>();
    for (value in values) {
      if (!seen.exists(value)) {
        seen.set(value, true);
        unique.push("#" + value);
      }
    }
    return "(" + unique.join(",") + ")";
  }

  static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (key in map.keys()) key];
    std.Comparison.sort(keys);
    return keys;
  }

  static function afterLastDot(value:String):String return value.splitOnceLast(".")?.after ?? value;

}

private class IfcStepWriter {
  final entities:Array<String>;
  var nextId:Int;

  public function new() {
    entities = [];
    nextId = 1;
  }

  public function add(type:String, arguments:Array<String>):Int {
    final id = nextId++;
    entities.push("#" + id + "=" + type + "(" + arguments.join(",") + ");");
    return id;
  }

  public function render(timestamp:String):String {
    final output = new StringBuilder();
    output.append("ISO-10303-21;\nHEADER;\n");
    output.append("FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');\n");
    output.append("FILE_NAME('cadkit.ifc',"
      + string(timestamp) + ",('CadKit'),('CadKit'),'CadKit BIM exporter','CadKit','');\n");
    output.append("FILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n");
    for (entity in entities) {
      output.append(entity);
      output.append("\n");
    }
    output.append("ENDSEC;\nEND-ISO-10303-21;\n");
    return output.toString();
  }

  public static function string(value:String):String {
    final output = new StringBuilder();
    output.append("'");
    var unicode = new StringBuilder();
    function flushUnicode():Void {
      final contents = unicode.toString();
      if (contents != "") {
        output.append("\\X2\\");
        output.append(contents);
        output.append("\\X0\\");
        unicode = new StringBuilder();
      }
    }
    for (code in value.utf16Units()) {
      if (code >= 32 && code <= 126) {
        flushUnicode();
        if (code == "'".code) output.append("''");
        else if (code == "\\".code) output.append("\\\\");
        else output.appendChar(code);
      } else if (code == 10 || code == 13 || code == 9) {
        flushUnicode();
        output.append(code == 9 ? "\\X09\\" : code == 10 ? "\\X0A\\" : "\\X0D\\");
      } else {
        final hex = std.text.Format.hex(code, 4).toUpperCase();
        unicode.append(hex);
      }
    }
    flushUnicode();
    output.append("'");
    return output.toString();
  }
}

private class IfcBoxDimensions {
  public final width:Float;
  public final depth:Float;
  public final height:Float;

  public function new(width:Float, depth:Float, height:Float) {
    this.width = width;
    this.depth = depth;
    this.height = height;
  }
}

private class IfcPsetOwner {
  public final key:String;
  public final entityId:Int;
  public final properties:Array<TypedProperty>;

  public function new(key:String, entityId:Int, properties:Array<TypedProperty>) {
    this.key = key;
    this.entityId = entityId;
    this.properties = properties;
  }
}

private class IfcFillingPlacement {
  public final placement:Int;

  public final layeredHost:Bool;

  public function new(placement:Int, layeredHost:Bool) {
    this.placement = placement;
    this.layeredHost = layeredHost;
  }
}
