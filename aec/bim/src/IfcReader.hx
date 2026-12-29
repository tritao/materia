package materia.bim;

import materia.bim.IfcStepParser.IfcHeaderEntry;
import materia.bim.IfcStepParser.IfcParsedStep;
import materia.bim.IfcStepParser.IfcStepEntity;
import materia.bim.IfcStepParser.IfcStepValue;

/** Typed value decoded from an `IfcPropertySingleValue` nominal value (SI units as stored in IFC). */
enum IfcReadPropertyValue {
  Text(value:String);
  Label(value:String);
  Boolean(value:Bool);
  Integer(value:Int64);
  Real(value:Float);
  LengthM(value:Float);
  AreaM2(value:Float);
  VolumeM3(value:Float);
  AngleRad(value:Float);
  EnumVal(value:String);
  NullVal;
  Raw(text:String);
}

/** Single decoded property from an `IfcPropertySet`. */
struct IfcPropertyInfo {
  public final name:String;
  public final description:Null<String>;
  public final value:IfcReadPropertyValue;
}

/** Decoded `IfcPropertySet` attached to an entity. */
struct IfcPropertySetInfo {
  public final entityId:Int;
  public final globalId:String;
  public final name:String;
  public final properties:Array<IfcPropertyInfo>;
}

/** Physical quantity kind from `IfcElementQuantity`. */
enum IfcQuantityKind {
  Length;
  Area;
  Volume;
  Weight;
  Count;
  Time;
  Other(entityType:String);
}

/** Single physical quantity entry inside an `IfcElementQuantity`. */
struct IfcQuantityInfo {
  public final name:String;
  public final kind:IfcQuantityKind;
  public final value:Float;
  public final unit:Null<String>;
}

/** Decoded `IfcElementQuantity` attached to an entity. */
struct IfcQuantitySetInfo {
  public final entityId:Int;
  public final globalId:String;
  public final name:String;
  public final methodOfMeasurement:Null<String>;
  public final quantities:Array<IfcQuantityInfo>;
}

/** Parsed ISO 10303-21 STEP header metadata. */
struct IfcHeaderInfo {
  public final description:Array<String>;
  public final implementationLevel:String;
  public final fileName:String;
  public final timestamp:String;
  public final authors:Array<String>;
  public final organizations:Array<String>;
  public final preprocessorVersion:String;
  public final originatingSystem:String;
  public final authorization:String;
  public final schemas:Array<String>;
}

/** Spatial node (`IfcProject`, `IfcSite`, `IfcBuilding`, `IfcBuildingStorey`). */
struct IfcSpatialInfo {
  public final entityId:Int;
  public final entityType:String;
  public final globalId:String;
  public final name:String;
  public final description:Null<String>;
  public final objectType:Null<String>;
  public final longName:Null<String>;
  public final elevation:Null<Float>;
  public final parentId:Null<Int>;
  public final childSpatialIds:Array<Int>;
  public final containedElementIds:Array<Int>;
}

/** Typed IFC4 building element or space summary. */
struct IfcElementInfo {
  public final entityId:Int;
  public final entityType:String;
  public final globalId:String;
  public final name:String;
  public final description:Null<String>;
  public final objectType:Null<String>;
  public final tag:Null<String>;
  public final storeyId:Null<Int>;
  public final storeyName:Null<String>;
  public final predefinedType:Null<String>;
  public final hostElementId:Null<Int>;
  public final propertySets:Array<IfcPropertySetInfo>;
  public final quantities:Array<IfcQuantitySetInfo>;
}

/** Validation diagnostic severity. */
enum IfcIssueSeverity {
  Error;
  Warning;
}

/** Validation diagnostic category reported by `IfcDocument.validate()`. */
enum IfcIssueKind {
  MissingHeader;
  MissingSchema;
  DuplicateEntityId;
  DanglingReference;
  DuplicateGlobalId;
  UncontainedElement;
  InvalidHierarchy;
}

/** Structured validation issue returned by `IfcDocument.validate()`. */
struct IfcValidationIssue {
  public final severity:IfcIssueSeverity;
  public final kind:IfcIssueKind;
  public final entityId:Null<Int>;
  public final message:String;
}

