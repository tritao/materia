package materia.project;

import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;
import materia.project.ThreadRenderData;
import materia.project.ThreadRenderData.ThreadRenderDataValues;
import materia.project.SurfaceDetailRenderData;
import materia.project.SurfaceDetailRenderData.SurfaceDetailRenderDataValues;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialLibrary;
import materia.project.MeshMassProperties;
import materia.project.SceneArtifactBend;
import materia.project.SceneArtifactBend.SceneArtifactBendControl;
import materia.project.SceneArtifactBend.SceneArtifactBendOrientation;
import materia.project.SceneArtifactBend.SceneArtifactPressBending;
import materia.project.SceneArtifactBend.SceneArtifactRegrip;
import materia.project.SceneArtifactBend.SceneArtifactSheetGrip;
import materia.project.SceneArtifactSheet;
import materia.project.SceneArtifactSuction;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.SceneBending;
import materia.project.SceneWireCutting;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import spatialkit.LengthUnit;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;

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

@:wire typedef SceneArtifactMachineMotion = {
  @:id(1) var belts:Array<SceneArtifactBeltVisual>;
  @:id(2) @:optional var program:SceneArtifactAxisProgram;
  /** Execute the authored machine program on a streamed stepper board in the app. */
  @:id(3) @:optional var virtualDevice:Bool;
  /** Contact surfaces of CAD hulls, keyed by assembly occurrence. */
  @:id(4) @:optional var contacts:Array<SceneArtifactHullContact>;
  /** Timed digital process outputs executed by the native plan runtime. */
  @:id(5) @:optional var digitalProgram:SceneArtifactDigitalProgram;
  /** Feedback-driven press controller, independent of the robot mission. */
  @:id(6) @:optional var pressBrake:SceneArtifactPressBrake;
  @:id(7) @:optional var hobbing:SceneArtifactHobbing;
  /** Feedback-driven access guard, executed before the machine program. */
  @:id(8) @:optional var enclosureGuard:SceneArtifactEnclosureGuard;
  @:id(9) @:optional var cableChains:Array<SceneArtifactCableChainVisual>;
  /** Patterns printed on parts for cameras to see. */
  @:id(10) @:optional var printedPatterns:Array<SceneArtifactPrintedPattern>;
}

/**
 * A pattern printed on a face of the occurrence `occurrence`, centred at `position` (millimetres) and turned by
 * `rotation` (x, y, z, w) in the occurrence's frame. Its local +X points into the printed face, away from a
 * viewer; the image's rightward direction is local -Y and its downward direction local -Z, so it spans
 * `widthMm` along Y and `heightMm` along Z. Exactly one of `marker` and `board` is set.
 */
@:wire typedef SceneArtifactPrintedPattern = {
  @:id(1) var occurrence:String;
  @:id(2) var position:Array<Float>;
  @:id(3) var rotation:Array<Float>;
  @:id(4) var widthMm:Float;
  @:id(5) var heightMm:Float;
  @:id(6) @:optional var marker:SceneArtifactMarkerPattern;
  @:id(7) @:optional var board:SceneArtifactBoardPattern;
}

/** One fiducial marker filling the pattern, its black border included. Dictionaries use VisionKit's codes. */
@:wire typedef SceneArtifactMarkerPattern = {
  @:id(1) var dictionary:Int;
  @:id(2) var id:Int;
}

/** A ChArUco calibration board filling the pattern: `columns` x `rows` squares, markers from `dictionary`. */
@:wire typedef SceneArtifactBoardPattern = {
  @:id(1) var columns:Int;
  @:id(2) var rows:Int;
  @:id(3) var squareMm:Float;
  @:id(4) var markerMm:Float;
  @:id(5) var dictionary:Int;
}

/** Runtime guard policy; door travel and linear speeds are SI, angles radians. */
@:wire typedef SceneArtifactEnclosureGuard = {
  @:id(1) var doorJoint:String;
  @:id(2) var closedSensor:String;
  @:id(3) var openSensor:String;
  @:id(4) var spindleJoints:Array<String>;
  @:id(5) var axisJoints:Array<String>;
  @:id(6) var stroke:Float;
  @:id(7) var setupSpeedLimit:Float;
  @:id(8) var timeoutSeconds:Float;
  /** Delay of the independent simulated guard-lock actuator. */
  @:id(9) var lockTravelSeconds:Float;
  @:id(10) var linearStandstillTolerance:Float;
  @:id(11) var rotaryStandstillTolerance:Float;
  /** Consecutive below-threshold physics observations required to confirm standstill. */
  @:id(12) var standstillConfirmationSeconds:Float;
}

/** Gear/hob lengths in mm, angles radians, process speed m/min. */
@:wire typedef SceneArtifactHobbing = {
  @:id(1) var module:Float;
  @:id(2) var teeth:Int;
  @:id(3) var width:Float;
  @:id(4) var pressureAngle:Float;
  @:id(5) var starts:Int;
  @:id(6) var gashes:Int;
  @:id(7) var outside:Float;
  @:id(8) var length:Float;
  @:id(9) var wall:Float;
  @:id(10) var radialStep:Float;
  @:id(11) var axialStep:Float;
  @:id(12) var tolerance:Float;
  @:id(13) var feed:Float;
  @:id(14) var cuttingSpeed:Float;
  /** X,Y,Z,A,B,C in assembly joint order chosen by the author. */
  @:id(15) var axes:Array<String>;
  @:id(16) var stock:String;
  @:id(17) var controllerHz:Float;
  @:id(18) @:optional var cupLength:Float;
  @:id(19) @:optional var cupEndThickness:Float;
  @:id(20) @:optional var handling:SceneArtifactHobbingHandling;
  /** Enables the unified idle / cutting / loading scenario selector. */
  @:id(21) @:optional var scenario:String;
}

/** Authored handling illustration, millimetres; not a deformation/contact model. */
@:wire typedef SceneArtifactHobbingHandling = {
  @:id(1) var sleeve:String;
  @:id(2) var outside:Float;
  @:id(3) var wall:Float;
  @:id(4) var length:Float;
  @:id(5) var radialTravel:Float;
  @:id(6) var retractX:Float;
  @:id(7) @:optional var frontApproachMm:Float;
  @:id(8) @:optional var liftMm:Float;
}

/** Press travel and gauge setup use millimetres; axis planning converts to SI once. */
@:wire typedef SceneArtifactPressBrakeStep = {
  @:id(1) var gaugeXmm:Float;
  @:id(2) var gaugeRmm:Float;
  @:id(3) var clampTravelMm:Float;
  @:id(4) var depthTravelMm:Float;
  @:id(5) var withdrawalMm:Float;
  @:id(6) var station:String;
  /** Press-owned return mode; omitted steps complete the ordinary full opening. */
  @:id(7) @:optional var holdAfterDecompression:Bool;
}

@:wire typedef SceneArtifactPressExtraction = {
  @:id(1) var stationarySpeedMmPerSecond:Float;
  @:id(2) var stationarySeconds:Float;
}

/** Runtime bindings are authored semantic ids; geometry supplies each program step. */
@:wire typedef SceneArtifactPressBrake = {
  @:id(1) @:optional var controllerId:String;
  @:id(2) var ramJoint:String;
  @:id(3) var depthAxis:String;
  @:id(4) var gaugeX:String;
  @:id(5) @:optional var gaugeR:String;
  @:id(6) var topSwitch:String;
  @:id(7) var fingerSwitches:Array<String>;
  @:id(8) var steps:Array<SceneArtifactPressBrakeStep>;
  @:id(9) var positionToleranceMm:Float;
  @:id(10) var requestTimeoutSeconds:Float;
  /** Explicit simulation unloading criterion, not a chamber-pressure measurement. */
  @:id(11) var releaseTravelMm:Float;
  @:id(12) var releaseClosingForceN:Float;
  @:id(13) @:optional var bending:SceneArtifactPressBending;
  /** Assembly-derived R position that clears all installed die tops during gauge repositioning. */
  @:id(14) @:optional var gaugeClearanceRmm:Float;
  /** Declares the cabinet's measured extraction-readiness capability. */
  @:id(15) @:optional var extraction:SceneArtifactPressExtraction;
}

/** Chain dimensions are in assembly units; ends name actual member connectors. */
@:wire typedef SceneArtifactCableChainVisual = {
  @:id(1) var occurrence:String;
  @:id(2) var fixed:SceneArtifactChainEnd;
  @:id(3) var moving:SceneArtifactChainEnd;
  @:id(4) var bendRadius:Float;
  @:id(5) var innerWidth:Float;
  @:id(6) var innerHeight:Float;
  @:id(7) var wall:Float;
  @:id(8) var travel:Float;
  @:id(9) var axisJoint:String;
}
typedef SceneArtifactChainEnd = SceneArtifactPlace;

@:wire typedef SceneArtifactBeltVisual = {
  @:id(1) var occurrence:String;
  @:id(2) var pitch:Float;
  @:id(3) var width:Float;
  @:id(4) var thickness:Float;
  @:id(5) var driverJoint:String;
  @:id(6) var driverWrap:Int;
  @:id(7) var driverSign:Float;
  @:id(8) var wraps:Array<SceneArtifactBeltWrap>;
}

@:wire typedef SceneArtifactBeltWrap = {
  @:id(1) var occurrence:String;
  @:id(2) var connector:String;
  @:id(3) var radius:Float;
  @:id(4) var side:Int;
}

/** Metre-valued independent-axis waypoints, run as exact-stop moves. */
@:wire typedef SceneArtifactAxisProgram = {
  @:id(1) var axes:Array<String>;
  @:id(2) var waypoints:Array<Array<Float>>;
  @:id(3) var loop:Bool;
  /** Allowed measured endpoint error in axis SI units, including device step resolution. */
  @:id(4) @:optional var positionTolerance:Float;
}


@:wire typedef SceneArtifactHullContact = {
  @:id(1) var occurrence:String;
  @:id(2) var surface:SceneContactSurface;
}

@:wire typedef SceneArtifactDigitalProgram = {
  @:id(1) var durationSec:Float;
  @:id(2) var events:Array<SceneArtifactDigitalEvent>;
  @:id(3) var loop:Bool;
}

@:wire typedef SceneArtifactDigitalEvent = {
  @:id(1) var timeSec:Float;
  @:id(2) var channel:String;
  @:id(3) var value:Bool;
}

/**
 * A sensor on the assembly's robot, as its part declares it, mounted at the connector `mount.connector` of the
 * occurrence `mount.occurrence` and sampling `updateRate` times a second; `id` names it in the robot's observations.
 * Exactly the record of its kind is set: a `lidar` scans the connector's horizontal plane, a `camera` images along
 * the connector's +X with +Z up in its image (SceneKit's camera convention).
 * Contact and force/torque inputs report at their named mount without an image or scan model.
 */
typedef SceneArtifactRobotSensor = {
  var kind:String;
  var id:String;
  var mount:SceneArtifactPlace;
  @:optional var updateRate:Float;
  @:optional var lidar:SceneArtifactLidarModel;
  @:optional var camera:SceneArtifactCameraModel;
  @:optional var laser:SceneArtifactLaser;
}

/** Calibrated pinhole/laser sheet. Camera +X forward, +Z up; distances in metres. */
typedef SceneArtifactLaser = {
  var width:Int;
  var height:Int;
  var fovY:Float;
  var nearMeters:Float;
  var farMeters:Float;
  var sheetNormal:Array<Float>;
  var sheetOffsetMeters:Float;
  var transverseAxis:Array<Float>;
  var maxSurfaceStepMeters:Float;
  var deliveryLatencySeconds:Float;
}

/** `rayCount` rays round the full circle from the connector's +X axis, seeing out to `maxRange` metres. */
typedef SceneArtifactLidarModel = {
  var rayCount:Int;
  var maxRange:Float;
}

/**
 * A camera's pinhole model with RGB and depth: pixels with pixel centres at integer coordinates and the origin
 * at the top left, metres. `imageNoise` is the additive Gaussian image noise in normalized RGB units; depth error
 * has standard deviation `depthNoiseConstant + depthNoiseQuadratic * z^2` and is quantized to `depthQuantization`.
 */
typedef SceneArtifactCameraModel = {
  var width:Int;
  var height:Int;
  var fx:Float;
  var fy:Float;
  var cx:Float;
  var cy:Float;
  var nearPlane:Float;
  var farPlane:Float;
  var imageNoise:Float;
  var depthNoiseConstant:Float;
  var depthNoiseQuadratic:Float;
  var depthQuantization:Float;
}

/**
 * A tool on the assembly's robot and how it is worked, as its parts' declared
 * capabilities say: a `suction` tool seals on what touches the occurrence `contact.occurrence` at its
 * connector `contact.connector` while the digital process channel `channel` is on, and reports the
 * vacuum it pulls on the sensor `sensor` when it has one. A `gripper` has physical jaws, closes on
 * the same kind of digital channel, and uses its native joint switch `sensor` as grasp feedback.
 *
 * A `torch` tool is a MIG/MAG welding torch: `contact` is the connector at its wire tip (the tool point),
 * `channel` is the digital channel that lights its arc, `sensor` is its `tool_weld` sensor, and `torch`
 * describes the welder behind it. A `screwdriver` carries its bit, capacities and named tool joints;
 * its process sensor and tightening observer are supplied by the driving process. Tool data requires
 * the current scene schema; older versions are rejected.
 */
typedef SceneArtifactRobotTool = {
  var kind:String;
  /**
	 * The robot controller whose arm carries the tool; only that controller's program uses it. A scene without
	 * modelled controllers is one robot with an implicit controller, and its tools name none.
	 */
  @:optional var controller:String;
  /** Exact CAD members of the complete mounted tool, including its plate and services. */
  var members:Array<String>;
  var contact:SceneArtifactPlace;
  var channel:String;
  @:optional var sensor:String;
  @:optional var gripper:SceneArtifactGripper;
  @:optional var torch:SceneArtifactTorch;
  @:optional var screwdriver:SceneArtifactScrewdriver;
  @:optional var suction:SceneArtifactSuction;
  @:optional var suctionContacts:Array<SceneArtifactPlace>;
}

/** Nominal bit identity, portable without a dependency on MachineKit. */
typedef SceneArtifactScrewdriverBit = {
  var kind:String;
  var size:String;
}
/** Tool capacity in Nm and rad/s, travel in mm, spring rate in N/mm. Joint names identify real tool motion. */
typedef SceneArtifactScrewdriver = {
  var bit:SceneArtifactScrewdriverBit;
  /** Exact CAD occurrence of the replaceable bit, derived from the mounted spindle assembly. */
  var bitMember:String;
  var directionChannel:String;
  var programChannel:String;
  var vacuumChannel:String;
  var feedJoint:String;
  var spindleJoint:String;
  var strokeEncoder:String;
  var maxTorque:Float;
  var maxSpeed:Float;
  var strokeMm:Float;
  var springRate:Float;
}

/** Assumed physical limits used to choose and orient a grasp from the blank's planar faces. */
typedef SceneArtifactGripper = {
  /** Exact CAD members which may contact held stock. */
  var padMembers:Array<String>;
  /** Exact CAD members of this gripper's mechanical envelope. */
  var envelopeMembers:Array<String>;
  var minimumPartWidthMm:Float;
  var nominalPartWidthMm:Float;
  var maximumPartWidthMm:Float;
  var fingerLengthMm:Float;
  /** Assumed sliding coefficient of the physical finger pads. */
  var fingerPadFrictionCoefficient:Float;
  /** Assumed torsional friction of the pads: friction torque about their normal per newton pressing them, mm. */
  var fingerPadTorsionalFrictionMm:Float;
}

/**
 * The welder a `torch` robot tool runs on. `wireSpeedChannel` (metres per minute) and `voltageChannel` (volts)
 * are its analogue setpoints. The weld circuit closes through the occurrences in `groundedWork` (the work
 * clamp's member and what is welded to it); the arc strikes only against them. `maxCurrentA` is the supply's
 * rating, `efficiency` the fraction of the mains power it delivers to the arc, `wireDiameterMm` the wire's
 * diameter and `stickoutMm` the wire's extension past the contact tip. `maxWireSpeedMPerMin` is the feeder's top
 * wire speed and `depositionEfficiency` the fraction of the melted wire that reaches the weld; the weld steps' recipes
 * were made for this wire, and the simulated weld deposits with the same figure.
 */
typedef SceneArtifactTorch = {
  var wireSpeedChannel:String;
  var voltageChannel:String;
  var groundedWork:Array<String>;
  var maxCurrentA:Float;
  var efficiency:Float;
  var wireDiameterMm:Float;
  var stickoutMm:Float;
  var maxWireSpeedMPerMin:Float;
  var depositionEfficiency:Float;
}

/**
 * The assembly is a differential-drive robot that rolls on the floor. Its root body
 * is the chassis, driven over the floor plane in the assembly frame: +X forward, +Z up, the origin on
 * the floor between the wheels' contacts. `leftWheel` and `rightWheel` are its wheel joints (+Y side
 * first), each turning about its own axle; the simulation reads each one's rolling direction from
 * its axis. Lengths are metres, speeds m/s and rad/s, accelerations m/s² and rad/s², whatever the
 * scene's unit. `footprintLength`/`footprintWidth` are the chassis outline, centred on the origin.
 *
 * A robot that works in a scene of its own names its occurrence subtree as `robot` (an include id:
 * its occurrences are `robot/...`) and stands at `origin` (x, y and heading on the floor, in the
 * assembly frame); everything outside the subtree is its world, held where it stands. Without
 * `robot` the whole assembly is the robot, standing at the assembly origin.
 */
typedef SceneArtifactMobileBase = {
  var leftWheel:String;
  var rightWheel:String;
  var wheelRadius:Float;
  var trackWidth:Float;
  var maxLinearSpeed:Float;
  var maxAngularSpeed:Float;
  var maxLinearAcceleration:Float;
  var maxAngularAcceleration:Float;
  @:optional var footprintLength:Float;
  @:optional var footprintWidth:Float;
  @:optional var robot:String;
  @:optional var origin:SceneArtifactFloorPose;
  /** Battery, conversion, auxiliary-load and dock data derived from the CAD machine. */
  @:optional var energy:SceneArtifactMobileEnergy;
}

typedef SceneArtifactMobileEnergy = {
  /** Runtime scenario state; electrical ratings below come from the CAD pack and service components. */
  var initialChargeFraction:Float;
  var batteryOccurrence:String;
  var nominalVolts:Float;
  var capacityWh:Float;
  var fullVoltage:Float;
  var emptyVoltage:Float;
  var cutoffVoltage:Float;
  var internalResistanceOhms:Float;
  var maxDischargeCurrentA:Float;
  var maxChargePowerW:Float;
  var chargeEfficiency:Float;
  var inverterContinuousWatts:Float;
  var inverterEfficiency:Float;
  var armSupplyEfficiency:Float;
  var driveSupplyEfficiency:Float;
  var computerSupplyEfficiency:Float;
  /** Electrical output to mechanical joint power; explicit motor and driver model assumptions. */
  var armDriveEfficiency:Float;
  var driveMotorEfficiency:Float;
  var driveGearEfficiency:Float;
  var computerLoadWatts:Float;
  var chargerOccurrence:String;
  var chargerPowerWatts:Float;
  var dockPose:SceneArtifactFloorPose;
  /** Physical charging-contact alignment bounds, in metres and radians. */
  var dockPositionToleranceMeters:Float;
  var dockHeadingToleranceRadians:Float;
}

/**
 * Work the assembly's robot does on its own when the simulation runs: its
 * steps in order, starting over after the last when `loop`. Steps name what they act on in the
 * assembly, so where they lead follows the model. Picking and placing work the robot's one suction
 * tool (see SceneArtifactRobotTool).
 */
/** Physical initial displacement in SI units from the saved pose of a home-monitored joint. */
typedef SceneArtifactPowerUpOffset = {
  var joint:String;
  var offset:Float;
}

/** Startup racking in axis SI units, identified by the physical side home switch. */
typedef SceneArtifactPowerUpSideOffset = {
  var homeSwitch:String;
  var offset:Float;
}

typedef SceneArtifactMission = {
  /** Optional replenishing screw supplies, each declared once for its pickup nest. */
  @:optional var screwFeeders:Array<materia.project.SceneScrewFeeder>;
  @:optional var blowFeeds:Array<materia.project.SceneBlowFeed>;
  /** Optional simulated screw/thread reaction; absence keeps the qualified process model. */
  @:optional var screwEngagement:SceneArtifactScrewEngagement;
  /** Physical changer identity, dock and feedback contract for missions that swap tools. */
  @:optional var toolChanger:SceneArtifactToolChanger;
  /** Explicit commissioned force/spiral profile shared by the mission's CAD fastenings. */
  @:optional var screwEntrySearch:SceneArtifactScrewEntrySearch;
  var steps:Array<SceneArtifactMissionStep>;
  @:optional var loop:Bool;
  @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:optional var controllerId:String;
  /** Nominal execution seconds predicted before running the mission. */
  @:optional var expectedDurationSeconds:Float;
}

/** One interchangeable physical end effector and its CAD docking interface. */
typedef SceneArtifactToolChangerTool = {
  var id:String;
  /** Channel of the corresponding robotTools capability record. */
  var channel:String;
  /** Root CAD occurrence of the removable articulated tool subtree; it is fixed to a dock or changer at runtime. */
  var occurrence:String;
  /** Tool-side connector mated to the changer master or the matching dock connector. */
  var connector:String;
  var dock:SceneArtifactPlace;
  /** Positive measured identity code; zero is reserved for an empty changer. */
  var identityCode:Int;
}

/** Commissioned changer I/O and the CAD interfaces of every interchangeable tool. */
typedef SceneArtifactToolChanger = {
  /** Changer master connector on the robot. */
  var master:SceneArtifactPlace;
  /** Digital command: true requests the engaged lock. */
  var lockOutput:String;
  /** Digital feedback: true confirms the engaged lock. */
  var lockedInput:String;
  /** Measured tool identity bits, least-significant bit first; all-zero means empty. */
  var identityInputs:Array<String>;
  var initialToolId:String;
  /** Maximum age of lock and identity feedback, in seconds. */
  var maximumObservationAgeSeconds:Float;
  var tools:Array<SceneArtifactToolChangerTool>;
}

/** Selects whether thread reaction comes from the qualified process model or a physical coupled screw joint. */
enum abstract SceneArtifactScrewEngagementMode(String) from String to String {
  var ProcessModel = "process_model";
  var PhysicalThread = "physical_thread";
}

/** Mission-level thread-reaction selection, independent of hole-search sensing. */
typedef SceneArtifactScrewEngagement = {
  var mode:SceneArtifactScrewEngagementMode;
  /** Required axial constraint-force cap for the physical simulation mode. */
  @:optional var maximumAxialForceN:Float;
  /** Required axial stiffness of the engaged thread for the physical simulation mode, in N/m. */
  @:optional var threadStiffnessNPerM:Float;
}

/**
 * Commissioning of a force-guided screw entry (`ScrewEntryController`). Axes are the fastening's: u and v span the
 * hole plane and n advances into the hole; `virtualMass` and `damping` give u, v, n and the rotations about them.
 * Lengths are metres, speeds m/s, forces N.
 */
typedef SceneArtifactScrewEntrySearch = {
  var sensor:String;
  var maximumAgeSeconds:Float;
  /** Axial force regulated while the screw touches a surface. */
  var contactForceN:Float;
  /** Compression that, held for `confirmationSamples`, confirms contact. */
  var contactThresholdN:Float;
  var confirmationSamples:Int;
  var virtualMass:Array<Float>;
  var damping:Array<Float>;
  var maximumLinearSpeed:Float;
  var maximumAngularSpeed:Float;
  var maximumStepSeconds:Float;
  /** Free-space descent speed before and between contacts. */
  var approachSpeed:Float;
  /** Hard stops; the regulation never uses them. */
  var maximumForceN:Float;
  var maximumTorqueNm:Float;
  /** Maximum TCP displacement from the approach pose. */
  var maximumTravelMeters:Float;
  var maximumTravelRadians:Float;
  var maximumRunSeconds:Float;
  var regionHalfUMeters:Float;
  var regionHalfVMeters:Float;
  var spiralRadiusMeters:Float;
  /** Radial spacing of spiral turns, below the hole's capture diameter. */
  var spiralPitchMeters:Float;
  var spiralSpeed:Float;
  var spiralTrackingGainPerSecond:Float;
  /** Lag beyond the commanded compliance inside which the spiral advances. */
  var spiralTrackingToleranceMeters:Float;
  /** Depth past a touched surface, or past the CAD entry plane, that shows the screw is in a hole. */
  var entryAdvanceMeters:Float;
  /** Time the spiral may make no progress before the search fails. */
  var stallSeconds:Float;
}

/** Generic geometric labels, with optional physical arm turn counts. */
typedef SceneArtifactArmConfiguration = {
  var shoulder:String;
  var elbow:String;
  var wrist:String;
  @:optional var turns:Array<Int>;
}

/** One digital output command owned by a cell controller. */
typedef SceneArtifactMissionSignal = {
  var name:String;
  var value:Bool;
}

/** A controller input condition with a simulation-time deadline. */
typedef SceneArtifactMissionWait = {
  var name:String;
  var value:Bool;
  var timeout:Float;
  /** Earlier output step to repeat after an operator removes the cause and resets the fault. */
  @:optional var retryStep:Int;
  /** The operator alarm code this wait raises when it times out; absent, a generic wait timeout. */
  @:optional var alarm:Int;
}

/** A waypoint is exactly one of a joint target or a robot-root-frame Cartesian pose. */
typedef SceneArtifactMissionWaypoint = {
  @:optional var joints:Array<SceneArtifactJointTarget>;
  @:optional var pose:SceneArtifactTorchPose;
}

/**
 * One step of a mission.
 * - `goTo`: drive the mobile base to `pose`, in the assembly frame on the floor.
 * - `pick`: take hold of the occurrence `at.occurrence` with the tool, meeting it at its connector
 *   `at.connector`, wherever the part is when the step starts.
 * - `place`: set what the tool holds down with its base on the connector `at.connector` of
 *   `at.occurrence`, and let go.
 * - `moveJoints`: move the chain ending at `at` to absolute joint coordinates in radians or metres.
 * - `signal`: set one digital output on the mission's controller.
 * - `waitFor`: wait for one digital input on the mission's controller until its simulation-time timeout.
 * - `moveVia`: move the chain ending at `at` through exact-stop joint or robot-root-frame pose waypoints.
 * - `weld`: weld the seam `weld` describes with the robot's torch.
 * - `screw`: pick and drive the named CAD fastening with the robot's screwdriver.
 * - `findWork`: measure the named work frame from contact probes on saved nominal CAD faces.
 * - `changeTool`: dock the current tool and select the named physical tool after measured lock feedback.
 * - `stow`: return the welding arm to its CAD ready posture using its measured joints and live cell clearance.
 */
typedef SceneArtifactMissionStep = {
  var kind:String;
  /** Hard pin for all arm motion in this step, including entry and return. */
  @:optional var configuration:SceneArtifactArmConfiguration;
  @:optional var pose:SceneArtifactFloorPose;
  @:optional var at:SceneArtifactPlace;
  /** Requested part heading in world radians; omission leaves tool spin free. */
  @:optional var yaw:Float;
  /**
   * Requested handling-tool roll in radians, independent of part heading.
   * Parallel jaws roll about the live grasp approach axis; other handling tools roll about world +Z.
   */
  @:optional var toolYaw:Float;
  /** The grasp an offline study certified this pick with; the player refuses a grasp of its own that differs. */
  @:optional var grasp:SceneArtifactGrasp;
  @:optional var weld:SceneArtifactWeld;
  @:optional var screw:SceneScrewInvocation.ScrewInvocation;
  @:optional var joints:Array<SceneArtifactJointTarget>;
  @:optional var contactWork:SceneContactRegistration.SceneContactWork;
  @:optional var signal:SceneArtifactMissionSignal;
  @:optional var waitFor:SceneArtifactMissionWait;
  @:optional var poses:Array<SceneArtifactMissionWaypoint>;
  /** Simulation-time deadline for an asynchronous handling or motion step. */
  @:optional var timeoutSeconds:Float;
  /** Cartesian pickup/place approach height in metres. */
  @:optional var approachDistance:Float;
  /** Logical tool channel used when a robot has more than one handling tool. */
  @:optional var tool:String;
  /** Physical changer identity selected by a `changeTool` step. */
  @:optional var targetToolId:String;
  /** The camera view of a `look` step, or the camera a `solveCamera` step calibrates. */
  @:optional var look:SceneArtifactLook;
  /** Tool rotation in the robot-root frame, as an explicit xyzw quaternion. */
  @:optional var toolRotation:Array<Float>;
  /** Pickup/place approach in the robot-root frame, as a unit vector. */
  @:optional var approachAxis:Array<Float>;
  @:optional var bend:SceneArtifactBend;
  @:optional var regrip:SceneArtifactRegrip;
}

/**
 * A camera view of a marker target. `camera` is a robot camera's id (its streams are `camera/color` and
 * `camera/depth`); the target is the markers printed on the occurrences `markers`, all fixed to the occurrence
 * `target`, in whose frame it registers. A `calibrate` view adds one hand-eye observation of the target; a `measure`
 * view registers the target through the solved camera extrinsic and measures each of `sites`. A `solveCamera` step
 * names the camera and the target its calibration views saw, and no markers or sites.
 */
typedef SceneArtifactLook = {
  var camera:String;
  var target:String;
  var purpose:String;
  @:optional var markers:Array<String>;
  @:optional var sites:Array<SceneArtifactLookSite>;
}

/**
 * A place of a viewed target a `measure` view checks: the free part `part` is expected to sit at `at`, or, with no
 * part, the place must be empty. `regionMm` sizes the volume searched (x, y and z, in the place's frame), standing
 * on the place and centred over it. Once the target is registered, the place itself follows the registration.
 */
typedef SceneArtifactLookSite = {
  var at:SceneArtifactPlace;
  var regionMm:Array<Float>;
  @:optional var part:String;
}

/**
 * A gripper's grasp of a part, in the part's frame: the tool contact in metres and the tool's rotation relative
 * to the part (jaw axis +X, fingers along +Z), before any tool yaw.
 */
typedef SceneArtifactGrasp = {
  var x:Float;
  var y:Float;
  var z:Float;
  var qx:Float;
  var qy:Float;
  var qz:Float;
  var qw:Float;
}

