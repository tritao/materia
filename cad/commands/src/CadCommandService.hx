package materia.cad.commands;

import materia.cad.commands.CadCommandTypes.EditFaceRequest;
import materia.cad.commands.CadCommandTypes.EditFaceResult;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.commands.CadCommandTypes.PartInspection;
import materia.cad.commands.CadCommandTypes.SetMaterialRequest;
import materia.cad.commands.CadCommandTypes.SetMaterialResult;
import std.rpc.ServiceDispatch;

/** Why a CAD or assembly command refused: a stable `code` for programs, and a `message` for people. */
@:wire struct CadCommandError {
  public final code:String;
  public final message:String;
  public final details:Null<String> = null;

  /** What a caller over JSON reads, such as `unknown_feature: No feature 7`. */
  public function toString():String
    return details == null ? '$code: $message' : '$code: $message ($details)';
}

@:wire struct CadPoint {
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

@:wire struct CadBounds {
  public final minimum:CadPoint;
  public final maximum:CadPoint;
  /** The extent along each axis. */
  public final size:CadPoint;
}

/** Moments and products of inertia about the centre of mass, in kg m². */
@:wire struct CadInertia {
  public final xx:Float;
  public final yy:Float;
  public final zz:Float;
  public final xy:Float;
  public final xz:Float;
  public final yz:Float;
}

@:wire struct SaveCadDocumentRequest {
  /** The `.part.hxon` file path to write. */
  @:minLength(1) public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct ExportedFile {
  public final path:String;
}

@:wire struct CadHxonSource {
  /** The `.part.hxon` source text of a parametric part document. */
  @:minLength(1) public final source:String;
}

/** Input for `.part.hxon` load or validation commands: supply either a filesystem `path` or inline `source`. */
@:wire struct CadHxonInput {
  /** Filesystem path to a `.part.hxon` file (preferred for file-first workflows). */
  public final path:Null<String> = null;
  /** Inline `.part.hxon` source text (for untitled buffers or non-filesystem clients). */
  public final source:Null<String> = null;
}

/** Result of stateless `.part.hxon` parse and OCCT evaluation (`cad.validate_hxon`). */
@:wire struct CadHxonValidation {
  public final valid:Bool;
  public final summary:Null<CadHxonSummary> = null;
  public final error:Null<String> = null;
}

@:wire struct EditHxonFieldRequest {
  /** Persistent `#id` of the block to modify (without the leading `#`). */
  @:minLength(1) public final blockId:String;
  /** Field name to update on that block (e.g. `amount`, `radius`, `value`). */
  @:minLength(1) public final field:String;
  /** HXON expression or literal (e.g. `25mm`, `90deg`, `true`, `param.width.value / 2`). */
  @:minLength(1) public final expression:String;
}

@:wire struct CadHxonStep {
  public final id:String;
  public final kind:String;
  public final label:String;
  public final active:Bool;
}

@:wire struct CadHxonParam {
  public final id:Null<String>;
  public final name:String;
  public final value:Float;
  public final unit:String;
  public final exported:Bool;
}

@:wire struct CadHxonSummary {
  public final partId:Null<String>;
  public final partLabel:String;
  public final lengthUnit:String;
  public final timeline:Array<CadHxonStep>;
  public final params:Array<CadHxonParam>;
  public final datumPlanes:Array<String>;
  public final datumAxes:Array<String>;
  public final extensions:Array<String>;
}

@:wire struct CadFaceInfo {
  public final index:Int;
  public final name:Null<String>;
  public final ownerStep:Null<String>;
  public final surface:String;
  public final area:Float;
  public final center:CadPoint;
  public final normal:CadPoint;
}

@:wire struct CadEdgeInfo {
  public final index:Int;
  public final name:Null<String>;
  public final curve:String;
  public final length:Float;
  public final midpoint:CadPoint;
  public final tangent:CadPoint;
}

@:wire struct CadTopologySummary {
  public final solidCount:Int;
  public final faceCount:Int;
  public final edgeCount:Int;
  public final vertexCount:Int;
  public final watertight:Bool;
  public final faces:Array<CadFaceInfo>;
  public final edges:Array<CadEdgeInfo>;
}

@:wire struct CadFastPreviewCheck {
  public final lowered:Bool;
  public final watertight:Bool;
  public final triangleCount:Int;
  public final skippedBrepOps:Int;
  public final manifoldVolume:Float;
  public final occtVolume:Float;
  public final relativeVolumeError:Float;
  public final reason:Null<String>;
}

/** Parameters of `cad.export`. */
@:wire struct CadExportRequest {
  @:pattern("^(step|stl|flat_dxf|flat_svg|svg_views|png_views)$") public final format:String;
  @:minLength(1) public final outputPath:String;
  /** A `.part.hxon` file to export instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to export instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** A named body of a multi-body part; the part's result when left out. Not for `flat_dxf` or `flat_svg`. */
  @:minLength(1) public final body:Null<String> = null;
  /** `svg_views` / `png_views` only: 800 (SVG) or 960 (PNG) when left out. */
  @:min(160) @:max(2400) public final width:Null<Int> = null;
  /** `svg_views` / `png_views` only: 600 (SVG) or 720 (PNG) when left out. */
  @:min(120) @:max(1800) public final height:Null<Int> = null;
  /** `png_views` only: camera view list (`front`, `back`, `left`, `right`, `top`, `bottom`, `iso`, `iso_back`). */
  public final views:Null<Array<String>> = null;
  /** `png_views` only: custom camera azimuth in degrees (renders a single orbit view). */
  public final azimuthDeg:Null<Float> = null;
  /** `png_views` only: custom camera elevation in degrees (renders a single orbit view). */
  public final elevationDeg:Null<Float> = null;
  /** `png_views` only: optional half-space section cut axis (`x`, `y`, or `z`). */
  public final sectionAxis:Null<String> = null;
  /** `png_views` only: optional section plane coordinate in mm (defaults to bounds center). */
  public final sectionOffsetMm:Null<Float> = null;
  /** `png_views` only: overlay crisp depth-tested B-Rep feature edges (default true). */
  public final showEdges:Null<Bool> = null;
  /** `png_views` only: draw RGB orientation triad axes in each panel corner (default true). */
  public final showAxes:Null<Bool> = null;
  /** `png_views` only: draw view title labels in each panel corner (default true). */
  public final showLabels:Null<Bool> = null;
  /** `png_views` only: studio backdrop theme (`light` or `dark`, default `light`). */
  public final background:Null<String> = null;
  /** `png_views` only: render backend (`auto`, `gpu`, or `cpu`, default `auto`). */
  @:pattern("^(auto|gpu|cpu)$") public final backend:Null<String> = null;
  /** `png_views` only: use a 35 deg perspective camera instead of orthographic projection (default false). */
  public final perspective:Null<Bool> = null;
  /** `png_views` only: show infinite z=0 workplane grid on perspective GPU views (default false). */
  public final showGrid:Null<Bool> = null;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
  /** `stl` only: linear tessellation deflection in document units; 0.08 when left out. */
  @:min(0.001) @:max(10) public final deflection:Null<Float> = null;
}

@:wire struct CadExportResult {
  public final format:String;
  public final outputPath:String;
  public final byteSize:Int;
}

/**
 * Headless parametric `.part.hxon` CAD command surface (validation, inspection, lossless field edits,
 * geometry/topology/mass/fast-preview verification, direct face modeling, visual previews, and STEP/STL/sheet-flat
 * exports).
 */
interface CadCommandService {
  /** Opens and evaluates a `.part.hxon` parametric part from a filesystem `path` or inline `source`. */
  @:mutating @:name("cad.open_hxon")
  function openHxon(request:CadHxonInput):Result<CadHxonSummary, CadCommandError>;

  /** Statelessly parses and OCCT-evaluates a `.part.hxon` from `path` or `source` without changing the open session. */
  @:readOnly @:name("cad.validate_hxon")
  function validateHxon(request:CadHxonInput):Result<CadHxonValidation, CadCommandError>;

  /** Returns the `.part.hxon` source of the open parametric part. */
  @:readOnly @:name("cad.read_hxon")
  function readHxon():Result<CadHxonSource, CadCommandError>;

  /** Writes the open `.part.hxon` document to disk. */
  @:mutating @:name("cad.save_document")
  function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError>;

  /** Takes back the last change to the open `.part.hxon` document. */
  @:mutating @:name("cad.undo")
  function undo():Result<CadHxonSummary, CadCommandError>;

  /** Repeats the change last undone on the open `.part.hxon` document. */
  @:mutating @:name("cad.redo")
  function redo():Result<CadHxonSummary, CadCommandError>;

  /**
   * Reports the summary, bounds, mass, topology, faces, bodies, feature face counts or fast-preview check of a part
   * in one call. Give `path` or `source` to read a part without opening it.
   */
  @:readOnly @:name("cad.inspect")
  function inspect(request:InspectRequest):Result<PartInspection, CadCommandError>;

  /** Updates a field on block `#blockId` in `.part.hxon`, preserving comments/formulas, with atomic rollback on failure. */
  @:mutating @:name("cad.edit_hxon_field")
  function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError>;

  /**
   * Edits faces or edges: pushes or pulls a face, sketches its offset outline, stretches or deletes faces, or fillets
   * with a shaped radius. Edits the open part as one undo step, or the part given by `path` or `source`.
   */
  @:mutating @:name("cad.edit_face")
  function editFace(request:EditFaceRequest):Result<EditFaceResult, CadCommandError>;

  /** Sets the material of the part or of one body, validated against the material library. */
  @:mutating @:name("cad.set_material")
  function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError>;

  /**
   * Writes the open part, or one given by `path` or `source`, as `step`, `stl`, `flat_dxf` or `flat_svg`
   * (sheet-metal flat pattern), `svg_views` (4-view wireframe orthographic SVG), or `png_views` (shaded multi-angle PNG).
   */
  @:mutating @:name("cad.export")
  function export(request:CadExportRequest):Result<CadExportResult, CadCommandError>;
}

/** The CAD commands as a table for a registry of commands called by name. */
function cadCommands(service:CadCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadCommandService>(service);