/** Initial parsed payload used to construct an `IfcDocument`. */
typedef IfcDocumentInit = {
  final header:IfcHeaderInfo;
  final entities:Map<Int, IfcStepEntity>;
  final orderedEntities:Array<IfcStepEntity>;
  final project:Null<IfcSpatialInfo>;
  final sites:Array<IfcSpatialInfo>;
  final buildings:Array<IfcSpatialInfo>;
  final storeys:Array<IfcSpatialInfo>;
  final elements:Array<IfcElementInfo>;
  final propertySetsByElement:Map<Int, Array<IfcPropertySetInfo>>;
  final quantitiesByElement:Map<Int, Array<IfcQuantitySetInfo>>;
  final voidsByOpening:Map<Int, Int>;
  final fillsByOpening:Map<Int, Int>;
  final parseIssues:Array<IfcValidationIssue>;
  final hasHeaderSection:Bool;
  final hasFileDescription:Bool;
  final hasFileName:Bool;
  final hasFileSchema:Bool;
  final containedIds:Map<Int, Bool>;
  final aggregatedParentByChild:Map<Int, Int>;
}

/** Parsed, queryable pure-data IFC4 document. */
class IfcDocument {
  public final header:IfcHeaderInfo;
  public final entities:Map<Int, IfcStepEntity>;
  public final project:Null<IfcSpatialInfo>;
  public final sites:Array<IfcSpatialInfo>;
  public final buildings:Array<IfcSpatialInfo>;
  public final storeys:Array<IfcSpatialInfo>;
  public final elements:Array<IfcElementInfo>;
  public final propertySetsByElement:Map<Int, Array<IfcPropertySetInfo>>;
  public final quantitiesByElement:Map<Int, Array<IfcQuantitySetInfo>>;
  public final voidsByOpening:Map<Int, Int>;
  public final fillsByOpening:Map<Int, Int>;

  final orderedEntities:Array<IfcStepEntity>;
  final elementByIdMap:Map<Int, IfcElementInfo>;
  final elementByGlobalIdMap:Map<String, IfcElementInfo>;
  final parseIssues:Array<IfcValidationIssue>;
  final hasHeaderSection:Bool;
  final hasFileDescription:Bool;
  final hasFileName:Bool;
  final hasFileSchema:Bool;
  final containedIds:Map<Int, Bool>;
  final aggregatedParentByChild:Map<Int, Int>;

  public function new(init:IfcDocumentInit) {
    this.header = init.header;
    this.entities = init.entities;
    this.orderedEntities = init.orderedEntities;
    this.project = init.project;
    this.sites = init.sites;
    this.buildings = init.buildings;
    this.storeys = init.storeys;
    this.elements = init.elements;
    this.propertySetsByElement = init.propertySetsByElement;
    this.quantitiesByElement = init.quantitiesByElement;
    this.voidsByOpening = init.voidsByOpening;
    this.fillsByOpening = init.fillsByOpening;
    this.parseIssues = init.parseIssues;
    this.hasHeaderSection = init.hasHeaderSection;
    this.hasFileDescription = init.hasFileDescription;
    this.hasFileName = init.hasFileName;
    this.hasFileSchema = init.hasFileSchema;
    this.containedIds = init.containedIds;
    this.aggregatedParentByChild = init.aggregatedParentByChild;

    final byId = Map<Int, IfcElementInfo>();
    final byGuid = Map<String, IfcElementInfo>();
    for (el in elements) {
      byId.set(el.entityId, el);
      if (el.globalId != "") byGuid.set(el.globalId, el);
    }
    this.elementByIdMap = byId;
    this.elementByGlobalIdMap = byGuid;
  }

  /** Primary schema identifier from `FILE_SCHEMA`, e.g. `"IFC4"`, or `""` when missing. */
  public function schema():String return header.schemas.length > 0 ? header.schemas[0] : "";

  /** Total number of unique STEP entities in the DATA section. */
  public function entityCount():Int return orderedEntities.length;

  /** Lookup a raw STEP entity by its `#id`. */
  public function getEntity(id:Int):Null<IfcStepEntity> return entities.get(id);

  /** Return all raw STEP entities matching `typeName` (case-insensitive). */
  public function entitiesOfType(typeName:String):Array<IfcStepEntity> {
    final target = typeName.toUpperCase();
    final result:Array<IfcStepEntity> = [];
    for (entity in orderedEntities) {
      if (entity.typeName == target) result.push(entity);
    }
    return result;
  }

