package materia.cad.commands;

import materia.cad.commands.CadCommandService.CadBounds;
import materia.cad.commands.CadCommandService.CadFastPreviewCheck;
import materia.cad.commands.CadCommandService.CadHxonSummary;
import materia.cad.commands.CadCommandService.CadInertia;
import materia.cad.commands.CadCommandService.CadPoint;
import materia.cad.commands.CadCommandService.CadTopologySummary;

// The wire types of `cad.inspect`, `cad.edit_face` and `cad.set_material`.

/** One face of a part. Vectors are `[x, y, z]` in the part's own frame, lengths in millimetres. */
@:wire struct DirectFace {
  public final index:Int;
  /** The persistent name to give `cad.edit_face`, or null for a face without a strong one. */
  public final name:Null<String>;
  public final readableLabel:Null<String>;
  /** `plane`, `cylinder` or `other`. */
  public final kind:String;
  /** The body the face, and its `index`, belong to. */
  public final body:Null<String>;
  public final originMm:Array<Float>;
  /** Unit outward normal of a flat face. */
  public final normal:Null<Array<Float>>;
  /** Unit axis of a cylindrical face. */
  public final axis:Null<Array<Float>>;
  public final radiusMm:Null<Float>;
  public final diameterMm:Null<Float>;
  public final areaMm2:Float;
  /** How far behind a flat face the nearest opposing parallel face lies. */
  public final oppositeWallThicknessMm:Null<Float>;
  /** Boundary loops: the outline and each hole. */
  public final loopCount:Int;
}

@:wire struct DirectFaceList {
  /** How many faces passed the filters, including those past `limit`. */
  public final total:Int;
  public final faces:Array<DirectFace>;
}

/** One named body of a part. Mass values are null when the body has no known material. */
@:wire struct DirectBody {
  public final name:String;
  public final exported:Bool;
  public final material:Null<String>;
  public final densityKgPerM3:Null<Float>;
  public final volumeMm3:Float;
  public final massKg:Null<Float>;
  public final centerOfMassMm:CadPoint;
  public final boundsMm:CadBounds;
  public final faceCount:Int;
}

@:wire struct DirectBodyList {
  public final bodies:Array<DirectBody>;
  /** Mass of the exported bodies that have a material. */
  public final totalMassKg:Float;
  /** False when an exported body has no known material, so `totalMassKg` leaves it out. */
  public final massComplete:Bool;
}

/**
 * Volume and mass of the exported bodies, or of the body asked for. With a `density` in the request it is that of a
 * uniform solid, and carries its surface area and inertia too.
 */
@:wire struct DirectMass {
  public final volumeMm3:Float;
  /** Null when one of the bodies has no known material and no `density` was given. */
  public final massKg:Null<Float>;
  public final centerOfMassMm:Null<CadPoint>;
  public final surfaceAreaM2:Null<Float> = null;
  /** Only with `density`. */
  public final inertia:Null<CadInertia> = null;
}

@:wire struct ManifoldFeatures {
  /** False when the part needs B-Rep operations; `reason` says so and the rest is empty. */
  public final lowered:Bool;
  public final reason:Null<String>;
  public final watertight:Bool;
  public final volumeMm3:Float;
  public final triangleCount:Int;
  public final skippedBrepOps:Int;
  public final reusedOps:Int;
  public final executedOps:Int;
  /** How many faces of the meshed solid each authored feature block made. */
  public final featureFaceCounts:Map<String, Int>;
}

/** The radius of a variable fillet part of the way along its edges. */
@:wire struct FilletStop {
  /** Between 0 and 1. */
  public final at:Float;
  public final radiusMm:Float;
}

