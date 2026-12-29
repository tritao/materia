package aec.web;

import aec.web.AecWebJson.round2;
import materia.bim.IfcReader;
import materia.bim.IfcReader.IfcDocument;
import materia.bim.IfcReader.IfcIssueKind;
import materia.bim.IfcReader.IfcSpatialInfo;
import materia.bim.IfcReaderGeometry;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.Format;

/** One inspected IFC file: the full op report plus the digest embedded in handover bundles. */
internal typedef IfcInspection = {
  final fullJson:JsonValue;
  final summaryJson:JsonValue;
  final summaryLine:String;
}

/**
 * Offline IFC4 STEP inspection via `materia.bim.IfcReader`: header, spatial tree, element counts,
 * and validation diagnostics.
 */
internal class AecWebIfc {
  /** Parse and validate `source`; parse failures are reported as one `parse_error` diagnostic. */
  public static function inspect(source:String, fileName:Null<String>, strictWarnings:Bool,
      includeMeshes:Bool = true):IfcInspection {
    final uploadName = fileName != null && fileName.trim() != "" ? fileName.trim() : null;
    return switch IfcReader.parse(source) {
      case Ok(doc): inspectDocument(doc, uploadName, strictWarnings, includeMeshes);
      case Err(err): parseFailure(err.message, uploadName);
    };
  }

  static function inspectDocument(doc:IfcDocument, uploadName:Null<String>, strictWarnings:Bool,
      includeMeshes:Bool):IfcInspection {
    final issues = doc.validate();
    var errorCount = 0;
    var warningCount = 0;
    final diagnosticsJson:Array<JsonValue> = [];
    for (issue in issues) {
      final sev = switch issue.severity {
        case Error:
          errorCount++;
          "error";
        case Warning:
          warningCount++;
          "warning";
      };
      diagnosticsJson.push(Object(JsonObject.of([
        JsonField("severity", Text(sev)),
        JsonField("kind", Text(ifcIssueKindName(issue.kind))),
        JsonField("entityId", issue.entityId == null ? Null : Integer(issue.entityId)),
        JsonField("message", Text(issue.message))
      ])));
    }

    final storeysJson:Array<JsonValue> = [for (st in doc.storeys) Object(JsonObject.of([
      JsonField("entityId", Integer(st.entityId)),
      JsonField("name", Text(st.name)),
      JsonField("globalId", Text(st.globalId)),
      JsonField("elevation", st.elevation == null ? Null : Number(round2(st.elevation))),
      JsonField("elementCount", Integer(st.containedElementIds.length))
    ]))];
    final storeyNamesJson:Array<JsonValue> = [for (st in doc.storeys) Text(st.name)];

    final psetCount = doc.entitiesOfType("IFCPROPERTYSET").length;
    final qtoCount = doc.entitiesOfType("IFCELEMENTQUANTITY").length;
    final schema = doc.schema();
    final ok = errorCount == 0 && (!strictWarnings || warningCount == 0);
    final displayFileName = doc.header.fileName != "" ? doc.header.fileName : (uploadName ?? "model.ifc");

    final summaryJson = Object(JsonObject.of([
      JsonField("ok", Bool(ok)),
      JsonField("parsed", Bool(true)),
      JsonField("schema", Text(schema)),
      JsonField("entityCount", Integer(doc.entityCount())),
      JsonField("storeyCount", Integer(doc.storeys.length)),
      JsonField("elementCount", Integer(doc.elements.length)),
      JsonField("propertySetCount", Integer(psetCount)),
      JsonField("quantitySetCount", Integer(qtoCount)),
      JsonField("errorCount", Integer(errorCount)),
      JsonField("warningCount", Integer(warningCount)),
      JsonField("diagnostics", List(diagnosticsJson))
    ]));
    final meshesJson:Array<JsonValue> = includeMeshes ? extractMeshesJson(doc) : [];
    final fullJson = Object(JsonObject.of([
      JsonField("ok", Bool(ok)),
      JsonField("parsed", Bool(true)),
      JsonField("schema", Text(schema)),
      JsonField("fileName", Text(displayFileName)),
      JsonField("uploadedFileName", uploadName == null ? Null : Text(uploadName)),
      JsonField("timestamp", Text(doc.header.timestamp)),
      JsonField("author", Text(doc.header.authors.join(", "))),
      JsonField("organization", Text(doc.header.organizations.join(", "))),
      JsonField("originatingSystem", Text(doc.header.originatingSystem)),
      JsonField("entityCount", Integer(doc.entityCount())),
      JsonField("project", doc.project == null ? Null : spatialNodeJson(doc.project)),
      JsonField("sites", List([for (s in doc.sites) spatialNodeJson(s)])),
      JsonField("buildings", List([for (b in doc.buildings) spatialNodeJson(b)])),
      JsonField("storeys", List(storeysJson)),
      JsonField("storeyNames", List(storeyNamesJson)),
      JsonField("elementCount", Integer(doc.elements.length)),
      JsonField("elementCounts", List(elementCountsJson(doc))),
      JsonField("propertySetCount", Integer(psetCount)),
      JsonField("quantitySetCount", Integer(qtoCount)),
      JsonField("errorCount", Integer(errorCount)),
      JsonField("warningCount", Integer(warningCount)),
      JsonField("diagnostics", List(diagnosticsJson)),
      JsonField("meshes", List(meshesJson))
    ]));
    final statusWord = ok ? "PASS" : "FAIL";
    final summaryLine = 'IFC4 Self-Check: $statusWord (schema=${schema != "" ? schema : "unknown"}, '
      + '${doc.entityCount()} entities, ${doc.storeys.length} storey(s), ${doc.elements.length} element(s), '
      + '$errorCount error(s), $warningCount warning(s))';
    return {fullJson: fullJson, summaryJson: summaryJson, summaryLine: summaryLine};
  }

