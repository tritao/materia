package materia.cad.commands;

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

@:wire struct CadShapeRequest {
  /** The feature to measure; the document's result when left out. */
  @:min(1) public final feature:Null<Int> = null;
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

@:wire struct CadMassRequest {
  /** Kilograms per cubic metre: steel is about 7850, aluminium 2700. */
  @:min(0.001) @:max(100000) public final density:Float;
  /** The feature to measure; the document's result when left out. */
  @:min(1) public final feature:Null<Int> = null;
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

@:wire struct CadMassProperties {
  public final massKg:Float;
  public final volumeM3:Float;
  public final surfaceAreaM2:Float;
  /** In the document's length unit. */
  public final centerOfMass:CadPoint;
  public final inertia:CadInertia;
}

@:wire struct ExportStepRequest {
  /** The file to write, ending in `.step` or `.stp`. */
  @:pattern("\\.(step|stp|STEP|STP)$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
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

@:wire struct CadTopologyRequest {
  /** The feature to inspect; the document's result when left out. */
  @:min(1) public final feature:Null<Int> = null;
  @:min(0) @:max(500) public final maxFaces:Int = 64;
  @:min(0) @:max(1000) public final maxEdges:Int = 128;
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

@:wire struct CadFastPreviewRequest {
  /** Circular tessellation segments for Manifold preview (0 uses default 64). */
  @:min(0) @:max(512) public final circularSegments:Int = 64;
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

@:wire struct ExportStlRequest {
  /** The file to write, ending in `.stl`. */
  @:pattern("\\.(stl|STL)$") public final path:String;
  /** Linear tessellation deflection in document units. */
  @:min(0.001) @:max(10) public final deflection:Float = 0.08;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct RenderViewsRequest {
  @:min(160) @:max(2400) public final width:Int = 800;
  @:min(120) @:max(1800) public final height:Int = 600;
}

@:wire struct RenderedViewsSvg {
  public final svg:String;
  public final width:Int;
  public final height:Int;
  public final views:Array<String>;
  public final edgeCount:Int;
}

/** Parameters of `cad.export`. */
@:wire struct CadExportRequest {
  @:pattern("^(step|stl|flat_dxf|svg_views|png_views)$") public final format:String;
  @:minLength(1) public final outputPath:String;
  /** A `.part.hxon` file to export instead of the open part, which is not changed. */
  @:minLength(1) public final path:Null<String> = null;
  /** `.part.hxon` text to export instead of the open part, which is not changed. */
  @:minLength(1) public final source:Null<String> = null;
  /** A named body of a multi-body part; the part's result when left out. Not for `flat_dxf`. */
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
}

@:wire struct CadExportResult {
  public final format:String;
  public final outputPath:String;
  public final byteSize:Int;
}

/**
 * Headless parametric `.part.hxon` CAD command surface (validation, inspection, lossless field edits,
 * geometry/topology/mass/fast-preview verification, visual previews, and STEP/STL/sheet-flat exports).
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

  /** Lists the `.part.hxon` timeline, exported parameters, datums, and active extensions. */
  @:readOnly @:name("cad.inspect_hxon")
  function inspectHxon():Result<CadHxonSummary, CadCommandError>;

  /** Updates a field on block `#blockId` in `.part.hxon`, preserving comments/formulas, with atomic rollback on failure. */
  @:mutating @:name("cad.edit_hxon_field")
  function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError>;

  /** Writes the open `.part.hxon` document to disk. */
  @:mutating @:name("cad.save_document")
  function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError>;

  /** Takes back the last change to the open `.part.hxon` document. */
  @:mutating @:name("cad.undo")
  function undo():Result<CadHxonSummary, CadCommandError>;

  /** Repeats the change last undone on the open `.part.hxon` document. */
  @:mutating @:name("cad.redo")
  function redo():Result<CadHxonSummary, CadCommandError>;

  /** Measures the axis-aligned box around the evaluated solid (or a specific feature ID). */
  @:readOnly @:name("cad.measure_bounds")
  function measureBounds(request:CadShapeRequest):Result<CadBounds, CadCommandError>;

  /** Measures the mass, volume, centre of mass and inertia of a solid of one density. */
  @:readOnly @:name("cad.measure_mass")
  function measureMass(request:CadMassRequest):Result<CadMassProperties, CadCommandError>;

  /** Inspects B-Rep faces and edges (persistent names, normals, areas, curve kinds, lengths) of the evaluated solid. */
  @:readOnly @:name("cad.inspect_topology")
  function inspectTopology(request:CadTopologyRequest):Result<CadTopologySummary, CadCommandError>;

  /** Verifies whether the open `.part.hxon` lowers to Manifold fast preview and checks volume parity vs OCCT. */
  @:readOnly @:name("cad.check_fast_preview")
  function checkFastPreview(request:CadFastPreviewRequest):Result<CadFastPreviewCheck, CadCommandError>;

  /** Writes the document's evaluated solid to a STEP file. */
  @:mutating @:name("cad.export_step")
  function exportStep(request:ExportStepRequest):Result<ExportedFile, CadCommandError>;

  /** Writes the evaluated solid as a binary STL mesh. */
  @:mutating @:name("cad.export_stl")
  function exportStl(request:ExportStlRequest):Result<ExportedFile, CadCommandError>;

  /**
   * Writes the open part, or one given by `path` or `source`, as `step`, `stl`, `flat_dxf` (sheet-metal flat
   * pattern), `svg_views` (4-view wireframe orthographic SVG), or `png_views` (shaded multi-angle PNG).
   */
  @:mutating @:name("cad.export")
  function export(request:CadExportRequest):Result<CadExportResult, CadCommandError>;

  /** Renders a headless 4-view orthographic SVG (`Front`, `Top`, `Right`, `Isometric`) of the open solid. */
  @:readOnly @:name("cad.render_views_svg")
  function renderViewsSvg(request:RenderViewsRequest):Result<RenderedViewsSvg, CadCommandError>;
}

/** The CAD commands as a table for a registry of commands called by name. */
function cadCommands(service:CadCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadCommandService>(service);