  /** Return typed elements matching `entityType` (case-insensitive). */
  public function elementsOfType(entityType:String):Array<IfcElementInfo> {
    final target = entityType.toUpperCase();
    final result:Array<IfcElementInfo> = [];
    for (el in elements) {
      if (el.entityType == target) result.push(el);
    }
    return result;
  }

  public function walls():Array<IfcElementInfo> {
    final result:Array<IfcElementInfo> = [];
    for (el in elements) {
      if (el.entityType == "IFCWALL" || el.entityType == "IFCWALLSTANDARDCASE") result.push(el);
    }
    return result;
  }

  public function doors():Array<IfcElementInfo> return elementsOfType("IFCDOOR");
  public function windows():Array<IfcElementInfo> return elementsOfType("IFCWINDOW");
  public function openings():Array<IfcElementInfo> return elementsOfType("IFCOPENINGELEMENT");
  public function slabs():Array<IfcElementInfo> return elementsOfType("IFCSLAB");
  public function roofs():Array<IfcElementInfo> return elementsOfType("IFCROOF");

  public function stairs():Array<IfcElementInfo> {
    final result:Array<IfcElementInfo> = [];
    for (el in elements) {
      if (el.entityType == "IFCSTAIR" || el.entityType == "IFCSTAIRFLIGHT") result.push(el);
    }
    return result;
  }

  public function spaces():Array<IfcElementInfo> return elementsOfType("IFCSPACE");

  /** Lookup a typed element by STEP entity ID. */
  public function elementById(entityId:Int):Null<IfcElementInfo> return elementByIdMap.get(entityId);

  /** Lookup a typed element by IFC GlobalId. */
  public function elementByGlobalId(globalId:String):Null<IfcElementInfo> return elementByGlobalIdMap.get(globalId);

  /** Return all elements belonging to the storey with `storeyName`. */
  public function elementsInStorey(storeyName:String):Array<IfcElementInfo> {
    final result:Array<IfcElementInfo> = [];
    for (el in elements) {
      if (el.storeyName == storeyName) result.push(el);
    }
    return result;
  }

  /** Return attached property sets for `entityId` (empty array if none). */
  public function getPropertySets(entityId:Int):Array<IfcPropertySetInfo>
    return propertySetsByElement.get(entityId) ?? [];

  /** Return attached quantity sets for `entityId` (empty array if none). */
  public function getQuantities(entityId:Int):Array<IfcQuantitySetInfo>
    return quantitiesByElement.get(entityId) ?? [];

  /** Run structural, reference, GlobalId, and containment validation checks. */
  public function validate():Array<IfcValidationIssue> {
    final issues:Array<IfcValidationIssue> = [];
    for (issue in parseIssues) issues.push(issue);

    if (!hasHeaderSection) {
      issues.push(IfcValidationIssue(Error, MissingHeader, null, "Missing STEP HEADER section"));
    } else {
      if (!hasFileDescription) {
        issues.push(IfcValidationIssue(Error, MissingHeader, null, "Missing FILE_DESCRIPTION in HEADER"));
      }
      if (!hasFileName) {
        issues.push(IfcValidationIssue(Error, MissingHeader, null, "Missing FILE_NAME in HEADER"));
      }
    }
    if (!hasFileSchema || header.schemas.length == 0 || header.schemas[0].trim() == "") {
      issues.push(IfcValidationIssue(Error, MissingSchema, null, "Missing FILE_SCHEMA declaration"));
    }

    // Dangling entity reference check.
    for (entity in orderedEntities) {
      for (arg in entity.args) {
        checkValueRefs(entity.id, arg, issues);
      }
    }

    // Duplicate GlobalId check across rooted entities.
    final seenGuids = Map<String, Int>();
    for (entity in orderedEntities) {
      if (!IfcReader.isRootEntity(entity.typeName)) continue;
      final guid = IfcReader.strArg(entity.args, 0);
      if (guid == null || guid == "") continue;
      final firstId = seenGuids.get(guid);
      if (firstId != null) {
        issues.push(IfcValidationIssue(Error, DuplicateGlobalId, entity.id,
          'Duplicate GlobalId "$guid" on #${entity.id} (already used by #$firstId)'));
      } else {
        seenGuids.set(guid, entity.id);
      }
    }

    // Spatial hierarchy sanity checks.
    if (project == null) {
      issues.push(IfcValidationIssue(Warning, InvalidHierarchy, null, "Document is missing IFCPROJECT"));
    }
    for (storey in storeys) {
      if (storey.parentId == null) {
        issues.push(IfcValidationIssue(Warning, InvalidHierarchy, storey.entityId,
          'IFCBUILDINGSTOREY #${storey.entityId} "${storey.name}" is not aggregated under a building'));
      }
    }

    // Uncontained physical elements check.
    for (el in elements) {
      if (el.entityType == "IFCSPACE") {
        if (!aggregatedParentByChild.exists(el.entityId)) {
          issues.push(IfcValidationIssue(Warning, UncontainedElement, el.entityId,
            'IFCSPACE #${el.entityId} "${el.name}" is not aggregated under a spatial structure'));
        }
        continue;
      }
      if (el.entityType == "IFCOPENINGELEMENT") {
        if (!voidsByOpening.exists(el.entityId)) {
          issues.push(IfcValidationIssue(Warning, UncontainedElement, el.entityId,
            'IFCOPENINGELEMENT #${el.entityId} "${el.name}" is not linked by IFCRELVOIDSELEMENT'));
        }
        continue;
      }
      final hosted = containedIds.exists(el.entityId)
        || aggregatedParentByChild.exists(el.entityId)
        || isFilledOpeningTarget(el.entityId);
      if (!hosted) {
        issues.push(IfcValidationIssue(Warning, UncontainedElement, el.entityId,
          '${el.entityType} #${el.entityId} "${el.name}" is not contained in any storey or host'));
      }
    }

    return issues;
  }