/** Absolute mechanical joint position, in radians or metres. */
typedef SceneArtifactJointTarget = {
  var joint:String;
  var position:Float;
}

/**
 * A weld to run and how. What is welded is a result of the CAD, never authored: `path` is the seams as the CAD
 * found them, run one after the other as one weld (a straight seam is a path of one segment, the four sides of a
 * tube a path of four), and the rest is what the generator derived from them, so a player needs no CAD to weld
 * them. Lengths are metres, whatever the scene's unit.
 * - `path` is the segments in order, each starting where the one before ends. The torch strikes the arc at the
 *   start of the first, keeps it up along the whole path and ends it at the end of the last. Where one segment's
 *   torch angles differ from the next one's, as at the corner of a tube, the torch turns from one to the other
 *   as it passes the joint. All passes share this CAD path and together deposit the requested leg.
 * - `frame` is the occurrence the path is relative to, the workpiece's reference member: every pose and normal in the
 *   path is in that occurrence's own frame (metres, with its normals turned with it). A player finds the occurrence where it
 *   stands when the step starts and places the path by it, so the weld follows a workpiece that is not where it was
 *   designed. Without a `frame` the path is in the assembly as designed (the form welds took before it existed).
 * - `metal` is the occurrence that carries the weld metal: the part the bead is shown on as the welder lays it.
 * - `legSize` is the leg the weldment asks for.
 * - `passes` give ordered processes, face offsets, weaving and cooling over that path. The generator derives
 *   their deposited areas from the target leg; the measured final leg is checked against that target.
 *
 */
typedef SceneArtifactWeld = {
  @:optional var frame:String;
  /** Select the CAD-mounted laser profiler for measured alignment and live tracking. */
  @:optional var trackingSensor:String;
  var metal:String;
  var path:Array<SceneArtifactWeldSegment>;
  var legSize:Float;
  var passes:Array<SceneArtifactWeldPass>;
}

/** Ordered passes over the CAD path. Offsets are metres along its two outward face normals. */
typedef SceneArtifactWeldPass = {
  var name:String;
  var offset:Array<Float>;
  var process:SceneArtifactWeldProcess;
  @:optional var weave:SceneArtifactWeldWeave;
  var interpassDwell:Float;
}

/** Frequency is spatial, so timing changes never change the authored weave. */
typedef SceneArtifactWeldWeave = {
  var pattern:String;
  var amplitude:Float;
  var cyclesPerMetre:Float;
  var edgeDwell:Float;
}

/** Physical CAD identity is separate from a seam's display name. */
typedef SceneArtifactWeldFace = {
  var member:String;
  var face:String;
}

/**
 * One primitive of a weld path, the piece of a seam the CAD found. `kind` says what shape it is: only a `line` so far,
 * straight from `start` to `stop` with the torch holding its orientation; an `arc` for a curved seam would add its
 * centre and sweep, and be another kind.
 * - `seam` is its name as the CAD found it (`member:face|member:face`, the two faces the weld metal fills against,
 *   each in the geometry of the occurrence `member`).
 * - `faces` carry the two CAD member/face identities; consumers never parse `seam`.
 * - `joint` is how the members meet; only a `fillet` is deposited so far.
 * - `start` and `stop` are the poses of the wire tip at the two ends: +Z along the wire out of the torch, +X along
 *   the direction of travel as far as it is square to the wire. They carry the work and travel angles.
 * - `normals` are the two faces' outward unit normals, which say where the weld metal sits (the fillet
 *   fills the corner they leave open).
 */
typedef SceneArtifactWeldSegment = {
  var kind:String;
  var seam:String;
  var faces:Array<SceneArtifactWeldFace>;
  var joint:String;
  var start:SceneArtifactTorchPose;
  var stop:SceneArtifactTorchPose;
  var normals:Array<Array<Float>>;
}

