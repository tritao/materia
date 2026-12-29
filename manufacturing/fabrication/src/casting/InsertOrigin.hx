package materia.casting;

import materia.project.Patterns;

enum abstract InsertGeometryBasis(String) to String {
  var NominalStudy = "nominal-study";
  var SupplierDrawing = "supplier-drawing";
  var Measured = "measured";
}

/** Product identity is separate from its display label and geometry evidence. */
enum InsertOrigin {
  Fabricated(manufacturing:InsertManufacturing);
  Catalogue(product:CatalogueInsert);
}

typedef CatalogueInsert = {
  var manufacturer:String;
  var reference:String;
  var revision:String;
  var holePolicyId:String;
  var document:String;
  var geometryBasis:InsertGeometryBasis;
  var geometryFingerprint:Null<String>;
  var evidence:Array<{reference:String, sha256:String}>;
}

class InsertOriginCodec {
  public static function copy(origin:InsertOrigin,
      body:InsertSpec.InsertBody, holes:Array<InsertHole>):InsertOrigin return snapshot(record(origin),
    body,
    holes);

  public static function geometryFingerprint(product:CatalogueInsert,
      body:InsertSpec.InsertBody,
      holes:Array<InsertHole>):String return materia.project.CanonicalJson.digest({
        product: {
          manufacturer: product.manufacturer,
          reference: product.reference,
          revision: product.revision,
          holePolicyId: product.holePolicyId,
          document: product.document
        },
        body: InsertSpec.InsertBodyCodec.record(body),
        holes: InsertHole.InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue(holes))
      });

  public static function snapshot(raw:Null<std.json.JsonValue>, body:InsertSpec.InsertBody,
      holes:Array<InsertHole>):InsertOrigin {
    if (raw == null || raw == std.json.JsonValue.Null) throw "Missing insert origin";
    final obj = CastingRecordCodec.requireObject(raw, "insert origin");
    final kind = CastingRecordCodec.jsonString(obj, "kind");
    if (kind == "fabricated") {
      CastingRecordCodec.jsonFields(obj, ["kind", "manufacturing"]);
      final mfg = CastingRecordCodec.jsonField(obj, "manufacturing");
      return Fabricated(InsertManufacturing.InsertManufacturingCodec.snapshot(mfg ?? std.json.JsonValue.Null));
    }
    if (kind != "catalogue") throw "Unknown insert origin";
    CastingRecordCodec.jsonFields(obj, ["kind", "product"]);
    final product = CastingRecordCodec.requireFieldObject(obj, "product", "insert origin product");
    CastingRecordCodec.jsonFields(product,
      [
        "manufacturer",
        "reference",
        "revision",
        "holePolicyId",
        "document",
        "geometryBasis",
        "geometryFingerprint",
        "evidence"
      ]);
    final basis:InsertGeometryBasis = switch CastingRecordCodec.jsonString(product, "geometryBasis") {
      case "nominal-study":
        NominalStudy;
      case "supplier-drawing":
        SupplierDrawing;
      case "measured":
        Measured;
      default:
        throw "Invalid insert geometry basis";
    };
    final result:CatalogueInsert = {
      manufacturer: text(product, "manufacturer"),
      reference: text(product, "reference"),
      revision: text(product, "revision"),
      holePolicyId: text(product, "holePolicyId"),
      document: text(product, "document"),
      geometryBasis: basis,
      geometryFingerprint: CastingRecordCodec.jsonOptionalString(product, "geometryFingerprint"),
      evidence: []
    };
    for (rowValue in CastingRecordCodec.jsonArray(product, "evidence")) {
      final row = CastingRecordCodec.requireObject(rowValue, "insert evidence");
      CastingRecordCodec.jsonFields(row, ["reference", "sha256"]);
      final hash = text(row, "sha256");
      if (!Patterns.compile("^[a-f0-9]{64}$").isMatch(hash)) throw "Invalid insert evidence SHA-256";
      result.evidence.push({reference: text(row, "reference"), sha256: hash});
    }
    result.evidence.sort((a, b) -> std.Comparison.compare(a.reference, b.reference));
    if (basis == NominalStudy) {
      if (result.geometryFingerprint != null
        || result.evidence.length != 0) {
        throw "Nominal insert geometry cannot claim verified geometry evidence";
      }
    } else if (result.evidence.length == 0 || result.geometryFingerprint != geometryFingerprint(result,
      body, holes)) {
      throw "Insert geometry evidence is absent or bound to different geometry";
    }
    for (hole in holes) {
      if (hole.limits.policyId
        != result.holePolicyId) {
        throw "Catalogue insert hole policy differs from product declaration";
      }
    }
    return Catalogue(result);
  }

  public static function record(origin:InsertOrigin):std.json.JsonValue {
    if (origin == null) throw "Missing insert origin";
    return switch origin {
      case Fabricated(manufacturing):
        materia.project.CanonicalJson.toJsonValue({
          kind: "fabricated",
          manufacturing: InsertManufacturing.InsertManufacturingCodec.record(manufacturing)
        });
      case Catalogue(product):
        materia.project.CanonicalJson.toJsonValue({
          kind: "catalogue",
          product: {
            manufacturer: product.manufacturer,
            reference: product.reference,
            revision: product.revision,
            holePolicyId: product.holePolicyId,
            document: product.document,
            geometryBasis: (product.geometryBasis: String),
            geometryFingerprint: product.geometryFingerprint,
            evidence: [for (row in product.evidence) {
              reference: row.reference, sha256: row.sha256
            }]
          }
        });
    };
  }

  static function text(obj:std.json.JsonObject, name:String):String {
    final value = CastingRecordCodec.jsonString(obj, name);
    if (value.trim() == ""
      || materia.assembly.AssemblyCodec.containsNul(value)) {
      throw "Invalid insert origin text: " + name;
    }
    return value;
  }
}