  function isFilledOpeningTarget(entityId:Int):Bool {
    for (target in fillsByOpening) {
      if (target == entityId) return true;
    }
    return false;
  }

  function checkValueRefs(ownerId:Int, value:IfcStepValue, issues:Array<IfcValidationIssue>):Void {
    switch value {
      case Ref(targetId):
        if (!entities.exists(targetId)) {
          issues.push(IfcValidationIssue(Error, DanglingReference, ownerId,
            'Entity #$ownerId references missing entity #$targetId'));
        }
      case List(items):
        for (item in items) checkValueRefs(ownerId, item, issues);
      case Typed(_, inner):
        checkValueRefs(ownerId, inner, issues);
      default:
    }
  }
}

/** Pure-data, Wasm-safe ISO 10303-21 STEP / IFC4 reader. */
class IfcReader {
  /** Parse IFC4 STEP text into a queryable `IfcDocument`. Never throws on malformed input. */
  public static function parse(source:String):Result<IfcDocument, BimError> {
    final parsed = try IfcStepParser.parse(source);
    return Ok(buildDocument(parsed));
  }

  /** Read and parse an IFC4 STEP file from `path`. */
  public static function readFile(path:String):Result<IfcDocument, BimError> {
    if (path.trim() == "") return Err(BimError("IFC file path must not be empty"));
    return switch std.fs.Files.readText(path) {
      case Ok(text): parse(text);
      case Err(error): Err(BimError('Could not read IFC file $path: ${error.describe()}'));
    };
  }

