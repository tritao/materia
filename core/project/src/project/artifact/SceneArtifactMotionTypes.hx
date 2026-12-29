package materia.project.artifact;

import materia.project.SceneArtifactExtension;
import materia.project.SceneContactSurface;
import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPlace;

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
  /** Process installed on this press, owned by a vertical package. */
  @:id(13) @:optional var extensions:Array<SceneArtifactExtension>;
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