/** A pose in the assembly frame: position in metres and an xyzw rotation. */
typedef SceneArtifactTorchPose = {
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/**
 * How a seam is welded: the wire speed (metres per minute) and voltage (volts) of the arc, the travel
 * speed along the seam (metres per second), and the sequence around it. The torch approaches from `approach`
 * metres out along the wire, strikes the arc at the start and holds until it is established, dwells
 * `startDwell` seconds, travels the seam, dwells `craterDwell` seconds at its end to fill the crater, stops the
 * wire, lets the arc burn back for `burnback` seconds, and retracts.
 */
typedef SceneArtifactWeldProcess = {
  var wireSpeed:Float;
  var voltage:Float;
  var travelSpeed:Float;
  var approach:Float;
  var startDwell:Float;
  var craterDwell:Float;
  var burnback:Float;
}

/** A connector of an occurrence in the assembly. */
@:wire typedef SceneArtifactPlace = {
  @:id(1) var occurrence:String;
  @:id(2) var connector:String;
}

/** A pose on the floor: x and y in metres and the heading `yaw` in radians about +Z. */
typedef SceneArtifactFloorPose = {
  var x:Float;
  var y:Float;
  var yaw:Float;
}

/** A named, single-program machining mission, executed by the CNC player. */
typedef SceneArtifactMachiningMission = {
  var id:String;
  var label:String;
}

/** Geometric setup condition, in metres for translation and radians for rotation. */
typedef SceneArtifactMachiningSetupJoint = {
  var joint:String;
  var position:Float;
  var tolerance:Float;
}

/**
 * A machining job the generator made for its own machine, with everything needed to run it (since
 * version 20). Lengths are metres, whatever the scene's unit.
 *
 * The machine's `axes` are three prismatic joints whose positions are machine X, Y and Z, and machine
	 * coordinates name where the spindle's gauge line is: the origin of the `spindle` occurrence, whose
	 * +Z runs up the spindle axis. `workOffset` is G54 in machine coordinates. Each tool in `tools` hangs
 * `length` below the gauge line and has the shape `profile` (a toolpath cutter profile's `encode`),
	 * so the program's G43 H numbers are the tool numbers. `stocks` are the occurrences the tool may cut and
 * `sacrificial` those it may run into without harm, such as a spoilboard under through holes.
 * `toolPart` is the occurrence that shows the tool in the spindle, whose shape changes with the tool,
 * and `loadedTool` the number of the tool in the spindle when the job starts.
 * `target` names a part of the artifact that no occurrence uses: the finished part, in the stock's
 * frame, to compare the machined stock with. A looping job starts again when the program ends.
 * `controller` is the controller the machine's steppers are nominally wired to: the machine's own
 * limits are the motors' and drives', and the controller's step rate caps them further.
 */
typedef SceneArtifactMachining = {
  @:optional var setupJoints:Array<SceneArtifactMachiningSetupJoint>;
  /** Explicit ideal-motion preview: travel checks apply, motor-load qualification does not. */
  @:optional var kinematicPreview:Bool;
  @:optional var mission:SceneArtifactMachiningMission;
  @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:optional var program:String;
  /** Relative to the source project or prebuilt artifact; exactly one program source. */
  @:optional var programFile:String;
  @:optional var programSha256:String;
  @:optional var workOffsets:Array<{number:Int, offset:Array<Float>}>;
  /** Stock sampling pitch in metres; defaults to 0.5 mm. */
  @:optional var stockSpacing:Float;
  /** Finished meshes in the named stock's local SI frame. */
  @:optional var targets:Array<{id:String, part:String, stock:String, position:Array<Float>, angle:Float}>;
  var axes:Array<String>;
  /** A rotary joint the program indexes with its A word (3+1): the stock turns with it under the spindle. */
  @:optional var rotaryAxis:String;
  var spindle:String;
  /** Process-channel namespace, explicitly selected by the machine generator. */
  var channelScope:String;
  var workOffset:Array<Float>;
  var tools:Array<SceneArtifactTool>;
  var stocks:Array<String>;
  @:optional var sacrificial:Array<String>;
  @:optional var toolPart:String;
  @:optional var loadedTool:Int;
  @:optional var target:String;
  @:optional var loop:Bool;
  @:optional var controller:SceneArtifactController;
  @:optional var controllerId:String;
  /** Where a robot-tended machine parks for loading, in machine coordinates. */
  @:optional var loadPosition:Array<Float>;
}

/**
 * The controller generates at most `stepTickHz` step edges a second per channel. Driver
 * microstepping and input-rate limits belong to the machine's actuators; binding combines them.
 */
@:wire typedef SceneArtifactController = {
  @:id(1) var stepTickHz:Int;
}

/** One tool of a machining job's tool table; see SceneArtifactMachining. */
typedef SceneArtifactTool = {
  var number:Int;
  var length:Float;
  var profile:Array<Array<Float>>;
}


/**
 * A print job the generator made for its own printer. Lengths are metres, whatever the scene's unit.
 *
 * `source` is the program as the printer's G-code (Klipper flavour: relative extrusion, `M104`/`M109`/`M140`/`M190`,
 * `M106`/`M107`), in machine coordinates: the positions of the three `axes`, prismatic joints whose values are
 * machine X, Y and Z (the bed's Z grows as the bed goes down, so the nozzle rises relative to it). The machine starts
 * where the assembly's initial pose puts it, referenced: a leading `G28` is not run, because the virtual device has
 * no switch inputs for a CoreXY yet. The `extruder` is the joint of the filament drive gear: it turns
 * `1 / gearRadius` radians per metre of filament, and the hotend melts at most `maxFlow` cubic metres a second.
 * `pressureAdvance` seconds (0 is off) is how far the extruder runs ahead of the flow it feeds, averaged over
 * `pressureAdvanceWindow` seconds; `rampLength` is how far along the path its rate ramps. `meltLag` seconds is how long
 * the melt takes to follow the filament: what flows out of the nozzle is the feed through a lag of that time, which
 * pressure advance (of the same time) cancels. `controller` is the
 * controller the steppers are wired to, as in a machining job.
 *
 * Each heater (the hotend, the bed) is run by the controller: the host sets its target on the analog channel
 * `target`, the board's PID and watchdog do the rest, and its report is the `tool_heater` sensor `sensor`, in the
 * board's slot `slot`, mounted on the occurrence `mount`. The numbers are the controller's tuning and the part's
 * assumed thermal plant. A heater's `fan` is the analog channel (duty 0 to 1) of the part fan that blows on it;
 * `feedsExtruder` says that pushing filament while it is below `minExtrusionTemperature` is a fault. `deposit`, when
 * given, is the occurrence that shows what is printed: the simulation lays the material on it as geometry of its own,
 * in the frame of the occurrence, whose origin is the machine's zero (the bed's front left corner at its surface),
 * and it rides the bed. `shaping`, when given, names the axes whose motion is input-shaped and with what: the shaper
 * (`zv`, `mzv` or `ei`) cancels the vibration of a mode at `frequency` hertz and `damping` ratio, and the other joints
 * are delayed to stay in step (see `InputShaper`).
 */
typedef SceneArtifactPrinting = {
  var source:String;
  var axes:Array<String>;
  var extruder:String;
  var filamentDiameter:Float;
  var gearRadius:Float;
  var maxFlow:Float;
  var pressureAdvance:Float;
  var pressureAdvanceWindow:Float;
  var meltLag:Float;
  var rampLength:Float;
  var heaters:Array<SceneArtifactHeater>;
  var controller:SceneArtifactController;
  /** The material's minimum extrusion temperature, degrees Celsius: the static check and the controller refuse to extrude colder. */
  var minExtrusionTemperature:Float;
  @:optional var deposit:String;
  @:optional var shaping:Array<SceneArtifactShaper>;
}

/** One axis's input shaper in a print job; see SceneArtifactPrinting. */
typedef SceneArtifactShaper = {
  var axis:String;
  var kind:String;
  var frequency:Float;
  var damping:Float;
}

/** One heater of a print job; see SceneArtifactPrinting. */
typedef SceneArtifactHeater = {
  var name:String;
  var sensor:String;
  var slot:Int;
  var mount:String;
  var target:String;
  @:optional var fan:String;
  /** The heater feeds the extruder: pushing filament while it is cold is a fault. */
  var feedsExtruder:Bool;
  var r0Ohm:Float;
  var t0Celsius:Float;
  var beta:Float;
  var pullupOhm:Float;
  var vRef:Float;
  var kp:Float;
  var ki:Float;
  var kd:Float;
  var maxDuty:Float;
  var maxTemperature:Float;
  var bandCelsius:Float;
  var pidRangeCelsius:Float;
  var gainWindowSeconds:Float;
  var gainMinCelsius:Float;
  var hysteresisCelsius:Float;
  var hysteresisWindowSeconds:Float;
  var heatCapacity:Float;
  var power:Float;
  var loss:Float;
  var fanLoss:Float;
  var ambient:Float;
}

/** Versioned, producer-independent scene geometry exchange format. */
class SceneArtifact {
  public static inline var VERSION:Int = 51;
  public static inline var MAX_BYTES:Int = 150000000;
  /**
   * Assembly definition and state records grow with the assembly, about 1.8 kB per occurrence (a 2000-part sheet router
   * is 3.6 MB): room for about 17 000 occurrences, well inside the whole artifact's limit.
   */
  public static inline var MAX_ASSEMBLY_BYTES:Int = 32000000;
  static inline var MAX_VERTICES:Int = 2000000;
  static inline var MAX_TRIANGLES:Int = 4000000;
  static inline var MAX_FACE_RANGES:Int = 100000;

  public static function encode(data:SceneArtifactData):Bytes return write(data, false);

  /**
   * The artifact's content identity: the lowercase hex SHA-256 of its encoding with every JSON section, and every JSON
   * document a section carries as text (part histories, face descriptors, the recipe document), in its canonical form
   * (`CanonicalJson`). Two artifacts of the same content have the same digest however their JSON was written.
   */
  public static function digest(data:SceneArtifactData):String
    return std.crypto.Sha256.digest(write(data, true)).toHex();

  /** `data` encoded, its JSON as written (`encode`) or canonical (`digest`). */
  static function write(data:SceneArtifactData, canonical:Bool):Bytes {
    validateHeader(data);
    function json(value:Dynamic):Bytes
      return Bytes.ofString(canonical ? CanonicalJson.encode(value) : CanonicalJson.write(value));
    function text(value:String):Bytes
      return Bytes.ofString(canonical && value.length > 0 ? CanonicalJson.encodeText(value) : value);
    var unit = data.lengthUnit == null ? LengthUnit.fromScale(data.metresPerUnit) : data.lengthUnit;
    var unitText = Bytes.ofString(unit);
    var names:Array<{
      id:Bytes,
      name:Bytes,
      finish:Bytes,
      materialId:Bytes,
      materialSpec:Bytes,
      density:Float,
      volume:Float,
      center:Array<Float>,
      inertia:Array<Float>,
      physicalMass:Float,
      physicalMassDeclared:Bool,
      physicalInertia:Array<Float>,
      faces:Bytes,
      threads:Bytes,
      details:Bytes
    }> = [];
    var assemblyDef = data.assemblyDefinition;
    var assemblyDefinition = assemblyDef
      == null ? Bytes.alloc(0) : text(AssemblyDefinitionCodec.encode(assemblyDef));
    var assemblyState = data.assemblyState == null
      || assemblyDef == null ? Bytes.alloc(0) : text(AssemblyDefinitionCodec.encodeState(assemblyDef,
      data.assemblyState));
    var presentation = data.presentation == null
      || assemblyDef == null ? Bytes.alloc(0) : text(PresentationCodec.encode(assemblyDef, data.presentation));
    if (presentation.length > 2000000) throw "Scene artifact presentation is too large";
    var recipeDocument = data.recipeDocument == null ? Bytes.alloc(0) : text(data.recipeDocument);
    var recipeDiagnostics = data.recipeDiagnostics
      == null ? Bytes.alloc(0) : json(data.recipeDiagnostics);
    if (assemblyDefinition.length > MAX_ASSEMBLY_BYTES
      || assemblyState.length > MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly metadata is too large";
    if (recipeDocument.length > 2000000) throw "Scene artifact recipe document is too large";
    if (recipeDiagnostics.length > 2000000) throw "Scene artifact recipe diagnostics are too large";
    var machining = data.machining == null ? Bytes.alloc(0) : json(data.machining);
    if (machining.length > 8000000) throw "Scene artifact machining job is too large";
    var mobileBase = data.mobileBase == null ? Bytes.alloc(0) : json(data.mobileBase);
    var mission = data.missions == null
      ? Bytes.alloc(0) : text("[" + [for (program in data.missions) encodeMission(program)].join(",") + "]");
    if (mission.length > 1000000) throw "Scene artifact mission is too large";
    var robotTools = data.robotTools == null ? Bytes.alloc(0) : json(data.robotTools);
    if (robotTools.length > 100000) throw "Scene artifact robot tools are too large";
    var robotSensors = data.robotSensors
      == null ? Bytes.alloc(0) : json(data.robotSensors);
    if (robotSensors.length > 100000) throw "Scene artifact robot sensors are too large";
    var project = data.project == null ? Bytes.alloc(0) : json(canonical ? projectRecord(data.project) : data.project);
    if (project.length > 2000000) throw "Scene artifact project settings are too large";
    var authoredMotion = data.machineMotion;
    var machineMotion = authoredMotion == null ? Bytes.alloc(0) : text(JsonWire.encode(authoredMotion));
    if (machineMotion.length > 1000000) throw "Scene artifact machine motion is too large";
    var controllers = data.controllers == null ? Bytes.alloc(0) : json(data.controllers);
    var signals = data.signals == null ? Bytes.alloc(0) : json(data.signals);
    if (controllers.length > 100000 || signals.length > 100000) throw "Scene artifact cell wiring is too large";
    var authoredSheets = data.sheets;
    var sheets = authoredSheets == null ? Bytes.alloc(0) : text(JsonWire.encode(authoredSheets));
    if (sheets.length > 2000000) throw "Scene artifact sheet stock is too large";
    var printing = data.printing == null ? Bytes.alloc(0) : json(data.printing);
    if (printing.length > 40000000) throw "Scene artifact print job is too large";
    var authoredWireCutting = data.wireCutting;
    var wireCutting = authoredWireCutting == null
      ? Bytes.alloc(0) : text(SceneWireCuttingCodec.encode(authoredWireCutting));
    if (wireCutting.length > 8000000) throw "Scene artifact wire-cutting job is too large";
    var length = 40 + presentation.length + unitText.length + assemblyDefinition.length + assemblyState.length
      + recipeDocument.length + recipeDiagnostics.length + 4 + machining.length + 4 + mobileBase.length
      + 4 + mission.length + 4 + robotTools.length + 4 + robotSensors.length + 4 + machineMotion.length
      + 4 + controllers.length + 4 + signals.length + 4 + project.length + 4 + sheets.length + 4 + printing.length + 4
      + wireCutting.length + 4;
    for (part in data.parts) {
      validatePart(part, true);
      var id = Bytes.ofString(part.id), name = Bytes.ofString(part.name);
      if (id.length == 0 || id.length > 4096
        || name.length == 0 || name.length > 4096) throw "Scene artifact has an invalid part ID or name";
      var finish = Bytes.ofString(part.appearance == null ? "neutral" : part.appearance.finish);
      var idValue = part.materialId == null ? "neutral" : part.materialId;
      var materialId = Bytes.ofString(idValue);
      var spec = part.materialSpec == null ? MaterialLibrary.require(idValue).physical.spec : part.materialSpec;
      var materialSpec = Bytes.ofString(spec);
      var density = part.materialDensity
        == null ? MaterialLibrary.require(idValue).physical.density : part.materialDensity;
      var meshProperties = MeshMassProperties.compute(part.vertices, part.indices);
      var volume = part.volume == null ? meshProperties.volume : part.volume;
      var physicalMass = part.physicalMassKg == null ? volume * density * Math.pow(data.metresPerUnit,
        3) : cast part.physicalMassKg;
      var physicalInertia = part.physicalInertiaKgM2 == null
        ? [for (value in (part.inertia == null ? meshProperties.inertia : part.inertia)) value * density
        * Math.pow(data.metresPerUnit,
        5) * (physicalMass / (volume * density * Math.pow(data.metresPerUnit,
        3)))] : part.physicalInertiaKgM2.copy();
      var faceDescriptors = part.faceDescriptors;
      var faces = faceDescriptors == null ? Bytes.alloc(0) : text(faceDescriptors);
      var threads = part.threads == null
        || part.threads.length == 0 ? Bytes.alloc(0) : text(JsonWire.encode(part.threads));
      var details = part.details == null
        || part.details.length == 0 ? Bytes.alloc(0) : text(JsonWire.encode(part.details));
      names.push({
        id: id,
        name: name,
        finish: finish,
        materialId: materialId,
        materialSpec: materialSpec,
        density: density,
        faces: faces,
        threads: threads,
        details: details,
        volume: volume,
        center: part.centerOfMass == null ? meshProperties.centerOfMass : part.centerOfMass,
        inertia: part.inertia == null ? meshProperties.inertia : part.inertia,
        physicalMass: physicalMass,
        physicalMassDeclared: part.physicalMassDeclared == null ? part.physicalMassKg
          != null : part.physicalMassDeclared,
        physicalInertia: physicalInertia
      });
      length += 250 + finish.length + materialId.length + materialSpec.length + id.length
        + name.length + part.vertices.length + part.normals.length + part.indices.length + (part.edgeSegments
        == null ? 0 : part.edgeSegments.length) + (part.edgeIds == null ? 0 : part.edgeIds.length)
        + part.faceRanges.length * 12 + 4 + faces.length + 4 + threads.length + 4 + details.length;
      if (length > MAX_BYTES) throw "Scene artifact exceeds the 150 MB limit";
    }
    var result = Bytes.alloc(length), offset = 0;
    for (byte in [77, 84, 82, 71]) result.set(offset++, byte); // MTRG.
    offset = putInt(result, offset, VERSION);
    result.setDouble(offset, data.metresPerUnit);
    offset += 8;
    offset = putInt(result, offset, unitText.length);
    result.blit(offset, unitText, 0, unitText.length);
    offset += unitText.length;
    offset = putInt(result, offset, data.parts.length);
    for (index in 0...data.parts.length) {
      var part = data.parts[index], text = names[index];
      offset = putInt(result, offset, text.id.length);
      result.blit(offset, text.id, 0, text.id.length);
      offset += text.id.length;
      offset = putInt(result, offset, text.name.length);
      result.blit(offset, text.name, 0, text.name.length);
      offset += text.name.length;
      for (color in [part.red, part.green, part.blue]) {
        result.setFloat(offset, color);
        offset += 4;
      }
      offset = putInt(result, offset, text.finish.length);
      result.blit(offset, text.finish, 0, text.finish.length);
      offset += text.finish.length;
      var appearance = part.appearance == null ? Appearances.neutral() : part.appearance;
      result.setFloat(offset, appearance.metallic);
      offset += 4;
      result.setFloat(offset, appearance.roughness);
      offset += 4;
      offset = putInt(result, offset, text.materialId.length);
      result.blit(offset, text.materialId, 0, text.materialId.length);
      offset += text.materialId.length;
      result.setDouble(offset, text.density);
      offset += 8;
      offset = putInt(result, offset, text.materialSpec.length);
      result.blit(offset, text.materialSpec, 0, text.materialSpec.length);
      offset += text.materialSpec.length;
      result.setDouble(offset, text.volume);
      offset += 8;
      for (coordinate in text.center) {
        result.setDouble(offset, coordinate);
        offset += 8;
      }
      for (component in text.inertia) {
        result.setDouble(offset, component);
        offset += 8;
      }
      result.setDouble(offset, text.physicalMass);
      offset += 8;
      result.set(offset++, text.physicalMassDeclared ? 1 : 0);
      for (component in text.physicalInertia) {
        result.setDouble(offset, component);
        offset += 8;
      }
      result.set(offset++, part.closed == true ? 1 : 0);
      offset = putInt(result, offset, part.vertexCount);
      offset = putInt(result, offset, part.indexCount);
      offset = putInt(result, offset, part.faceRanges.length);
      offset = putInt(result, offset, part.edgeSegments == null ? 0 : part.edgeSegments.length);
      for (buffer in [part.vertices, part.normals, part.indices]) {
        result.blit(offset, buffer, 0, buffer.length);
        offset += buffer.length;
      }
      if (part.edgeSegments != null) {
        result.blit(offset, part.edgeSegments, 0, part.edgeSegments.length);
        offset += part.edgeSegments.length;
      }
      if (part.edgeIds != null) {
        result.blit(offset, part.edgeIds, 0, part.edgeIds.length);
        offset += part.edgeIds.length;
      }
      for (range in part.faceRanges) {
        offset = putInt(result, offset, range.faceIndex);
        offset = putInt(result, offset, range.firstIndex);
        offset = putInt(result, offset, range.indexCount);
      }
      offset = putInt(result, offset, text.faces.length);
      result.blit(offset, text.faces, 0, text.faces.length);
      offset += text.faces.length;
      offset = putInt(result, offset, text.threads.length);
      result.blit(offset, text.threads, 0, text.threads.length);
      offset += text.threads.length;
      offset = putInt(result, offset, text.details.length);
      result.blit(offset, text.details, 0, text.details.length);
      offset += text.details.length;
    }
    offset = putInt(result, offset, assemblyDefinition.length);
    result.blit(offset, assemblyDefinition, 0, assemblyDefinition.length);
    offset += assemblyDefinition.length;
    offset = putInt(result, offset, assemblyState.length);
    result.blit(offset, assemblyState, 0, assemblyState.length);
    offset += assemblyState.length;
    offset = putInt(result, offset, presentation.length);
    result.blit(offset, presentation, 0, presentation.length);
    offset += presentation.length;
    offset = putInt(result, offset, recipeDocument.length);
    result.blit(offset, recipeDocument, 0, recipeDocument.length);
    offset += recipeDocument.length;
    offset = putInt(result, offset, recipeDiagnostics.length);
    result.blit(offset, recipeDiagnostics, 0, recipeDiagnostics.length);
    offset += recipeDiagnostics.length;
    offset = putInt(result, offset, machining.length);
    result.blit(offset, machining, 0, machining.length);
    offset += machining.length;
    offset = putInt(result, offset, mobileBase.length);
    result.blit(offset, mobileBase, 0, mobileBase.length);
    offset += mobileBase.length;
    offset = putInt(result, offset, mission.length);
    result.blit(offset, mission, 0, mission.length);
    offset += mission.length;
    offset = putInt(result, offset, robotTools.length);
    result.blit(offset, robotTools, 0, robotTools.length);
    offset += robotTools.length;
    offset = putInt(result, offset, robotSensors.length);
    result.blit(offset, robotSensors, 0, robotSensors.length);
    offset += robotSensors.length;
    offset = putInt(result, offset, machineMotion.length);
    result.blit(offset, machineMotion, 0, machineMotion.length);
    offset += machineMotion.length;
    offset = putInt(result, offset, controllers.length);
    result.blit(offset, controllers, 0, controllers.length);
    offset += controllers.length;
    offset = putInt(result, offset, signals.length);
    result.blit(offset, signals, 0, signals.length);
    offset += signals.length;
    offset = putInt(result, offset, project.length);
    result.blit(offset, project, 0, project.length);
    offset += project.length;
    offset = putInt(result, offset, sheets.length);
    result.blit(offset, sheets, 0, sheets.length);
    offset += sheets.length;
    offset = putInt(result, offset, printing.length);
    result.blit(offset, printing, 0, printing.length);
    offset += printing.length;
    offset = putInt(result, offset, wireCutting.length);
    result.blit(offset, wireCutting, 0, wireCutting.length);
    offset += wireCutting.length;
    if (offset != result.length) throw "Scene artifact size mismatch";
    return result;
  }

  static function parseJson(source:String):JsonValue return switch Json.parse(source) {
    case Ok(value): value;
    case Err(error): throw 'Invalid scene artifact JSON: $error';
  };

  static function decodeProjectJson(raw:JsonValue):SceneArtifactProject {
    var obj = raw.asObject();
    if (obj == null) throw "Invalid artifact project settings";
    var variant:Null<String> = null;
    var variantValue = obj.field("variant");
    if (variantValue != null && variantValue != JsonValue.Null) {
      variant = variantValue.asText();
      if (variant == null || variant.trim().length == 0
        || variant.length > 500) throw "Invalid artifact project variant";
      for (i in 0...variant.length) if (variant.charCodeAt(i) == 0) throw "Invalid artifact project variant";
    }
    var parts = obj.array("dynamicParts"), motions = obj.array("motions");
    if (parts == null || motions == null) throw "Invalid artifact project settings";
    var dynamicParts:Array<String> = [];
    for (idValue in parts) {
      var id = idValue.asText();
      if (id == null) throw "Invalid project dynamic part";
      dynamicParts.push(id);
    }
    var tracks:Array<SceneArtifactProjectMotion> = [];
    for (motionValue in motions) {
      var motion = motionValue.asObject();
      if (motion == null) throw "Invalid project motion";
      var joint = motion.string("joint"), loop = motion.bool("loop"), rawKeys = motion.array("keys");
      if (joint == null || loop == null || rawKeys == null) throw "Invalid project motion";
      var keys:Array<{time:Float, position:Float}> = [];
      for (keyValue in rawKeys) {
        var key = keyValue.asObject();
        if (key == null) throw "Invalid project motion key";
        var time = key.number("time"), position = key.number("position");
        if (time == null || position == null) throw "Invalid project motion key";
        keys.push({time: time, position: position});
      }
      tracks.push({joint: joint, loop: loop, keys: keys});
    }
    for (field in ["initialView", "inspectionCameras", "hiddenPrefixes"]) if (obj.has(field))
      throw 'Removed project presentation field "$field"; use AssemblyPresentation';
    var sourcesValue = obj.field("sources");
    var sources:Null<materia.project.SceneSourceMap> = sourcesValue == null
      || sourcesValue == JsonValue.Null
      ? null : materia.project.SceneSourceMap.SceneSourceMaps.decodeJson(sourcesValue);
    var navValue = obj.field("navigation");
    var navigation:Null<Array<materia.project.SceneSourceMap.SceneNavigation>> = navValue == null
      || navValue == JsonValue.Null
      ? null : materia.project.SceneSourceMap.SceneSourceMaps.decodeNavigationJson(navValue);
    var histories:Null<Array<SceneArtifactHistory>> = null;
    var historiesValue = obj.field("histories");
    if (historiesValue != null && historiesValue != JsonValue.Null) {
      var rawHistories = historiesValue.asList();
      if (rawHistories == null || rawHistories.length > 256) throw "Invalid project histories";
      histories = [];
      for (entryValue in rawHistories) {
        var entry = entryValue.asObject();
        if (entry == null) throw "Invalid project history";
        var occurrence = entry.string("occurrence"), document = entry.string("document");
        if (occurrence == null || document == null || occurrence.length == 0 || document.length == 0
          || document.length > 1000000) throw "Invalid project history";
        histories.push({occurrence: occurrence, document: document});
      }
    }
    return {
      variant: variant,
      dynamicParts: dynamicParts,
      motions: tracks,
      sources: sources,
      navigation: navigation,
      histories: histories
    };
  }

  /** Decode the portable project settings without retaining dynamic JSON object graphs. */
  public static function decodeProject(raw:Dynamic):SceneArtifactProject
    return decodeProjectJson((raw is JsonValue) ? cast raw : CanonicalJson.toJsonValue(raw));

  static function validateProject(project:SceneArtifactProject, data:SceneArtifactData):Void {
    decodeProject(project);
    if (project.dynamicParts.length > 1000 || project.motions.length > 64) throw "Too many project settings";
    var definition = data.assemblyDefinition
      == null ? null : AssemblyDefinitionFlattener.flattenView(data.assemblyDefinition);
    var occurrences = definition
      == null ? [for (part in data.parts) part.id] : [for (item in definition.occurrences) item.id];
    if (project.sources != null) materia.project.SceneSourceMap.SceneSourceMaps.validate(project.sources, data);
    if (project.histories != null) {
      var historyIds = new Map<String, Bool>();
      for (history in project.histories) {
        if (occurrences.indexOf(history.occurrence) < 0
          || historyIds.exists(history.occurrence)) throw "Invalid project history occurrence";
        historyIds.set(history.occurrence, true);
      }
    }
    if (project.navigation != null) {
      var navigationIds = new Map<String, Bool>();
      for (link in project.navigation) {
        if (occurrences.indexOf(link.occurrence) < 0
          || navigationIds.exists(link.occurrence)) throw "Invalid scene navigation occurrence";
        navigationIds.set(link.occurrence, true);
        for (text in [link.label, link.variant, link.target]) materia.project.SceneSourceMap.SceneSourceMaps.text(text);
      }
    }
    var joints = definition == null ? [] : [for (item in definition.joints) item.id];
    var seen = new Map<String, Bool>();
    for (id in project.dynamicParts) {
      if (occurrences.indexOf(id) < 0 || seen.exists(id)) throw "Invalid project dynamic part";
      seen.set(id, true);
    }
    seen = new Map();
    for (motion in project.motions) {
      if (joints.indexOf(motion.joint) < 0 || seen.exists(motion.joint)
        || motion.keys.length < 2 || motion.keys.length > 10000) throw "Invalid project joint motion";
      seen.set(motion.joint, true);
      var previous = -1.0;
      for (key in motion.keys) {
        if (!Math.isFinite(key.time) || !Math.isFinite(key.position) || key.time < 0
          || key.time <= previous || (previous < 0 && key.time != 0)) throw "Invalid project motion key";
        previous = key.time;
      }
      if (motion.loop && Math.abs(motion.keys[0].position - motion.keys[motion.keys.length - 1].position)
        > 1e-9) throw "Project motion loop must return to its starting position";
    }
  }

  static function validateMachineMotion(motion:SceneArtifactMachineMotion, data:SceneArtifactData):Void {
    var source = data.assemblyDefinition;
    if (source == null) throw "Machine motion needs an assembly";
    if (motion.belts == null || motion.belts.length > 128) throw "Machine motion needs a bounded belt list";
    var definition = AssemblyDefinitionFlattener.flattenView(source);
    var occurrences = [for (value in definition.occurrences) value.id];
    var joints = [for (value in definition.joints) value.id];
    var guard = motion.enclosureGuard;
    if (guard != null) {
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null || data.printing != null
        || data.wireCutting != null || data.missions != null)
        throw "Enclosure guard currently requires exclusive hobber/door execution ownership";
      if (joints.indexOf(guard.doorJoint) < 0
        || guard.spindleJoints == null || guard.axisJoints == null || guard.spindleJoints.length == 0
        || guard.axisJoints.length == 0) throw "Enclosure guard needs a door, spindle and axis bindings";
      for (v in [
        guard.stroke,
        guard.setupSpeedLimit,
        guard.timeoutSeconds,
        guard.lockTravelSeconds,
        guard.linearStandstillTolerance,
        guard.rotaryStandstillTolerance,
        guard.standstillConfirmationSeconds
      ]) if (!Math.isFinite(v) || v <= 0) throw "Enclosure guard policy must be finite and positive";
      if (guard.standstillConfirmationSeconds
        >= guard.timeoutSeconds) throw "Standstill confirmation must fit inside the guard timeout";
      var observed = [guard.doorJoint];
      for (id in guard.spindleJoints.concat(guard.axisJoints)) {
        if (joints.indexOf(id) < 0
          || observed.indexOf(id) >= 0) throw "Enclosure guard observations must name distinct existing joints";
        observed.push(id);
      }
      if (motion.hobbing != null) for (id in motion.hobbing.axes) if (observed.indexOf(id) < 0
        || id == guard.doorJoint) throw "Enclosure guard must observe every cutting axis";
      if (guard.closedSensor == guard.openSensor) throw "Enclosure guard needs separate end switches";
      for (id in [guard.closedSensor,
        guard.openSensor]) if (definition.sensors == null || [for (sensor in definition.sensors) if (sensor.id == id
        && sensor.kind == "joint_switch" && sensor.joint == guard.doorJoint) sensor].length
        != 1) throw "Enclosure guard end switches must observe its actual door joint";
    }

    var hobbing = motion.hobbing;
    if (hobbing != null) {
      if (hobbing.scenario != null && (["idle", "cutting", "loading"].indexOf(hobbing.scenario) < 0 || guard == null
        || hobbing.handling == null)) throw "Unified hobbing scenarios require a guard and handling configuration";
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null
        || data.printing != null || data.wireCutting != null
        || data.missions != null) throw "Hobbing requires exclusive machine-program ownership";
      if (hobbing.axes == null || hobbing.axes.length != 6
        || occurrences.indexOf(hobbing.stock) < 0) throw "Hobbing needs six joints and a stock occurrence";
      for (i in 0...6) if (joints.indexOf(hobbing.axes[i]) < 0
        || hobbing.axes.indexOf(hobbing.axes[i]) != i) throw "Invalid hobbing joint bindings";
      for (v in [
        hobbing.module,
        hobbing.width,
        hobbing.outside,
        hobbing.length,
        hobbing.wall,
        hobbing.radialStep,
        hobbing.axialStep,
        hobbing.tolerance,
        hobbing.feed,
        hobbing.cuttingSpeed,
        hobbing.controllerHz
      ]) if (!Math.isFinite(v) || v <= 0) throw "Invalid hobbing dimensions or timing";
      if (hobbing.teeth < 3 || hobbing.starts < 1 || hobbing.gashes < 2
        || hobbing.gashes > 128 || hobbing.teeth > 2000 || hobbing.starts > 16 || hobbing.controllerHz < 1
        || hobbing.controllerHz > 20000 || !Math.isFinite(hobbing.pressureAngle) || hobbing.pressureAngle <= 0
        || hobbing.pressureAngle >= Math.PI / 2) throw "Invalid hobbing gear or controller";
      var circles = Math.ceil((2.25
        * hobbing.module + hobbing.wall) / hobbing.radialStep) * Math.ceil(hobbing.width / hobbing.axialStep);
      if (!Math.isFinite(circles) || circles > 250000 || hobbing.module * hobbing.teeth
        / 2 - 1.25 * hobbing.module - hobbing.wall <= 0) throw "Hobbing stock exceeds the retained allocation budget";
    }
    for (belt in motion.belts) {
      if (occurrences.indexOf(belt.occurrence) < 0
        || joints.indexOf(belt.driverJoint) < 0 || belt.wraps == null || belt.wraps.length < 2
        || belt.wraps.length > 128 || belt.driverWrap < 0 || belt.driverWrap >= belt.wraps.length
        || (belt.driverSign != 1.0 && belt.driverSign != -1.0)) throw "Invalid moving belt attachments";
      for (value in [belt.pitch,
        belt.width, belt.thickness]) if (!Math.isFinite(value) || value <= 0.0) throw "Invalid moving belt dimensions";
      for (wrap in belt.wraps) {
        if (occurrences.indexOf(wrap.occurrence) < 0
          || wrap.connector == null || wrap.connector.length == 0 || !Math.isFinite(wrap.radius)
          || wrap.radius <= 0.0 || (wrap.side != 1 && wrap.side != -1)) throw "Invalid moving belt wrap";
        var occurrence = [for (value in definition.occurrences) if (value.id == wrap.occurrence) value][0];
        var found = false;
        for (component in definition.definitions) if (component.id
          == occurrence.definition) for (connector in component.connectors) if (connector.name
          == wrap.connector) found = true;
        if (!found) throw "Moving belt wrap connector is missing";
      }
    }
    var chains = motion.cableChains;
    if (chains != null) {
      if (chains.length > 128) throw "Too many moving cable chains";
      var seen:Map<String, Bool> = [];
      for (chain in chains) {
        if (occurrences.indexOf(chain.occurrence) < 0 || seen.exists(chain.occurrence)
          || joints.indexOf(chain.axisJoint) < 0) throw "Cable chain needs a distinct occurrence and known joint";
        seen.set(chain.occurrence, true);
        for (v in [chain.bendRadius, chain.innerWidth, chain.innerHeight, chain.wall,
          chain.travel]) if (!finite(v) || v <= 0) throw "Cable chain dimensions must be finite and positive";
        if (chain.bendRadius <= chain.innerHeight / 2 + chain.wall) throw "Cable chain bend is too tight";
        for (end in [chain.fixed, chain.moving]) {
          var found = false;
          if (end == null) throw "Cable chain end is missing";
          for (o in definition.occurrences) if (o.id == end.occurrence) for (c in definition.definitions) if (c.id
            == o.definition) for (k in c.connectors) if (k.name == end.connector) found = true;
          if (!found) throw "Cable chain end connector is missing";
        }
      }
    }
    var contacts = motion.contacts;
    if (contacts != null) {
      if (contacts.length > 1000) throw "Machine contact surface list is too large";
      var seen = new Map<String, Bool>();
      for (contact in contacts) {
        if (occurrences.indexOf(contact.occurrence) < 0
          || seen.exists(contact.occurrence)) throw "Machine contact surfaces need distinct known occurrences";
        seen.set(contact.occurrence, true);
        var surface = contact.surface;
        if (surface == null || surface.friction == null || surface.friction.length != 3
          || surface.filter == null) throw "Machine contact surface needs friction and a filter";
        for (value in surface.friction) if (!finite(value)
          || value < 0) throw "Machine contact friction must be finite and non-negative";
        if (surface.frictionDimensions != 0
          && surface.frictionDimensions != 1 && surface.frictionDimensions != 3 && surface.frictionDimensions != 4
          && surface.frictionDimensions != 6) throw "Machine contact friction dimensions must be 0, 1, 3, 4 or 6";
        for (value in [surface.contactTimeConstant, surface.contactDampingRatio]) if (!finite(value)
          || value < 0) throw "Machine contact compliance must be finite and non-negative";
      }
    }
    var patterns = motion.printedPatterns;
    if (patterns != null) {
      if (patterns.length > 1000) throw "Printed pattern list is too large";
      for (pattern in patterns) {
        if (pattern == null || occurrences.indexOf(pattern.occurrence) < 0)
          throw "A printed pattern needs a known occurrence";
        if (pattern.position == null || pattern.position.length != 3 || pattern.rotation == null
          || pattern.rotation.length != 4) throw "A printed pattern needs a position and a rotation";
        var norm = 0.0;
        for (value in pattern.position) if (!finite(value)) throw "A printed pattern's position must be finite";
        for (value in pattern.rotation) {
          if (!finite(value)) throw "A printed pattern's rotation must be finite";
          norm += value * value;
        }
        if (Math.abs(norm - 1) > 1e-6) throw "A printed pattern's rotation must be a unit quaternion";
        if (!finite(pattern.widthMm) || pattern.widthMm <= 0 || !finite(pattern.heightMm)
          || pattern.heightMm <= 0) throw "A printed pattern needs a positive size";
        var marker = pattern.marker, board = pattern.board;
        if ((marker == null) == (board == null)) throw "A printed pattern is exactly one marker or board";
        if (marker != null && (marker.dictionary < 1 || marker.dictionary > 3
          || marker.id < 0)) throw "A printed marker needs a VisionKit dictionary and an id";
        if (board != null && (board.columns < 3 || board.rows < 3 || board.columns > 100 || board.rows > 100
          || !finite(board.squareMm) || !finite(board.markerMm) || board.markerMm <= 0
          || board.markerMm >= board.squareMm || board.dictionary < 1 || board.dictionary > 3))
          throw "A printed board needs 3 to 100 squares a side, markers smaller than its squares and a dictionary";
      }
    }
    var press = motion.pressBrake;
    if (press != null) {
      if (motion.digitalProgram != null
        || motion.virtualDevice == true) throw "Press controller cannot share timed outputs or a virtual axis device";
      var owned = [press.ramJoint, press.depthAxis, press.gaugeX];
      if (press.gaugeR != null) owned.push(press.gaugeR);
      var seen = new Map<String, Bool>();
      for (id in owned) {
        if (id == null || joints.indexOf(id) < 0
          || seen.exists(id)) throw "Press controller needs distinct known ram and positioning axes";
        for (joint in definition.joints) if (joint.id == id && joint.type != materia.assembly
          .AssemblyDefinition.AssemblyJointType.Prismatic) throw 'Press controller axis "$id" must have linear travel';
        seen.set(id, true);
      }
      if (press.fingerSwitches == null || press.fingerSwitches.length != 2
        || press.fingerSwitches[0] == press.fingerSwitches[1] || press.fingerSwitches.indexOf(press.topSwitch)
        >= 0) throw "Press controller needs distinct top and two finger switches";
      for (id in [press.topSwitch].concat(press.fingerSwitches)) {
        var found = false;
        var sensors = definition.sensors;
        if (sensors != null) for (sensor in sensors) if (sensor.id == id && sensor.kind == "joint_switch") found = true;
        if (!found) throw 'Press controller switch "$id" is missing';
      }
      for (value in [
        press.positionToleranceMm,
        press.requestTimeoutSeconds,
        press.releaseTravelMm,
        press.releaseClosingForceN
      ]) if (!finite(value)
        || value <= 0) throw "Press controller needs positive finite tolerances and unloading limits";
      var extraction = press.extraction;
      if (extraction != null) for (value in [extraction.stationarySpeedMmPerSecond, extraction.stationarySeconds])
        if (!finite(value) || value <= 0) throw "Press extraction needs positive finite standstill limits";
      if (press.steps == null || press.steps.length == 0
        || press.steps.length > 10000) throw "Press controller needs a bounded nonempty program";
      function pressTravel(id:String, millimetres:Float):Void {
        for (joint in definition.joints) if (joint.id == id) {
          var bounds = joint.limits;
          var coordinate = millimetres * 0.001 / data.metresPerUnit;
          if (bounds == null || bounds.lower == null || bounds.upper == null || coordinate < bounds.lower
            || coordinate > bounds.upper) throw 'Press program exceeds bounded travel of axis "$id"';
        }
      }
      var gaugeClearanceRmm = press.gaugeClearanceRmm;
      if (gaugeClearanceRmm != null) {
        var gaugeR = press.gaugeR;
        if (gaugeR == null || !finite(gaugeClearanceRmm))
          throw "Press gauge clearance needs a finite R coordinate";
        pressTravel(gaugeR, gaugeClearanceRmm);
      }
      for (step in press.steps) {
        if (step.station == null || step.station.length == 0)
          throw "Press program step needs an installed station identity";
        if (step.holdAfterDecompression == true && press.extraction == null)
          throw "An extraction hold needs the measured readiness capability";
        for (value in [step.gaugeXmm, step.clampTravelMm, step.depthTravelMm, step.withdrawalMm])
          if (!finite(value) || value < 0) throw "Press program coordinates must be finite and nonnegative";
        if (!finite(step.gaugeRmm) || (step.gaugeRmm < 0 && press.gaugeClearanceRmm == null))
          throw "Below-zero R registration needs a finite coordinate and a derived clearance position";
        if (step.depthTravelMm <= step.clampTravelMm || step.clampTravelMm <= press.positionToleranceMm
          || press.releaseTravelMm >= step.depthTravelMm - step.clampTravelMm
          || step.withdrawalMm <= 0 || (press.gaugeR == null
          && step.gaugeRmm != 0)) throw "Press program needs ordered clamp/depth travel, withdrawal and supported R";
        pressTravel(press.ramJoint, step.clampTravelMm);
        pressTravel(press.ramJoint, step.depthTravelMm);
        pressTravel(press.depthAxis, step.depthTravelMm);
        pressTravel(press.gaugeX, step.gaugeXmm);
        pressTravel(press.gaugeX, step.gaugeXmm + step.withdrawalMm);
        if (press.gaugeR != null) pressTravel(press.gaugeR, step.gaugeRmm);
      }
      var controls = data.controllers;
      if (controls != null && controls.length > 0) {
        var matches = [for (control in controls) if (control.id == press.controllerId) control];
        if (matches.length != 1) throw "Press controller binding is missing";
        for (id in owned) if (matches[0].joints.indexOf(id) < 0) throw 'Press controller does not own joint "$id"';
        for (id in [press.topSwitch].concat(press.fingerSwitches)) if (matches[0].sensors.indexOf(id)
          < 0) throw 'Press controller does not own switch "$id"';
      } else if (press.controllerId != null) throw "Press controller binding names an absent cabinet";
      var bending = press.bending;
      if (bending != null) {
        SceneBending.validatePress(bending, at -> frameExists(definition, at), id -> occurrences.indexOf(id) >= 0);
        for (step in press.steps)
          if ([for (station in bending.stations) if (station.id == step.station) station].length != 1)
            throw 'Press program station "${step.station}" has no unique installed process binding';
      }
    }
    var digital = motion.digitalProgram;
    if (digital != null) {
      if (motion.program != null || motion.virtualDevice == true || data.machining != null
        || data.missions != null) throw "Machine digital program needs exclusive execution ownership";
      if (!finite(digital.durationSec) || digital.durationSec <= 0
        || digital.durationSec * 1e9 > 9007199254740991.0 || digital.events == null || digital.events.length == 0
        || digital.events.length > 10000) throw "Machine digital program needs a bounded duration and output list";
      var previous = 0.0;
      var times = new Map<String, Float>();
      for (event in digital.events) {
        if (!finite(event.timeSec)
          || event.timeSec < previous || event.timeSec >= digital.durationSec || event.channel == null
          || event.channel.length == 0) throw "Machine digital events need ordered times before the end and a channel";
        var last = times.get(event.channel);
        if (last != null && last == event.timeSec) throw "Machine digital output is assigned twice at one time";
        times.set(event.channel, event.timeSec);
        previous = event.timeSec;
      }
    }
    var program = motion.program;
    if (motion.virtualDevice == true && program == null) throw "A virtual machine device needs an axis program";
    if (program != null) {
      if (program.positionTolerance != null && (!Math.isFinite(program.positionTolerance)
        || program.positionTolerance <= 0.0)) throw "Machine program position tolerance must be finite and positive";
      if (program.axes == null || program.axes.length < 1 || program.axes.length > 64 || program.waypoints == null
        || program.waypoints.length < 1 || program.waypoints.length > 10000) throw "Invalid machine axis program";
      var seen = new Map<String, Bool>();
      for (id in program.axes) {
        if (joints.indexOf(id) < 0 || seen.exists(id)) throw "Machine program needs distinct known axes";
        seen.set(id, true);
      }
      for (point in program.waypoints) {
        if (point == null || point.length != program.axes.length) throw "Machine waypoint joint count mismatch";
        for (value in point) if (!Math.isFinite(value)) throw "Machine waypoint must be finite";
      }
    }
  }

  public static function decode(source:Bytes):SceneArtifactData {
    if (source == null || source.length > MAX_BYTES) throw "Scene artifact is missing or too large";
    return new SceneArtifactReader(source).read();
  }

  /** Decode while borrowing mesh buffers from source. Keep source immutable while using the result.
	 * Views retain the source buffer; decode() still returns independent mesh buffers. */
  public static function decodeView(source:Bytes):SceneArtifactData {
    if (source == null || source.length > MAX_BYTES) throw "Scene artifact is missing or too large";
    return new SceneArtifactReader(source, true).read();
  }

  static function validateHeader(data:SceneArtifactData):Void {
    if (data == null || !finite(data.metresPerUnit) || data.metresPerUnit <= 0.0 || data.parts == null
      || data.parts.length == 0 || data.parts.length > 1000) throw "Scene artifact has invalid units or part count";
    if (data.lengthUnit != null && Math.abs(LengthUnit.metresPerUnit(data.lengthUnit) - data.metresPerUnit)
      > 1e-12) throw "Scene artifact length unit and scale disagree";
    var ids = new Map<String, Bool>();
    for (part in data.parts) {
      if (part.id == null || part.id.trim().length == 0
        || ids.exists(part.id)) throw "Scene artifact has a duplicate or empty part ID";
      ids.set(part.id, true);
    }
    if (data.assemblyState != null
      && data.assemblyDefinition == null) throw "Scene artifact assembly state has no definition";
    if (data.presentation != null) {
      if (data.assemblyDefinition == null) throw "Scene artifact presentation has no definition";
      PresentationCodec.validate(data.assemblyDefinition, data.presentation);
    }
    var assemblyDefinition = data.assemblyDefinition;
    if (assemblyDefinition != null) {
      AssemblyDefinitionCodec.validate(assemblyDefinition);
      assemblyDefinition = AssemblyDefinitionFlattener.flattenView(assemblyDefinition);
      for (definition in assemblyDefinition.definitions) if (!ids.exists(definition.id))
        throw 'Assembly component definition "${definition.id}" has no geometry part';
      if (data.assemblyState != null) AssemblyDefinitionCodec.validateState(assemblyDefinition, data.assemblyState);
    }
    if (data.project != null) validateProject(data.project, data);
    if (data.sheets != null) validateSheets(data);
    var missions = data.missions;
    if (data.machining != null && missions != null) for (program in missions) if (data.machining.controllerId == null
      || program.controllerId == null || data.machining.controllerId
      == program.controllerId) throw "Scene artifact CNC job and mission need distinct controller owners";
    if (data.printing != null && (data.machining != null
      || missions != null)) throw "Scene artifact cannot combine a print job with machining or a mission";
    if (data.wireCutting != null) {
      var motion = data.machineMotion;
      if (data.machining != null || data.printing != null || missions != null || data.sheets != null
        || (motion != null && (motion.program != null || motion.digitalProgram != null || motion.pressBrake != null
        || motion.hobbing != null || motion.enclosureGuard != null)))
        throw "Scene artifact wire cutting needs exclusive execution ownership";
      SceneWireCuttingCodec.validate(data.wireCutting, data);
    }
    if (data.printing != null) validatePrinting(data.printing, data);
    if (data.machining != null) validateMachining(data.machining, ids, data.assemblyDefinition);
    if (data.mobileBase != null) validateMobileBase(data.mobileBase, data.assemblyDefinition);
    if (data.robotTools != null) validateRobotTools(data.robotTools, data);
    if (data.robotSensors != null) validateRobotSensors(data.robotSensors, data);
    if (data.machineMotion != null) validateMachineMotion(data.machineMotion, data);
    if (data.controllers != null || data.signals != null) validateCell(data);
    if (missions != null) {
      if (missions.length == 0) throw "Scene artifact missions are empty";
      // Without modelled controllers the scene is one robot with one implicit controller and one program.
      if (data.controllers == null && (missions.length != 1 || missions[0].controllerId
        != null)) throw "Scene artifact without controllers holds one program for its one robot";
      var owners = new Map<String, Bool>();
      for (program in missions) {
        var owner = program.controllerId;
        if (data.controllers != null && (owner == null || owners.exists(owner)))
          throw 'Scene artifact missions need one program per robot controller, not "$owner" again';
        if (owner != null) owners.set(owner, true);
        validateMission(program, data);
      }
    }
  }

  static function validateSheets(data:SceneArtifactData):Void {
    var stocks = data.sheets, assembly = data.assemblyDefinition, project = data.project;
    if (stocks == null || stocks.length == 0 || stocks.length > 1000 || assembly == null || project == null)
      throw "Scene sheet stock needs an assembly and dynamic project occurrences";
    var flat = AssemblyDefinitionFlattener.flattenView(assembly), seen = new Map<String, Bool>();
    for (stock in stocks) {
      if (stock.occurrence == null || seen.exists(stock.occurrence)
        || project.dynamicParts.indexOf(stock.occurrence) < 0
        || [for (item in flat.occurrences) if (item.id == stock.occurrence) item].length != 1)
        throw "Scene sheet stock needs one distinct dynamic occurrence";
      seen.set(stock.occurrence, true);
      for (joint in flat.joints) if (joint.parent == stock.occurrence || joint.child == stock.occurrence)
        throw "Scene sheet stock cannot be a joint member";
      if (stock.graph == null || stock.initialAngles == null || !finite(stock.maximumErrorMm)
        || stock.maximumErrorMm <= 0)
        throw "Scene sheet stock needs a graph, actual angles and positive patch resolution";
      materia.sheetmetal.SheetDefinition.SheetDefinitions.validateVersion(stock.graph);
      var bends = new Map<Int, Bool>();
      for (entry in stock.initialAngles) {
        if (bends.exists(entry.bend) || !finite(entry.angle) || Math.abs(entry.angle) > Math.PI
          || [for (bend in stock.graph.bends) if (bend.id == entry.bend) bend].length != 1)
          throw "Scene sheet stock has a duplicate, unknown or invalid actual bend angle";
        bends.set(entry.bend, true);
      }
    }
  }

  static function validateCell(data:SceneArtifactData):Void {
    var controllers = data.controllers;
    if (controllers == null || controllers.length == 0 || controllers.length > 32
      || data.assemblyDefinition == null) throw "Scene artifact cell needs controllers and an assembly";
    var flat = AssemblyDefinitionFlattener.flatten(data.assemblyDefinition);
    var validJoints = new Map<String, Bool>();
    for (joint in flat.joints) if ('${joint.role}' == "tree"
      && '${joint.type}' != "fixed") validJoints.set(joint.id,
      true);
    var validSensors = new Map<String, Bool>();
    if (flat.sensors != null) for (sensor in flat.sensors) validSensors.set(sensor.id, true);
    var owners = new Map<String, String>();
    var sensorOwners = new Map<String, String>();
    var cabinetIds = new Map<String, Bool>();
    var outputs = new Map<String, Array<String>>();
    for (cabinet in controllers) {
      if (cabinet == null || cabinet.id == null || cabinet.id.length == 0
        || cabinetIds.exists(cabinet.id) || (cabinet.kind != Robot && cabinet.kind != Cnc
        && cabinet.kind != PressBrake) || cabinet.joints == null || cabinet.sensors == null
        || cabinet.channels == null || cabinet.analogChannels == null)
        throw "Scene artifact cell has an invalid controller";
      for (channel in cabinet.analogChannels) if (cabinet.channels.indexOf(channel) < 0)
        throw 'Scene artifact controller "${cabinet.id}" has analog channel "$channel" outside its channels';
      cabinetIds.set(cabinet.id, true);
      var channelIds = new Map<String, Bool>();
      for (channel in cabinet.channels) {
        if (channel == null || channel.length == 0 || channelIds.exists(channel))
          throw 'Scene artifact controller "${cabinet.id}" has a duplicate or empty channel';
        channelIds.set(channel, true);
      }
      outputs.set(cabinet.id, cabinet.channels);
      for (joint in cabinet.joints) {
        if (!validJoints.exists(joint)
          || owners.exists(joint)) throw 'Scene artifact cell joint "$joint" has no unique owner';
        owners.set(joint, cabinet.id);
      }
      for (sensor in cabinet.sensors) {
        if (!validSensors.exists(sensor)
          || sensorOwners.exists(sensor)) throw 'Scene artifact cell sensor "$sensor" has no unique owner';
        sensorOwners.set(sensor, cabinet.id);
      }
    }
    for (joint in validJoints.keys()) if (!owners.exists(joint))
      throw 'Scene artifact cell joint "$joint" has no controller';
    if (flat.couplings != null) for (coupling in flat.couplings) if (owners.get(coupling.source)
      != owners.get(coupling.target)) throw 'Scene artifact coupling "${coupling.id}" crosses controllers';
    if (flat.sensors != null) for (sensor in flat.sensors) {
      var owner = sensorOwners.get(sensor.id);
      if (owner == null) throw 'Scene artifact cell sensor "${sensor.id}" has no controller';
      if (sensor.joint != null && owners.exists(sensor.joint) && owners.get(sensor.joint)
        != owner)
        throw 'Scene artifact sensor "${sensor.id}" is wired to "$owner" but observes joint "${sensor.joint}" owned by "${owners.get(sensor.joint)}"';
    }
    if (flat.actuators != null) for (actuator in flat.actuators) {
      var cabinet = owners.get(actuator.joint), channels = cabinet == null ? null : outputs.get(cabinet);
      function requireChannel(channel:String):Void {
        var available = channels;
        if (available == null || available.indexOf(channel)
          < 0) throw 'Scene artifact actuator "${actuator.id}" has no output "$channel" on its joint owner';
      }
      var cylinder = actuator.cylinder;
      if (cylinder != null) {
        requireChannel(cylinder.channelA);
        if (cylinder.channelB != null) requireChannel(cylinder.channelB);
      }
      var speed = actuator.processVelocity;
      if (speed != null) {
        requireChannel(speed.speedChannel);
        requireChannel(speed.directionChannel);
      }
      var brake = actuator.brake;
      if (brake != null) requireChannel(brake.releaseChannel);
    }
    var signalIds = new Map<String, Bool>(), destinations = new Map<String, Bool>();
    if (data.signals != null) for (signal in data.signals) {
      if (signal == null || signal.name == null || signal.name.length == 0 || signal.from == null
        || signal.to == null || !cabinetIds.exists(signal.from.controller) || !cabinetIds.exists(signal.to.controller)
        || signal.from.port == null || signal.from.port.length == 0 || signal.to.port == null
        || signal.to.port.length == 0 || signalIds.exists(signal.name) || destinations.exists(signal.to.controller
        + "/" + signal.to.port)) throw "Scene artifact cell has an invalid signal";
      signalIds.set(signal.name, true);
      destinations.set(signal.to.controller + "/" + signal.to.port, true);
      var sourceChannels = outputs.get(signal.from.controller);
      if (sourceChannels == null || sourceChannels.indexOf(signal.name)
        < 0) throw 'Scene artifact signal "${signal.name}" has no source output channel';
      var source = [for (c in controllers) if (c.id == signal.from.controller) c][0];
      if ((source.analogChannels.indexOf(signal.name) >= 0) != signal.analog)
        throw 'Scene artifact signal "${signal.name}" and its source terminal disagree on analog';
    }
    if (data.machining != null
      && (data.machining.controllerId == null || [for (c in controllers) if (c.id == data.machining.controllerId
      && c.kind == Cnc) c].length != 1)) throw "Scene artifact machining job needs its CNC controller";
    var machining = data.machining;
    if (machining != null) for (axis in machining.axes) if (owners.get(axis)
      != machining.controllerId) throw 'Scene artifact CNC axis "$axis" belongs to a different controller';
    var motion = data.machineMotion;
    if (motion != null && motion.pressBrake != null) {
      var press = motion.pressBrake;
      if (press.controllerId == null
        || [for (c in controllers) if (c.id == press.controllerId && c.kind == PressBrake) c].length != 1)
        throw 'Scene artifact press program controller "${press.controllerId}" must name its press-brake cabinet';
    }
    if (motion != null && motion.program != null) {
      var axes = motion.program.axes;
      if (axes.length == 0 || !owners.exists(axes[0])) throw "Scene artifact axis program has no controller";
      for (axis in axes) if (owners.get(axis)
        != owners.get(axes[0])) throw 'Scene artifact axis program crosses controllers at "$axis"';
    }
    var printing = data.printing;
    if (printing != null) for (axis in printing.axes) if (owners.get(axis) != owners.get(printing.extruder))
      throw 'Scene artifact print axis "$axis" and the extruder belong to different controllers';
    if (data.missions != null) for (program in data.missions) if (program.controllerId == null
      || [for (c in controllers) if (c.id == program.controllerId
      && c.kind == Robot) c].length != 1) throw "Scene artifact mission needs its robot controller";
  }

  static function decodeControllers(raw:JsonValue):Array<SceneArtifactCellController> {
    function fail():Dynamic throw "Scene artifact controllers are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function names(value:Null<JsonValue>):Array<String> {
      var list = value == null ? null : value.asList();
      if (list == null) return fail();
      return [for (item in list) name(item)];
    }
    function kind(value:Null<JsonValue>):CabinetKind return switch name(value) {
      case "robot": Robot;
      case "cnc": Cnc;
      case "pressBrake": PressBrake;
      case _: fail();
    };
    var list = raw.asList();
    if (list == null) return fail();
    return [for (itemValue in list) {
      var item = object(itemValue);
      {
        id:name(item.field("id")),
          kind:kind(item.field("kind")),
          joints:names(item.field("joints")),
          sensors:names(item.field("sensors")),
          channels:names(item.field("channels")),
          analogChannels:names(item.field("analogChannels"))
      };
    }];
  }

  static function decodeSignals(raw:JsonValue):Array<SceneArtifactCellSignal> {
    function fail():Dynamic throw "Scene artifact signals are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function flag(value:Null<JsonValue>):Bool {
      var result = value == null ? null : value.asBool();
      return result != null ? result : fail();
    }
    function port(value:Null<JsonValue>):SceneArtifactSignalPort {
      var obj = object(value);
      return {controller: name(obj.field("controller")), port: name(obj.field("port"))};
    }
    var list = raw.asList();
    if (list == null) return fail();
    return [for (itemValue in list) {
      var item = object(itemValue);
      {
        name:name(item.field("name")),
          from:port(item.field("from")),
          to:port(item.field("to")),
          analog:flag(item.field("analog"))
      };
    }];
  }

  /**
	 * The robot controller that carries `tool`: the one driving a joint on the path from the tool (or, for a
	 * changeable tool, its changer master) to the assembly root. Null without modelled controllers or when none does.
	 */
  public static function toolController(data:SceneArtifactData, tool:SceneArtifactRobotTool):Null<String> {
    var controllers = data.controllers, definition = data.assemblyDefinition;
    if (controllers == null || definition == null || tool == null || tool.contact == null) return null;
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var start = tool.contact.occurrence;
    if (data.missions != null) for (program in data.missions) {
      // A changeable tool rides the changer master on the arm, not a joint of its own.
      var changer = program.toolChanger;
      if (changer != null) for (candidate in changer.tools) if (candidate.channel == tool.channel
        && (candidate.occurrence == tool.contact.occurrence
        || tool.contact.occurrence.startsWith(candidate.occurrence + "/"))) start = changer.master.occurrence;
    }
    var current = start, visited = new Map<String, Bool>();
    while (current != null && !visited.exists(current)) {
      visited.set(current, true);
      var incoming = [for (joint in flat.joints) if (joint.child == current) joint];
      if (incoming.length == 0) return null;
      for (controller in controllers) if (controller.kind == Robot
        && controller.joints.indexOf(incoming[0].id) >= 0) return controller.id;
      current = incoming[0].parent;
    }
    return null;
  }

  /** Records each tool's carrying controller (`toolController`) in a scene with modelled controllers. */
  public static function assignToolControllers(data:SceneArtifactData):Void {
    if (data.controllers == null || data.robotTools == null) return;
    for (tool in data.robotTools) {
      var owner = toolController(data, tool);
      if (owner == null) throw 'Robot tool "${tool.contact.occurrence}" is carried by no robot controller';
      tool.controller = owner;
    }
  }

  static function pneumaticDoubleSolenoid(cylinder:Null<materia.assembly.AssemblyDefinition.AssemblyCylinderDrive>):Bool {
    if (cylinder == null || cylinder.channelB == null) return false;
    return switch cylinder.control {
      case Pneumatic(_, _, _): true;
      case Hydraulic(_, _, _, _): false;
    };
  }

  static function validateRobotTools(tools:Array<SceneArtifactRobotTool>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    var definition = data.assemblyDefinition;
    if (definition == null) fail("needs the robot's assembly definition");
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var channels = new Map<String, Bool>();
    var torches = new Map<String, Int>(), drivers = new Map<String, Int>();
    function count(counts:Map<String, Int>, owner:String):Int {
      var next = (counts.exists(owner) ? counts.get(owner) : 0) + 1;
      counts.set(owner, next);
      return next;
    }
    for (tool in tools) {
      if (tool == null || (tool.kind != "suction" && tool.kind != "gripper" && tool.kind != "torch"
        && tool.kind != "screwdriver")) fail('kind "${tool == null ? null : tool.kind}" is unknown');
      var contact = tool.contact;
      var occurrence = contact == null ? [] : [for (item in flat.occurrences) if (item.id == contact.occurrence) item];
      if (occurrence.length != 1) fail("touches with no occurrence of the assembly");
      var found = false;
      for (component in flat.definitions) if (component.id
        == occurrence[0].definition) for (connector in component.connectors) if (connector.name
        == contact.connector) found = true;
      if (!found) fail('has no contact connector "${contact.connector}" on "${contact.occurrence}"');
      if (tool.members == null || tool.members.length == 0 || tool.members.indexOf(contact.occurrence)
        < 0) fail("needs its exact CAD tool members, including the contact occurrence");
      var memberIds = new Map<String, Bool>();
      for (member in tool.members) {
        if (memberIds.exists(member) || [for (item in flat.occurrences) if (item.id
          == member) item].length != 1) fail('has an invalid or repeated CAD tool member "$member"');
        memberIds.set(member, true);
      }
      if (tool.channel == null
        || tool.channel.length == 0 || channels.exists(tool.channel)) fail("needs a channel of its own");
      channels.set(tool.channel, true);
      // The tool belongs to the robot controller whose arm carries it: a joint that controller drives lies on
      // the tool's path to the assembly root.
      if (data.controllers == null) {
        if (tool.controller
          != null) fail('"${contact.occurrence}" names controller "${tool.controller}" in a scene without controllers');
      } else {
        var owners = [for (candidate in data.controllers) if (candidate.id == tool.controller) candidate];
        if (owners.length != 1
          || owners[0].kind != Robot) fail('"${contact.occurrence}" names no robot controller "${tool.controller}"');
        if (toolController(data, tool) != tool.controller)
          fail('"${contact.occurrence}" is not carried by an arm of controller "${tool.controller}"');
      }
      if (tool.sensor != null && tool.sensor.length == 0) fail("has an empty sensor name");
      if (tool.kind != "screwdriver" && tool.screwdriver != null) fail("has screwdriver data on another tool kind");
      if (tool.kind == "screwdriver") {
        function driverProblem(detail:String):Void fail('"${contact.occurrence}" $detail');
        if (count(drivers,
          tool.controller == null ? "" : tool.controller) > 1 || tool.torch != null || tool.gripper != null
          || tool.sensor == null) driverProblem("needs one screwdriver, a sensor and no other process description");
        var driver = tool.screwdriver;
        if (driver == null) {
          driverProblem("has no screwdriver description");
          return;
        }
        if (driver.bitMember == null || !memberIds.exists(driver.bitMember))
          driverProblem('needs its exact screwdriver bit member, "${driver.bitMember}"');
        var bitMounts = [for (joint in flat.joints) if (joint.type == "fixed"
          && ((joint.parent == contact.occurrence && joint.child == driver.bitMember)
          || (joint.child == contact.occurrence && joint.parent == driver.bitMember))) joint];
        if (bitMounts.length
          != 1) driverProblem('needs its bit member "${driver.bitMember}" fixed directly to the spindle');
        if (driver.bit == null || ["hex-socket", "hexalobular", "cross", "hex-head", "slot"].indexOf(driver.bit.kind)
          < 0 || driver.bit.size == null || driver.bit.size.length == 0) driverProblem("has an invalid bit drive");
        if (driver.bit.kind != "hexalobular") {
          var size = Float.parse(driver.bit.size.trim()).unwrapOr(Float.NaN);
          if (!finite(size) || '$size' != driver.bit.size || (driver.bit.kind == "cross" ? size < 0
            || size != Math.floor(size) : size <= 0)) driverProblem("has an invalid numeric bit size");
        }
        for (value in [driver.maxTorque, driver.maxSpeed, driver.strokeMm, driver.springRate]) if (!finite(value)
          || value <= 0) driverProblem("needs finite positive capacity, stroke and spring rate");
        for (name in [driver.directionChannel, driver.programChannel, driver.vacuumChannel]) {
          if (name == null
            || name.length == 0 || channels.exists(name)) driverProblem("needs distinct driver channels");
          channels.set(name, true);
        }
        var feed = [for (joint in flat.joints) if (joint.id == driver.feedJoint && joint.type == "prismatic") joint];
        var spindle = [for (joint in flat.joints) if (joint.id == driver.spindleJoint
          && joint.type == "continuous") joint];
        if (feed.length != 1 || spindle.length != 1 || spindle[0].child != contact.occurrence || spindle[0].parent
          != feed[0].child) driverProblem("needs its real feed and spindle joints on the contact chain");
        var limits = feed[0].limits;
        var millimetresPerUnit = LengthUnit.metresPerUnit(flat.lengthUnit == null ? "mm" : flat.lengthUnit) * 1000;
        if (limits == null || limits.lower == null || limits.upper == null
          || Math.abs(((cast limits.upper:Float) - (cast limits.lower:Float)) * millimetresPerUnit - driver.strokeMm)
          > 1e-6) driverProblem("feed limits disagree with its stated stroke");
        var rotation = spindle[0].limits;
        if (rotation == null || rotation.velocity == null || rotation.effort == null
          || Math.abs((cast rotation.velocity:Float) - driver.maxSpeed) > 1e-6 || Math.abs((cast rotation.effort:Float)
          - driver.maxTorque) > 1e-6) driverProblem("spindle limits disagree with its stated capacity");
        if (limits.effort == null || Math.abs((cast limits.effort:Float) - driver.springRate * driver.strokeMm)
          > 1e-6) driverProblem("feed effort disagrees with its spring at full stroke");
        var encoders = flat.encoders == null ? [] : flat.encoders;
        if ([for (encoder in encoders) if (encoder.id == driver.strokeEncoder
          && encoder.joint == driver.feedJoint) encoder].length != 1) driverProblem("needs its feed stroke encoder");
        continue;
      }
      if (tool.kind == "suction") {
        if (tool.torch != null || tool.gripper != null) fail("is a suction tool with another tool description");
        SuctionModels.validate(tool.suction);
        var cups = tool.suctionContacts;
        if (cups == null || cups.length == 0) fail("needs its actual suction cup contacts");
        else {
          var cupIds = new Map<String, Bool>();
          for (cup in cups) {
            if (cup == null || !memberIds.exists(cup.occurrence)) fail("has a cup outside its mounted tool");
            else {
              var key = cup.occurrence + "/" + cup.connector;
              if (cupIds.exists(key)) fail("repeats a suction cup contact");
              cupIds.set(key, true);
              var cupOccurrence = [for (item in flat.occurrences) if (item.id == cup.occurrence) item];
              var connected = false;
              for (component in flat.definitions) if (component.id
                == cupOccurrence[0].definition) for (connector in component.connectors) if (connector.name
                == cup.connector) connected = true;
              if (!connected) fail("has a cup without its CAD contact connector");
            }
          }
        }
        continue;
      }
      if (tool.suction != null || tool.suctionContacts != null) fail("has suction assumptions on another tool kind");
      if (tool.kind == "gripper") {
        if (tool.torch != null) fail("is a gripper with a torch description");
        if (tool.sensor == null) fail("has no jaw-state sensor");
        var gripper = tool.gripper;
        if (gripper == null) {
          fail("is a gripper with no jaw description");
          return;
        }
        if (!finite(gripper.minimumPartWidthMm) || !finite(gripper.nominalPartWidthMm)
          || !finite(gripper.maximumPartWidthMm) || !finite(gripper.fingerLengthMm)
          || !finite(gripper.fingerPadFrictionCoefficient) || !(gripper.fingerPadFrictionCoefficient > 0)
          || !finite(gripper.fingerPadTorsionalFrictionMm) || !(gripper.fingerPadTorsionalFrictionMm > 0)
          || !(gripper.minimumPartWidthMm > 0) || gripper.minimumPartWidthMm > gripper.nominalPartWidthMm
          || gripper.nominalPartWidthMm > gripper.maximumPartWidthMm
          || !(gripper.fingerLengthMm > 0)) fail("has invalid jaw width or finger reach data");
        if (gripper.padMembers == null || gripper.padMembers.length == 0 || gripper.envelopeMembers == null
          || gripper.envelopeMembers.length == 0) fail("needs named CAD pads and its gripper envelope");
        for (member in gripper.envelopeMembers) if (!memberIds.exists(member))
          fail('gripper envelope member "$member" is outside its mounted tool');
        for (member in gripper.padMembers) if (gripper.envelopeMembers.indexOf(member)
          < 0) fail('gripper pad "$member" is outside its envelope');
        var sensors = flat.sensors == null ? [] : flat.sensors;
        var foundSwitch = [for (sensor in sensors) if (sensor.id == tool.sensor
          && sensor.kind == "joint_switch") sensor];
        if (foundSwitch.length != 1) fail('has no physical joint switch "${tool.sensor}"');
        var actuators = flat.actuators == null ? [] : flat.actuators;
        var cylinders = [for (actuator in actuators) if (actuator.joint == foundSwitch[0].joint
          && pneumaticDoubleSolenoid(actuator.cylinder)) actuator];
        if (cylinders.length
          != 1) fail('has no unique double-solenoid cylinder on jaw switch joint "${foundSwitch[0].joint}"');
        continue;
      }
      // A torch is worked on three channels and reports on one sensor; the weld circuit closes through its work.
      var welder = tool.torch;
      if (welder == null) {
        fail("is a torch with no welder description");
        return;
      }
      if (tool.sensor == null) fail("is a torch with no weld sensor");
      if (count(torches,
        tool.controller == null ? "" : tool.controller) > 1) fail("is a second torch: the robot welds with one");
      for (name in [welder.wireSpeedChannel, welder.voltageChannel]) {
        if (name == null
          || name.length == 0 || channels.exists(name)) fail("needs wire speed and voltage channels of its own");
        channels.set(name, true);
      }
      if (welder.groundedWork == null || welder.groundedWork.length
        == 0) fail("is a torch with no grounded work: the arc has nothing to return through");
      var grounded = new Map<String, Bool>();
      for (id in welder.groundedWork) {
        if (grounded.exists(id) || [for (item in flat.occurrences) if (item.id == id) item].length
          != 1) fail('names grounded work "$id", which is not a distinct occurrence of the assembly');
        grounded.set(id, true);
      }
      if (!(finite(welder.maxCurrentA)
        && welder.maxCurrentA > 0 && welder.maxCurrentA <= 2000)) fail("needs a supply rating between 0 and 2000 A");
      if (!(finite(welder.efficiency)
        && welder.efficiency > 0 && welder.efficiency <= 1)) fail("needs a supply efficiency in (0, 1]");
      if (!(finite(welder.wireDiameterMm)
        && welder.wireDiameterMm >= 0.5 && welder.wireDiameterMm <= 4.0)) fail("needs a wire between 0.5 and 4 mm");
      if (!(finite(welder.stickoutMm)
        && welder.stickoutMm > 0 && welder.stickoutMm <= 50)) fail("needs a stickout between 0 and 50 mm");
      if (!(finite(welder.maxWireSpeedMPerMin) && welder.maxWireSpeedMPerMin >= 1
        && welder.maxWireSpeedMPerMin <= 60)) fail("needs a top wire speed between 1 and 60 m/min");
      if (!(finite(welder.depositionEfficiency) && welder.depositionEfficiency > 0.3
        && welder.depositionEfficiency <= 1)) fail("needs a deposition efficiency between 0.3 and 1");
    }
  }

  static function validateRobotSensors(sensors:Array<SceneArtifactRobotSensor>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot sensor $detail';
    var definition = data.assemblyDefinition;
    if (definition == null) fail("needs the robot's assembly definition");
    var flat = AssemblyDefinitionFlattener.flattenView(cast definition);
    var ids = new Map<String, Bool>();
    for (sensor in sensors) {
      if (sensor == null || (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser"
        && sensor.kind != "tool_contact" && sensor.kind != "force_torque"))
        fail('kind "${sensor == null ? null : sensor.kind}" is unknown');
      if (sensor.id == null || sensor.id.length == 0 || ids.exists(sensor.id)) fail("needs an id of its own");
      ids.set(sensor.id, true);
      var mount = sensor.mount;
      var occurrence = mount == null ? [] : [for (item in flat.occurrences) if (item.id == mount.occurrence) item];
      if (occurrence.length != 1) fail('"${sensor.id}" is mounted on no occurrence of the assembly');
      var found = false;
      for (component in flat.definitions) if (component.id
        == occurrence[0].definition) for (connector in component.connectors) if (connector.name
        == mount.connector) found = true;
      if (!found) fail('"${sensor.id}" has no mount connector "${mount.connector}" on "${mount.occurrence}"');
      if (sensor.kind == "lidar" || sensor.kind == "camera" || sensor.kind == "laser") {
        var rate = sensor.updateRate;
        if (rate == null || !finite(rate) || rate <= 0) fail('"${sensor.id}" needs a positive rate');
      }
      var lidar = sensor.lidar, camera = sensor.camera, laser = sensor.laser;
      if ((sensor.kind == "lidar") != (lidar != null) || (sensor.kind == "camera") != (camera != null)
        || (sensor.kind == "laser") != (laser != null))
        fail('"${sensor.id}" needs exactly the model of its kind');
      if (lidar != null) {
        if (lidar.rayCount < 2 || lidar.rayCount > 360) fail('"${sensor.id}" needs 2 to 360 rays');
        if (!finite(lidar.maxRange) || lidar.maxRange <= 0) fail('"${sensor.id}" needs a positive range');
      }
      if (camera != null) {
        if (camera.width < 1 || camera.height < 1 || camera.width > 8192
          || camera.height > 8192) fail('"${sensor.id}" needs an image of 1 to 8192 pixels a side');
        if (!finite(camera.fx) || camera.fx <= 0 || !finite(camera.fy) || camera.fy <= 0
          || !finite(camera.cx) || !finite(camera.cy))
          fail('"${sensor.id}" needs finite intrinsics with positive focal lengths');
        if (!finite(camera.nearPlane) || camera.nearPlane <= 0 || !finite(camera.farPlane)
          || camera.farPlane <= camera.nearPlane)
          fail('"${sensor.id}" needs a positive near plane before its far plane');
        for (value in [
          camera.imageNoise,
          camera.depthNoiseConstant,
          camera.depthNoiseQuadratic,
          camera.depthQuantization
        ]) if (!finite(value) || value < 0) fail('"${sensor.id}" needs finite, non-negative noise');
      }
      if (laser != null) {
        if (laser.width < 2 || laser.height < 2 || laser.width > (536870911 / laser.height).toInt()
          || !finite(laser.fovY) || laser.fovY <= 0 || laser.fovY >= Math.PI
          || !finite(laser.nearMeters) || laser.nearMeters <= 0 || !finite(laser.farMeters)
          || laser.farMeters <= laser.nearMeters || !finite(laser.sheetOffsetMeters)
          || !finite(laser.maxSurfaceStepMeters) || laser.maxSurfaceStepMeters <= 0
          || !finite(laser.deliveryLatencySeconds) || laser.deliveryLatencySeconds < 0)
          fail("laser calibration has invalid dimensions, projection or timing");
        function unit(value:Null<Array<Float>>):Bool {
          if (value == null || value.length != 3) return false;
          var squared = 0.0;
          for (item in value) {
            if (!finite(item)) return false;
            squared += item * item;
          }
          return Math.abs(squared - 1) <= 1e-6;
        }
        if (!unit(laser.sheetNormal) || !unit(laser.transverseAxis)) fail("laser sheet axes must be unit vectors");
        var dot = 0.0;
        for (index in 0...3) dot += laser.sheetNormal[index] * laser.transverseAxis[index];
        if (Math.abs(dot) > 1e-6) fail("laser transverse axis must lie in its sheet");
      }
      if (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser" && sensor.updateRate != null)
        fail('"${sensor.id}" contact or force/torque source cannot carry scan settings');
    }
  }

  /** Robot sensors from their JSON section, typed field by field. */
  static function decodeRobotSensors(decoded:JsonValue):Array<SceneArtifactRobotSensor> {
    function fail():Dynamic throw "Scene artifact robot sensors are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function integer(value:JsonObject, name:String):Int {
      var item = number(value, name);
      return item == Math.ffloor(item) && Math.abs(item) < 2147483648.0 ? item.toInt() : fail();
    }
    function optionalNumber(value:JsonObject, name:String):Null<Float> {
      var item = value.field(name);
      if (item == null || item == JsonValue.Null) return null;
      var num = item.asNumber();
      return num != null ? num : fail();
    }
    var list = decoded.asList();
    if (list == null) return fail();
    return [for (rawValue in list) {
      var raw = object(rawValue);
      var mount = object(raw.field("mount"));
      var sensor:SceneArtifactRobotSensor = {
        kind: text(raw, "kind"),
        id: text(raw, "id"),
        mount: {occurrence: text(mount, "occurrence"), connector: text(mount, "connector")},
        updateRate: optionalNumber(raw, "updateRate")
      };
      var lidarVal = raw.field("lidar");
      if (lidarVal != null && lidarVal != JsonValue.Null) {
        var lidar = object(lidarVal);
        sensor.lidar = {rayCount: integer(lidar, "rayCount"), maxRange: number(lidar, "maxRange")};
      }
      var cameraVal = raw.field("camera");
      if (cameraVal != null && cameraVal != JsonValue.Null) {
        var camera = object(cameraVal);
        sensor.camera = {
          width: integer(camera, "width"),
          height: integer(camera, "height"),
          fx: number(camera, "fx"),
          fy: number(camera, "fy"),
          cx: number(camera, "cx"),
          cy: number(camera, "cy"),
          nearPlane: number(camera, "nearPlane"),
          farPlane: number(camera, "farPlane"),
          imageNoise: number(camera, "imageNoise"),
          depthNoiseConstant: number(camera, "depthNoiseConstant"),
          depthNoiseQuadratic: number(camera, "depthNoiseQuadratic"),
          depthQuantization: number(camera, "depthQuantization")
        };
      }
      var laserVal = raw.field("laser");
      if (laserVal != null && laserVal != JsonValue.Null) {
        var laser = object(laserVal);
        function vector(value:JsonObject, name:String):Array<Float> {
          var fieldVal = value.field(name);
          var items = fieldVal == null ? null : fieldVal.asList();
          if (items == null) return fail();
          return [for (item in items) {
            var num = item.asNumber();
            num != null ? num : fail();
          }];
        }
        sensor.laser = {
          width: integer(laser, "width"),
          height: integer(laser, "height"),
          fovY: number(laser, "fovY"),
          nearMeters: number(laser, "nearMeters"),
          farMeters: number(laser, "farMeters"),
          sheetNormal: vector(laser, "sheetNormal"),
          sheetOffsetMeters: number(laser, "sheetOffsetMeters"),
          transverseAxis: vector(laser, "transverseAxis"),
          maxSurfaceStepMeters: number(laser, "maxSurfaceStepMeters"),
          deliveryLatencySeconds: number(laser, "deliveryLatencySeconds")
        };
      }
      sensor;
    }];
  }



  /** A print job from its JSON section, typed field by field. */
  static function decodePrinting(decodedValue:JsonValue):SceneArtifactPrinting {
    function fail():Dynamic throw "Scene artifact print job is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function array(value:Null<JsonValue>):Array<JsonValue> {
      var result = value == null ? null : value.asList();
      return result != null ? result : fail();
    }
    function number(value:Null<JsonValue>):Float {
      var result = value == null ? null : value.asNumber();
      return result != null ? result : fail();
    }
    function field(value:JsonObject, name:String):Float return number(value.field(name));
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function flag(value:JsonObject, name:String):Bool {
      var item = value.bool(name);
      return item != null ? item : fail();
    }
    function integer(value:JsonObject, name:String):Int {
      var result = field(value, name);
      return result == Math.floor(result) ? result.toInt() : fail();
    }
    var decoded = object(decodedValue);
    var controller = object(decoded.field("controller"));
    var job:SceneArtifactPrinting = {source: text(decoded, "source"),
      axes: [for (axis in array(decoded.field("axes"))) {
        var s = axis.asText();
        s != null ? s : fail();
      }],
        extruder: text(decoded, "extruder"),
        filamentDiameter: field(decoded, "filamentDiameter"),
        gearRadius: field(decoded, "gearRadius"),
        maxFlow: field(decoded, "maxFlow"),
        pressureAdvance: field(decoded, "pressureAdvance"),
        pressureAdvanceWindow: field(decoded, "pressureAdvanceWindow"),
        meltLag: field(decoded, "meltLag"),
        rampLength: field(decoded, "rampLength"),
        minExtrusionTemperature: field(decoded, "minExtrusionTemperature"),
        heaters: [for (rawValue in array(decoded.field("heaters"))) {
      var raw = object(rawValue);
      var heater:SceneArtifactHeater = {
        name: text(raw, "name"),
        sensor: text(raw, "sensor"),
        slot: integer(raw, "slot"),
        mount: text(raw, "mount"),
        target: text(raw, "target"),
        feedsExtruder: flag(raw, "feedsExtruder"),
        r0Ohm: field(raw, "r0Ohm"),
        t0Celsius: field(raw, "t0Celsius"),
        beta: field(raw, "beta"),
        pullupOhm: field(raw, "pullupOhm"),
        vRef: field(raw, "vRef"),
        kp: field(raw, "kp"),
        ki: field(raw, "ki"),
        kd: field(raw, "kd"),
        maxDuty: field(raw, "maxDuty"),
        maxTemperature: field(raw, "maxTemperature"),
        bandCelsius: field(raw, "bandCelsius"),
        pidRangeCelsius: field(raw, "pidRangeCelsius"),
        gainWindowSeconds: field(raw, "gainWindowSeconds"),
        gainMinCelsius: field(raw, "gainMinCelsius"),
        hysteresisCelsius: field(raw, "hysteresisCelsius"),
        hysteresisWindowSeconds: field(raw, "hysteresisWindowSeconds"),
        heatCapacity: field(raw, "heatCapacity"),
        power: field(raw, "power"),
        loss: field(raw, "loss"),
        fanLoss: field(raw, "fanLoss"),
        ambient: field(raw, "ambient")
      };
      var fanValue = raw.field("fan");
      if (fanValue != null && fanValue != JsonValue.Null) {
        var fan = fanValue.asText();
        heater.fan = fan != null ? fan : fail();
      }
      heater;
    }],
      controller: {stepTickHz: integer(controller, "stepTickHz")}};
    var depositValue = decoded.field("deposit");
    if (depositValue != null && depositValue != JsonValue.Null) {
      var deposit = depositValue.asText();
      job.deposit = deposit != null ? deposit : fail();
    }
    var shapingValue = decoded.field("shaping");
    if (shapingValue != null && shapingValue != JsonValue.Null) job.shaping = [for (rawValue in array(shapingValue)) {
      var raw = object(rawValue);
      {
        axis:text(raw, "axis"),
          kind:text(raw, "kind"),
          frequency:field(raw, "frequency"),
          damping:field(raw, "damping")
      };
    }];
    return job;
  }

  static function validatePrinting(job:SceneArtifactPrinting, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact print job $detail';
    if (data.assemblyDefinition == null) fail("needs the printer's assembly definition");
    var definition = AssemblyDefinitionFlattener.flattenView(cast data.assemblyDefinition);
    var joints = new Map<String, String>();
    for (joint in definition.joints) joints.set(joint.id, '${joint.type}');
    var occurrences = [for (item in definition.occurrences) item.id];
    if (job.source == null || job.source.length == 0) fail("has no program");
    if (job.axes == null || job.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      var axis = job.axes[index];
      if (!joints.exists(axis) || joints.get(axis) != "prismatic"
        || job.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct prismatic joint');
    }
    if (!joints.exists(job.extruder)
      || job.axes.indexOf(job.extruder) >= 0) fail('extruder "${job.extruder}" is not a joint of its own');
    for (value in [job.filamentDiameter,
      job.gearRadius, job.maxFlow, job.rampLength, job.pressureAdvanceWindow]) if (!finite(value)
      || value <= 0.0) fail("has a filament, gear, flow, ramp or window size that is not positive");
    if (!finite(job.pressureAdvance)
      || job.pressureAdvance < 0.0 || job.pressureAdvance > 1.0) fail("has a pressure advance outside 0 to 1 s");
    if (!finite(job.meltLag) || job.meltLag < 0.0 || job.meltLag > 1.0) fail("has a melt lag outside 0 to 1 s");
    if (!finite(job.minExtrusionTemperature)
      || job.minExtrusionTemperature < 0.0) fail("has a minimum extrusion temperature below 0");
    if (job.controller == null || job.controller.stepTickHz <= 0) fail("needs a controller step rate");
    if (job.deposit != null && occurrences.indexOf(job.deposit)
      < 0) fail('shows what is printed on "${job.deposit}", which is no occurrence');
    var shaped = new Map<String, Bool>();
    if (job.shaping != null) for (shaper in job.shaping) {
      if (job.axes.indexOf(shaper.axis) < 0 || shaped.exists(shaper.axis))
        fail('shapes axis "${shaper.axis}", which is not one of its axes or is shaped twice');
      shaped.set(shaper.axis, true);
      if (["zv", "mzv", "ei"].indexOf(shaper.kind) < 0) fail('has an input shaper of unknown kind "${shaper.kind}"');
      if (!finite(shaper.frequency) || shaper.frequency < 1.0
        || shaper.frequency > 1000.0) fail("has an input shaper frequency outside 1 to 1000 Hz");
      if (!finite(shaper.damping)
        || shaper.damping < 0.0 || shaper.damping > 0.9) fail("has an input shaper damping outside 0 to 0.9");
    }
    if (job.heaters == null || job.heaters.length == 0 || job.heaters.length > 2) fail("needs one or two heaters");
    var slots = new Map<Int, Bool>(), channels = new Map<String, Bool>();
    for (heater in job.heaters) {
      if (heater.slot < 0 || heater.slot > 7
        || slots.exists(heater.slot)) fail('heater "${heater.name}" has a bad or repeated sensor slot');
      slots.set(heater.slot, true);
      if (occurrences.indexOf(heater.mount) < 0) fail('heater "${heater.name}" is mounted on no occurrence');
      for (channel in [heater.target, heater.fan]) if (channel != null) {
        if (channel.length == 0 || channels.exists(channel)) fail('channel "$channel" is empty or repeated');
        channels.set(channel, true);
      }
      for (value in [
        heater.r0Ohm,
        heater.t0Celsius,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.kp,
        heater.ki,
        heater.kd,
        heater.maxDuty,
        heater.maxTemperature,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainWindowSeconds,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss,
        heater.fanLoss,
        heater.ambient
      ]) if (!finite(value)) fail('heater "${heater.name}" has a value that is not a number');
      // The board's own rules (`HeaterConfig::valid`, `Plant::valid`), so a job the device would refuse is refused when it is read.
      for (value in [
        heater.r0Ohm,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.maxDuty,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.maxTemperature,
        heater.gainWindowSeconds,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss
      ]) if (!(value
        > 0.0)) fail('heater "${heater.name}" needs its thermistor, limits, windows and plant to be positive');
      if (heater.kp < 0.0 || heater.ki < 0.0
        || heater.kd < 0.0 || heater.fanLoss < 0.0) fail('heater "${heater.name}" has a negative gain or fan loss');
      if (heater.maxDuty > 1.0) fail('heater "${heater.name}" has a duty limit above 1');
      if (!(heater.t0Celsius > -273.0)) fail('heater "${heater.name}" has a reference temperature below absolute zero');
      if (!(heater.ambient > -50.0
        && heater.ambient < 60.0)) fail('heater "${heater.name}" has a room temperature outside -50 to 60 C');
      if (job.minExtrusionTemperature >= heater.maxTemperature && heater.feedsExtruder)
        fail('heater "${heater.name}" cannot reach the minimum extrusion temperature of its material');
    }
  }

  /** Robot tools from their JSON section, typed field by field. */
  static function decodeRobotTools(decoded:JsonValue):Array<SceneArtifactRobotTool> {
    function fail():Dynamic throw "Scene artifact robot tools are invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:JsonObject, name:String):String {
      var item = value.string(name);
      return item != null ? item : fail();
    }
    function members(value:JsonObject, name:String):Array<String> {
      var raw = value.array(name);
      if (raw == null) return fail();
      return [for (item in raw) {
        var s = item.asText();
        s != null ? s : fail();
      }];
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    var list = decoded.asList();
    if (list == null) return fail();
    return [for (rawValue in list) {
      var raw = object(rawValue);
      var contact = object(raw.field("contact"));
      var tool:SceneArtifactRobotTool = {
        kind: text(raw, "kind"),
        members: members(raw, "members"),
        contact: {occurrence: text(contact, "occurrence"), connector: text(contact, "connector")},
        channel: text(raw, "channel")
      };
      var sensorVal = raw.field("sensor");
      if (sensorVal != null && sensorVal != JsonValue.Null) tool.sensor = text(raw, "sensor");
      var controllerVal = raw.field("controller");
      if (controllerVal != null && controllerVal != JsonValue.Null) tool.controller = text(raw, "controller");
      var gripperVal = raw.field("gripper");
      if (gripperVal != null && gripperVal != JsonValue.Null) {
        var gripper = object(gripperVal);
        tool.gripper = {
          padMembers: members(gripper, "padMembers"),
          envelopeMembers: members(gripper, "envelopeMembers"),
          minimumPartWidthMm: number(gripper, "minimumPartWidthMm"),
          nominalPartWidthMm: number(gripper, "nominalPartWidthMm"),
          maximumPartWidthMm: number(gripper, "maximumPartWidthMm"),
          fingerLengthMm: number(gripper, "fingerLengthMm"),
          fingerPadFrictionCoefficient: number(gripper, "fingerPadFrictionCoefficient"),
          fingerPadTorsionalFrictionMm: number(gripper, "fingerPadTorsionalFrictionMm")
        };
      }
      var driverVal = raw.field("screwdriver");
      if (driverVal != null && driverVal != JsonValue.Null) {
        var driver = object(driverVal);
        var bit = object(driver.field("bit"));
        tool.screwdriver = {
          bit: {kind: text(bit, "kind"), size: text(bit, "size")},
          bitMember: text(driver, "bitMember"),
          directionChannel: text(driver, "directionChannel"),
          programChannel: text(driver, "programChannel"),
          vacuumChannel: text(driver, "vacuumChannel"),
          feedJoint: text(driver, "feedJoint"),
          spindleJoint: text(driver, "spindleJoint"),
          strokeEncoder: text(driver, "strokeEncoder"),
          maxTorque: number(driver, "maxTorque"),
          maxSpeed: number(driver, "maxSpeed"),
          strokeMm: number(driver, "strokeMm"),
          springRate: number(driver, "springRate")
        };
      }
      var welderVal = raw.field("torch");
      if (welderVal != null && welderVal != JsonValue.Null) {
        var welder = object(welderVal);
        var work = welder.array("groundedWork");
        if (work == null) return fail();
        tool.torch = {wireSpeedChannel: text(welder, "wireSpeedChannel"),
          voltageChannel: text(welder, "voltageChannel"),
          groundedWork: [for (id in work) {
            var s = id.asText();
            s != null ? s : fail();
          }],
            maxCurrentA: number(welder, "maxCurrentA"),
            efficiency: number(welder, "efficiency"),
            wireDiameterMm: number(welder, "wireDiameterMm"),
            stickoutMm: number(welder, "stickoutMm"),
            maxWireSpeedMPerMin: number(welder, "maxWireSpeedMPerMin"),
            depositionEfficiency: number(welder, "depositionEfficiency")};
      }
      var suctionVal = raw.field("suction");
      if (suctionVal != null && suctionVal != JsonValue.Null) {
        var suction = object(suctionVal);
        tool.suction = {
          sealedVacuumKpa: number(suction, "sealedVacuumKpa"),
          graspThresholdKpa: number(suction, "graspThresholdKpa"),
          pickupPressDepthMetres: number(suction, "pickupPressDepthMetres")
        };
      }
      var suctionContactsVal = raw.field("suctionContacts");
      if (suctionContactsVal != null && suctionContactsVal != JsonValue.Null) {
        var cups = suctionContactsVal.asList();
        if (cups == null) return fail();
        tool.suctionContacts = [for (cupVal in cups) {
          var cup = object(cupVal);
          {
            occurrence:text(cup, "occurrence"), connector:text(cup, "connector")
          };
        }];
      }
      tool;
    }];
  }

  static function finiteFloorPose(pose:Null<SceneArtifactFloorPose>):Bool return pose != null
    && finite(pose.x) && finite(pose.y) && finite(pose.yaw);

  /** `project` with each part history's document read as the JSON value it holds, so its canonical form is taken too. */
  static function projectRecord(project:SceneArtifactProject):Dynamic {
    var fields:Array<std.json.JsonField> = [];
    var source = CanonicalJson.toJsonValue(project).asObject();
    if (source != null) {
      for (entry in source) {
        if (entry.name == "histories" && project.histories != null) {
          fields.push(new std.json.JsonField("histories", JsonValue.List([
            for (history in project.histories)
              JsonValue.Object(JsonObject.of([
                new std.json.JsonField("occurrence", JsonValue.Text(history.occurrence)),
                new std.json.JsonField("document", parseJson(history.document))
              ]))
          ])));
        } else {
          fields.push(entry);
        }
      }
    }
    return JsonValue.Object(JsonObject.of(fields));
  }

  /** Mission envelopes retain their ordinary fields; wire invocations use their explicit IDs. */
  static function encodeMission(mission:SceneArtifactMission):String {
    var obj = CanonicalJson.toJsonValue(mission).asObject();
    var parts:Array<String> = [];
    if (obj != null) for (entry in obj) if (entry.name != "steps"
      && entry.name != "screwFeeders" && entry.name != "blowFeeds") parts.push(CanonicalJson.write(entry.name) + ":"
      + CanonicalJson.writeJson(entry.value));
    if (mission.blowFeeds != null) parts.push('"blowFeeds":'
      + SceneWireJson.preserveNumbers(JsonWire.encode(mission.blowFeeds)));
    if (mission.screwFeeders != null) parts.push('"screwFeeders":'
      + SceneWireJson.preserveNumbers(JsonWire.encode(mission.screwFeeders)));
    var steps:Array<String> = [];
    for (step in mission.steps) {
      var stepObj = CanonicalJson.toJsonValue(step).asObject();
      var stepParts:Array<String> = [];
      if (stepObj != null) for (entry in stepObj) if (entry.name != "screw")
        stepParts.push(CanonicalJson.write(entry.name)
        + ":" + CanonicalJson.writeJson(entry.value));
      var invocation = step.screw;
      if (invocation != null) stepParts.push('"screw":' + SceneWireJson.preserveNumbers(JsonWire.encode(invocation)));
      else if (stepObj != null && stepObj.has("screw")) stepParts.push('"screw":null');
      steps.push("{" + stepParts.join(",") + "}");
    }
    parts.push('"steps":[' + steps.join(",") + "]");
    return "{" + parts.join(",") + "}";
  }

  static function validateScrewEntrySearch(search:Null<SceneArtifactScrewEntrySearch>,
      hasScrews:Bool,
      maximumApproachMeters:Float,
      data:SceneArtifactData,
      fail:String->Void):Void {
    if (search == null) return;
    if (!hasScrews) fail("has a screw entry-search profile but no screw steps");
    if (search.sensor == null || search.sensor.length == 0) fail("entry search needs a force/torque sensor ID");
    var drivers = data.robotTools == null ? [] : [for (tool in data.robotTools) if (tool.kind == "screwdriver") tool];
    if (drivers.length != 1) fail("entry search needs exactly one screwdriver tool");
    var sensor = data.robotSensors == null ? [] : [for (item in data.robotSensors) if (item.id == search.sensor
      && item.kind == "force_torque") item];
    if (sensor.length != 1) fail('entry search sensor "${search.sensor}" must name one force/torque sensor');
    if (drivers.length == 1 && sensor.length == 1 && sensor[0].mount.occurrence != drivers[0]
      .contact.occurrence) fail("entry search force/torque sensor must be mounted on the screwdriver tool occurrence");
    for (value in [
      search.maximumAgeSeconds,
      search.contactForceN,
      search.contactThresholdN,
      search.maximumLinearSpeed,
      search.maximumAngularSpeed,
      search.maximumStepSeconds,
      search.approachSpeed,
      search.maximumForceN,
      search.maximumTorqueNm,
      search.maximumTravelMeters,
      search.maximumTravelRadians,
      search.maximumRunSeconds,
      search.regionHalfUMeters,
      search.regionHalfVMeters,
      search.spiralRadiusMeters,
      search.spiralPitchMeters,
      search.spiralSpeed,
      search.spiralTrackingGainPerSecond,
      search.spiralTrackingToleranceMeters,
      search.entryAdvanceMeters,
      search.stallSeconds
    ]) if (!finite(value) || value <= 0) fail("entry search needs finite positive commissioned limits and thresholds");
    if (search.maximumAgeSeconds > 3600
      || search.maximumRunSeconds > 3600) fail("entry-search freshness and run bounds cannot exceed one hour");
    if (search.confirmationSamples < 1
      || search.confirmationSamples > 1000) fail("entry search needs between one and 1000 confirming samples");
    if (search.virtualMass == null || search.virtualMass.length != 6 || search.damping == null
      || search.damping.length != 6) fail("entry search needs six virtual masses and dampings in its search axes");
    else for (axis in 0...6) {
      var mass = search.virtualMass[axis], damping = search.damping[axis];
      if (!finite(mass) || mass <= 0 || !finite(damping)
        || damping <= 0) fail('entry-search axis $axis needs positive finite virtual mass and damping');
      else if (search.maximumStepSeconds * damping / mass
        > 1.0) fail('entry-search timestep is unstable on axis $axis');
    }
    if (!(search.contactThresholdN < search.contactForceN && search.contactForceN < search.maximumForceN))
      fail("entry search needs its contact threshold below its contact force, and that below the force bound");
    if (search.approachSpeed > search.maximumLinearSpeed || search.spiralSpeed
      > search.maximumLinearSpeed) fail("entry-search approach and spiral speeds must fit the linear speed bound");
    if (search.spiralPitchMeters > search.spiralRadiusMeters
      || search.spiralRadiusMeters + search.spiralTrackingToleranceMeters > Math.min(search.regionHalfUMeters,
      search.regionHalfVMeters))
      fail("entry-search spiral must fit inside the registered region with a pitch below its radius");
    if (search.maximumTravelMeters < ScrewEntrySearchBounds.requiredTravelMeters(maximumApproachMeters,
      search.entryAdvanceMeters,
      search.regionHalfUMeters,
      search.regionHalfVMeters,
      search.maximumLinearSpeed * search.maximumStepSeconds)
      || search.maximumRunSeconds < ScrewEntrySearchBounds.minimumRunSeconds(maximumApproachMeters,
      search.entryAdvanceMeters,
      search.approachSpeed,
      search.spiralRadiusMeters,
      search.spiralPitchMeters,
      search.spiralSpeed) || search.maximumAngularSpeed * search.maximumRunSeconds > search.maximumTravelRadians
      + 1e-12) fail("entry-search travel, rotation and run bounds cannot cover the CAD approach and one full spiral");
  }

  static function validateScrewEngagement(engagement:Null<SceneArtifactScrewEngagement>,
      hasScrews:Bool,
      fail:String->Void):Void {
    if (engagement == null) return;
    if (engagement.mode == SceneArtifactScrewEngagementMode.ProcessModel) {
      if (engagement.maximumAxialForceN != null || engagement.threadStiffnessNPerM
        != null) fail("process-model screw engagement cannot declare a physical axial-force cap or thread stiffness");
      return;
    }
    if (engagement.mode != SceneArtifactScrewEngagementMode.PhysicalThread) {
      fail("screw engagement needs a supported simulation mode");
      return;
    }
    if (!hasScrews) fail("physical screw engagement needs screw steps");
    var force = engagement.maximumAxialForceN;
    if (force == null) {
      fail("physical screw engagement needs an explicit positive axial-force cap");
      return;
    }
    var forceN:Float = cast force;
    if (!finite(forceN) || forceN <= 0) fail("physical screw engagement needs an explicit positive axial-force cap");
    var stiffness = engagement.threadStiffnessNPerM;
    if (stiffness == null || !finite(cast stiffness)
      || (cast stiffness:Float) <= 0) fail("physical screw engagement needs an explicit positive thread stiffness");
  }

  static function frameExists(definition:Null<AssemblyDefinition>, place:Null<SceneArtifactPlace>):Bool {
    if (place == null || definition == null) return false;
    var occurrence = [for (item in definition.occurrences) if (item.id == place.occurrence) item];
    if (occurrence.length != 1) return false;
    for (component in definition.definitions) if (component.id
      == occurrence[0].definition) for (connector in component.connectors) if (connector.name
      == place.connector) return true;
    return false;
  }

  static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData):Void {
    if (mission.screwFeeders != null) materia.project.SceneScrewFeeder.SceneScrewFeeders.validate(mission.screwFeeders,
      mission,
      data);
    if (mission.blowFeeds != null) materia.project.SceneBlowFeed.SceneBlowFeeds.validate(mission.blowFeeds,
      mission,
      data);
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    // A program works only with its own controller's tools.
    var ownedTools = data.robotTools
      == null ? [] : [for (tool in data.robotTools) if (tool.controller == mission.controllerId) tool];
    validatePowerUpOffsets(mission.powerUpOffsets, data.assemblyDefinition);
    validatePowerUpSideOffsets(mission.powerUpSideOffsets, data.assemblyDefinition);
    if (mission.steps == null || mission.steps.length == 0) fail("has no steps");
    SceneScrewInvocation.validate(mission.steps);
    var expectedDuration = mission.expectedDurationSeconds;
    if (expectedDuration != null && (!finite(expectedDuration) || expectedDuration <= 0))
      fail("expected duration must be finite positive seconds");
    var definition = data.assemblyDefinition;
    var flat = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    var missionController:Null<SceneArtifactCellController> = null;
    if (mission.controllerId != null && data.controllers != null) for (controller in data.controllers) if (controller.id
      == mission.controllerId) missionController = controller;
    function requiresRobotController(index:Int):Void {
      var mc = missionController;
      if (mission.controllerId == null || mc == null
        || mc.kind != Robot) fail('step $index needs a robot mission controller');
    }
    function hasSignal(name:String, output:Bool):Bool {
      if (data.signals == null || mission.controllerId == null) return false;
      for (wire in data.signals) if (wire.name == name && (output
        ? wire.from.controller == mission.controllerId : wire.to.controller == mission.controllerId)) return true;
      return false;
    }
    function hasInput(name:String):Bool {
      // A wait can observe either a local field sensor or a signal routed from
      // another controller. Both are inputs owned by this controller.
      var mc = missionController;
      return (mc != null && mc.sensors.indexOf(name) >= 0) || hasSignal(name, false);
    }
    function hasDigitalInput(name:String):Bool {
      var mc = missionController;
      var flatDef = flat;
      var sensors = flatDef == null ? null : flatDef.sensors;
      if (mc != null && mc.sensors.indexOf(name) >= 0 && sensors != null) for (sensor in sensors) if (sensor.id == name
        && (sensor.kind == "presence" || sensor.kind == "joint_switch" || sensor.kind == "at_speed"
        || sensor.kind == "brake_released")) return true;
      return hasSignal(name, false);
    }
    /** Whether `place` names an existing connector of an existing occurrence. */
    function exists(place:Null<SceneArtifactPlace>):Bool {
      var flatDef = flat;
      if (place == null || flatDef == null) return false;
      var occurrence = [for (item in flatDef.occurrences) if (item.id == place.occurrence) item];
      if (occurrence.length != 1) return false;
      for (component in flatDef.definitions) if (component.id
        == occurrence[0].definition) for (connector in component.connectors) if (connector.name
        == place.connector) return true;
      return false;
    }
    var changer = mission.toolChanger;
    var changerHasHandlingTool = false, changerHasScrewdriverTool = false;
    if (changer != null) {
      if (!exists(changer.master)) fail("tool changer names no CAD master connector");
      if (changer.lockOutput == null || changer.lockOutput.length == 0 || !hasSignal(changer.lockOutput,
        true)) fail("tool changer lock output is not wired from the robot mission controller");
      if (changer.lockedInput == null || changer.lockedInput.length == 0 || !hasDigitalInput(changer.lockedInput))
        fail("tool changer lock feedback is not an input of the robot mission controller");
      if (!finite(changer.maximumObservationAgeSeconds)
        || changer.maximumObservationAgeSeconds <= 0 || changer.maximumObservationAgeSeconds
        > 3600) fail("tool changer feedback age must be finite and between zero and one hour");
      if (changer.identityInputs == null || changer.identityInputs.length < 1
        || changer.identityInputs.length > 16) fail("tool changer needs between one and 16 identity inputs");
      var inputNames = new Map<String, Bool>();
      if (changer.lockedInput != null) inputNames.set(changer.lockedInput, true);
      if (changer.identityInputs != null) for (input in changer.identityInputs) {
        if (input == null || input.length == 0 || inputNames.exists(input)
          || !hasDigitalInput(input))
          fail('tool changer identity input "$input" is empty, repeated or not wired to the robot mission controller');
        else inputNames.set(input, true);
      }
      if (changer.tools == null || changer.tools.length < 2
        || changer.tools.length > 16) fail("tool changer needs between two and 16 physical tools");
      var maxCode = changer.identityInputs == null || changer.identityInputs.length < 1
        || changer.identityInputs.length > 16 ? 0x7fffffff : (1 << changer.identityInputs.length) - 1;
      var toolIds = new Map<String, Bool>(), toolChannels = new Map<String, Bool>();
      var identityCodes = new Map<Int, Bool>(), docks = new Map<String, Bool>();
      if (changer.tools != null) for (tool in changer.tools) {
        if (tool == null || tool.id == null || tool.id.length == 0 || toolIds.exists(tool.id)) {
          fail("tool changer has an empty or repeated physical tool identity");
          continue;
        }
        toolIds.set(tool.id, true);
        if (tool.channel == null || tool.channel.length == 0 || toolChannels.exists(tool.channel))
          fail('tool changer tool "${tool.id}" needs a unique robot tool channel');
        else toolChannels.set(tool.channel, true);
        if (tool.identityCode <= 0 || tool.identityCode > maxCode || identityCodes.exists(tool.identityCode))
          fail('tool changer tool "${tool.id}" needs a unique nonzero identity code within its input width');
        else identityCodes.set(tool.identityCode, true);
        if (tool.occurrence == null
          || tool.occurrence.length == 0 || tool.connector == null || tool.connector.length == 0 || !exists({
            occurrence: tool.occurrence,
            connector: tool.connector
          })) fail('tool changer tool "${tool.id}" needs a CAD body occurrence and connector');
        if (!exists(tool.dock)) fail('tool changer tool "${tool.id}" names no CAD dock connector');
        else {
          var dockKey = tool.dock.occurrence + "/" + tool.dock.connector;
          if (docks.exists(dockKey)) fail('tool changer tools share dock connector "$dockKey"');
          docks.set(dockKey, true);
        }
        var matching = ownedTools
          == null ? [] : [for (candidate in ownedTools) if (candidate.channel == tool.channel) candidate];
        if (matching.length
          != 1) fail('tool changer tool "${tool.id}" names no unique robot tool channel "${tool.channel}"');
        else {
          var robotTool = matching[0];
          if (robotTool.kind != "gripper" && robotTool.kind != "suction" && robotTool.kind
            != "screwdriver")
            fail('tool changer tool "${tool.id}" has unsupported robot tool kind "${robotTool.kind}"');
          if (robotTool.kind == "gripper" || robotTool.kind == "suction") changerHasHandlingTool = true;
          if (robotTool.kind == "screwdriver") changerHasScrewdriverTool = true;
          if (robotTool.contact == null) fail('tool changer tool "${tool.id}" has no robot working contact');
          else if (tool.occurrence != null
            && robotTool.contact.occurrence != tool.occurrence
            && !robotTool.contact.occurrence.startsWith(tool.occurrence + "/"))
            fail('tool changer tool "${tool.id}" CAD occurrence does not contain its declared working contact');
        }
      }
      if (changer.initialToolId == null || !toolIds.exists(changer.initialToolId))
        fail("tool changer initial identity does not name one of its physical tools");
    }
    function changerToolById(id:Null<String>):Null<SceneArtifactToolChangerTool> {
      var activeChanger = changer;
      var tools = activeChanger == null ? null : activeChanger.tools;
      if (id == null || tools == null) return null;
      for (tool in tools) if (tool != null && tool.id == id) return tool;
      return null;
    }
    function changerRobotTool(id:Null<String>):Null<SceneArtifactRobotTool> {
      var configured = changerToolById(id);
      if (configured == null || ownedTools == null) return null;
      for (tool in ownedTools) if (tool.channel == configured.channel) return tool;
      return null;
    }
    var handles = false, welds = false, screws = false, registrations = false, screwdriverRegistrations = false;
    var activeToolId:Null<String> = changer == null ? null : changer.initialToolId;
    var hasToolChanges = false;
    var registrationOccurrence:Null<String> = null,
      registrationConnector:Null<String> = null,
      registrationToolKind:Null<String> = null;
    var handlingTools:Array<SceneArtifactRobotTool> = ownedTools
      == null ? [] : [for (tool in ownedTools) if (tool.kind == "gripper" || tool.kind == "suction") tool];
    function validateJointWaypoints(index:Int, targets:Null<Array<SceneArtifactJointTarget>>):Void {
      if (targets == null || targets.length == 0 || targets.length > 64) {
        fail('step $index joint via-point needs between one and 64 targets');
        return;
      }
      var seen = new Map<String, Bool>();
      for (target in targets) {
        if (target == null || target.joint == null || !finite(target.position)
          || seen.exists(target.joint)) fail('step $index has an invalid or repeated via-point joint');
        seen.set(target.joint, true);
        var mc = missionController;
        if (mc == null || mc.joints.indexOf(target.joint)
          < 0) fail('step $index targets joint "${target.joint}" outside its controller');
        var mechanism:AssemblyDefinition = cast flat;
        var found = [for (joint in mechanism.joints) if (joint.id == target.joint) joint];
        if (found.length != 1 || '${found[0].role}' != "tree" || ('${found[0].type}' != "revolute"
          && '${found[0].type}' != "continuous" && '${found[0].type}'
          != "prismatic")) fail('step $index names no movable joint "${target.joint}"');
        else {
          var joint = found[0], scale = '${joint.type}' == "prismatic" ? data.metresPerUnit : 1.0;
          if ((joint.limits.lower != null
            && target.position < joint.limits.lower * scale) || (joint.limits.upper != null && target.position
            > joint.limits.upper * scale)) fail('step $index targets joint "${target.joint}" past its limits');
        }
      }
    }
    for (index in 0...mission.steps.length) {
      var step = mission.steps[index];
      if (step == null) fail('step $index is empty');
      if ((step.toolRotation != null || step.approachAxis != null) && step.kind != "pick" && step.kind != "place"
        && step.kind != "regrip") fail('step $index has handling orientation on another step kind');
      var rotation = step.toolRotation;
      if (rotation != null) {
        if (rotation.length != 4 || step.yaw != null || step.toolYaw != null)
          fail('step $index needs one explicit handling quaternion without yaw overrides');
        var norm = 0.0;
        for (value in rotation) {
          if (!finite(value)) fail('step $index has a non-finite handling quaternion');
          norm += value * value;
        }
        if (Math.abs(Math.sqrt(norm) - 1) > 1e-3) fail('step $index has a non-unit handling quaternion');
      }
      var axis = step.approachAxis;
      if (axis != null) {
        if (axis.length != 3) fail('step $index needs three handling approach values');
        var norm = 0.0;
        for (value in axis) {
          if (!finite(value)) fail('step $index has a non-finite handling approach');
          norm += value * value;
        }
        if (Math.abs(Math.sqrt(norm) - 1) > 1e-3) fail('step $index has a non-unit handling approach');
      }
      if (step.configuration != null) {
        var pin:SceneArtifactArmConfiguration = step.configuration;
        if (step.kind != "pick" && step.kind != "place"
          && step.kind != "weld" && step.kind != "screw" && step.kind != "moveJoints" && step.kind != "moveVia"
          && step.kind != "changeTool") fail('step $index cannot carry an arm configuration pin');
        if ((pin.shoulder != "front" && pin.shoulder != "back") || (pin.elbow != "up" && pin.elbow != "down")
          || (pin.wrist != "no-flip" && pin.wrist != "flip")) fail('step $index has an invalid arm configuration');
        if (pin.turns != null && pin.turns.length != 6) fail('step $index configuration turns need six arm joints');
      }
      var timeoutSeconds = step.timeoutSeconds;
      if (timeoutSeconds != null && (!finite(timeoutSeconds) || timeoutSeconds <= 0
        || timeoutSeconds > 3600)) fail('step $index needs a finite timeout between 0 and 3600 seconds');
      var approachDistance = step.approachDistance;
      if (approachDistance != null && step.kind != "pick" && step.kind != "place"
        && step.kind != "regrip") fail('step $index can set a handling approach only for pick or place');
      if (approachDistance != null && (!finite(approachDistance) || approachDistance <= 0
        || approachDistance > 1)) fail('step $index needs a finite handling approach between 0 and 1 metre');
      if (step.tool != null && step.kind != "pick" && step.kind != "place" && step.kind != "bend"
        && step.kind != "regrip") fail('step $index can select a tool only for pick or place');
      if (step.targetToolId != null
        && step.kind != "changeTool") fail('step $index can select a physical tool identity only with changeTool');
      if (step.toolYaw != null
        && step.kind != "pick" && step.kind != "place") fail('step $index can set a tool yaw only for pick or place');
      if (step.bend != null && step.kind != "bend") fail('step $index has bend data on another step kind');
      if (step.regrip != null && step.kind != "regrip") fail('step $index has regrip data on another step kind');
      var grasp = step.grasp;
      if (grasp != null) {
        if (step.kind != "pick") fail('step $index can declare a certified grasp only for pick');
        var norm = Math.sqrt(grasp.qx * grasp.qx + grasp.qy * grasp.qy + grasp.qz * grasp.qz + grasp.qw * grasp.qw);
        if (!finite(grasp.x) || !finite(grasp.y) || !finite(grasp.z) || !finite(norm)
          || Math.abs(norm - 1) > 1e-6) fail('step $index needs a finite grasp with a unit rotation');
      }
      switch step.kind {
        case "goTo":
          if (data.mobileBase == null) fail('step $index drives, but the assembly has no mobile base');
          if (!finiteFloorPose(step.pose)) fail('step $index needs a finite pose');
        case "pick" | "place" | "regrip":
          handles = true;
          if (step.yaw != null && !finite(step.yaw)) fail('step $index needs a finite yaw');
          if (step.toolYaw != null && !finite(step.toolYaw)) fail('step $index needs a finite tool yaw');
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          if (handlingTools.length == 0) fail('step $index needs a handling tool');
          if (handlingTools.length > 1 && step.tool == null
            && changer == null) fail('step $index must select a tool because this robot has multiple handling tools');
          if (step.tool != null && [for (tool in handlingTools) if (tool.channel
            == step.tool) tool].length != 1) fail('step $index names no unique handling tool channel "${step.tool}"');
          if (changer != null) {
            var selected = changerRobotTool(activeToolId);
            if (selected == null || (selected.kind != "gripper"
              && selected.kind != "suction")) fail('step $index needs an active changer tool that can handle parts');
            else if (step.tool != null && step.tool != selected.channel)
              fail('step $index selects handling channel "${step.tool}" while physical tool "${activeToolId}" exposes "${selected.channel}"');
          }
          if (step.kind == "regrip") {
            var regrip = step.regrip, sheets = data.sheets;
            if (regrip == null || sheets == null) fail('step $index needs a physical stock regrip definition');
            else {
              if (!exists(regrip.toolFrame)) fail('step $index names no mounted regrip datum');
              var selected = [for (tool in handlingTools) if (step.tool == null || tool.channel == step.tool) tool];
              if (selected.length != 1 || regrip.toolFrame.occurrence != selected[0].contact.occurrence)
                fail('step $index regrip datum must belong to one selected tool contact carrier');
              var stocks = [for (stock in sheets) if (stock.occurrence == regrip.stock) stock];
              if (stocks.length != 1) fail('step $index names no unique regrip stock');
              else SceneBending.validateRegrip(regrip, stocks[0]);
              var approach = regrip.approach;
              if (approach != null) {
                if (approach.length == 0 || approach.length > 64) fail('step $index needs a bounded regrip approach');
                for (waypoint in approach) {
                  if (waypoint.pose != null || waypoint.joints == null)
                    fail('step $index needs checked regrip joint waypoints');
                  else validateJointWaypoints(index, waypoint.joints);
                }
              }
            }
          }
        case "bend":
          handles = true;
          requiresRobotController(index);
          var bend = step.bend, motion = data.machineMotion, sheets = data.sheets;
          var press = motion == null ? null : motion.pressBrake;
          if (bend == null || sheets == null || press == null || press.bending == null)
            fail('step $index needs physical stock and an installed press process binding');
          else {
            if (!exists(step.at)) fail('step $index names no mounted bend tool frame');
            var tools = [for (tool in handlingTools) if (step.tool == null || tool.channel == step.tool) tool];
            if (tools.length != 1) fail('step $index needs one selected handling tool');
            else if (step.at != null && step.at.occurrence != tools[0].contact.occurrence)
              fail('step $index bend frame must belong to its selected tool contact carrier');
            if (press.controllerId == null || press.controllerId == mission.controllerId)
              fail('step $index needs a distinct press controller');
            var stocks = [for (stock in sheets) if (stock.occurrence == bend.stock) stock];
            if (stocks.length != 1) fail('step $index names no unique physical bend stock');
            else SceneBending.validateBend(bend, stocks[0], press.steps.length);
            var clampApproach = bend.clampApproach;
            if (clampApproach != null) {
              if (bend.clampRegrip == null) fail('step $index has a clamp approach without a material grip handoff');
              validateJointWaypoints(index, clampApproach);
            }
          }
        case "moveJoints":
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          var stepJoints = step.joints;
          if (stepJoints == null || stepJoints.length == 0
            || stepJoints.length > 64) {
            fail('step $index needs between one and 64 joint targets');
            continue;
          }
          var seen = new Map<String, Bool>();
          for (target in stepJoints) {
            if (target == null || !finite(target.position)
              || seen.exists(target.joint)) fail('step $index has an invalid or repeated joint target');
            seen.set(target.joint, true);
            var mechanism:AssemblyDefinition = cast flat;
            var found = [for (joint in mechanism.joints) if (joint.id == target.joint) joint];
            if (found.length != 1 || '${found[0].role}' != "tree" || ('${found[0].type}' != "revolute"
              && '${found[0].type}' != "continuous" && '${found[0].type}'
              != "prismatic")) fail('step $index names no movable joint "${target.joint}"');
            var joint = found[0];
            var scale = '${joint.type}' == "prismatic" ? data.metresPerUnit : 1.0;
            if ((joint.limits.lower != null
              && target.position < joint.limits.lower * scale) || (joint.limits.upper != null && target.position
              > joint.limits.upper * scale)) fail('step $index targets joint "${target.joint}" past its limits');
          }
        case "signal":
          requiresRobotController(index);
          if (step.signal == null || step.signal.name == null
            || step.signal.name.length == 0) fail('step $index needs a named digital output');
          else if (!hasSignal(step.signal.name,
            true)) fail('step $index writes no output wire owned by controller "${mission.controllerId}"');
        case "waitFor":
          requiresRobotController(index);
          var condition = step.waitFor;
          if (condition == null
            || condition.name == null || condition.name.length == 0) fail('step $index needs a named digital input');
          else {
            if (!hasInput(condition.name))
              fail('step $index reads no input signal or sensor owned by controller "${mission.controllerId}"');
            if (!finite(condition.timeout) || condition.timeout <= 0
              || condition.timeout > 3600) fail('step $index needs a finite timeout between 0 and 3600 seconds');
            if (condition.retryStep != null) {
              var retry = condition.retryStep;
              var retryCommand = retry >= 0 && retry < mission.steps.length ? mission.steps[retry] : null;
              if (retry < 0
                || retry >= index || retryCommand == null || retryCommand.kind != "signal" || retryCommand.signal
                == null) fail('step $index retryStep must name an earlier digital output command');
              else if (retryCommand.signal.value
                != true) fail('step $index retryStep must repeat an asserted output request');
            }
            if (condition.alarm != null
              && condition.alarm <= 0) fail('step $index alarm must be a positive operator alarm code');
          }
        case "moveVia":
          requiresRobotController(index);
          if (!exists(step.at)) fail('step $index names no connector of an occurrence in the assembly');
          var stepPoses = step.poses;
          if (stepPoses == null || stepPoses.length == 0
            || stepPoses.length > 64) {
            fail('step $index needs between one and 64 via-points');
            continue;
          }
          var jointSpace:Null<Bool> = null;
          for (waypoint in stepPoses) {
            if (waypoint == null || (waypoint.joints == null) == (waypoint.pose == null)) {
              fail('step $index via-points need exactly one joint or pose target');
              continue;
            }
            var usesJoints = waypoint.joints != null;
            if (jointSpace != null
              && jointSpace != usesJoints) fail('step $index cannot mix joint and pose via-points');
            jointSpace = usesJoints;
            if (usesJoints) {
              validateJointWaypoints(index, waypoint.joints);
            } else {
              var pose = waypoint.pose;
              if (pose == null
                || pose.position == null || pose.position.length != 3 || pose.rotation == null || pose.rotation.length
                != 4) fail('step $index has a via pose without three position and four rotation values');
              else {
                for (value in pose.position.concat(pose.rotation)) if (!finite(value))
                  fail('step $index has a non-finite via pose');
                var norm = Math.sqrt(pose.rotation[0] * pose.rotation[0] + pose.rotation[1]
                  * pose.rotation[1] + pose.rotation[2] * pose.rotation[2] + pose.rotation[3] * pose.rotation[3]);
                if (Math.abs(norm - 1)
                  > 1e-3) fail('step $index has a via-pose rotation that is not a unit quaternion');
              }
            }
          }
        case "screw":
          screws = true;
          if (changer != null) {
            var selected = changerRobotTool(activeToolId);
            if (selected == null
              || selected.kind != "screwdriver") fail('step $index needs the active changer tool to be a screwdriver');
          }
          var screw = SceneScrewInvocation.job(step.screw, mission.steps);
          if (screw == null || flat == null) fail('step $index needs a screw definition and assembly');
          else SceneScrewDefinition.validateScene(screw, flat, data);

        case "changeTool":
          hasToolChanges = true;
          requiresRobotController(index);
          if (step.timeoutSeconds == null) fail('step $index needs a finite timeout for physical tool exchange');
          if (changer == null) fail('step $index changes a tool, but the mission has no commissioned changer');
          if (step.targetToolId == null
            || step.targetToolId.length == 0) fail('step $index needs a physical target tool identity');
          else if (changerToolById(step.targetToolId)
            == null) fail('step $index names unknown changer tool "${step.targetToolId}"');
          else if (step.targetToolId
            == activeToolId) fail('step $index already has physical tool "${step.targetToolId}" selected');
          else activeToolId = step.targetToolId;

        case "weld":
          welds = true;
          validateWeld(step.weld, index, flat, fail);
          if (step.weld != null && step.weld.trackingSensor != null) {
            var id = step.weld.trackingSensor;
            var matching = data.robotSensors == null ? [] : [for (sensor in data.robotSensors)
              if (sensor.id == id && sensor.kind == "laser") sensor];
            if (id.length == 0 || matching.length != 1) fail('step $index names no laser tracking sensor "$id"');
          }
        case "findWork":
          registrations = true;
          if (!exists(step.at)) fail('step $index names no contact connector');
          var contactTools = ownedTools == null ? [] : [for (tool in ownedTools) if ((tool.kind == "torch"
            || tool.kind == "screwdriver") && step.at != null
            && tool.contact.occurrence == step.at.occurrence && tool.contact.connector == step.at.connector) tool];
          if (contactTools.length != 1) fail('step $index needs one torch or screwdriver contact connector');
          else {
            var selected = contactTools[0];
            if (registrationOccurrence != null && (registrationOccurrence != selected.contact.occurrence
              || registrationConnector != selected.contact.connector || registrationToolKind
              != selected.kind)) fail("all contact-registration steps must use the same mounted probe tool");
            registrationOccurrence = selected.contact.occurrence;
            registrationConnector = selected.contact.connector;
            registrationToolKind = selected.kind;
            if (changer != null) {
              var selectedChangerTool = changerRobotTool(activeToolId);
              if (selectedChangerTool == null || selectedChangerTool.channel != selected.channel)
                fail('step $index probes with a tool that is not the measured active changer identity');
            }
            if (selected.kind == "screwdriver") {
              screwdriverRegistrations = true;
              var sensor = data.robotSensors == null
                || step.at == null ? [] : [for (item in data.robotSensors) if (item.kind == "tool_contact"
                && item.mount.occurrence == step.at.occurrence && item.mount.connector == step.at.connector) item];
              if (sensor.length
                != 1) fail('step $index needs one digital tool-contact sensor mounted at the screwdriver TCP');
            }
          }
          SceneContactRegistration.validate(cast step.contactWork,
            flat == null ? [] : [for (item in flat.occurrences) item.id]);
        case "stow":
          welds = true;
        case "look" | "solveCamera":
          var look:Null<SceneArtifactLook> = step.look;
          if (look == null) fail('step $index needs its camera view');
          else validateLook(step.kind, look, index, data, flat, exists, fail);
        default:
          fail('step $index has unknown kind "${step.kind}"');
      }
    }
    var suctions = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "suction") tool].length;
    var grippers = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "gripper") tool].length;
    if (handles && suctions + grippers == 0) fail("picks and places, but the robot has no suction or gripper tool");
    if (handles && suctions > 0 && grippers > 0 && changer
      == null) fail("picks and places with both suction and gripper tools; the robot must use one handling tool type");
    var torches = ownedTools == null ? 0 : [for (tool in ownedTools) if (tool.kind == "torch") tool].length;
    if (welds && torches != 1) fail('welds, but the robot has $torches torches, not one');
    var tools = ownedTools;
    if (welds && torches == 1 && tools != null) {
      var feeder = [for (tool in tools) if (tool.kind == "torch") tool][0].torch;
      if (feeder != null) for (index in 0...mission.steps.length) {
        var weld = mission.steps[index].weld;
        if (weld != null
          && weld.passes != null) for (pass in weld.passes) if (pass.process.wireSpeed > feeder.maxWireSpeedMPerMin)
          fail('step $index pass "${pass.name}" needs ${pass.process.wireSpeed} m/min of wire, past the feeder\'s top speed of ${feeder.maxWireSpeedMPerMin} m/min');
      }
    }
    var maximumApproachMeters = 0.0;
    for (step in mission.steps) if (step.kind == "screw") {
      var job = SceneScrewInvocation.job(step.screw, mission.steps);
      if (job != null) maximumApproachMeters = Math.max(maximumApproachMeters, job.approach);
    }
    var drivers = ownedTools == null ? [] : [for (tool in ownedTools) if (tool.kind == "screwdriver") tool];
    if (screws && (drivers.length != 1 || (handles && changer == null)
      || welds)) fail("screwdriving needs one screwdriver and a commissioned changer to share a handling mission");
    if (handles && screws && changer != null
      && !hasToolChanges) fail("a mission that alternates handling and screwdriving needs an explicit changeTool step");
    if (handles && screws && changer != null && (!changerHasHandlingTool
      || !changerHasScrewdriverTool))
      fail("combined handling and screwdriving changer must declare both tool capabilities");
    validateScrewEntrySearch(mission.screwEntrySearch, screws, maximumApproachMeters, data, fail);
    validateScrewEngagement(mission.screwEngagement, screws, fail);
    if ((screws || screwdriverRegistrations) && torches
      > 0)
      fail("screwdriving registration and torch work need an automatic tool change before they can share a mission");
    if (screws && registrations && registrationToolKind
      != "screwdriver") fail("a named screw mission needs screwdriver touch registration at its selected tool TCP");
    if (screws && drivers.length == 1) {
      var capacity = drivers[0].screwdriver;
      if (capacity == null) fail("screwdriver capacity is missing");
      else for (step in mission.steps) {
        var screw = SceneScrewInvocation.job(step.screw, mission.steps);
        if (screw != null && (screw.program.finalTorqueLimit > capacity.maxTorque || screw.program.runDownSpeed
          > capacity.maxSpeed || screw.program.finalSpeed > capacity.maxSpeed || screw.program.maximumStroke
          > capacity.strokeMm)) fail('fastening "${screw.fastening}" program exceeds the screwdriver capacity');
      }
    }

    if (handles && (welds
      || registrations)) fail("picks and places and probes or welds: the robot's arm carries one tool at a time");
    if (welds
      && screwdriverRegistrations)
      fail("a mission cannot weld and probe with a screwdriver before automatic tool change is commissioned");
  }

  static function validateLook(kind:String,
      look:SceneArtifactLook,
      index:Int,
      data:SceneArtifactData,
      flat:Null<AssemblyDefinition>,
      exists:Null<SceneArtifactPlace>->Bool,
      fail:String->Void):Void {
    var cameraId = look.camera, targetId = look.target;
    var cameras = data.robotSensors == null ? [] : [for (sensor in data.robotSensors) if (sensor.kind == "camera"
      && sensor.id == cameraId) sensor];
    if (cameras.length != 1) fail('step $index names no robot camera "$cameraId"');
    if (flat == null || [for (item in flat.occurrences) if (item.id == targetId) item].length != 1)
      fail('step $index views no occurrence "$targetId"');
    var sites = look.sites, markers = look.markers;
    if (kind == "solveCamera") {
      if (look.purpose != "solve" || sites != null || markers != null)
        fail('step $index solves a camera and views nothing');
      return;
    }
    var printed = data.machineMotion == null ? null : data.machineMotion.printedPatterns;
    if (markers == null || markers.length == 0) {
      fail('step $index views no markers');
      return;
    }
    for (marker in markers) if (printed == null || [for (pattern in printed) if (pattern.occurrence == marker
      && pattern.marker != null) pattern].length != 1)
      fail('step $index views "$marker", which carries no single printed marker');
    if (look.purpose == "calibrate") {
      if (sites != null) fail('step $index calibrates and measures no sites');
    } else if (look.purpose == "measure") {
      if (sites == null || sites.length == 0) {
        fail('step $index measures no sites');
        return;
      }
      for (site in sites) {
        if (!exists(site.at)) fail('step $index measures a place the assembly lacks');
        var region = site.regionMm;
        if (region == null || region.length != 3
          || [for (size in region) if (!finite(size) || size <= 0) size].length > 0)
          fail('step $index measures a site with no positive search volume');
        var part = site.part;
        if (part != null && (flat == null || [for (item in flat.occurrences) if (item.id == part) item].length != 1))
          fail('step $index expects an unknown part "$part"');
      }
    } else fail('step $index has an unknown camera purpose "${look.purpose}"');
  }

  static function validateWeld(weld:Null<SceneArtifactWeld>,
      index:Int,
      flat:Null<AssemblyDefinition>,
      fail:String->Void):Void {
    if (weld == null) {
      fail('step $index welds nothing');
      return;
    }
    if (flat == null || weld.metal == null || [for (item in flat.occurrences) if (item.id == weld.metal) item].length
      != 1) fail('step $index puts its weld metal on "${weld.metal}", which is not an occurrence of the assembly');
    if (weld.frame != null
      && weld.frame != "" && (flat == null || [for (item in flat.occurrences) if (item.id == weld.frame) item].length
      != 1)) fail('step $index places its path by "${weld.frame}", which is not an occurrence of the assembly');
    if (weld.path == null || weld.path.length == 0) {
      fail('step $index welds no path');
      return;
    }
    if (weld.path.length > 64) fail('step $index welds a path of more than 64 segments');
    function pose(value:Null<SceneArtifactTorchPose>, label:String):Void {
      if (value == null || value.position == null
        || value.position.length != 3 || value.rotation == null || value.rotation.length != 4) {
        fail('step $index has no $label pose');
        return;
      }
      for (number in value.position.concat(value.rotation)) if (!finite(number))
        fail('step $index has a $label pose that is not finite');
      var norm = Math.sqrt(value.rotation[0] * value.rotation[0] + value.rotation[1]
        * value.rotation[1] + value.rotation[2] * value.rotation[2] + value.rotation[3] * value.rotation[3]);
      if (Math.abs(norm - 1) > 1e-3) fail('step $index has a $label rotation that is not a unit quaternion');
    }
    var previous:Null<SceneArtifactWeldSegment> = null;
    for (number in 0...weld.path.length) {
      var segment = weld.path[number];
      if (segment == null) {
        fail('step $index has an empty segment');
        return;
      }
      var label = weld.path.length == 1 ? "" : ' segment $number';
      if (segment.kind != "line") fail('step $index$label is a "${segment.kind}", and only lines are welded');
      if (segment.seam == null || segment.seam.length == 0) fail('step $index$label needs a seam name');
      if (segment.faces == null || segment.faces.length != 2) {
        fail('step $index$label needs two CAD seam faces');
        return;
      }
      for (face in segment.faces) {
        if (face == null || face.face == null || face.face.length == 0) {
          fail('step $index$label needs a named CAD face');
          return;
        }
        var member = face.member;
        if (flat == null || [for (item in flat.occurrences) if (item.id == member) item].length
          != 1) fail('step $index$label welds a seam of "$member", which is not an occurrence of the assembly');
      }
      if (segment.joint
        != "fillet") fail('step $index$label welds a "${segment.joint}" joint, and only fillets are deposited');
      pose(segment.start, "start");
      pose(segment.stop, "stop");
      var length = 0.0;
      for (axis in 0...3) length += (segment.stop.position[axis]
        - segment.start.position[axis]) * (segment.stop.position[axis] - segment.start.position[axis]);
      if (!(length > 1e-8)) fail('step $index$label has a seam with no length');
      if (previous != null) {
        var gap = 0.0;
        for (axis in 0...3) gap += (segment.start.position[axis]
          - previous.stop.position[axis]) * (segment.start.position[axis] - previous.stop.position[axis]);
        if (!(gap < 1e-10)) fail('step $index$label does not start where the segment before it ends');
      }
      previous = segment;
      if (segment.normals == null
        || segment.normals.length != 2) fail('step $index$label needs the two faces\' normals');
      else for (normal in segment.normals) {
        if (normal == null || normal.length != 3) {
          fail('step $index$label has a face normal that is not a vector');
          continue;
        }
        var norm = 0.0;
        for (component in normal) {
          if (!finite(component)) fail('step $index$label has a face normal that is not finite');
          norm += component * component;
        }
        if (Math.abs(Math.sqrt(norm) - 1) > 1e-3) fail('step $index$label has a face normal that is not a unit vector');
      }
      var a = segment.normals[0], b = segment.normals[1];
      var cosine = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
      if (Math.abs(cosine)
        > 1 - 1e-6) fail('step $index$label has faces that are parallel, which make no corner to fill');
      // The wire (+Z of the tip pose) points into the corner from its open side: against the sum of the outward normals.
      for (end in [segment.start, segment.stop]) {
        var q = end.rotation;
        var wire = [
          2 * (q[0] * q[2] + q[3] * q[1]),
          2 * (q[1] * q[2] - q[3] * q[0]),
          1 - 2 * (q[0] * q[0] + q[1] * q[1])
        ];
        if (!(wire[0] * (a[0] + b[0]) + wire[1] * (a[1] + b[1]) + wire[2] * (a[2] + b[2])
          < 0)) fail('step $index$label has a wire that points out of the corner, not into it');
      }
    }
    if (!(finite(weld.legSize)
      && weld.legSize > 0 && weld.legSize <= 0.05)) fail('step $index needs a leg size between 0 and 50 mm');
    if (weld.passes == null || weld.passes.length == 0 || weld.passes.length > 16) {
      fail('step $index needs between 1 and 16 weld passes');
      return;
    }
    for (pass in weld.passes) {
      if (pass == null) {
        fail('step $index has an empty pass');
        return;
      }
      if (pass.name == null || pass.name.length == 0) fail('step $index has an unnamed pass');
      if (pass.offset == null || pass.offset.length != 2) {
        fail('step $index needs two face offsets');
        return;
      }
      for (offset in pass.offset) if (!(finite(offset)
        && offset >= 0 && offset <= 0.05)) fail('step $index needs face offsets between 0 and 50 mm');
      if (!(finite(pass.interpassDwell) && pass.interpassDwell >= 0
        && pass.interpassDwell <= 10)) fail('step $index needs interpass dwell between 0 and 10 s');
      var weave = pass.weave;
      if (weave != null) {
        if (weave.pattern != "sine"
          && weave.pattern != "triangle" && weave.pattern != "zigzag") fail('step $index has an unknown weave pattern');
        if (!(finite(weave.amplitude) && weave.amplitude > 0
          && weave.amplitude <= 0.025)) fail('step $index needs weave amplitude between 0 and 25 mm');
        if (!(finite(weave.cyclesPerMetre) && weave.cyclesPerMetre > 0
          && weave.cyclesPerMetre <= 1000)) fail('step $index needs weave frequency between 0 and 1000 cycles/m');
        if (!(finite(weave.edgeDwell)
          && weave.edgeDwell >= 0 && weave.edgeDwell <= 10)) fail('step $index needs edge dwell between 0 and 10 s');
      }
      var process = pass.process;
      if (process == null) {
        fail('step $index has no process');
        return;
      }
      if (!(finite(process.wireSpeed) && process.wireSpeed >= 1
        && process.wireSpeed <= 30)) fail('step $index needs a wire speed between 1 and 30 m/min');
      if (!(finite(process.voltage)
        && process.voltage > 0 && process.voltage <= 60)) fail('step $index needs a voltage between 0 and 60 V');
      if (!(finite(process.travelSpeed) && process.travelSpeed > 0
        && process.travelSpeed <= 0.05)) fail('step $index needs a travel speed between 0 and 50 mm/s');
      if (!(finite(process.approach) && process.approach > 0
        && process.approach <= 0.5)) fail('step $index needs an approach distance between 0 and 500 mm');
      for (seconds in [process.startDwell, process.craterDwell]) if (!(finite(seconds)
        && seconds >= 0 && seconds <= 10)) fail('step $index needs dwell times between 0 and 10 s');
      if (!(finite(process.burnback) && process.burnback >= 0.05 && process.burnback
        <= 10)) fail('step $index needs a burnback between 0.05 and 10 s: with none the wire sticks in the pool');
      if (weave != null && !(2 * process.travelSpeed * weave.edgeDwell * weave.cyclesPerMetre
        < 1)) fail('step $index has edge dwells that consume the entire weave period');
    }
  }

  /** A weld from its JSON section, typed field by field. */
  static function decodeWeld(rawValue:JsonValue):SceneArtifactWeld {
    function fail():Dynamic throw "Scene artifact weld is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function numbers(value:Null<JsonValue>, count:Int):Array<Float> {
      var list = value == null ? null : value.asList();
      if (list == null || list.length != count) return fail();
      return [for (item in list) {
        var n = item.asNumber();
        n != null ? n : fail();
      }];
    }
    function pose(value:Null<JsonValue>):SceneArtifactTorchPose {
      var obj = object(value);
      return {
        position: numbers(obj.field("position"), 3),
        rotation: numbers(obj.field("rotation"), 4)
      };
    }
    function seamFaces(value:Null<JsonValue>):Array<SceneArtifactWeldFace> {
      var list = value == null ? null : value.asList();
      if (list == null) return fail();
      var result:Array<SceneArtifactWeldFace> = [];
      for (itemValue in list) {
        var item = object(itemValue);
        var member = item.string("member"), face = item.string("face");
        if (member == null || face == null) return fail();
        result.push({member: member, face: face});
      }
      return result;
    }
    function segment(itemValue:JsonValue):SceneArtifactWeldSegment {
      var item = object(itemValue);
      var kind = item.string("kind"), seam = item.string("seam"), joint = item.string("joint");
      var normals = item.array("normals");
      if (kind == null || seam == null || joint == null || normals == null) return fail();
      return {
        kind: kind,
        seam: seam,
        faces: seamFaces(item.field("faces")),
        joint: joint,
        start: pose(item.field("start")),
        stop: pose(item.field("stop")),
        normals: [for (normal in normals) numbers(normal, 3)]
      };
    }
    var raw = object(rawValue);
    var metal = raw.string("metal"), path = raw.array("path"), passes = raw.array("passes");
    if (metal == null || passes == null || raw.has("process")) return fail();
    if (path == null) return fail();
    var segments:Array<SceneArtifactWeldSegment> = [for (item in path) segment(item)];
    var frameValue = raw.field("frame");
    var frame:Null<String> = null;
    if (frameValue != null && frameValue != JsonValue.Null) {
      frame = frameValue.asText();
      if (frame == null) return fail();
    }
    var decodedPasses:Array<SceneArtifactWeldPass> = [for (itemValue in passes) {
      var item = object(itemValue);
      var name = item.string("name"), process = item.object("process");
      if (name == null || process == null) return fail();
      var pass:SceneArtifactWeldPass = {
        name: name,
        offset: numbers(item.field("offset"), 2),
        interpassDwell: number(item, "interpassDwell"),
        process: {
          wireSpeed: number(process, "wireSpeed"),
          voltage: number(process, "voltage"),
          travelSpeed: number(process, "travelSpeed"),
          approach: number(process, "approach"),
          startDwell: number(process, "startDwell"),
          craterDwell: number(process, "craterDwell"),
          burnback: number(process, "burnback")
        }
      };
      var weaveValue = item.field("weave");
      if (weaveValue != null && weaveValue != JsonValue.Null) {
        var weave = object(weaveValue);
        var pattern = weave.string("pattern");
        if (pattern == null) return fail();
        pass.weave = {
          pattern: pattern,
          amplitude: number(weave, "amplitude"),
          cyclesPerMetre: number(weave, "cyclesPerMetre"),
          edgeDwell: number(weave, "edgeDwell")
        };
      }
      pass;
    }];
    var weld:SceneArtifactWeld = {metal: metal, path: segments, legSize: number(raw, "legSize"), passes: decodedPasses};
    if (frame != null) weld.frame = frame;
    var trackingVal = raw.field("trackingSensor");
    if (trackingVal != null && trackingVal != JsonValue.Null) {
      var tracking = raw.string("trackingSensor");
      if (tracking == null) return fail();
      weld.trackingSensor = tracking;
    }
    return weld;
  }

  /** A mission from its JSON section, typed field by field. */
  static function decodePowerUpOffsets(decoded:JsonValue):Array<SceneArtifactPowerUpOffset> {
    var list = decoded.asList();
    if (list == null) throw "Power-up offsets require an array";
    return [for (rawValue in list) {
      var raw = rawValue.asObject();
      if (raw == null) throw "Power-up offset is null";
      for (entry in raw) if (entry.name != "joint"
        && entry.name != "offset") throw 'Unknown power-up offset field "${entry.name}"';
      var joint = raw.string("joint"), offset = raw.number("offset");
      if (joint == null || offset == null) throw "Power-up offset requires joint name and SI number";
      {
        joint:joint, offset:offset
      };
    }];
  }

  static function decodePowerUpSideOffsets(decoded:JsonValue):Array<SceneArtifactPowerUpSideOffset> {
    var list = decoded.asList();
    if (list == null) throw "Power-up side offsets require an array";
    return [for (rawValue in list) {
      var raw = rawValue.asObject();
      if (raw == null) throw "Power-up side offset is null";
      for (entry in raw) if (entry.name != "homeSwitch"
        && entry.name != "offset") throw 'Unknown power-up side offset field "${entry.name}"';
      var id = raw.string("homeSwitch"), offset = raw.number("offset");
      if (id == null || offset == null) throw "Power-up side offset requires a switch ID and SI number";
      {
        homeSwitch:id, offset:offset
      };
    }];
  }

  static function validatePowerUpSideOffsets(offsets:Null<Array<SceneArtifactPowerUpSideOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up sides require a bounded machine layout";
    var flat = AssemblyDefinitionFlattener.flattenView(definition), seen = new Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.homeSwitch == null || !finite(entry.offset)) throw "Invalid power-up side offset";
      var drive:Null<String> = null;
      if (flat.switches != null) for (contact in flat.switches) if (contact.id == entry.homeSwitch
        && contact.role == "home" && contact.driveJoint != contact.joint) {
        for (joint in flat.joints) if (joint.id == contact.joint
          && '${joint.type}' == "prismatic") drive = contact.driveJoint;
      }
      if (drive == null || seen.exists(drive)) throw "Power-up sides require distinct home motor drives";
      seen.set(drive, true);
    }
  }

  static function validatePowerUpOffsets(offsets:Null<Array<SceneArtifactPowerUpOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up offsets require a bounded machine layout";
    var flat = AssemblyDefinitionFlattener.flattenView(definition), seen = new Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.joint == null || seen.exists(entry.joint)
        || !finite(entry.offset)) throw "Power-up offsets require distinct joints and finite SI displacements";
      seen.set(entry.joint, true);
      var found = false, home = false;
      for (joint in flat.joints) if (joint.id == entry.joint && '${joint.type}' == "prismatic") found = true;
      if (flat.switches != null) for (contact in flat.switches) if (contact.joint == entry.joint
        && contact.role == "home") home = true;
      if (!found || !home) throw 'Power-up joint "${entry.joint}" requires a prismatic home axis';
    }
  }

  static function decodeScrewEntrySearch(rawValue:JsonValue):SceneArtifactScrewEntrySearch {
    function fail():Dynamic throw "Scene artifact screw entry-search profile is invalid";
    var raw = rawValue.asObject();
    if (raw == null) return fail();
    var obj = raw;
    function number(name:String):Float {
      var value = obj.number(name);
      return value != null ? value : fail();
    }
    function vector(name:String):Array<Float> {
      var value = obj.array(name);
      if (value == null || value.length != 6) return fail();
      return [for (component in value) {
        var n = component.asNumber();
        n != null ? n : fail();
      }];
    }
    var sensor = obj.string("sensor");
    var samples = obj.int("confirmationSamples");
    if (sensor == null || samples == null) return fail();
    return {
      sensor: sensor,
      maximumAgeSeconds: number("maximumAgeSeconds"),
      contactForceN: number("contactForceN"),
      contactThresholdN: number("contactThresholdN"),
      confirmationSamples: samples,
      virtualMass: vector("virtualMass"),
      damping: vector("damping"),
      maximumLinearSpeed: number("maximumLinearSpeed"),
      maximumAngularSpeed: number("maximumAngularSpeed"),
      maximumStepSeconds: number("maximumStepSeconds"),
      approachSpeed: number("approachSpeed"),
      maximumForceN: number("maximumForceN"),
      maximumTorqueNm: number("maximumTorqueNm"),
      maximumTravelMeters: number("maximumTravelMeters"),
      maximumTravelRadians: number("maximumTravelRadians"),
      maximumRunSeconds: number("maximumRunSeconds"),
      regionHalfUMeters: number("regionHalfUMeters"),
      regionHalfVMeters: number("regionHalfVMeters"),
      spiralRadiusMeters: number("spiralRadiusMeters"),
      spiralPitchMeters: number("spiralPitchMeters"),
      spiralSpeed: number("spiralSpeed"),
      spiralTrackingGainPerSecond: number("spiralTrackingGainPerSecond"),
      spiralTrackingToleranceMeters: number("spiralTrackingToleranceMeters"),
      entryAdvanceMeters: number("entryAdvanceMeters"),
      stallSeconds: number("stallSeconds")
    };
  }

  static function decodeScrewEngagement(rawValue:JsonValue):SceneArtifactScrewEngagement {
    function fail():Dynamic throw "Scene artifact screw engagement is invalid";
    var raw = rawValue.asObject();
    if (raw == null) return fail();
    var mode = raw.string("mode");
    if (mode == null) return fail();
    var result:SceneArtifactScrewEngagement = {mode: mode};
    var maximumAxialForce = raw.field("maximumAxialForceN");
    if (maximumAxialForce != null && maximumAxialForce != JsonValue.Null) {
      var n = maximumAxialForce.asNumber();
      if (n == null) return fail();
      result.maximumAxialForceN = n;
    }
    var stiffness = raw.field("threadStiffnessNPerM");
    if (stiffness != null && stiffness != JsonValue.Null) {
      var n = stiffness.asNumber();
      if (n == null) return fail();
      result.threadStiffnessNPerM = n;
    }
    return result;
  }

  static function decodeToolChanger(rawValue:JsonValue):SceneArtifactToolChanger {
    function fail():Dynamic throw "Scene artifact tool changer is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function name(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function place(value:Null<JsonValue>):SceneArtifactPlace {
      var obj = object(value);
      return {occurrence: name(obj.field("occurrence")), connector: name(obj.field("connector"))};
    }
    var raw = object(rawValue);
    var identity = raw.array("identityInputs");
    var tools = raw.array("tools");
    if (identity == null || tools == null) return fail();
    var initial = raw.string("initialToolId");
    var output = raw.string("lockOutput");
    var locked = raw.string("lockedInput");
    var age = raw.number("maximumObservationAgeSeconds");
    if (initial == null || output == null || locked == null || age == null) return fail();
    return {master: place(raw.field("master")),
      lockOutput: output,
      lockedInput: locked,
      identityInputs: [for (input in identity) name(input)],
      initialToolId: initial,
      maximumObservationAgeSeconds: age,
      tools: [for (itemValue in tools) {
        var item = object(itemValue);
        var id = item.string("id"), channel = item.string("channel");
        var occurrence = item.string("occurrence"), connector = item.string("connector");
        var code = item.int("identityCode");
        if (id == null || channel == null || occurrence == null || connector == null || code == null) return fail();
        {
          id:id,
            channel:channel,
            occurrence:occurrence,
            connector:connector,
            dock:place(item.field("dock")),
            identityCode:code
        };
      }]};
  }

  static function decodeMission(decodedValue:JsonValue):SceneArtifactMission {
    function fail():Dynamic throw "Scene artifact mission is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function number(value:JsonObject, name:String):Float {
      var item = value.number(name);
      return item != null ? item : fail();
    }
    function place(value:Null<JsonValue>):SceneArtifactPlace {
      var obj = object(value);
      var occurrence = obj.string("occurrence"), connector = obj.string("connector");
      if (occurrence == null || connector == null) return fail();
      return {occurrence: occurrence, connector: connector};
    }
    function bool(value:JsonObject, name:String):Bool {
      var item = value.bool(name);
      return item != null ? item : fail();
    }
    function missionPose(value:Null<JsonValue>):SceneArtifactTorchPose {
      var obj = object(value);
      var position = obj.array("position"), rotation = obj.array("rotation");
      if (position == null || position.length != 3 || rotation == null || rotation.length != 4) return fail();
      return {position: [for (item in position) {
        var n = item.asNumber();
        n != null ? n : fail();
      }],
        rotation: [for (item in rotation) {
        var n = item.asNumber();
        n != null ? n : fail();
      }]};
    }
    var decoded = object(decodedValue);
    var steps = decoded.array("steps");
    if (steps == null) return fail();
    var mission:SceneArtifactMission = {steps: [for (rawValue in steps) {
      var raw = object(rawValue);
      var kind = raw.string("kind");
      if (kind == null) return fail();
      var step:SceneArtifactMissionStep = {kind: kind};
      var configurationValue = raw.field("configuration");
      if (configurationValue != null && configurationValue != JsonValue.Null) {
        var configuration = object(configurationValue);
        var shoulder = configuration.string("shoulder"),
          elbow = configuration.string("elbow"),
          wrist = configuration.string("wrist");
        if (shoulder == null || elbow == null || wrist == null) return fail();
        var pin:SceneArtifactArmConfiguration = {shoulder: shoulder, elbow: elbow, wrist: wrist};
        var turnsValue = configuration.field("turns");
        if (turnsValue != null && turnsValue != JsonValue.Null) {
          var turns = turnsValue.asList();
          if (turns == null) return fail();
          pin.turns = [for (turn in turns) {
            switch turn {
              case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
              case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
              case _: fail();
            }
          }];
        }
        step.configuration = pin;
      }
      var poseValue = raw.field("pose");
      if (poseValue != null && poseValue != JsonValue.Null) {
        var pose = object(poseValue);
        step.pose = {x: number(pose, "x"), y: number(pose, "y"), yaw: number(pose, "yaw")};
      }
      var atValue = raw.field("at");
      if (atValue != null && atValue != JsonValue.Null) step.at = place(atValue);
      var yawValue = raw.field("yaw");
      if (yawValue != null && yawValue != JsonValue.Null) step.yaw = number(raw, "yaw");
      var toolYawValue = raw.field("toolYaw");
      if (toolYawValue != null && toolYawValue != JsonValue.Null) step.toolYaw = number(raw, "toolYaw");
      var graspValue = raw.field("grasp");
      if (graspValue != null && graspValue != JsonValue.Null) {
        var grasp = object(graspValue);
        step.grasp = {
          x: number(grasp, "x"),
          y: number(grasp, "y"),
          z: number(grasp, "z"),
          qx: number(grasp, "qx"),
          qy: number(grasp, "qy"),
          qz: number(grasp, "qz"),
          qw: number(grasp, "qw")
        };
      }
      var targetsValue = raw.field("joints");
      if (targetsValue != null && targetsValue != JsonValue.Null) {
        var targets = targetsValue.asList();
        if (targets == null) return fail();
        step.joints = [for (targetValue in targets) {
          var target = object(targetValue);
          var joint = target.string("joint");
          if (joint == null) return fail();
          {
            joint:joint, position:number(target, "position")
          };
        }];
      }
      var weldValue = raw.field("weld");
      if (weldValue != null && weldValue != JsonValue.Null) step.weld = decodeWeld(weldValue);
      var screwValue = raw.field("screw");
      if (screwValue != null && screwValue != JsonValue.Null) {
        var invocation = SceneScrewInvocation.decode(Json.print(screwValue));
        step.screw = invocation;
      }
      var contactValue = raw.field("contactWork");
      if (contactValue != null && contactValue != JsonValue.Null) step.contactWork =
        SceneContactRegistration.decode(contactValue);
      var lookValue = raw.field("look");
      if (lookValue != null && lookValue != JsonValue.Null) {
        var look = object(lookValue);
        var camera = look.string("camera"), target = look.string("target"), purpose = look.string("purpose");
        if (camera == null || target == null || purpose == null) return fail();
        var view:SceneArtifactLook = {camera: camera, target: target, purpose: purpose};
        var markersValue = look.field("markers");
        if (markersValue != null && markersValue != JsonValue.Null) {
          var markers = markersValue.asList();
          if (markers == null) return fail();
          view.markers = [for (marker in markers) {
            var s = marker.asText();
            s != null ? s : fail();
          }];
        }
        var sitesValue = look.field("sites");
        if (sitesValue != null && sitesValue != JsonValue.Null) {
          var sites = sitesValue.asList();
          if (sites == null) return fail();
          view.sites = [for (siteValue in sites) {
            var site = object(siteValue);
            var region = site.array("regionMm");
            if (region == null) return fail();
            var checked:SceneArtifactLookSite = {at: place(site.field("at")),
              regionMm: [for (size in region) {
                var n = size.asNumber();
                n != null ? n : fail();
              }]};
            var partValue = site.field("part");
            if (partValue != null && partValue != JsonValue.Null) {
              var part = partValue.asText();
              if (part == null) return fail();
              checked.part = part;
            }
            checked;
          }];
        }
        step.look = view;
      }
      var signalValue = raw.field("signal");
      if (signalValue != null && signalValue != JsonValue.Null) {
        var signal = object(signalValue);
        var name = signal.string("name");
        if (name == null) return fail();
        step.signal = {name: name, value: bool(signal, "value")};
      }
      var waitForValue = raw.field("waitFor");
      if (waitForValue != null && waitForValue != JsonValue.Null) {
        var waitFor = object(waitForValue);
        var name = waitFor.string("name");
        if (name == null) return fail();
        var wait:SceneArtifactMissionWait = {
          name: name,
          value: bool(waitFor, "value"),
          timeout: number(waitFor, "timeout")
        };
        step.waitFor = wait;
        var retryValue = waitFor.field("retryStep");
        if (retryValue != null && retryValue != JsonValue.Null) {
          var retry = number(waitFor, "retryStep");
          if (retry < 0 || retry != retry.toInt()) return fail();
          wait.retryStep = retry.toInt();
        }
        var alarmValue = waitFor.field("alarm");
        if (alarmValue != null && alarmValue != JsonValue.Null) {
          var code = number(waitFor, "alarm");
          if (code <= 0 || code != code.toInt()) fail();
          wait.alarm = code.toInt();
        }
      }
      var posesValue = raw.field("poses");
      if (posesValue != null && posesValue != JsonValue.Null) {
        var poses = posesValue.asList();
        if (poses == null) return fail();
        step.poses = [for (waypointValue in poses) {
          var waypoint = object(waypointValue);
          var result:SceneArtifactMissionWaypoint = {};
          var waypointJointsValue = waypoint.field("joints");
          if (waypointJointsValue != null && waypointJointsValue != JsonValue.Null) {
            var waypointJoints = waypointJointsValue.asList();
            if (waypointJoints == null) return fail();
            result.joints = [for (targetValue in waypointJoints) {
              var target = object(targetValue);
              var joint = target.string("joint");
              if (joint == null) return fail();
              {
                joint:joint, position:number(target, "position")
              };
            }];
          }
          var targetPoseValue = waypoint.field("pose");
          if (targetPoseValue != null && targetPoseValue != JsonValue.Null) result.pose = missionPose(targetPoseValue);
          result;
        }];
      }
      var timeoutValue = raw.field("timeoutSeconds");
      if (timeoutValue != null && timeoutValue != JsonValue.Null) step.timeoutSeconds = number(raw, "timeoutSeconds");
      var approachValue = raw.field("approachDistance");
      if (approachValue != null && approachValue != JsonValue.Null) step.approachDistance =
        number(raw, "approachDistance");
      var toolValue = raw.field("tool");
      if (toolValue != null && toolValue != JsonValue.Null) {
        var tool = toolValue.asText();
        if (tool == null || tool.length == 0) fail();
        step.tool = tool;
      }
      var targetToolIdValue = raw.field("targetToolId");
      if (targetToolIdValue != null && targetToolIdValue != JsonValue.Null) {
        var targetToolId = targetToolIdValue.asText();
        if (targetToolId == null || targetToolId.length == 0) fail();
        step.targetToolId = targetToolId;
      }
      function floatList(value:Null<JsonValue>, count:Int):Array<Float> {
        var items = value == null ? null : value.asList();
        if (items == null || items.length != count) return fail();
        return [for (item in items) {
          var n = item.asNumber();
          n != null ? n : fail();
        }];
      }
      function intField(obj:JsonObject, name:String):Int {
        var item = obj.field(name);
        if (item == null) return fail();
        return switch item {
          case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
          case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
          case _: fail();
        };
      }
      function decodeGrip(value:Null<JsonValue>):SceneArtifactSheetGrip {
        var g = object(value);
        return {
          wall: intField(g, "wall"),
          xMm: number(g, "xMm"),
          yMm: number(g, "yMm"),
          faceA: bool(g, "faceA"),
          rotation: number(g, "rotation")
        };
      }
      function decodeJointTargets(value:Null<JsonValue>):Array<SceneArtifactJointTarget> {
        var items = value == null ? null : value.asList();
        if (items == null) return fail();
        return [for (targetValue in items) {
          var target = object(targetValue);
          var joint = target.string("joint");
          if (joint == null) return fail();
          {
            joint:joint, position:number(target, "position")
          };
        }];
      }
      var toolRotationValue = raw.field("toolRotation");
      if (toolRotationValue != null && toolRotationValue != JsonValue.Null)
        step.toolRotation = floatList(toolRotationValue, 4);
      var approachAxisValue = raw.field("approachAxis");
      if (approachAxisValue != null && approachAxisValue != JsonValue.Null)
        step.approachAxis = floatList(approachAxisValue, 3);
      var bendValue = raw.field("bend");
      if (bendValue != null && bendValue != JsonValue.Null) {
        var b = object(bendValue);
        var stock = b.string("stock");
        if (stock == null) return fail();
        var orientObj = object(b.field("orientation"));
        var orientation:SceneArtifactBendOrientation = {
          faceAUp: bool(orientObj, "faceAUp"),
          reverse: bool(orientObj, "reverse"),
          bedCenterMm: number(orientObj, "bedCenterMm")
        };
        var ctrlObj = object(b.field("control"));
        var control:SceneArtifactBendControl = {
          creepSpeedMetresPerSecond: number(ctrlObj, "creepSpeedMetresPerSecond"),
          maximumCreepMetres: number(ctrlObj, "maximumCreepMetres"),
          phaseTimeoutSeconds: number(ctrlObj, "phaseTimeoutSeconds"),
          gain: number(ctrlObj, "gain"),
          maximumLinearSpeed: number(ctrlObj, "maximumLinearSpeed"),
          maximumAngularSpeed: number(ctrlObj, "maximumAngularSpeed"),
          maximumFollowDeviationMetres: number(ctrlObj, "maximumFollowDeviationMetres"),
          registrationDistanceMetres: number(ctrlObj, "registrationDistanceMetres"),
          registrationAngleRadians: number(ctrlObj, "registrationAngleRadians")
        };
        var bend:SceneArtifactBend = {
          stock: stock,
          bend: intField(b, "bend"),
          programStep: intField(b, "programStep"),
          orientation: orientation,
          grip: decodeGrip(b.field("grip")),
          registrationAxis: floatList(b.field("registrationAxis"), 3),
          control: control,
          registrationEntry: floatList(b.field("registrationEntry"), 3),
          withdrawalTranslation: floatList(b.field("withdrawalTranslation"), 3)
        };
        var clampRegripVal = b.field("clampRegrip");
        if (clampRegripVal != null && clampRegripVal != JsonValue.Null)
          bend.clampRegrip = decodeGrip(clampRegripVal);
        var clampApproachVal = b.field("clampApproach");
        if (clampApproachVal != null && clampApproachVal != JsonValue.Null)
          bend.clampApproach = decodeJointTargets(clampApproachVal);
        step.bend = bend;
      }
      var regripValue = raw.field("regrip");
      if (regripValue != null && regripValue != JsonValue.Null) {
        var r = object(regripValue);
        var stock = r.string("stock");
        if (stock == null) return fail();
        var regrip:SceneArtifactRegrip = {
          stock: stock,
          grip: decodeGrip(r.field("grip")),
          toolFrame: place(r.field("toolFrame"))
        };
        var regripApproachVal = r.field("approach");
        if (regripApproachVal != null && regripApproachVal != JsonValue.Null) {
          var waypoints = regripApproachVal.asList();
          if (waypoints == null) return fail();
          regrip.approach = [for (waypointValue in waypoints) {
            var waypoint = object(waypointValue);
            var wp:SceneArtifactMissionWaypoint = {};
            var wpJointsVal = waypoint.field("joints");
            if (wpJointsVal != null && wpJointsVal != JsonValue.Null) wp.joints = decodeJointTargets(wpJointsVal);
            var wpPoseVal = waypoint.field("pose");
            if (wpPoseVal != null && wpPoseVal != JsonValue.Null) wp.pose = missionPose(wpPoseVal);
            wp;
          }];
        }
        step.regrip = regrip;
      }
      step;
    }]};
    var loopValue = decoded.field("loop");
    if (loopValue != null && loopValue != JsonValue.Null) {
      var loop = loopValue.asBool();
      mission.loop = loop != null ? loop : fail();
    }
    var expectedDurationVal = decoded.field("expectedDurationSeconds");
    if (expectedDurationVal != null && expectedDurationVal != JsonValue.Null)
      mission.expectedDurationSeconds = number(decoded, "expectedDurationSeconds");
    var offsets = decoded.field("powerUpOffsets");
    if (offsets != null && offsets != JsonValue.Null) mission.powerUpOffsets = decodePowerUpOffsets(offsets);
    var sides = decoded.field("powerUpSideOffsets");
    if (sides != null && sides != JsonValue.Null) mission.powerUpSideOffsets = decodePowerUpSideOffsets(sides);
    var controllerIdValue = decoded.field("controllerId");
    if (controllerIdValue != null && controllerIdValue != JsonValue.Null) {
      var controllerId = controllerIdValue.asText();
      mission.controllerId = controllerId != null ? controllerId : fail();
    }
    var blow = decoded.field("blowFeeds");
    if (blow != null && blow != JsonValue.Null) mission.blowFeeds =
      materia.project.SceneBlowFeed.SceneBlowFeeds.decode(blow);
    var feeders = decoded.field("screwFeeders");
    if (feeders != null && feeders != JsonValue.Null) mission.screwFeeders =
      materia.project.SceneScrewFeeder.SceneScrewFeeders.decode(feeders);
    var search = decoded.field("screwEntrySearch");
    if (search != null && search != JsonValue.Null) mission.screwEntrySearch = decodeScrewEntrySearch(search);
    var engagement = decoded.field("screwEngagement");
    if (engagement != null && engagement != JsonValue.Null) mission.screwEngagement = decodeScrewEngagement(engagement);
    var changer = decoded.field("toolChanger");
    if (changer != null && changer != JsonValue.Null) mission.toolChanger = decodeToolChanger(changer);
    return mission;
  }

  static function validateMobileBase(base:SceneArtifactMobileBase, definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact mobile base $detail';
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var prefix = base.robot == null ? "" : base.robot + "/";
    if (base.robot != null && [for (item in flat.occurrences) if (item.id.startsWith(prefix)) item].length == 0)
      fail('robot "${base.robot}" has no occurrences');
    for (wheel in [base.leftWheel, base.rightWheel]) {
      var joint = [for (joint in flat.joints) if (joint.id == wheel) joint];
      if (joint.length != 1) fail('wheel "$wheel" is not a joint');
      var type = '${joint[0].type}';
      if (type != "continuous" && type != "revolute") fail('wheel "$wheel" is a $type joint, not a rotary one');
      if (!joint[0].child.startsWith(prefix)) fail('wheel "$wheel" is not part of the robot');
    }
    if (base.origin != null && !finiteFloorPose(base.origin)) fail("needs a finite origin");
    if (base.leftWheel == base.rightWheel) fail("needs two different wheels");
    for (value in [
      base.wheelRadius,
      base.trackWidth,
      base.maxLinearSpeed,
      base.maxAngularSpeed,
      base.maxLinearAcceleration,
      base.maxAngularAcceleration
    ]) if (!finite(value) || value <= 0) fail("needs positive dimensions and limits");
    if ((base.footprintLength == null) != (base.footprintWidth == null)) fail("needs both footprint sides or neither");
    if (base.footprintLength != null) {
      var length:Float = cast base.footprintLength, width:Float = cast base.footprintWidth;
      if (!finite(length) || length <= 0 || !finite(width) || width <= 0) fail("needs a positive footprint");
    }
    if (base.energy != null) {
      var energy = base.energy;
      var occurrences = new Map<String, Bool>();
      for (item in flat.occurrences) occurrences.set(item.id, true);
      for (name in [energy.batteryOccurrence, energy.chargerOccurrence]) if (name == null
        || name.length == 0 || !occurrences.exists(name)) fail('energy profile names no occurrence "$name"');
      if (!finite(energy.initialChargeFraction) || energy.initialChargeFraction < 0
        || energy.initialChargeFraction > 1) fail("needs a valid initial charge fraction");
      for (value in [
        energy.nominalVolts,
        energy.capacityWh,
        energy.fullVoltage,
        energy.emptyVoltage,
        energy.cutoffVoltage,
        energy.internalResistanceOhms,
        energy.maxDischargeCurrentA,
        energy.maxChargePowerW,
        energy.inverterContinuousWatts,
        energy.computerLoadWatts,
        energy.chargerPowerWatts
      ]) if (!finite(value) || value <= 0) fail("needs positive battery, load and charger ratings");
      for (value in [
        energy.chargeEfficiency,
        energy.inverterEfficiency,
        energy.armSupplyEfficiency,
        energy.driveSupplyEfficiency,
        energy.computerSupplyEfficiency,
        energy.armDriveEfficiency,
        energy.driveMotorEfficiency,
        energy.driveGearEfficiency
      ]) if (!finite(value) || value <= 0 || value > 1) fail("needs conversion efficiencies in (0, 1]");
      if (!(energy.emptyVoltage < energy.nominalVolts && energy.nominalVolts < energy.fullVoltage
        && energy.emptyVoltage < energy.cutoffVoltage && energy.cutoffVoltage < energy.fullVoltage)
        || !finiteFloorPose(energy.dockPose)) fail("has an invalid voltage curve or dock pose");
      if (!finite(energy.dockPositionToleranceMeters)
        || energy.dockPositionToleranceMeters <= 0 || energy.dockPositionToleranceMeters > 0.18
        || !finite(energy.dockHeadingToleranceRadians) || energy.dockHeadingToleranceRadians <= 0
        || energy.dockHeadingToleranceRadians >= Math.PI / 2) fail("has invalid charging-contact alignment tolerances");
    }
  }

  /** A mobile base from its JSON section, typed field by field. */
  static function decodeMobileBase(decodedValue:JsonValue):SceneArtifactMobileBase {
    function fail():Dynamic throw "Scene artifact mobile base is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    var decoded = object(decodedValue);
    function text(obj:JsonObject, name:String):String {
      var value = obj.string(name);
      return value != null ? value : fail();
    }
    function number(obj:JsonObject, name:String):Float {
      var value = obj.number(name);
      return value != null ? value : fail();
    }
    var base:SceneArtifactMobileBase = {
      leftWheel: text(decoded, "leftWheel"),
      rightWheel: text(decoded, "rightWheel"),
      wheelRadius: number(decoded, "wheelRadius"),
      trackWidth: number(decoded, "trackWidth"),
      maxLinearSpeed: number(decoded, "maxLinearSpeed"),
      maxAngularSpeed: number(decoded, "maxAngularSpeed"),
      maxLinearAcceleration: number(decoded, "maxLinearAcceleration"),
      maxAngularAcceleration: number(decoded, "maxAngularAcceleration")
    };
    var fpLen = decoded.field("footprintLength");
    if (fpLen != null && fpLen != JsonValue.Null) base.footprintLength = number(decoded, "footprintLength");
    var fpWid = decoded.field("footprintWidth");
    if (fpWid != null && fpWid != JsonValue.Null) base.footprintWidth = number(decoded, "footprintWidth");
    function floorPose(value:Null<JsonValue>):SceneArtifactFloorPose {
      var obj = object(value);
      return {x: number(obj, "x"), y: number(obj, "y"), yaw: number(obj, "yaw")};
    }
    var robotVal = decoded.field("robot");
    if (robotVal != null && robotVal != JsonValue.Null) base.robot = text(decoded, "robot");
    var origin = decoded.field("origin");
    if (origin != null && origin != JsonValue.Null) base.origin = floorPose(origin);
    var energyVal = decoded.field("energy");
    if (energyVal != null && energyVal != JsonValue.Null) {
      var energyRaw = object(energyVal);
      base.energy = {
        initialChargeFraction: number(energyRaw, "initialChargeFraction"),
        batteryOccurrence: text(energyRaw, "batteryOccurrence"),
        nominalVolts: number(energyRaw, "nominalVolts"),
        capacityWh: number(energyRaw, "capacityWh"),
        fullVoltage: number(energyRaw, "fullVoltage"),
        emptyVoltage: number(energyRaw, "emptyVoltage"),
        cutoffVoltage: number(energyRaw, "cutoffVoltage"),
        internalResistanceOhms: number(energyRaw, "internalResistanceOhms"),
        maxDischargeCurrentA: number(energyRaw, "maxDischargeCurrentA"),
        maxChargePowerW: number(energyRaw, "maxChargePowerW"),
        chargeEfficiency: number(energyRaw, "chargeEfficiency"),
        inverterContinuousWatts: number(energyRaw, "inverterContinuousWatts"),
        inverterEfficiency: number(energyRaw, "inverterEfficiency"),
        armSupplyEfficiency: number(energyRaw, "armSupplyEfficiency"),
        driveSupplyEfficiency: number(energyRaw, "driveSupplyEfficiency"),
        computerSupplyEfficiency: number(energyRaw, "computerSupplyEfficiency"),
        armDriveEfficiency: number(energyRaw, "armDriveEfficiency"),
        driveMotorEfficiency: number(energyRaw, "driveMotorEfficiency"),
        driveGearEfficiency: number(energyRaw, "driveGearEfficiency"),
        computerLoadWatts: number(energyRaw, "computerLoadWatts"),
        chargerOccurrence: text(energyRaw, "chargerOccurrence"),
        chargerPowerWatts: number(energyRaw, "chargerPowerWatts"),
        dockPose: floorPose(energyRaw.field("dockPose")),
        dockPositionToleranceMeters: number(energyRaw, "dockPositionToleranceMeters"),
        dockHeadingToleranceRadians: number(energyRaw, "dockHeadingToleranceRadians")
      };
    }
    return base;
  }

  static function validateMachining(machining:SceneArtifactMachining,
      parts:Map<String, Bool>,
      definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact machining job $detail';
    if (machining.mission != null) {
      for (text in [machining.mission.id, machining.mission.label]) {
        if (text == null
          || text.trim().length == 0 || text.length > 500) fail("has an invalid mission identity");
        for (i in 0...text.length) if (text.charCodeAt(i) == 0) fail("has an invalid mission identity");
      }
      if (machining.loop == true) fail("mission must finish rather than loop automatically");
    }
    validatePowerUpOffsets(machining.powerUpOffsets, definition);
    validatePowerUpSideOffsets(machining.powerUpSideOffsets, definition);
    SceneArtifactProgram.validate(machining);
    if (machining.channelScope == null) fail("has no process-channel scope");
    if (machining.channelScope.length > 0) for (part in machining.channelScope.split("/")) if (part.trim()
      != part || part.length == 0 || part == "." || part == "..") fail("has an invalid process-channel scope");
    if (definition == null) throw "Scene artifact machining job needs the machine's assembly definition";
    var occurrences = new Map<String, Bool>(), joints = new Map<String, Bool>();
    for (occurrence in definition.occurrences) occurrences.set(occurrence.id, true);
    for (joint in definition.joints) joints.set(joint.id, true);
    var setupIds = new Map<String, Bool>();
    if (machining.setupJoints != null) for (condition in machining.setupJoints) {
      if (!joints.exists(condition.joint) || setupIds.exists(condition.joint) || !finite(condition.position)
        || !finite(condition.tolerance) || condition.tolerance <= 0) fail("has an invalid setup joint condition");
      setupIds.set(condition.joint, true);
      if (machining.axes != null
        && machining.axes.indexOf(condition.joint) >= 0) fail("setup condition cannot constrain a machining axis");
    }
    if (machining.axes == null || machining.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      var axis = machining.axes[index];
      if (!joints.exists(axis) || machining.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct joint');
    }
    if (machining.rotaryAxis != null
      && (!joints.exists(machining.rotaryAxis) || machining.axes.indexOf(machining.rotaryAxis) >= 0))
      fail('rotary axis "${machining.rotaryAxis}" is not a joint apart from the linear axes');
    if (machining.kinematicPreview == true) for (axis in machining.axes) {
      var limit:materia.assembly.AssemblyDefinition.AssemblyJointLimits = [for (j in definition.joints) if (j.id
        == axis) j.limits][0];
      var velocity = limit.velocity, acceleration = limit.acceleration;
      if (velocity == null || acceleration == null
        || !finite(velocity) || !finite(acceleration) || velocity <= 0 || acceleration
        <= 0) fail("kinematic preview requires explicit positive velocity and acceleration bounds");
    }
    if (!occurrences.exists(machining.spindle)) fail('spindle "${machining.spindle}" is not an occurrence');
    if (machining.stocks == null) fail("needs a stock occurrence list");
    var stockIds = new Map<String, Bool>();
    for (stock in machining.stocks) {
      if (!occurrences.exists(stock)) fail('stock "$stock" is not an occurrence');
      if (stockIds.exists(stock)) fail('stock "$stock" is listed more than once');
      stockIds.set(stock, true);
    }
    if (machining.sacrificial != null) for (id in machining.sacrificial) if (!occurrences.exists(id))
      fail('sacrificial part "$id" is not an occurrence');
    if (machining.toolPart != null
      && !occurrences.exists(machining.toolPart)) fail('tool part "${machining.toolPart}" is not an occurrence');
    if (machining.workOffset == null || machining.workOffset.length != 3 || !finite(machining.workOffset[0])
      || !finite(machining.workOffset[1]) || !finite(machining.workOffset[2])) fail("needs a finite work offset");
    var load = machining.loadPosition;
    if (load != null && (load.length != 3 || !finite(load[0]) || !finite(load[1])
      || !finite(load[2]))) fail("needs a finite three-axis load position");
    var offsets = new Map<Int, Bool>();
    offsets.set(54, true);
    if (machining.workOffsets != null) for (entry in machining.workOffsets) {
      if (entry.number < 55 || entry.number > 59 || offsets.exists(entry.number)
        || entry.offset == null || entry.offset.length != 3) fail("has an invalid or duplicate additional work offset");
      for (value in entry.offset) if (!finite(value)) fail("has a non-finite work offset");
      offsets.set(entry.number, true);
    }
    var stockSpacing = machining.stockSpacing;
    if (stockSpacing != null
      && (!finite(stockSpacing) || stockSpacing <= 0)) fail("needs positive finite stock spacing");
    var targetIds = new Map<String, Bool>();
    if (machining.targets != null) {
      if (machining.target != null) fail("cannot combine legacy target and per-part targets");
      for (entry in machining.targets) {
        if (entry.id == null || entry.id.trim().length == 0 || targetIds.exists(entry.id)
          || !parts.exists(entry.part) || !stockIds.exists(entry.stock) || entry.position == null
          || entry.position.length != 3 || !finite(entry.angle)) fail("has an invalid per-part target");
        for (value in entry.position) if (!finite(value)) fail("has a non-finite target position");
        targetIds.set(entry.id, true);
      }
    }
    if (machining.tools == null || machining.tools.length == 0) fail("needs a tool table");
    var numbers = new Map<Int, Bool>();
    for (tool in machining.tools) {
      if (tool.number <= 0
        || numbers.exists(tool.number)) fail('has a duplicate or invalid tool number ${tool.number}');
      numbers.set(tool.number, true);
      if (!finite(tool.length) || tool.length <= 0) fail('tool ${tool.number} needs a positive length');
      if (tool.profile == null || tool.profile.length == 0) fail('tool ${tool.number} has no profile');
      for (row in tool.profile) {
        if (row == null) throw 'Scene artifact machining job tool ${tool.number} has an empty profile row';
        for (value in row) if (!finite(value)) fail('tool ${tool.number} profile is not finite');
      }
    }
    if (machining.loadedTool != null && !numbers.exists(machining.loadedTool))
      fail('starts with tool ${machining.loadedTool}, which is not in its tool table');
    if (machining.target != null
      && !parts.exists(machining.target)) fail('target "${machining.target}" is not one of its parts');
    var controller = machining.controller;
    if (controller != null && controller.stepTickHz < 1) fail("has a controller with no step rate");
  }

  /** A machining job from its JSON section, typed field by field. */
  static function decodeMachining(decodedValue:JsonValue):SceneArtifactMachining {
    function fail():Dynamic throw "Scene artifact machining job is invalid";
    function object(value:Null<JsonValue>):JsonObject {
      var result = value == null ? null : value.asObject();
      return result != null ? result : fail();
    }
    function text(value:Null<JsonValue>):String {
      var result = value == null ? null : value.asText();
      return result != null ? result : fail();
    }
    function number(value:Null<JsonValue>):Float {
      var result = value == null ? null : value.asNumber();
      return result != null ? result : fail();
    }
    function integer(value:Null<JsonValue>):Int {
      if (value == null) return fail();
      return switch value {
        case Integer(v) if (v >= -2147483648 && v <= 2147483647): v.toInt();
        case Number(v) if (v >= -2147483648.0 && v <= 2147483647.0 && Math.floor(v) == v): v.toInt();
        case _: fail();
      };
    }
    function list(value:Null<JsonValue>):Array<JsonValue> {
      var result = value == null ? null : value.asList();
      return result != null ? result : fail();
    }
    var decoded = object(decodedValue);
    var tools:Array<SceneArtifactTool> = [for (toolValue in list(decoded.field("tools"))) {
      var tool = object(toolValue);
      {
        number:integer(tool.field("number")),
          length:number(tool.field("length")),
          profile:[for (row in list(tool.field("profile")))[for (value in list(row)) number(value)]]
      };
    }];
    var machining:SceneArtifactMachining = {
      axes: [for (axis in list(decoded.field("axes"))) text(axis)],
      spindle: text(decoded.field("spindle")),
      channelScope: text(decoded.field("channelScope")),
      workOffset: [for (value in list(decoded.field("workOffset"))) number(value)],
      tools: tools,
      stocks: [for (stock in list(decoded.field("stocks"))) text(stock)]
    };
    var programVal = decoded.field("program");
    if (programVal != null && programVal != JsonValue.Null) machining.program = text(programVal);
    var programFileVal = decoded.field("programFile");
    if (programFileVal != null && programFileVal != JsonValue.Null) machining.programFile = text(programFileVal);
    var programShaVal = decoded.field("programSha256");
    if (programShaVal != null && programShaVal != JsonValue.Null) machining.programSha256 = text(programShaVal);
    var spacing = decoded.field("stockSpacing");
    if (spacing != null && spacing != JsonValue.Null) machining.stockSpacing = number(spacing);
    var workOffsets = decoded.field("workOffsets");
    if (workOffsets != null
      && workOffsets != JsonValue.Null) machining.workOffsets = [for (entryValue in list(workOffsets)) {
        var entry = object(entryValue);
        {
          number:integer(entry.field("number")),
            offset:[for (value in list(entry.field("offset"))) number(value)]
        };
      }];
    var targets = decoded.field("targets");
    if (targets != null && targets != JsonValue.Null) machining.targets = [for (entryValue in list(targets)) {
      var entry = object(entryValue);
      {
        id:text(entry.field("id")),
          part:text(entry.field("part")),
          stock:text(entry.field("stock")),
          position:[for (value in list(entry.field("position"))) number(value)],
          angle:number(entry.field("angle"))
      };
    }];
    var setupJoints = decoded.field("setupJoints");
    if (setupJoints != null
      && setupJoints != JsonValue.Null) machining.setupJoints = [for (conditionValue in list(setupJoints)) {
        var condition = object(conditionValue);
        {
          joint:text(condition.field("joint")),
            position:number(condition.field("position")),
            tolerance:number(condition.field("tolerance"))
        };
      }];
    var kinematicPreview = decoded.field("kinematicPreview");
    if (kinematicPreview != null && kinematicPreview != JsonValue.Null) {
      var flag = kinematicPreview.asBool();
      machining.kinematicPreview = flag != null ? flag : fail();
    }
    var missionValue = decoded.field("mission");
    if (missionValue != null && missionValue != JsonValue.Null) {
      var mission = object(missionValue);
      machining.mission = {id: text(mission.field("id")), label: text(mission.field("label"))};
    }
    var sacrificial = decoded.field("sacrificial");
    if (sacrificial != null && sacrificial != JsonValue.Null) machining.sacrificial = [
      for (id in list(sacrificial)) text(id)
    ];
    var toolPart = decoded.field("toolPart");
    if (toolPart != null && toolPart != JsonValue.Null) machining.toolPart = text(toolPart);
    var rotaryAxis = decoded.field("rotaryAxis");
    if (rotaryAxis != null && rotaryAxis != JsonValue.Null) machining.rotaryAxis = text(rotaryAxis);
    var loadedTool = decoded.field("loadedTool");
    if (loadedTool != null && loadedTool != JsonValue.Null) machining.loadedTool = integer(loadedTool);
    var target = decoded.field("target");
    if (target != null && target != JsonValue.Null) machining.target = text(target);
    var loop = decoded.field("loop");
    if (loop != null && loop != JsonValue.Null) {
      var flag = loop.asBool();
      machining.loop = flag != null ? flag : fail();
    }
    var controllerValue = decoded.field("controller");
    if (controllerValue != null && controllerValue != JsonValue.Null) {
      var controller = object(controllerValue);
      for (entry in controller) if (entry.name
        != "stepTickHz") throw 'Machining controller has an unknown field "${entry.name}"';
      machining.controller = {stepTickHz: integer(controller.field("stepTickHz"))};
    }
    var offsets = decoded.field("powerUpOffsets");
    if (offsets != null && offsets != JsonValue.Null) machining.powerUpOffsets = decodePowerUpOffsets(offsets);
    var sides = decoded.field("powerUpSideOffsets");
    if (sides != null && sides != JsonValue.Null) machining.powerUpSideOffsets = decodePowerUpSideOffsets(sides);
    var controllerId = decoded.field("controllerId");
    if (controllerId != null && controllerId != JsonValue.Null) machining.controllerId = text(controllerId);
    var loadPosition = decoded.field("loadPosition");
    if (loadPosition != null && loadPosition != JsonValue.Null) machining.loadPosition = [
      for (value in list(loadPosition)) number(value)
    ];
    return machining;
  }

  static function validatePart(part:SceneArtifactPart, requireEdgeIds:Bool = false):Void {
    if (part.name == null || part.name.trim().length == 0
      || part.vertexCount <= 0 || part.vertexCount > MAX_VERTICES || part.indexCount <= 0 || part.indexCount % 3 != 0
      || part.indexCount / 3 > MAX_TRIANGLES || part.faceRanges == null || part.faceRanges.length > MAX_FACE_RANGES
      || part.vertices == null || part.vertices.length != part.vertexCount * 24
      || part.normals == null || part.normals.length != part.vertexCount * 24 || part.indices == null
      || part.indices.length != part.indexCount * 4) throw 'Scene artifact part "${part.id}" has invalid mesh streams';
    var edgeSegments = part.edgeSegments;
    if (edgeSegments != null) {
      if (edgeSegments.length % 48 != 0
        || edgeSegments.length > MAX_BYTES) throw 'Scene artifact part "${part.id}" has invalid edge segments';
      for (offset in 0...(edgeSegments.length / 8).toInt()) if (!finite(edgeSegments.getDouble(offset
        * 8))) throw 'Scene artifact part "${part.id}" has a non-finite edge endpoint';
    }
    if ((requireEdgeIds && edgeSegments != null && edgeSegments.length > 0 && part.edgeIds == null)
      || (part.edgeIds != null && (edgeSegments == null || part.edgeIds.length != (edgeSegments.length
      / 48).toInt() * 4))) throw 'Scene artifact part "${part.id}" has inconsistent edge identities';
    for (color in [part.red, part.green, part.blue]) if (!finite(color)
      || color < 0.0 || color > 1.0) throw 'Scene artifact part "${part.id}" has an invalid color';
    var appearance = part.appearance;
    var materialId = part.materialId, materialDensity = part.materialDensity, materialSpec = part.materialSpec;
    if (materialId != null && MaterialLibrary.get(materialId) == null && (materialDensity == null
      || materialSpec == null)) throw 'Scene artifact part "${part.id}" needs resolved custom material properties';
    if (materialId != null
      && (materialId.trim().length == 0 || Bytes.ofString(materialId).length
      > 4096)) throw 'Scene artifact part "${part.id}" has an invalid material ID';
    if (materialDensity != null && (!finite(materialDensity)
      || materialDensity <= 0)) throw 'Scene artifact part "${part.id}" has an invalid density';
    if (materialSpec != null
      && (materialSpec.trim().length == 0 || Bytes.ofString(materialSpec).length
      > 4096)) throw 'Scene artifact part "${part.id}" has an invalid material specification';
    var volume = part.volume, physicalMassKg = part.physicalMassKg;
    if (volume != null && (!finite(volume) || volume <= 0) || part.centerOfMass != null
      && part.centerOfMass.length != 3 || part.inertia != null && part.inertia.length != 9 || physicalMassKg
      != null && (!finite(physicalMassKg) || physicalMassKg < 0) || part.physicalInertiaKgM2 != null
      && part.physicalInertiaKgM2.length != 9) throw 'Scene artifact part "${part.id}" has invalid mass properties';
    if (part.centerOfMass != null) for (coordinate in part.centerOfMass) if (!finite(coordinate))
      throw 'Scene artifact part "${part.id}" has invalid centre of mass';
    if (part.inertia != null) for (component in part.inertia) if (!finite(component))
      throw 'Scene artifact part "${part.id}" has invalid inertia';
    if (part.physicalInertiaKgM2 != null) for (component in part.physicalInertiaKgM2) if (!finite(component))
      throw 'Scene artifact part "${part.id}" has invalid physical inertia';
    if (appearance != null && (appearance.finish == null || appearance.finish.trim().length == 0
      || Bytes.ofString(appearance.finish).length > 4096 || !finite(appearance.metallic)
      || appearance.metallic < 0 || appearance.metallic > 1 || !finite(appearance.roughness) || appearance.roughness < 0
      || appearance.roughness > 1)) throw 'Scene artifact part "${part.id}" has an invalid appearance';
    if (part.threads != null) {
      if (part.threads.length > MAX_FACE_RANGES) throw 'Part ${part.id} has too many threads';
      for (thread in part.threads) {
        ThreadRenderDataValues.validate(thread);
        var found = false;
        for (range in part.faceRanges) if (range.faceIndex == thread.faceIndex) found = true;
        if (!found) throw 'Thread ${part.id}/${thread.faceName} has no tessellated face range';
      }
    }

    if (part.details != null) {
      if (part.details.length > MAX_FACE_RANGES) throw 'Part ${part.id} has too many surface details';
      for (detail in part.details) {
        SurfaceDetailRenderDataValues.validate(detail);
        var found = false;
        for (range in part.faceRanges) if (range.faceIndex == detail.faceIndex) found = true;
        if (!found) throw 'Surface detail ${part.id}/${detail.faceName} has no tessellated face range';
      }
    }

    for (range in part.faceRanges) if (range.faceIndex < 0 || range.firstIndex < 0 || range.indexCount < 0
      || range.firstIndex % 3 != 0 || range.indexCount % 3 != 0 || range.firstIndex + range.indexCount
      > part.indexCount) throw 'Scene artifact part "${part.id}" has an invalid face range';
    for (vertex in 0...part.vertexCount) for (axis in 0...3) {
      var offset = vertex * 24 + axis * 8;
      if (!finite(part.vertices.getDouble(offset)) || !finite(part.normals.getDouble(offset)))
        throw 'Scene artifact part "${part.id}" has a non-finite vertex or normal';
    }
    for (index in 0...part.indexCount) {
      var vertex = part.indices.getInt32(index * 4);
      if (vertex < 0 || vertex >= part.vertexCount) throw 'Scene artifact part "${part.id}" has an out-of-range index';
    }
  }

  static inline function finite(value:Float):Bool return value == value && value - value == 0.0;

  static function putInt(bytes:Bytes, offset:Int, value:Int):Int {
    bytes.set(offset, value);
    bytes.set(offset + 1, value >>> 8);
    bytes.set(offset + 2, value >>> 16);
    bytes.set(offset + 3, value >>> 24);
    return offset + 4;
  }
}

