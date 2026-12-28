import cadkit.commands.CadCommandService.CadBounds;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.commands.CadCommandService.CadPoint;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Parameters of `cad.inspect_faces`. */
@:wire struct InspectFacesRequest {
  /** `.part.hxon` text to inspect instead of the open part; the session is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** `plane` or `cylinder`; every face when left out. */
  @:pattern("^(plane|cylinder)$") public final kind:Null<String> = null;
  /** A named body of a multi-body part, such as `lid`; every body when left out. */
  @:minLength(1) public final body:Null<String> = null;
  @:min(1) @:max(500) public final limit:Int = 128;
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
}

@:wire struct OffsetFaceResult {
  public final ok:Bool;
  public final faceName:String;
  public final offsetMm:Float;
  public final sketchId:String;
  public final extrudeId:Null<String>;
  /** Volume of the edited solid afterwards. */
  public final volumeMm3:Float;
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

/** Direct modeling on the open `.part.hxon` by naming faces instead of coordinates. */
interface CadDirectMcpService {
  /** Lists flat and cylindrical faces with persistent names, frames, areas, wall thickness and bore diameters. */
  @:readOnly @:name("cad.inspect_faces")
  function inspectFaces(request:InspectFacesRequest):Result<DirectFaceList, CadCommandError>;

  /** Pads or pockets a flat face by a distance, cutting through when it reaches the far side of the wall. */
  @:mutating @:name("cad.push_pull")
  function pushPull(request:PushPullRequest):Result<PushPullResult, CadCommandError>;

  /** Sketches a flat face's outline offset inward or outward, optionally padding or pocketing it in the same edit. */
  @:mutating @:name("cad.offset_face")
  function offsetFace(request:OffsetFaceRequest):Result<OffsetFaceResult, CadCommandError>;

  /** Lists each named body with its material, volume, mass, centre of mass and bounds. */
  @:readOnly @:name("cad.inspect_bodies")
  function inspectBodies():Result<DirectBodyList, CadCommandError>;

  /** Sets the material of the part or of one body, validated against the material library. */
  @:mutating @:name("cad.set_material")
  function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError>;

  /** Meshes the part on Manifold, reusing the last run, and counts the faces each feature contributed. */
  @:readOnly @:name("cad.query_manifold_features")
  function queryManifoldFeatures(request:ManifoldFeaturesRequest):Result<ManifoldFeatures, CadCommandError>;
}

function cadDirectCommands(service:CadDirectMcpService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadDirectMcpService>(service);
