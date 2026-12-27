package projectkit.authoring;

import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Normalized BOM entry extracted from an ADR-006 `EvaluatedAssembly`. */
typedef BlueprintBomEntry = {
  final partNumber:String;
  final description:String;
  final quantity:Float;
  final unit:String;
  final kind:String;
  final usePath:String;
  final typeId:Null<String>;
  final manufacturer:Null<String>;
  final fingerprint:String;
}

private typedef RolledProcurementLine = {
  final partNumber:String;
  final description:String;
  final quantity:Float;
  final unit:String;
  final typeId:Null<String>;
  final manufacturer:Null<String>;
  final fingerprint:String;
  final uses:Array<{kind:String, path:String, quantity:Float, unit:String}>;
}

/**
 * Single source of truth for converting an ADR-006 `EvaluatedAssembly` into schema-v1
 * `machinekit.bom` entries and JSON documents.
 *
 * Shared by Layer-5 `componentkit.commands.BlueprintAssemblyExport` (desktop app, headless CLI,
 * and MCP) and Layer-6 `machinekit.assembly.BlueprintBom` so every exporter emits byte-for-byte
 * identical schema-v1 `machinekit.bom` JSON without pulling Layer-6 `machinekit` into lower layers.
 */
class BlueprintBomDocument {
  /** Normalize a blueprint BOM unit label to the canonical `machinekit.bom` v1 unit enum. */
  public static function normalizeUnit(unit:String):Result<String, String> {
    return switch unit.trim().toLowerCase() {
      case "m", "meter", "metre", "meters", "metres": Ok("m");
      case "m2", "sqm": Ok("m2");
      case "kg": Ok("kg");
      case "l", "liter", "litre": Ok("l");
      case "piece", "ea", "kit", "set", "pair", "box", "pack", "spool", "roll", "sheet", "jug", "pail", "cyl",
        "cylinder", "tube", "bottle", "bag", "":
        Ok("piece");
      case other:
        Err('Unsupported blueprint BOM unit "$other"');
    };
  }

  /** Canonical `machinekit.bom-revision` SHA-256 fingerprint (matches `machinekit.component.BomRevision`). */
  public static function revisionFingerprint(key:String, generatorVersion:Int = 1):String {
    if (key == null || key == "" || generatorVersion < 1) {
      throw "Revision requires an exact key and positive generator version";
    }
    return Sha256.digest(Bytes.ofString('machinekit.bom-revision|$generatorVersion|${key.byteLength()}:$key'))
      .toHex();
  }

