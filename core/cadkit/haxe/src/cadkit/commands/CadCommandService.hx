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
}

/** The CAD commands as a table for a registry of commands called by name. */
function cadCommands(service:CadCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CadCommandService>(service);