private class SceneArtifactReader {
  final source:Bytes;
  var offset:Int = 0;
  final borrowStreams:Bool;
  public function new(source:Bytes, borrowStreams:Bool = false) {
    this.source = source;
    this.borrowStreams = borrowStreams;
  }

  public function read():SceneArtifactData {
    for (expected in [77, 84, 82, 71]) if (readByte() != expected) throw "Scene artifact has an invalid signature";
    var version = readInt();
    if (version != SceneArtifact.VERSION)
      throw 'schema v$version is unsupported; expected v${SceneArtifact.VERSION}; rebuild the scene artifact from its project source';
    var metresPerUnit = readDouble();
    var lengthUnit = readText();
    var count = readInt();
    if (!Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0.0 || count <= 0 || count > 1000) throw "Scene artifact has invalid units or part count";
    var ids = new Map<String, Bool>(), parts:Array<SceneArtifactPart> = [];
    for (_ in 0...count) {
      var id = readText(), name = readText();
      if (ids.exists(id)) throw 'Scene artifact has duplicate part ID "$id"';
      ids.set(id, true);
      var red = readFloat(), green = readFloat(), blue = readFloat();
      var appearance:Appearance = {finish: readText(), metallic: readFloat(), roughness: readFloat()};
      var materialId = readText();
      var density = readDouble();
      var materialSpec = readText();
      var volume = readDouble();
      var center = [for (_ in 0...3) readDouble()];
      var inertia = [for (_ in 0...9) readDouble()];
      var physicalMassKg = readDouble();
      var physicalMassDeclared = readByte();
      if (physicalMassDeclared != 0
        && physicalMassDeclared != 1) throw 'Scene artifact part "$id" has invalid physical mass provenance';
      var physicalInertiaKgM2 = [for (_ in 0...9) readDouble()];
      var closed = readByte();
      if (closed != 0 && closed != 1) throw "Invalid closed mesh declaration";
      var vertexCount = readInt(), indexCount = readInt(), rangeCount = readInt();
      var edgeByteCount = readInt();
      if (vertexCount <= 0 || vertexCount > 2000000 || indexCount <= 0 || indexCount % 3 != 0
        || indexCount / 3 > 4000000 || rangeCount < 0 || rangeCount > 100000 || edgeByteCount < 0 || edgeByteCount % 48
        != 0 || edgeByteCount > SceneArtifact.MAX_BYTES) throw 'Scene artifact part "$id" has invalid mesh counts';
      var vertices = readStream(vertexCount * 24),
        normals = readStream(vertexCount * 24),
        indices = readStream(indexCount * 4),
        edgeSegments = readStream(edgeByteCount);
      var edgeIds = readStream((edgeByteCount / 48).toInt() * 4);
      var faceRanges:Array<SceneArtifactFaceRange> = [];
      for (_ in 0...rangeCount) faceRanges.push({faceIndex: readInt(), firstIndex: readInt(), indexCount: readInt()});
      var faceDescriptors = readOpaqueText(16000000, 'part "$id" face descriptors');
      var threadText = readOpaqueText(16000000, 'part "$id" threads');
      var threads:Array<ThreadRenderData> = threadText.length == 0
        ? [] : switch JsonWire.decode<Array<ThreadRenderData>>(SceneWireJson.preserveNumbers(threadText)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        }
      var detailText = readOpaqueText(16000000, 'part "$id" surface details');
      var details:Array<SurfaceDetailRenderData> = detailText.length == 0
        ? [] : switch JsonWire.decode<Array<SurfaceDetailRenderData>>(SceneWireJson.preserveNumbers(detailText)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        }
      var part:SceneArtifactPart = {
        closed: closed == 1,
        threads: threads,
        details: details,
        id: id,
        name: name,
        red: red,
        green: green,
        blue: blue,
        appearance: appearance,
        materialId: materialId,
        materialDensity: density,
        materialSpec: materialSpec,
        volume: volume,
        centerOfMass: center,
        inertia: inertia,
        physicalMassKg: physicalMassKg,
        physicalMassDeclared: physicalMassDeclared == 1,
        physicalInertiaKgM2: physicalInertiaKgM2,
        vertexCount: vertexCount,
        indexCount: indexCount,
        vertices: vertices,
        normals: normals,
        indices: indices,
        edgeSegments: edgeSegments,
        edgeIds: edgeIds,
        faceRanges: faceRanges
      };
      if (faceDescriptors.length > 0) part.faceDescriptors = faceDescriptors;
      @:privateAccess SceneArtifact.validatePart(part, true);
      parts.push(part);
    }
    var assemblyDefinition:Null<AssemblyDefinition> = null, assemblyState:Null<AssemblyStateRecord> = null;
    var definitionLength = readInt();
    if (definitionLength < 0
      || definitionLength > SceneArtifact.MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly definition is too large";
    if (definitionLength > 0) assemblyDefinition = AssemblyDefinitionCodec.decode(readString(definitionLength));
    var stateLength = readInt();
    if (stateLength < 0
      || stateLength > SceneArtifact.MAX_ASSEMBLY_BYTES) throw "Scene artifact assembly state is too large";
    if (stateLength > 0) {
      if (assemblyDefinition == null) throw "Scene artifact assembly state has no definition";
      assemblyState = AssemblyDefinitionCodec.decodeState(assemblyDefinition, readString(stateLength));
    }
    var presentation:Null<AssemblyPresentation> = null;
    var presentationLength = readInt();
    if (presentationLength < 0 || presentationLength > 2000000) throw "Scene artifact presentation is too large";
    if (presentationLength > 0) {
      if (assemblyDefinition == null) throw "Scene artifact presentation has no definition";
      presentation = PresentationCodec.decode(assemblyDefinition, readString(presentationLength));
    }
    var recipeDocument:Null<String> = null;
    var documentLength = readInt();
    if (documentLength < 0 || documentLength > 2000000) throw "Scene artifact recipe document is too large";
    if (documentLength > 0) recipeDocument = readString(documentLength);
    var recipeDiagnostics:Null<Array<String>> = null;
    var diagnosticsLength = readInt();
    if (diagnosticsLength < 0 || diagnosticsLength > 2000000) throw "Scene artifact recipe diagnostics are too large";
    if (diagnosticsLength > 0) {
      var decoded = (@:privateAccess SceneArtifact.parseJson(readString(diagnosticsLength))).asList();
      if (decoded == null) throw "Scene artifact recipe diagnostics are invalid";
      recipeDiagnostics = [for (entry in decoded) {
        var text = entry.asText();
        if (text == null) throw "Scene artifact recipe diagnostics are invalid";
        text;
      }];
    }
    var machining:Null<SceneArtifactMachining> = null;
    var machiningLength = readInt();
    if (machiningLength < 0 || machiningLength > 8000000) throw "Scene artifact machining job is too large";
    if (machiningLength > 0) {
      machining = @:privateAccess SceneArtifact.decodeMachining(SceneArtifact.parseJson(readString(machiningLength)));
    }
    var mobileBase:Null<SceneArtifactMobileBase> = null;
    var mobileLength = readInt();
    if (mobileLength < 0 || mobileLength > 100000) throw "Scene artifact mobile base is too large";
    if (mobileLength > 0) mobileBase =
      @:privateAccess SceneArtifact.decodeMobileBase(SceneArtifact.parseJson(readString(mobileLength)));
    var missions:Null<Array<SceneArtifactMission>> = null;
    var missionLength = readInt();
    if (missionLength < 0 || missionLength > 1000000) throw "Scene artifact mission is too large";
    if (missionLength > 0) {
      var programs = (@:privateAccess SceneArtifact.parseJson(SceneWireJson.preserveNumbers(readString(missionLength))))
        .asList();
      if (programs == null) throw "Scene artifact missions are invalid";
      missions = [for (program in programs) @:privateAccess SceneArtifact.decodeMission(program)];
    }
    var robotTools:Null<Array<SceneArtifactRobotTool>> = null;
    var toolsLength = readInt();
    if (toolsLength < 0 || toolsLength > 100000) throw "Scene artifact robot tools are too large";
    if (toolsLength > 0) robotTools =
      @:privateAccess SceneArtifact.decodeRobotTools(SceneArtifact.parseJson(readString(toolsLength)));
    var robotSensors:Null<Array<SceneArtifactRobotSensor>> = null;
    var sensorsLength = readInt();
    if (sensorsLength < 0 || sensorsLength > 100000) throw "Scene artifact robot sensors are too large";
    if (sensorsLength > 0) robotSensors =
      @:privateAccess SceneArtifact.decodeRobotSensors(SceneArtifact.parseJson(readString(sensorsLength)));
    var machineMotion:Null<SceneArtifactMachineMotion> = null;
    var machineLength = readInt();
    if (machineLength < 0 || machineLength > 1000000) throw "Scene artifact machine motion is too large";
    if (machineLength > 0) {
      var decodedMotion:SceneArtifactMachineMotion =
        switch JsonWire.decode<SceneArtifactMachineMotion>(readBytes(machineLength).getString(0,
        machineLength)) {
          case Ok(value): value;
          case Err(error): throw new WireFailure(error);
        };
      machineMotion = decodedMotion;
    }
    var controllers:Null<Array<SceneArtifactCellController>> = null;
    var controllerLength = readInt();
    if (controllerLength < 0 || controllerLength > 100000) throw "Scene artifact controllers are too large";
    if (controllerLength > 0) controllers =
      @:privateAccess SceneArtifact.decodeControllers(SceneArtifact.parseJson(readString(controllerLength)));
    var signals:Null<Array<SceneArtifactCellSignal>> = null;
    var signalLength = readInt();
    if (signalLength < 0 || signalLength > 100000) throw "Scene artifact signals are too large";
    if (signalLength > 0) signals =
      @:privateAccess SceneArtifact.decodeSignals(SceneArtifact.parseJson(readString(signalLength)));
    var project:Null<SceneArtifactProject> = null;
    var projectLength = readInt();
    if (projectLength < 0 || projectLength > 2000000) throw "Scene artifact project settings are too large";
    if (projectLength > 0) project =
      @:privateAccess SceneArtifact.decodeProjectJson(SceneArtifact.parseJson(readString(projectLength)));
    var sheets:Null<Array<SceneArtifactSheet>> = null;
    var sheetLength = readInt();
    if (sheetLength < 0 || sheetLength > 2000000) throw "Scene artifact sheet stock is too large";
    if (sheetLength > 0) sheets = switch JsonWire.decode<Array<SceneArtifactSheet>>(readString(sheetLength)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var printing:Null<SceneArtifactPrinting> = null;
    var printingLength = readInt();
    if (printingLength < 0 || printingLength > 40000000) throw "Scene artifact print job is too large";
    if (printingLength > 0) printing =
      @:privateAccess SceneArtifact.decodePrinting(SceneArtifact.parseJson(readString(printingLength)));
    var wireCutting:Null<SceneWireCutting> = null;
    var wireCuttingLength = readInt();
    if (wireCuttingLength < 0 || wireCuttingLength > 8000000) throw "Scene artifact wire-cutting job is too large";
    if (wireCuttingLength > 0) wireCutting = SceneWireCuttingCodec.decode(readString(wireCuttingLength));
    if (offset != source.length) throw "Scene artifact contains trailing data";
    var result:SceneArtifactData = {
      metresPerUnit: metresPerUnit,
      lengthUnit: lengthUnit,
      parts: parts,
      assemblyDefinition: assemblyDefinition,
      assemblyState: assemblyState,
      presentation: presentation,
      recipeDocument: recipeDocument,
      recipeDiagnostics: recipeDiagnostics,
      machining: machining,
      mobileBase: mobileBase,
      missions: missions,
      robotTools: robotTools,
      robotSensors: robotSensors,
      machineMotion: machineMotion,
      controllers: controllers,
      signals: signals,
      project: project,
      sheets: sheets,
      printing: printing,
      wireCutting: wireCutting
    };
    @:privateAccess SceneArtifact.validateHeader(result);
    return result;
  }

  /** A length-prefixed text that may be empty, up to `limit` bytes. */
  function readOpaqueText(limit:Int, what:String):String {
    var length = readInt();
    if (length < 0 || length > limit) throw 'Scene artifact $what are too large';
    return length == 0 ? "" : readString(length);
  }

  function readText():String {
    var length = readInt();
    if (length <= 0 || length > 4096) throw "Scene artifact has an invalid part ID or name";
    var value = readString(length);
    if (value.trim().length == 0) throw "Scene artifact has an empty part ID or name";
    return value;
  }

  function readByte():Int {
    if (offset >= source.length) throw "Scene artifact ended unexpectedly";
    return source.get(offset++);
  }
  inline function require(length:Int):Void {
    if (length < 0 || length > source.length - offset) throw "Scene artifact has an invalid buffer length";
  }
  function readInt():Int {
    require(4);
    var value = source.getInt32(offset);
    offset += 4;
    return value;
  }
  function readDouble():Float {
    require(8);
    var value = source.getDouble(offset);
    offset += 8;
    return value;
  }
  function readFloat():Float {
    require(4);
    var value = source.getFloat(offset);
    offset += 4;
    return value;
  }
  function readString(length:Int):String {
    require(length);
    var value = source.getString(offset, length);
    offset += length;
    return value;
  }
  function readStream(length:Int):Bytes {
    if (!borrowStreams) return readBytes(length);
    require(length);
    var value = Bytes.view(source, offset, length);
    offset += length;
    return value;
  }
  function readBytes(length:Int):Bytes {
    if (length < 0 || length > source.length - offset) throw "Scene artifact has an invalid buffer length";
    var result = Bytes.alloc(length);
    result.blit(0, source, offset, length);
    offset += length;
    return result;
  }
}
