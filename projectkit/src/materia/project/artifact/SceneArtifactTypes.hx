package materia.project.artifact;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.presentation.AssemblyPresentation;
import materia.project.Appearance;
import materia.project.CabinetKind;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactProcessTypes.SceneArtifactMachining;
import materia.project.artifact.SceneArtifactProcessTypes.SceneArtifactPrinting;
import materia.project.SceneArtifactSheet;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactMobileBase;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactRobotSensor;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactRobotTool;
import materia.project.SceneSourceMap;
import materia.project.SceneWireCutting;
import materia.project.SurfaceDetailRenderData;
import materia.project.ThreadRenderData;
import std.bytes.Bytes;

typedef SceneArtifactFaceRange = {
  var faceIndex:Int;
  var firstIndex:Int;
  var indexCount:Int;
}

typedef SceneArtifactPart = {
  var id:String;
  var name:String;
  /** Explicit closed solid boundary; undeclared meshes never receive section caps. */
  @:optional var closed:Bool;
  var red:Float;
  var green:Float;
  var blue:Float;
  @:optional var appearance:Appearance;
  @:optional var materialId:String;
  @:optional var materialDensity:Float;
  @:optional var materialSpec:String;
  @:optional var volume:Float;
  @:optional var centerOfMass:Array<Float>;
  @:optional var inertia:Array<Float>;
  /** Resolved physical mass; zero for geometry whose mass is included in another part of its module. */
  @:optional var physicalMassKg:Float;
  /** Whether the mass is explicitly declared, so a later material edit does not replace it. */
  @:optional var physicalMassDeclared:Bool;
  /** Centroidal inertia in kg m², row-major, about `centerOfMass`. */
  @:optional var physicalInertiaKgM2:Array<Float>;
  var vertexCount:Int;
  var indexCount:Int;
  var vertices:Bytes;
  var normals:Bytes;
  var indices:Bytes;
  @:optional var edgeSegments:Bytes;
  @:optional var edgeIds:Bytes;
  var faceRanges:Array<SceneArtifactFaceRange>;
  /**
		What each B-rep face offers an assembly mate, from the producer's geometry kernel (CadKit's
		`GeometricConnectors.describeFaces`): opaque here, indexed like `faceRanges.faceIndex`. Lets an editor
		without the B-rep author mates on faces.
	*/
  @:optional var faceDescriptors:String;
  /** Named semantic intervals derived beside this exact tessellation. */
  @:optional var threads:Array<ThreadRenderData>;
  /** Cosmetic surface details (knurling, scales) on faces of revolution, drawn as textures. */
  @:optional var details:Array<SurfaceDetailRenderData>;
}

typedef SceneArtifactData = {
  /** Authored sheet stock bound to free assembly occurrences. */
  @:optional var sheets:Array<SceneArtifactSheet>;
  @:optional var lengthUnit:String;
  /** Metres represented by one coordinate in every mesh stream. */
  var metresPerUnit:Float;
  var parts:Array<SceneArtifactPart>;
  /** Geometry definitions are parts; occurrences live in this separate kinematic definition. */
  @:optional var assemblyDefinition:AssemblyDefinition;
  @:optional var assemblyState:AssemblyStateRecord;
  /** Render-only views, display offsets and procedures. */
  @:optional var presentation:AssemblyPresentation;
  /** Optional editable source document for generated parts: a `cadkit.document` (JSON). */
  @:optional var recipeDocument:String;
  @:optional var recipeDiagnostics:Array<String>;
  /** A machining job the generator made for its own machine; see SceneArtifactMachining. */
  @:optional var machining:SceneArtifactMachining;
  /** The assembly is a wheeled robot that drives on the floor; see SceneArtifactMobileBase. */
  @:optional var mobileBase:SceneArtifactMobileBase;
  /** Work the assembly's robot does on its own; see SceneArtifactMission. */
  /**
	 * One program per robot controller, each naming its controller. Programs coordinate only through the cell's
	 * wired signals, as the robot controllers of a real cell do.
	 */
  @:optional var missions:Array<SceneArtifactMission>;
  /** The tools the assembly's robot works with; see SceneArtifactRobotTool. */
  @:optional var robotTools:Array<SceneArtifactRobotTool>;
  /** The sensors on the assembly's robot; see SceneArtifactRobotSensor. */
  @:optional var robotSensors:Array<SceneArtifactRobotSensor>;
  /** Moving belts and an optional axis program supplied by the machine's generator. */
  @:optional var machineMotion:SceneArtifactMachineMotion;
  /** Independently clocked control domains derived from assembly signal wiring. */
  @:optional var controllers:Array<SceneArtifactCellController>;
  /** Digital wires between cabinet terminals. */
  @:optional var signals:Array<SceneArtifactCellSignal>;
  /** Project-owned runtime settings resolved by an artifact publisher, independent of source files. */
  @:optional var project:SceneArtifactProject;
  /** A print job the generator made for its own printer; see SceneArtifactPrinting. */
  @:optional var printing:SceneArtifactPrinting;
  /** Four-axis sensorless hot-wire process; exclusive execution ownership. */
  @:optional var wireCutting:SceneWireCutting;
}

typedef SceneArtifactCellController = {
  var id:String;
  var kind:CabinetKind;
  var joints:Array<String>;
  var sensors:Array<String>;
  var channels:Array<String>;
  /** The channels among `channels` wired to analog terminals; the rest are digital. */
  var analogChannels:Array<String>;
}

typedef SceneArtifactSignalPort = {
  var controller:String;
  var port:String;
}

typedef SceneArtifactCellSignal = {
  var name:String;
  var from:SceneArtifactSignalPort;
  var to:SceneArtifactSignalPort;
  /** Carried between analog terminals; otherwise digital. */
  var analog:Bool;
}

/** The recorded modeling history of one occurrence's part, so a viewer can roll the part back through its steps. */
typedef SceneArtifactHistory = {
  /** The assembly occurrence whose part this is. */
  var occurrence:String;
  /** A `cadkit.document` (JSON): the steps that built the part, in authoring order. Opaque here; the viewer decodes it. */
  var document:String;
}

typedef SceneArtifactProject = {
  @:optional var sources:materia.project.SceneSourceMap;
  @:optional var histories:Array<SceneArtifactHistory>;
  @:optional var navigation:Array<materia.project.SceneSourceMap.SceneNavigation>;
  /** Source configuration selected by the generated project. */
  @:optional var variant:String;
  var dynamicParts:Array<String>;
  var motions:Array<SceneArtifactProjectMotion>;
}

typedef SceneArtifactProjectMotion = {
  var joint:String;
  var loop:Bool;
  var keys:Array<{time:Float, position:Float}>;
}