  static function buildDocument(parsed:IfcParsedStep):IfcDocument {
    final headerParsed = parseHeader(parsed.headers);
    final entities = Map<Int, IfcStepEntity>();
    final orderedEntities:Array<IfcStepEntity> = [];
    final parseIssues:Array<IfcValidationIssue> = [];

    for (entity in parsed.entities) {
      if (entities.exists(entity.id)) {
        parseIssues.push(IfcValidationIssue(Error, DuplicateEntityId, entity.id,
          'Duplicate entity ID #${entity.id} (${entity.typeName})'));
        continue;
      }
      entities.set(entity.id, entity);
      orderedEntities.push(entity);
    }

    // Collect relationship maps.
    final aggregatedChildren = Map<Int, Array<Int>>();
    final aggregatedParentByChild = Map<Int, Int>();
    final spatialContained = Map<Int, Array<Int>>();
    final storeyByElement = Map<Int, Int>();
    final containedIds = Map<Int, Bool>();
    final voidsByOpening = Map<Int, Int>();
    final fillsByOpening = Map<Int, Int>();
    final propertySetsByElement = Map<Int, Array<IfcPropertySetInfo>>();
    final quantitiesByElement = Map<Int, Array<IfcQuantitySetInfo>>();

    for (entity in orderedEntities) {
      switch entity.typeName {
        case "IFCRELAGGREGATES":
          final parentId = refArg(entity.args, 4);
          final children = refListArg(entity.args, 5);
          if (parentId != null) {
            final bucket = aggregatedChildren.get(parentId) ?? [];
            for (cid in children) {
              bucket.push(cid);
              aggregatedParentByChild.set(cid, parentId);
            }
            aggregatedChildren.set(parentId, bucket);
          }
        case "IFCRELCONTAINEDINSPATIALSTRUCTURE":
          final related = refListArg(entity.args, 4);
          final structureId = refArg(entity.args, 5);
          if (structureId != null) {
            final bucket = spatialContained.get(structureId) ?? [];
            for (eid in related) {
              bucket.push(eid);
              containedIds.set(eid, true);
              storeyByElement.set(eid, structureId);
            }
            spatialContained.set(structureId, bucket);
          }
        case "IFCRELVOIDSELEMENT":
          final hostId = refArg(entity.args, 4);
          final openingId = refArg(entity.args, 5);
          if (hostId != null && openingId != null) voidsByOpening.set(openingId, hostId);
        case "IFCRELFILLSELEMENT":
          final openingId = refArg(entity.args, 4);
          final fillingId = refArg(entity.args, 5);
          if (openingId != null && fillingId != null) fillsByOpening.set(openingId, fillingId);
        case "IFCRELDEFINESBYPROPERTIES":
          final targets = refListArg(entity.args, 4);
          final defId = refArg(entity.args, 5);
          if (defId != null) {
            final defEntity = entities.get(defId);
            if (defEntity != null && defEntity.typeName == "IFCPROPERTYSET") {
              final pset = parsePropertySet(defEntity, entities);
              for (tid in targets) {
                final list = propertySetsByElement.get(tid);
                if (list == null) propertySetsByElement.set(tid, [pset]);
                else list.push(pset);
              }
            } else if (defEntity != null && defEntity.typeName == "IFCELEMENTQUANTITY") {
              final qto = parseQuantitySet(defEntity, entities);
              for (tid in targets) {
                final list = quantitiesByElement.get(tid);
                if (list == null) quantitiesByElement.set(tid, [qto]);
                else list.push(qto);
              }
            }
          }
        default:
      }
    }

    // Build spatial nodes.
    var project:Null<IfcSpatialInfo> = null;
    final sites:Array<IfcSpatialInfo> = [];
    final buildings:Array<IfcSpatialInfo> = [];
    final storeys:Array<IfcSpatialInfo> = [];
    final storeyNameById = Map<Int, String>();

    for (entity in orderedEntities) {
      if (!isSpatialEntity(entity.typeName)) continue;
      final isStorey = entity.typeName == "IFCBUILDINGSTOREY";
      final name = strArg(entity.args, 2) ?? "";
      if (isStorey) storeyNameById.set(entity.id, name);
      final node = IfcSpatialInfo(entity.id,
        entity.typeName,
        strArg(entity.args, 0) ?? "",
        name,
        strArg(entity.args, 3),
        strArg(entity.args, 4),
        strArg(entity.args, 7),
        isStorey ? floatArg(entity.args, 9) : null,
        aggregatedParentByChild.get(entity.id),
        aggregatedChildren.get(entity.id) ?? [],
        spatialContained.get(entity.id) ?? []);
      switch entity.typeName {
        case "IFCPROJECT": if (project == null) project = node;
        case "IFCSITE": sites.push(node);
        case "IFCBUILDING": buildings.push(node);
        case "IFCBUILDINGSTOREY": storeys.push(node);
        default:
      }
    }

    // Build typed element summaries.
    final elements:Array<IfcElementInfo> = [];
    for (entity in orderedEntities) {
      if (!isElementEntity(entity.typeName)) continue;
      final hostId = if (entity.typeName == "IFCOPENINGELEMENT") voidsByOpening.get(entity.id)
        else aggregatedParentByChild.get(entity.id);
      final storeyId = resolveStoreyId(entity.id, storeyByElement, aggregatedParentByChild,
        voidsByOpening, storeyNameById);
      final storeyName = storeyId == null ? null : storeyNameById.get(storeyId);
      elements.push(IfcElementInfo(entity.id,
        entity.typeName,
        strArg(entity.args, 0) ?? "",
        strArg(entity.args, 2) ?? "",
        strArg(entity.args, 3),
        strArg(entity.args, 4),
        strArg(entity.args, 7),
        storeyId,
        storeyName,
        predefinedTypeFor(entity),
        hostId,
        propertySetsByElement.get(entity.id) ?? [],
        quantitiesByElement.get(entity.id) ?? []));
    }

    return IfcDocument({
      header: headerParsed.info,
      entities: entities,
      orderedEntities: orderedEntities,
      project: project,
      sites: sites,
      buildings: buildings,
      storeys: storeys,
      elements: elements,
      propertySetsByElement: propertySetsByElement,
      quantitiesByElement: quantitiesByElement,
      voidsByOpening: voidsByOpening,
      fillsByOpening: fillsByOpening,
      parseIssues: parseIssues,
      hasHeaderSection: parsed.hasHeader,
      hasFileDescription: headerParsed.hasDesc,
      hasFileName: headerParsed.hasName,
      hasFileSchema: headerParsed.hasSchema,
      containedIds: containedIds,
      aggregatedParentByChild: aggregatedParentByChild
    });
  }