  /** Validate `evaluated` and extract normalized schema-v1 BOM entries. */
  public static function extractEntries(machineId:String,
      evaluated:EvaluatedAssembly):Result<Array<BlueprintBomEntry>, String> {
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err('Blueprint assembly "$machineId" has evaluation errors: ' + errors.join("; "));
    }
    if (evaluated.unresolved.length > 0) {
      final missing = [for (u in evaluated.unresolved) '${u.id}(${u.componentId ?? u.alias})'];
      return Err('Blueprint assembly "$machineId" has unresolved occurrences: ' + missing.join(", "));
    }
    final out:Array<BlueprintBomEntry> = [];
    for (line in evaluated.billOfMaterials()) {
      if (!Math.isFinite(line.quantity) || line.quantity <= 0.0) {
        return Err('BOM measure for "${line.partNumber}" must be finite and positive');
      }
      final unit = try normalizeUnit(line.unit);
      if (line.manufacturer != null && line.manufacturer.trim() == "") {
        return Err("Manufacturer cannot be blank");
      }
      final firstOcc = line.sources.length > 0 ? evaluated.occurrence(line.sources[0]) : null;
      final kind = firstOcc != null ? "member" : "inventory";
      final usePath = firstOcc != null
        ? line.sources.join(",")
        : "@inventory/" + (line.sources.length > 0 ? line.sources[0] : line.partNumber);
      final typeId = firstOcc?.descriptor?.id;
      final fingerprint = (firstOcc != null && line.sources.length == 1 && firstOcc.hash != null)
        ? firstOcc.hash
        : revisionFingerprint([
          "blueprint",
          line.partNumber,
          line.description,
          line.unit,
          line.category,
          line.manufacturer ?? ""
        ].join("|"), 1);
      out.push({
        partNumber: line.partNumber,
        description: line.description,
        quantity: line.quantity,
        unit: unit,
        kind: kind,
        usePath: usePath,
        typeId: typeId,
        manufacturer: line.manufacturer,
        fingerprint: fingerprint
      });
    }
    return Ok(out);
  }

  /**
   * Build the complete schema-v1 `machinekit.bom` `JsonValue` (including rolled-up `procurement`
   * lines) matching `machinekit.assembly.BomDocument` field-for-field.
   */
  public static function toJsonDocument(machineId:String, evaluated:EvaluatedAssembly, sourceCommit:String,
      generatedAt:String):Result<{
        doc:JsonValue,
        procurementCount:Int
      }, String> {
    if (machineId == null || machineId == "" || sourceCommit == null || sourceCommit == ""
      || generatedAt == null || generatedAt == "") {
      return Err("BOM provenance is required");
    }
    final entries = try extractEntries(machineId, evaluated);
    final assemblyLines:Array<JsonValue> = [];
    final procurementOrder:Array<RolledProcurementLine> = [];
    final procurementByNumber = new Map<String, Int>();

    for (entry in entries) {
      assemblyLines.push(encodeLine(entry.partNumber, entry.description, entry.quantity, entry.unit, entry.typeId,
        entry.manufacturer, entry.fingerprint,
        [{kind: entry.kind, path: entry.usePath, quantity: entry.quantity, unit: entry.unit}]));

      final existingIdx = procurementByNumber.get(entry.partNumber);
      if (existingIdx == null) {
        procurementByNumber.set(entry.partNumber, procurementOrder.length);
        procurementOrder.push({
          partNumber: entry.partNumber,
          description: entry.description,
          quantity: entry.quantity,
          unit: entry.unit,
          typeId: entry.typeId,
          manufacturer: entry.manufacturer,
          fingerprint: entry.fingerprint,
          uses: [{kind: entry.kind, path: entry.usePath, quantity: entry.quantity, unit: entry.unit}]
        });
      } else {
        final prev = procurementOrder[existingIdx];
        if (prev.description != entry.description || prev.unit != entry.unit || prev.typeId != entry.typeId
          || prev.manufacturer != entry.manufacturer || prev.fingerprint != entry.fingerprint) {
          return Err('BOM part number "${entry.partNumber}" has conflicting metadata or values');
        }
        final uses = prev.uses.copy();
        uses.push({kind: entry.kind, path: entry.usePath, quantity: entry.quantity, unit: entry.unit});
        procurementOrder[existingIdx] = {
          partNumber: prev.partNumber,
          description: prev.description,
          quantity: prev.quantity + entry.quantity,
          unit: prev.unit,
          typeId: prev.typeId,
          manufacturer: prev.manufacturer,
          fingerprint: prev.fingerprint,
          uses: uses
        };
      }
    }

    final procurementLines = [
      for (line in procurementOrder)
        encodeLine(line.partNumber, line.description, line.quantity, line.unit, line.typeId, line.manufacturer,
        line.fingerprint, line.uses)
    ];

    final rootDoc = jObj([
      JsonField("schema", Text("machinekit.bom")),
      JsonField("version", Integer(1)),
      JsonField("machineId", Text(machineId)),
      JsonField("sourceCommit", Text(sourceCommit)),
      JsonField("generatedAt", Text(generatedAt)),
      JsonField("assembly", jObj([
        JsonField("path", Text("")),
        JsonField("lines", List(assemblyLines)),
        JsonField("children", List([]))
      ])),
      JsonField("procurement", List(procurementLines))
    ]);
    return Ok({doc: rootDoc, procurementCount: procurementLines.length});
  }

  static function encodeLine(partNumber:String, description:String, quantity:Float, unit:String, typeId:Null<String>,
      manufacturer:Null<String>, fingerprint:String,
      uses:Array<{kind:String, path:String, quantity:Float, unit:String}>):JsonValue {
    final qtyObj = jObj([JsonField("value", Number(quantity)), JsonField("unit", Text(unit))]);
    final procurement = jObj([
      JsonField("kind", Text("Buy")),
      JsonField("process", Null),
      JsonField("manufacturer", manufacturer == null ? Null : Text(manufacturer)),
      JsonField("mpn", Null),
      JsonField("standard", Null)
    ]);
    final itemObj = jObj([
      JsonField("partNumber", Text(partNumber)),
      JsonField("description", Text(description)),
      JsonField("quantity", qtyObj),
      JsonField("material", Null),
      JsonField("typeId", typeId == null ? Null : Text(typeId)),
      JsonField("valuesKey", Null),
      JsonField("familyId", Null),
      JsonField("manufacturingVariant", Null),
      JsonField("manufacturingProcess", Null),
      JsonField("properties", Null),
      JsonField("cuts", List([])),
      JsonField("includedIn", Null),
      JsonField("procurement", procurement),
      JsonField("maturity", Text("Stated")),
      JsonField("requirements", List([])),
      JsonField("fingerprint", Text(fingerprint)),
      JsonField("releasedRevision", Null),
      JsonField("releaseCurrent", Null)
    ]);
    final useObjs = [
      for (u in uses)
        jObj([
          JsonField("kind", Text(u.kind)),
          JsonField("path", Text(u.path)),
          JsonField("quantity", jObj([JsonField("value", Number(u.quantity)), JsonField("unit", Text(u.unit))]))
        ])
    ];
    return jObj([JsonField("item", itemObj), JsonField("uses", List(useObjs))]);
  }

  static function jObj(fields:Array<JsonField>):JsonValue
    return JsonValue.Object(JsonObject.of(fields));
}
