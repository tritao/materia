package materia.cad.commands;

import materia.cad.commands.CadCommandService.CadBounds;
import materia.cad.commands.CadCommandService.CadCommandError;
import materia.cad.commands.CadCommandService.CadPoint;
import materia.cad.commands.CadCommandService.CadTopologySummary;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Parameters of `cad.inspect_faces`. */
@:wire struct InspectFacesRequest {
  /** `plane` or `cylinder`; every face when left out. */
  @:pattern("^(plane|cylinder)$") public final kind:Null<String> = null;
  /** A named body of a multi-body part, such as `lid`; every body when left out. */
  @:minLength(1) public final body:Null<String> = null;
  @:min(1) @:max(500) public final limit:Int = 128;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
}

/** One face of a part. Vectors are `[x, y, z]` in the part's own frame, lengths in millimetres. */
@:wire struct DirectFace {
  public final index:Int;
  /** The persistent name to give `cad.push_pull` and `cad.offset_face`, or null for a face without a strong one. */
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

/** Parameters of `cad.push_pull`: the face by `face` or `faceIndex`, and how far to move it. */
@:wire struct PushPullRequest {
  /** Persistent face name from `cad.inspect_faces`. */
  @:minLength(1) public final face:Null<String> = null;
  @:min(0) public final faceIndex:Null<Int> = null;
  /** Positive pads outward along the face normal; negative pockets inward. */
  public final deltaMm:Float;
  /** Cut through the wall behind the face. A pocket at least as deep as the wall does so anyway. */
  public final throughAll:Bool = false;
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

@:wire struct PushPullResult {
  public final ok:Bool;
  /** `pad`, `pocket` or `through_cut`. */
  public final mode:String;
  public final faceName:String;
  public final deltaMm:Float;
  public final volumeBeforeMm3:Float;
  public final volumeAfterMm3:Float;
  public final deltaVolumeMm3:Float;
  public final source:String;
}

/** Parameters of `cad.offset_face`. */
@:wire struct OffsetFaceRequest {
  @:minLength(1) public final face:Null<String> = null;
  @:min(0) public final faceIndex:Null<Int> = null;
  /** Negative insets the face's outer boundary; positive outsets it. */
  public final offsetMm:Float;
  /** Also pad (positive) or pocket (negative) the offset outline, in the same edit. */
  public final extrudeMm:Null<Float> = null;
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

@:wire struct OffsetFaceResult {
  public final ok:Bool;
  public final faceName:String;
  public final offsetMm:Float;
  public final sketchId:String;
  public final extrudeId:Null<String>;
  public final volumeBeforeMm3:Float;
  /** Volume of the edited solid afterwards. */
  public final volumeMm3:Float;
  public final source:String;
}

/**
 * Parameters of `cad.delete_face`. Name the faces one way: `faces` and `faceIndices`, `feature`, or `select`.
 */
@:wire struct DeleteFaceRequest {
  /** Persistent face names from `cad.inspect_faces`. */
  public final faces:Null<Array<String>> = null;
  public final faceIndices:Null<Array<Int>> = null;
  /** The `#id` of a feature; every face it made. */
  @:minLength(1) public final feature:Null<String> = null;
  /** `top`, `bottom`, `front`, `back`, `left`, `right`, `hole`, `boss` or `fillet`. */
  @:pattern("^(top|bottom|front|back|left|right|hole|boss|fillet)$") public final select:Null<String> = null;
  /** With `select` of `hole`, `boss` or `fillet`, only those of this radius. */
  public final radiusMm:Null<Float> = null;
  /** The `#id` of the block whose solid to edit; the part's result when left out. */
  @:minLength(1) public final block:Null<String> = null;
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

@:wire struct DeleteFaceResult {
  public final ok:Bool;
  public final id:String;
  public final volumeBeforeMm3:Float;
  public final volumeAfterMm3:Float;
  public final faceCountBefore:Int;
  public final faceCountAfter:Int;
  public final source:String;
}

/** Parameters of `cad.offset_face_brep`. Name the faces by `faces` and `faceIndices`, or by `select`. */
@:wire struct OffsetFaceBrepRequest {
  public final faces:Null<Array<String>> = null;
  public final faceIndices:Null<Array<Int>> = null;
  @:pattern("^(top|bottom|front|back|left|right|hole|boss|fillet)$") public final select:Null<String> = null;
  /** Positive moves the faces out of the solid; negative moves them in. */
  public final distanceMm:Float;
  /** The `#id` of the block whose solid to edit; the part's result when left out. */
  @:minLength(1) public final block:Null<String> = null;
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

/** The radius of a variable fillet part of the way along its edges. */
@:wire struct FilletStop {
  /** Between 0 and 1. */
  public final at:Float;
  public final radiusMm:Float;
}

/** Parameters of `cad.fillet_shaped`. */
@:wire struct ShapedFilletRequest {
  /** Persistent edge names from `cad.inspect_topology`, for a variable fillet; every edge when left out. */
  public final edges:Null<Array<String>> = null;
  /** `variable` or `full_round`; `full_round` when `centerFace` is given. */
  @:pattern("^(variable|full_round)$") public final mode:Null<String> = null;
  public final radiusStartMm:Null<Float> = null;
  public final radiusEndMm:Null<Float> = null;
  public final stops:Null<Array<FilletStop>> = null;
  /** The face a full round replaces. */
  @:minLength(1) public final centerFace:Null<String> = null;
  /** The two faces beside `centerFace`; found when left out. */
  public final sideFaces:Null<Array<String>> = null;
  /** The `#id` of the block whose solid to edit; the part's result when left out. */
  @:minLength(1) public final block:Null<String> = null;
  @:minLength(1) public final body:Null<String> = null;
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** Write the edited text back to `path`. */
  public final write:Bool = false;
}

/** The outcome of an edit of the solid's own faces or edges. */
@:wire struct BrepEditResult {
  public final ok:Bool;
  /** The `#id` of the block added. */
  public final id:String;
  public final volumeBeforeMm3:Float;
  public final volumeAfterMm3:Float;
  public final source:String;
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

/** Parameters of `cad.query_manifold_features`. */
@:wire struct ManifoldFeaturesRequest {
  /** Segments per circle; 0 uses 64. */
  @:min(0) @:max(512) public final circularSegments:Int = 64;
  /** Mesh only this body. */
  @:minLength(1) public final body:Null<String> = null;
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

/** Parameters of `cad.inspect_bodies`. */
@:wire struct InspectBodiesRequest {
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
}

/** Parameters of `cad.inspect`. */
@:wire struct InspectRequest {
  /** A `.part.hxon` file to work on instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to work on instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** A named body to limit the report to; every body when left out. */
  @:minLength(1) public final body:Null<String> = null;
  /** Any of `bounds`, `mass`, `topology`, `faces`, `bodies`, `manifold`; `bounds`, `bodies` and `faces` when left out. */
  public final include:Null<Array<String>> = null;
  /** `plane` or `cylinder`, to filter `faces`; every face when left out. */
  @:pattern("^(plane|cylinder)$") public final faceKind:Null<String> = null;
  /** How many faces, and topology faces and edges, to list at most. */
  @:min(1) @:max(500) public final limit:Int = 128;
}

/** The volume and mass of the exported bodies, or of the body asked for. */
@:wire struct DirectMass {
  public final volumeMm3:Float;
  /** Null when one of the bodies has no known material. */
  public final massKg:Null<Float>;
  public final centerOfMassMm:Null<CadPoint>;
}

/** What `cad.inspect` was asked for; the sections left out are null. */
@:wire struct PartInspection {
  public final boundsMm:Null<CadBounds> = null;
  public final mass:Null<DirectMass> = null;
  /** As `cad.inspect_topology` reports it, in the part's length unit; the part's result when `body` is left out. */
  public final topology:Null<CadTopologySummary> = null;
  public final faces:Null<DirectFaceList> = null;
  public final bodies:Null<DirectBodyList> = null;
  public final manifold:Null<ManifoldFeatures> = null;
}

/**
 * Parameters of `cad.edit_face`. `push_pull` takes `face` or `faceIndex` and `deltaMm`; `offset_sketch` takes `face`
 * or `faceIndex` and `offsetMm`; `offset_brep` takes `faces`, `faceIndices` or `select`, and `distanceMm`;
 * `delete_face` takes `faces`, `faceIndices`, `feature` or `select`.
 */
@:wire struct EditFaceRequest {
  @:pattern("^(push_pull|offset_sketch|offset_brep|delete_face)$") public final mode:String;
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
  /** `offset_brep` and `delete_face`: the `#id` of the block whose solid to edit. */
  @:minLength(1) public final block:Null<String> = null;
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
  /** The `#id` of the block added by `offset_brep` or `delete_face`. */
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

/** Direct modeling of a `.part.hxon` part by naming faces instead of coordinates. */
interface CadDirectCommandService {
  /**
   * Reports bounds, mass, topology, faces, bodies and feature face counts of a part in one call. Give `path` or
   * `source` to read a part without opening it.
   */
  @:readOnly @:name("cad.inspect")
  function inspect(request:InspectRequest):Result<PartInspection, CadCommandError>;

  /**
   * Edits faces: pushes or pulls one, sketches its offset outline, stretches faces, or deletes them. Edits the open
   * part as one undo step, or the part given by `path` or `source`.
   */
  @:mutating @:name("cad.edit_face")
  function editFace(request:EditFaceRequest):Result<EditFaceResult, CadCommandError>;

  /** Lists flat and cylindrical faces with persistent names, frames, areas, wall thickness and bore diameters. */
  @:readOnly @:name("cad.inspect_faces")
  function inspectFaces(request:InspectFacesRequest):Result<DirectFaceList, CadCommandError>;

  /** Pads or pockets a flat face by a distance, cutting through when it reaches the far side of the wall. */
  @:mutating @:name("cad.push_pull")
  function pushPull(request:PushPullRequest):Result<PushPullResult, CadCommandError>;

  /** Sketches a flat face's outline offset inward or outward, optionally padding or pocketing it in the same edit. */
  @:mutating @:name("cad.offset_face")
  function offsetFace(request:OffsetFaceRequest):Result<OffsetFaceResult, CadCommandError>;

  /** Removes faces, such as a hole or a boss, and closes the solid over them. Works on imported solids. */
  @:mutating @:name("cad.delete_face")
  function deleteFace(request:DeleteFaceRequest):Result<DeleteFaceResult, CadCommandError>;

  /** Moves faces out or in and stretches the faces beside them, keeping their angles. Works on imported solids. */
  @:mutating @:name("cad.offset_face_brep")
  function offsetFaceBrep(request:OffsetFaceBrepRequest):Result<BrepEditResult, CadCommandError>;

  /** Fillets edges with a radius that varies along them, or rounds a whole face away between its two sides. */
  @:mutating @:name("cad.fillet_shaped")
  function filletShaped(request:ShapedFilletRequest):Result<BrepEditResult, CadCommandError>;

  /** Lists each named body with its material, volume, mass, centre of mass and bounds. */
  @:readOnly @:name("cad.inspect_bodies")
  function inspectBodies(request:InspectBodiesRequest):Result<DirectBodyList, CadCommandError>;

  /** Sets the material of the part or of one body, validated against the material library. */
  @:mutating @:name("cad.set_material")
  function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError>;

  /** Meshes the part on Manifold, reusing the last run, and counts the faces each feature contributed. */
  @:readOnly @:name("cad.query_manifold_features")
  function queryManifoldFeatures(request:ManifoldFeaturesRequest):Result<ManifoldFeatures, CadCommandError>;
}

/** The direct-modeling commands as a table for a registry of commands called by name. */
function cadDirectCommands(service:CadDirectCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadDirectCommandService>(service);
