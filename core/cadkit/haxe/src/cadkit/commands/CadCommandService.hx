package cadkit.commands;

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

/** A number of the model that can be read, and set unless it is derived or fixed. */
@:wire struct CadParameter {
  /** The feature it sizes; null for a parameter of the document. */
  public final feature:Null<Int>;
  public final name:String;
  /** What it measures: `length`, `angle`, `count`, `area`, `volume` or `scalar`. */
  public final kind:String;
  public final value:Float;
  /** The unit of `value`. */
  public final unit:String;
  public final editable:Bool;
}

@:wire struct CadFeature {
  public final id:Int;
  /** What it makes, such as `block`. */
  public final type:String;
  public final label:String;
  /** The features it is built from. */
  public final inputs:Array<Int>;
  public final parameters:Array<CadParameter>;
}

@:wire struct CadDocumentSummary {
  /** The unit of every length, position and bound. */
  public final lengthUnit:String;
  /** The active features, in the order they are evaluated. */
  public final features:Array<CadFeature>;
  /** The parameters of the document, which may size several features. */
  public final parameters:Array<CadParameter>;
  /** The feature whose shape is the document's result; null while there is none. */
  public final output:Null<Int>;
}

@:wire struct CadDocumentSource {
  /** The JSON text of a parametric CadKit document. */
  @:minLength(1) public final source:String;
}

@:wire struct SetCadParameterRequest {
  /** The parameter's name, as `cad.inspect_document` lists it. */
  @:minLength(1) public final name:String;
  /** The new value, in the unit the parameter is listed with. */
  @:min(-1000000000) @:max(1000000000) public final value:Float;
  /** The feature it belongs to; left out for a parameter of the document. */
  @:min(1) public final feature:Null<Int> = null;
}

/** A box centred on x and y that rests on z = 0. */
@:wire struct AddBoxRequest {
  @:min(0.000001) @:max(1000000) public final x:Float;
  @:min(0.000001) @:max(1000000) public final y:Float;
  @:min(0.000001) @:max(1000000) public final z:Float;
  @:maxLength(200) public final label:String = "Box";
}