  static function parseFailure(message:String, uploadName:Null<String>):IfcInspection {
    final diagJson = Object(JsonObject.of([
      JsonField("severity", Text("error")),
      JsonField("kind", Text("parse_error")),
      JsonField("entityId", Null),
      JsonField("message", Text(message))
    ]));
    final displayName = uploadName ?? "model.ifc";
    final summaryJson = Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("parsed", Bool(false)),
      JsonField("schema", Text("")),
      JsonField("entityCount", Integer(0)),
      JsonField("storeyCount", Integer(0)),
      JsonField("elementCount", Integer(0)),
      JsonField("propertySetCount", Integer(0)),
      JsonField("quantitySetCount", Integer(0)),
      JsonField("errorCount", Integer(1)),
      JsonField("warningCount", Integer(0)),
      JsonField("diagnostics", List([diagJson]))
    ]));
    final fullJson = Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("parsed", Bool(false)),
      JsonField("schema", Text("")),
      JsonField("fileName", Text(displayName)),
      JsonField("uploadedFileName", uploadName == null ? Null : Text(uploadName)),
      JsonField("timestamp", Text("")),
      JsonField("author", Text("")),
      JsonField("organization", Text("")),
      JsonField("originatingSystem", Text("")),
      JsonField("entityCount", Integer(0)),
      JsonField("project", Null),
      JsonField("sites", List([])),
      JsonField("buildings", List([])),
      JsonField("storeys", List([])),
      JsonField("storeyNames", List([])),
      JsonField("elementCount", Integer(0)),
      JsonField("elementCounts", List([])),
      JsonField("propertySetCount", Integer(0)),
      JsonField("quantitySetCount", Integer(0)),
      JsonField("errorCount", Integer(1)),
      JsonField("warningCount", Integer(0)),
      JsonField("diagnostics", List([diagJson]))
    ]));
    return {
      fullJson: fullJson,
      summaryJson: summaryJson,
      summaryLine: 'IFC4 Self-Check: FAIL (parse error: $message)'
    };
  }

  static function spatialNodeJson(node:IfcSpatialInfo):JsonValue {
    return Object(JsonObject.of([
      JsonField("entityId", Integer(node.entityId)),
      JsonField("name", Text(node.name)),
      JsonField("globalId", Text(node.globalId))
    ]));
  }

  static function elementCountsJson(doc:IfcDocument):Array<JsonValue> {
    final typeCounts = Map<String, Int>();
    for (el in doc.elements) {
      typeCounts.set(el.entityType, (typeCounts.get(el.entityType) ?? 0) + 1);
    }
    final countPairs = [for (entityType => count in typeCounts) {entityType: entityType, count: count}];
    countPairs.sort((a, b) -> std.Comparison.compare(a.entityType, b.entityType));
    return [for (p in countPairs) Object(JsonObject.of([
      JsonField("entityType", Text(p.entityType)),
      JsonField("count", Integer(p.count))
    ]))];
  }

  static function extractMeshesJson(doc:IfcDocument):Array<JsonValue> {
    final geo = IfcReaderGeometry.extract(doc);
    final out:Array<JsonValue> = [];
    for (m in geo.meshes) {
      if (m.positions.length == 0 || m.indices.length == 0) continue;
      final positionsMm:Array<JsonValue> = [for (v in m.positions) Number(round2(v * 1000.0))];
      final indicesJson:Array<JsonValue> = [for (idx in m.indices) Integer(idx)];
      final rawHex = Format.hex(m.colorHex & 0xFFFFFF);
      final paddedHex = rawHex.length >= 6 ? rawHex : ("000000".substr(0, 6 - rawHex.length) + rawHex);
      out.push(Object(JsonObject.of([
        JsonField("id", Text('ifc:#${m.entityId}')),
        JsonField("label", Text(m.name != "" ? m.name : m.entityType)),
        JsonField("kind", Text(m.entityType)),
        JsonField("layer", Text("architecture")),
        JsonField("storey", Text(m.storeyName ?? "")),
        JsonField("color", Text('#$paddedHex')),
        JsonField("opacity", Number(round2(m.opacity))),
        JsonField("positions", List(positionsMm)),
        JsonField("indices", List(indicesJson))
      ])));
    }
    return out;
  }

  static function ifcIssueKindName(kind:IfcIssueKind):String return switch kind {
    case MissingHeader: "missing_header";
    case MissingSchema: "missing_schema";
    case DuplicateEntityId: "duplicate_entity_id";
    case DanglingReference: "dangling_reference";
    case DuplicateGlobalId: "duplicate_global_id";
    case UncontainedElement: "uncontained_element";
    case InvalidHierarchy: "invalid_hierarchy";
  };
}
