package materia.bim;

import materia.bim.IfcWallPart.IfcPartGeometry;
import materia.bim.core.Building;

/** Typed property value for IFC4 `IfcPropertySingleValue`. */
enum IfcPropertyValue {
  Text(value:String);
  Label(value:String);
  Boolean(value:Bool);
  Integer(value:Int);
  Real(value:Float);
  LengthMm(value:Float);
  AngleRad(value:Float);
  AreaMm2(value:Float);
  VolumeMm3(value:Float);
}

/** Named IFC property attached to an entity or type property set. */
struct IfcProperty {
  public final name:String;
  public final value:IfcPropertyValue;
}

/** Extra hosted opening injected outside `materia.bim.core.Building` (e.g. ad-hoc CAD blueprint instances). */
struct IfcExtraOpening {
  public final id:String;
  public final wallId:String;
  public final label:String;
  public final isDoor:Bool;
  public final along:Float;
  public final sill:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;
  public final typeKey:String;
  public final typeName:String;
  public final installationGap:Float = 0.0;
  public final cutBelow:Float = 0.0;
  public final properties:Array<IfcProperty> = [];
  public final typeProperties:Array<IfcProperty> = [];
}

/** Optional overrides supplied by native geometry providers (OCCT B-rep solids & framing). */
struct IfcExportOptions {
  /** Export timestamp in `YYYY-MM-DDTHH:MM:SS` UTC format (defaults to `1970-01-01T00:00:00`). */
  public final timestamp:Null<String> = null;
  /** Decomposed parts (framing, sheathing, anchors, fasteners, courses) keyed by host source ID. */
  public final wallParts:Null<Map<String, Array<IfcWallPart>>> = null;
  /** Decomposed suspended ceilings keyed by ceiling key (matching an entry in `wallParts`). */
  public final ceilings:Null<Map<String, IfcCeiling>> = null;
  /** Exact tessellated solids keyed by element source ID (e.g. OCCT roofs, stairs, beams, columns). */
  public final solidMeshes:Null<Map<String, Array<IfcPartGeometry>>> = null;
  /** Exact tessellated joinery solids for hosted openings, keyed by opening source ID. */
  public final joineryMeshes:Null<Map<String, Array<IfcPartGeometry>>> = null;
  /** Extra hosted openings not stored on `Building` (e.g. ad-hoc blueprint instances). */
  public final extraOpenings:Null<Array<IfcExtraOpening>> = null;
  /** Optional extra per-element properties keyed by source ID. */
  public final elementProperties:Null<Map<String, Array<IfcProperty>>> = null;
}

/** Pure-data, Wasm-safe IFC4 STEP exporter for `materia.bim.core.Building`. */
class IfcExporter {
  /** Stable IFC compressed GUID for a caller-owned, globally namespaced object key. */
  public static function guidFor(key:String):String return IfcStepWriter.ifcGuid(key);

  /** Export a `materia.bim.core.Building` directly to IFC4 STEP text (pure-data, Wasm-safe). */
  public static function exportBuilding(building:Building, ?options:IfcExportOptions):Result<String, String> {
    try {
      return Ok(encodeBuilding(building, options));
    } catch (error:BimError) {
      return Err(error.message);
    }
  }

  /** Export a `materia.bim.core.Building` to IFC4 STEP text, throwing `BimError` on invalid input. */
  public static function encodeBuilding(building:Building, ?options:IfcExportOptions):String {
    final opts = options ?? IfcExportOptions();
    final fileDate = opts.timestamp ?? "1970-01-01T00:00:00";
    final ownerHistoryTimestamp = IfcStepWriter.timestampToUnix(fileDate);

    final ctx = IfcExportContext(building, opts);
    final geom = IfcExportGeometry(ctx);
    final elements = IfcExportElements(ctx, geom);
    final details = IfcExportDetails(ctx, geom);
    final openings = IfcExportOpenings(ctx, geom, details);

    elements.createOwnerHistory(ownerHistoryTimestamp);
    elements.createProjectUnitsAndContext();
    elements.createSpatialRoot();
    openings.collectOpenings();
    openings.createOpeningTypes();
    elements.createStoreysAndProducts();
    openings.createHostedOpenings();
    details.createWallParts();
    details.createAssemblyMaterials();
    details.createSpatialRelationships();
    details.createTypeRelationships();
    details.createPropertySets();
    return ctx.step.render(fileDate);
  }

  /** Write a `materia.bim.core.Building`'s IFC4 STEP text atomically to `path`. */
  public static function saveBuilding(building:Building, path:String,
      ?options:IfcExportOptions):Result<Void, String> {
    if (path.trim() == "") return Err("IFC export path must not be empty");
    final text = try exportBuilding(building, options);
    return switch std.fs.Files.writeAtomicText(path, text) {
      case Ok(_): Ok();
      case Err(error): Err('Could not write IFC file $path: ${error.describe()}');
    };
  }
}