  static function resolveStoreyId(entityId:Int,
      storeyByElement:Map<Int, Int>,
      aggregatedParentByChild:Map<Int, Int>,
      voidsByOpening:Map<Int, Int>,
      storeyNameById:Map<Int, String>):Null<Int> {
    var current:Null<Int> = entityId;
    var depth = 0;
    while (current != null && depth < 16) {
      final direct = storeyByElement.get(current);
      if (direct != null && storeyNameById.exists(direct)) return direct;
      final voidHost = voidsByOpening.get(current);
      if (voidHost != null) {
        current = voidHost;
        depth++;
        continue;
      }
      final parent = aggregatedParentByChild.get(current);
      if (parent != null) {
        if (storeyNameById.exists(parent)) return parent;
        current = parent;
        depth++;
        continue;
      }
      break;
    }
    return null;
  }

  static function parseHeader(entries:Array<IfcHeaderEntry>):{
    info:IfcHeaderInfo,
    hasDesc:Bool,
    hasName:Bool,
    hasSchema:Bool
  } {
    var hasDesc = false;
    var hasName = false;
    var hasSchema = false;
    var description:Array<String> = [];
    var implementationLevel = "";
    var fileName = "";
    var timestamp = "";
    var authors:Array<String> = [];
    var organizations:Array<String> = [];
    var preprocessorVersion = "";
    var originatingSystem = "";
    var authorization = "";
    var schemas:Array<String> = [];

    for (entry in entries) {
      switch entry.typeName {
        case "FILE_DESCRIPTION":
          hasDesc = true;
          description = strListArg(entry.args, 0);
          implementationLevel = strArg(entry.args, 1) ?? "";
        case "FILE_NAME":
          hasName = true;
          fileName = strArg(entry.args, 0) ?? "";
          timestamp = strArg(entry.args, 1) ?? "";
          authors = strListArg(entry.args, 2);
          organizations = strListArg(entry.args, 3);
          preprocessorVersion = strArg(entry.args, 4) ?? "";
          originatingSystem = strArg(entry.args, 5) ?? "";
          authorization = strArg(entry.args, 6) ?? "";
        case "FILE_SCHEMA":
          hasSchema = true;
          schemas = strListArg(entry.args, 0);
        default:
      }
    }

    return {
      info: IfcHeaderInfo(description, implementationLevel, fileName, timestamp, authors, organizations,
        preprocessorVersion, originatingSystem, authorization, schemas),
      hasDesc: hasDesc,
      hasName: hasName,
      hasSchema: hasSchema
    };
  }

  static function parsePropertySet(pset:IfcStepEntity, entities:Map<Int, IfcStepEntity>):IfcPropertySetInfo {
    final properties:Array<IfcPropertyInfo> = [];
    for (propId in refListArg(pset.args, 4)) {
      final propEntity = entities.get(propId);
      if (propEntity == null || propEntity.typeName != "IFCPROPERTYSINGLEVALUE") continue;
      final name = strArg(propEntity.args, 0) ?? "";
      final desc = strArg(propEntity.args, 1);
      final rawVal = propEntity.args.length > 2 ? propEntity.args[2] : NullVal;
      properties.push(IfcPropertyInfo(name, desc, decodePropertyValue(rawVal)));
    }
    return IfcPropertySetInfo(pset.id, strArg(pset.args, 0) ?? "", strArg(pset.args, 2) ?? "", properties);
  }