/** Parameters of `cad.set_material`. */
@:wire struct SetMaterialRequest {
  /** A material ID or alias of the built-in library, such as `stainless-304`. */
  @:minLength(1) public final material:String;
  /** The body to change; the part's own material when left out. */
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

@:wire struct SetMaterialResult {
  public final ok:Bool;
  public final material:String;
  public final densityKgPerM3:Float;
  public final bodies:DirectBodyList;
  public final source:String;
}

/** One bend of a developed sheet-metal part. */
@:wire struct SheetBendInfo {
  public final id:Int;
  /** `up` or `down`. */
  public final direction:String;
  public final angleDeg:Float;
  public final innerRadiusMm:Float;
  public final allowanceMm:Float;
  public final lengthMm:Float;
}

@:wire struct SheetFlatInspection {
  /** False when the part has no sheet-metal output feature; the rest is then empty. */
  public final isSheetMetal:Bool;
  public final materialId:Null<String>;
  public final bends:Array<SheetBendInfo>;
}

/** Parameters of `cad.inspect`. */
@:wire struct InspectRequest {
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** A named body to limit the report to; every body when left out. */
  @:minLength(1) public final body:Null<String> = null;
  /** A feature ID to measure for `bounds`, `mass` with a `density`, and `topology`; the result when left out. */
  @:min(1) public final feature:Null<Int> = null;
  /**
   * Any of `summary`, `bounds`, `mass`, `topology`, `faces`, `bodies`, `manifold`, `fast_preview`, `sheet_flat` (the
   * sheet-metal material and bend table); `bounds`, `bodies` and `faces` when left out.
   */
  public final include:Null<Array<String>> = null;
  /** A uniform density in kg/m³ for `mass`: steel is about 7850. Body materials are used when left out. */
  @:min(0.001) @:max(100000) public final density:Null<Float> = null;
  /** `plane` or `cylinder`, to filter `faces`; every face when left out. */
  @:pattern("^(plane|cylinder)$") public final faceKind:Null<String> = null;
  /** How many faces and topology faces to list at most; twice as many topology edges. */
  @:min(1) @:max(500) public final limit:Int = 128;
  /** Segments per circle for `manifold` and `fast_preview`; 0 uses 64. */
  @:min(0) @:max(512) public final circularSegments:Int = 64;
}

/** What `cad.inspect` was asked for; the sections left out are null. */
@:wire struct PartInspection {
  public final summary:Null<CadHxonSummary> = null;
  public final boundsMm:Null<CadBounds> = null;
  public final mass:Null<DirectMass> = null;
  /** B-Rep faces and edges in the part's length unit; the part's result when `body` and `feature` are left out. */
  public final topology:Null<CadTopologySummary> = null;
  public final faces:Null<DirectFaceList> = null;
  public final bodies:Null<DirectBodyList> = null;
  public final manifold:Null<ManifoldFeatures> = null;
  /** Whether the part lowers to the Manifold fast preview, and its volume parity with OCCT. */
  public final fastPreview:Null<CadFastPreviewCheck> = null;
  public final sheetFlat:Null<SheetFlatInspection> = null;
}

/**
 * Parameters of `cad.edit_face`. `push_pull` takes `face` or `faceIndex` and `deltaMm`; `offset_sketch` takes `face`
 * or `faceIndex` and `offsetMm`; `offset_brep` takes `faces`, `faceIndices` or `select`, and `distanceMm`;
 * `delete_face` takes `faces`, `faceIndices`, `feature` or `select`; `fillet_shaped` takes `edges` with radii or
 * `stops`, or `centerFace` and `sideFaces`.
 */
@:wire struct EditFaceRequest {
  @:pattern("^(push_pull|offset_sketch|offset_brep|delete_face|fillet_shaped)$") public final mode:String;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
  @:minLength(1) public final body:Null<String> = null;
  /** Persistent face name from `cad.inspect`. */
  @:minLength(1) public final face:Null<String> = null;
  @:min(0) public final faceIndex:Null<Int> = null;
  /** `push_pull`: positive pads outward along the face normal; negative pockets inward. */
  public final deltaMm:Null<Float> = null;
  /** `push_pull`: cut through the wall behind the face. */
  public final throughAll:Bool = false;
  /** `offset_sketch`: negative insets the face's outer boundary; positive outsets it. */
  public final offsetMm:Null<Float> = null;
  /** `offset_sketch`: also pad (positive) or pocket (negative) the offset outline. */
  public final extrudeMm:Null<Float> = null;
  /** `offset_brep`: positive moves the faces out of the solid; negative moves them in. */
  public final distanceMm:Null<Float> = null;
  public final faces:Null<Array<String>> = null;
  public final faceIndices:Null<Array<Int>> = null;
  /** `delete_face`: the `#id` of a feature; every face it made. */
  @:minLength(1) public final feature:Null<String> = null;
  @:pattern("^(top|bottom|front|back|left|right|hole|boss|fillet)$") public final select:Null<String> = null;
  /** `delete_face` with `select` of `hole`, `boss` or `fillet`: only those of this radius. */
  public final radiusMm:Null<Float> = null;
  /** `offset_brep`, `delete_face` and `fillet_shaped`: the `#id` of the block whose solid to edit. */
  @:minLength(1) public final block:Null<String> = null;
  /** `fillet_shaped`: persistent edge names from `cad.inspect`, for a variable fillet; every edge when left out. */
  public final edges:Null<Array<String>> = null;
  /** `fillet_shaped`: `variable` or `full_round`; `full_round` when `centerFace` is given. */
  @:pattern("^(variable|full_round)$") public final filletMode:Null<String> = null;
  public final radiusStartMm:Null<Float> = null;
  public final radiusEndMm:Null<Float> = null;
  public final stops:Null<Array<FilletStop>> = null;
  /** `fillet_shaped`: the face a full round replaces. */
  @:minLength(1) public final centerFace:Null<String> = null;
  /** `fillet_shaped`: the two faces beside `centerFace`; found when left out. */
  public final sideFaces:Null<Array<String>> = null;
}

/** The outcome of `cad.edit_face`; fields that the mode does not produce are null. */
@:wire struct EditFaceResult {
  public final ok:Bool;
  public final mode:String;
  /** The edited `.part.hxon` text. */
  public final source:String;
  /** Whether `source` was written to `path`. */
  public final written:Bool;
  public final volumeAfterMm3:Float;
  public final volumeBeforeMm3:Null<Float> = null;
  /** The `#id` of the block added by `offset_brep`, `delete_face` or `fillet_shaped`. */
  public final id:Null<String> = null;
  public final faceName:Null<String> = null;
  /** `push_pull`: `pad`, `pocket` or `through_cut`. */
  public final operation:Null<String> = null;
  /** `push_pull`: how far the face moved. */
  public final deltaMm:Null<Float> = null;
  public final sketchId:Null<String> = null;
  public final extrudeId:Null<String> = null;
  public final faceCountBefore:Null<Int> = null;
  public final faceCountAfter:Null<Int> = null;
}