/** A cylinder up z from the origin. */
@:wire struct AddCylinderRequest {
  @:min(0.000001) @:max(1000000) public final radius:Float;
  @:min(0.000001) @:max(1000000) public final height:Float;
  @:maxLength(200) public final label:String = "Cylinder";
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
  /** The file to write. */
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

@:wire struct CadSheetBend {
  public final id:Int;
  public final direction:String;
  public final angleDeg:Float;
  public final innerRadiusMm:Float;
  public final allowanceMm:Float;
  public final lengthMm:Float;
}

@:wire struct CadHxonSummary {
  public final partId:Null<String>;
  public final partLabel:String;
  public final lengthUnit:String;
  public final timeline:Array<CadHxonStep>;
  public final params:Array<CadHxonParam>;
  public final datumPlanes:Array<String>;
  public final datumAxes:Array<String>;
  public final isSheetMetal:Bool;
  public final bends:Array<CadSheetBend>;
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

@:wire struct ExportSheetFlatRequest {
  /** The file to write, ending in `.dxf` or `.svg`. */
  @:pattern("\\.(dxf|svg|DXF|SVG)$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct RenderViewsRequest {
  @:min(160) @:max(2400) public final width:Int = 800;
  @:min(120) @:max(1800) public final height:Int = 600;
}

/** Request to append a parametric `hole` feature block into the open `.part.hxon` document. */
@:wire struct AddHxonHoleRequest {
  /** Optional explicit block `#id` (auto-generated when omitted). */
  public final id:Null<String> = null;
  /** Display label for the hole feature. */
  public final label:String = "Hole";
  /** Target solid block `#id` (defaults to the current output feature when omitted). */
  public final target:Null<String> = null;
  /** Hole style (`plain`, `counterbore`, `countersink`). */
  public final style:String = "plain";
  /** Depth mode (`through-all` or `blind`). */
  public final mode:String = "through-all";
  /** X position on the workplane in document length units. */
  public final x:Float = 0.0;
  /** Y position on the workplane in document length units. */
  public final y:Float = 0.0;
  /** Bore diameter in document length units. */
  @:min(0.1) @:max(100000) public final diameter:Float;
  /** Blind depth in document length units (required when `mode == "blind"`). */
  public final depth:Null<Float> = null;
}

/** Request to append a parametric `fillet` feature block onto edges of the open `.part.hxon` document. */
@:wire struct AddHxonFilletRequest {
  /** Optional explicit block `#id` (auto-generated when omitted). */
  public final id:Null<String> = null;
  /** Display label for the fillet feature. */
  public final label:String = "Fillet";
  /** Target solid block `#id` (defaults to the current output feature when omitted). */
  public final target:Null<String> = null;
  /** 0-based edge indices to round. */
  public final edges:Array<Int>;
  /** Fillet radius in document length units. */
  @:min(0.05) @:max(10000) public final radius:Float;
}

/** Request to append a parametric `chamfer` feature block onto edges of the open `.part.hxon` document. */
@:wire struct AddHxonChamferRequest {
  /** Optional explicit block `#id` (auto-generated when omitted). */
  public final id:Null<String> = null;
  /** Display label for the chamfer feature. */
  public final label:String = "Chamfer";
  /** Target solid block `#id` (defaults to the current output feature when omitted). */
  public final target:Null<String> = null;
  /** 0-based edge indices to bevel. */
  public final edges:Array<Int>;
  /** Chamfer distance in document length units. */
  @:min(0.05) @:max(10000) public final distance:Float;
}

@:wire struct RenderedViewsSvg {
  public final svg:String;
  public final width:Int;
  public final height:Int;
  public final views:Array<String>;
  public final edgeCount:Int;
}

/**
 * What can be asked of an open parametric document and done to it, without a user interface. A change applies whole, with its
 * shapes evaluated, or not at all; `cad.undo` takes it back.
 */
interface CadCommandService {
  /** Opens an empty document in millimetres in place of the current one. */
  @:mutating @:name("cad.new_document")
  function newDocument():Result<CadDocumentSummary, CadCommandError>;

  /** Opens the JSON of a parametric document in place of the current one. */
  @:mutating @:name("cad.open_document")
  function openDocument(request:CadDocumentSource):Result<CadDocumentSummary, CadCommandError>;

  /** Returns the open document as JSON, which `cad.open_document` takes. */
  @:readOnly @:name("cad.read_document")
  function readDocument():Result<CadDocumentSource, CadCommandError>;

  /** Lists the features of the open document and every parameter that sizes them. */
  @:readOnly @:name("cad.inspect_document")
  function inspectDocument():Result<CadDocumentSummary, CadCommandError>;

  /** Sets a parameter and evaluates what depends on it. */
  @:mutating @:name("cad.set_parameter")
  function setParameter(request:SetCadParameterRequest):Result<CadParameter, CadCommandError>;

  /** Adds a box, which becomes the document's result. */
  @:mutating @:name("cad.add_box")
  function addBox(request:AddBoxRequest):Result<CadFeature, CadCommandError>;

  /** Adds a cylinder, which becomes the document's result. */
  @:mutating @:name("cad.add_cylinder")
  function addCylinder(request:AddCylinderRequest):Result<CadFeature, CadCommandError>;

  /** Measures the axis-aligned box around a shape. */
  @:readOnly @:name("cad.measure_bounds")
  function measureBounds(request:CadShapeRequest):Result<CadBounds, CadCommandError>;

  /** Measures the mass, volume, centre of mass and inertia of a solid of one density. */
  @:readOnly @:name("cad.measure_mass")
  function measureMass(request:CadMassRequest):Result<CadMassProperties, CadCommandError>;

  /** Writes the open document to a file as JSON, with the changes made to it. */
  @:mutating @:name("cad.save_document")
  function saveDocument(request:SaveCadDocumentRequest):Result<ExportedFile, CadCommandError>;

  /** Writes the document's result to a STEP file. */
  @:mutating @:name("cad.export_step")
  function exportStep(request:ExportStepRequest):Result<ExportedFile, CadCommandError>;

  /** Takes back the last change to the open document. */
  @:mutating @:name("cad.undo")
  function undo():Result<CadDocumentSummary, CadCommandError>;

  /** Repeats the change last undone. */
  @:mutating @:name("cad.redo")
  function redo():Result<CadDocumentSummary, CadCommandError>;

  /** Opens and evaluates a `.part.hxon` parametric part in place of the current document. */
  @:mutating @:name("cad.open_hxon")
  function openHxon(request:CadHxonSource):Result<CadHxonSummary, CadCommandError>;

  /** Returns the `.part.hxon` source of the open parametric part. */
  @:readOnly @:name("cad.read_hxon")
  function readHxon():Result<CadHxonSource, CadCommandError>;

  /** Lists the `.part.hxon` timeline, exported parameters, datums, and sheet-metal bends. */
  @:readOnly @:name("cad.inspect_hxon")
  function inspectHxon():Result<CadHxonSummary, CadCommandError>;

  /** Updates a field on block `#blockId` in `.part.hxon`, preserving comments/formulas, with atomic rollback on failure. */
  @:mutating @:name("cad.edit_hxon_field")
  function editHxonField(request:EditHxonFieldRequest):Result<CadHxonSummary, CadCommandError>;

  /** Appends a parametric `hole` feature block into the open `.part.hxon` part (undoable, atomic rollback). */
  @:mutating @:name("cad.add_hxon_hole")
  function addHxonHole(request:AddHxonHoleRequest):Result<CadHxonSummary, CadCommandError>;

  /** Appends a parametric `fillet` feature block onto edges of the open `.part.hxon` part (undoable, atomic rollback). */
  @:mutating @:name("cad.add_hxon_fillet")
  function addHxonFillet(request:AddHxonFilletRequest):Result<CadHxonSummary, CadCommandError>;

  /** Appends a parametric `chamfer` feature block onto edges of the open `.part.hxon` part (undoable, atomic rollback). */
  @:mutating @:name("cad.add_hxon_chamfer")
  function addHxonChamfer(request:AddHxonChamferRequest):Result<CadHxonSummary, CadCommandError>;

  /** Inspects B-Rep faces and edges (persistent names, normals, areas, curve kinds, lengths) of the evaluated solid. */
  @:readOnly @:name("cad.inspect_topology")
  function inspectTopology(request:CadTopologyRequest):Result<CadTopologySummary, CadCommandError>;

  /** Verifies whether the open `.part.hxon` lowers to Manifold fast preview and checks volume parity vs OCCT. */
  @:readOnly @:name("cad.check_fast_preview")
  function checkFastPreview(request:CadFastPreviewRequest):Result<CadFastPreviewCheck, CadCommandError>;

  /** Writes the evaluated solid as a binary STL mesh. */
  @:mutating @:name("cad.export_stl")
  function exportStl(request:ExportStlRequest):Result<ExportedFile, CadCommandError>;

  /** Writes the developed flat pattern of an open `.part.hxon` sheet-metal part as DXF or SVG. */
  @:mutating @:name("cad.export_sheet_flat")
  function exportSheetFlat(request:ExportSheetFlatRequest):Result<ExportedFile, CadCommandError>;

  /** Renders a headless 4-view orthographic SVG (`Front`, `Top`, `Right`, `Isometric`) of the open solid. */
  @:readOnly @:name("cad.render_views_svg")
  function renderViewsSvg(request:RenderViewsRequest):Result<RenderedViewsSvg, CadCommandError>;
}

/** The CAD commands as a table for a registry of commands called by name. */
function cadCommands(service:CadCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadCommandService>(service);