  static function decodePropertyValue(value:IfcStepValue):IfcReadPropertyValue {
    return switch value {
      case NullVal | Derived: NullVal;
      case Str(s): Text(s);
      case BoolVal(b): Boolean(b);
      case Integer(n): Integer(n);
      case Real(x): Real(x);
      case EnumVal(e): EnumVal(e);
      case Typed(typeName, inner):
        switch typeName {
          case "IFCTEXT": switch inner {
              case Str(s): Text(s);
              default: Raw(formatStepValue(value));
            };
          case "IFCLABEL" | "IFCIDENTIFIER": switch inner {
              case Str(s): Label(s);
              default: Raw(formatStepValue(value));
            };
          case "IFCBOOLEAN" | "IFCLOGICAL": switch inner {
              case BoolVal(b): Boolean(b);
              case UnknownLogical: NullVal;
              default: Raw(formatStepValue(value));
            };
          case "IFCINTEGER" | "IFCCOUNTMEASURE": switch inner {
              case Integer(n): Integer(n);
              default: Raw(formatStepValue(value));
            };
          case "IFCREAL" | "IFCRATIOMEASURE" | "IFCPOSITIVERATIOMEASURE":
            final n = toFloat(inner);
            n == null ? Raw(formatStepValue(value)) : Real(n);
          case "IFCLENGTHMEASURE" | "IFCPOSITIVELENGTHMEASURE":
            final n = toFloat(inner);
            n == null ? Raw(formatStepValue(value)) : LengthM(n);
          case "IFCAREAMEASURE":
            final n = toFloat(inner);
            n == null ? Raw(formatStepValue(value)) : AreaM2(n);
          case "IFCVOLUMEMEASURE":
            final n = toFloat(inner);
            n == null ? Raw(formatStepValue(value)) : VolumeM3(n);
          case "IFCPLANEANGLEMEASURE":
            final n = toFloat(inner);
            n == null ? Raw(formatStepValue(value)) : AngleRad(n);
          default: Raw(formatStepValue(value));
        };
      default: Raw(formatStepValue(value));
    };
  }

  static function parseQuantitySet(qto:IfcStepEntity, entities:Map<Int, IfcStepEntity>):IfcQuantitySetInfo {
    final quantities:Array<IfcQuantityInfo> = [];
    for (qid in refListArg(qto.args, 5)) {
      final qEntity = entities.get(qid);
      if (qEntity == null) continue;
      final kind:IfcQuantityKind = switch qEntity.typeName {
        case "IFCQUANTITYLENGTH": Length;
        case "IFCQUANTITYAREA": Area;
        case "IFCQUANTITYVOLUME": Volume;
        case "IFCQUANTITYWEIGHT": Weight;
        case "IFCQUANTITYCOUNT": Count;
        case "IFCQUANTITYTIME": Time;
        default: Other(qEntity.typeName);
      };
      final value = floatArg(qEntity.args, 3);
      if (value == null) continue;
      final unitRef = refArg(qEntity.args, 2);
      final unitName = unitRef == null ? null : unitLabel(unitRef, entities);
      quantities.push(IfcQuantityInfo(strArg(qEntity.args, 0) ?? "", kind, value, unitName));
    }
    return IfcQuantitySetInfo(qto.id, strArg(qto.args, 0) ?? "", strArg(qto.args, 2) ?? "",
      strArg(qto.args, 4), quantities);
  }

  static function unitLabel(unitId:Int, entities:Map<Int, IfcStepEntity>):Null<String> {
    final unit = entities.get(unitId);
    if (unit == null) return null;
    if (unit.typeName == "IFCSIUNIT") {
      final prefix = enumArg(unit.args, 2);
      final name = enumArg(unit.args, 3);
      if (name != null) return prefix == null ? name : prefix + "_" + name;
    }
    return unit.typeName;
  }

  static function predefinedTypeFor(entity:IfcStepEntity):Null<String> {
    return switch entity.typeName {
      case "IFCDOOR" | "IFCWINDOW" | "IFCMECHANICALFASTENER": enumArg(entity.args, 10);
      case "IFCSPACE": enumArg(entity.args, 9);
      default: enumArg(entity.args, 8);
    };
  }

  static function isSpatialEntity(typeName:String):Bool return switch typeName {
    case "IFCPROJECT" | "IFCSITE" | "IFCBUILDING" | "IFCBUILDINGSTOREY": true;
    default: false;
  };

  static function isElementEntity(typeName:String):Bool return switch typeName {
    case "IFCWALL" | "IFCWALLSTANDARDCASE" | "IFCDOOR" | "IFCWINDOW" | "IFCOPENINGELEMENT"
      | "IFCSLAB" | "IFCROOF" | "IFCSTAIR" | "IFCSTAIRFLIGHT" | "IFCMEMBER" | "IFCBEAM"
      | "IFCCOLUMN" | "IFCPLATE" | "IFCPIPESEGMENT" | "IFCDUCTSEGMENT"
      | "IFCCABLECARRIERSEGMENT" | "IFCFURNISHINGELEMENT" | "IFCFURNITURE"
      | "IFCMECHANICALFASTENER" | "IFCBUILDINGELEMENTPART" | "IFCCOVERING"
      | "IFCFOOTING" | "IFCSPACE": true;
    default: false;
  };

  internal static function isRootEntity(typeName:String):Bool {
    if (isSpatialEntity(typeName) || isElementEntity(typeName)) return true;
    return switch typeName {
      case "IFCDOORTYPE" | "IFCWINDOWTYPE" | "IFCWALLTYPE" | "IFCSLABTYPE"
        | "IFCPROPERTYSET" | "IFCELEMENTQUANTITY"
        | "IFCRELAGGREGATES" | "IFCRELCONTAINEDINSPATIALSTRUCTURE"
        | "IFCRELVOIDSELEMENT" | "IFCRELFILLSELEMENT"
        | "IFCRELDEFINESBYPROPERTIES" | "IFCRELDEFINESBYTYPE"
        | "IFCRELASSOCIATESMATERIAL": true;
      default: false;
    };
  }

  internal static function strArg(args:Array<IfcStepValue>, index:Int):Null<String> {
    if (index < 0 || index >= args.length) return null;
    return switch args[index] {
      case Str(s): s;
      default: null;
    };
  }

  static function strListArg(args:Array<IfcStepValue>, index:Int):Array<String> {
    final result:Array<String> = [];
    if (index < 0 || index >= args.length) return result;
    switch args[index] {
      case List(items):
        for (item in items) {
          if (item is Str(s)) result.push(s);
        }
      case Str(s): result.push(s);
      default:
    }
    return result;
  }

  internal static function refArg(args:Array<IfcStepValue>, index:Int):Null<Int> {
    if (index < 0 || index >= args.length) return null;
    return switch args[index] {
      case Ref(id): id;
      default: null;
    };
  }

  internal static function refListArg(args:Array<IfcStepValue>, index:Int):Array<Int> {
    final result:Array<Int> = [];
    if (index < 0 || index >= args.length) return result;
    switch args[index] {
      case List(items):
        for (item in items) {
          if (item is Ref(id)) result.push(id);
        }
      case Ref(id): result.push(id);
      default:
    }
    return result;
  }

  internal static function enumArg(args:Array<IfcStepValue>, index:Int):Null<String> {
    if (index < 0 || index >= args.length) return null;
    return switch args[index] {
      case EnumVal(name): name;
      default: null;
    };
  }

  internal static function floatArg(args:Array<IfcStepValue>, index:Int):Null<Float> {
    if (index < 0 || index >= args.length) return null;
    return toFloat(args[index]);
  }

  internal static function toFloat(value:IfcStepValue):Null<Float> return switch value {
    case Real(x): x;
    case Integer(n): n.toFloat();
    default: null;
  };

  static function formatStepValue(value:IfcStepValue):String return switch value {
    case NullVal: "$";
    case Derived: "*";
    case Integer(n): '$n';
    case Real(x): '$x';
    case Str(s): "'" + s + "'";
    case EnumVal(e): "." + e + ".";
    case BoolVal(b): b ? ".T." : ".F.";
    case UnknownLogical: ".U.";
    case Ref(id): "#" + id;
    case List(items): "(" + [for (it in items) formatStepValue(it)].join(",") + ")";
    case Typed(t, inner): t + "(" + formatStepValue(inner) + ")";
  };
}
