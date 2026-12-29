package materia.project.artifact;

import materia.project.SceneArtifactExtension;
import materia.project.SceneContactRegistration;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactFloorPose;

@:wire typedef SceneArtifactPowerUpOffset = {
  @:id(1) var joint:String;
  @:id(2) var offset:Float;
}

/** Startup racking in axis SI units, identified by the physical side home switch. */
@:wire typedef SceneArtifactPowerUpSideOffset = {
  @:id(1) var homeSwitch:String;
  @:id(2) var offset:Float;
}

@:wire typedef SceneArtifactMission = {
  /** Physical changer identity, dock and feedback contract for missions that swap tools. */
  @:id(4) @:optional var toolChanger:SceneArtifactToolChanger;
  @:id(6) var steps:Array<SceneArtifactMissionStep>;
  @:id(7) @:optional var loop:Bool;
  @:id(8) @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:id(9) @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:id(10) @:optional var controllerId:String;
  /** Nominal execution seconds predicted before running the mission. */
  @:id(11) @:optional var expectedDurationSeconds:Float;
  /** Process data for this program owned by a vertical package, such as screw supplies. */
  @:id(12) @:optional var extensions:Array<SceneArtifactExtension>;
}

/** One interchangeable physical end effector and its CAD docking interface. */
@:wire typedef SceneArtifactToolChangerTool = {
  @:id(1) var id:String;
  /** Channel of the corresponding robotTools capability record. */
  @:id(2) var channel:String;
  /** Root CAD occurrence of the removable articulated tool subtree; it is fixed to a dock or changer at runtime. */
  @:id(3) var occurrence:String;
  /** Tool-side connector mated to the changer master or the matching dock connector. */
  @:id(4) var connector:String;
  @:id(5) var dock:SceneArtifactPlace;
  /** Positive measured identity code; zero is reserved for an empty changer. */
  @:id(6) var identityCode:Int;
}

/** Commissioned changer I/O and the CAD interfaces of every interchangeable tool. */
@:wire typedef SceneArtifactToolChanger = {
  /** Changer master connector on the robot. */
  @:id(1) var master:SceneArtifactPlace;
  /** Digital command: true requests the engaged lock. */
  @:id(2) var lockOutput:String;
  /** Digital feedback: true confirms the engaged lock. */
  @:id(3) var lockedInput:String;
  /** Measured tool identity bits, least-significant bit first; all-zero means empty. */
  @:id(4) var identityInputs:Array<String>;
  @:id(5) var initialToolId:String;
  /** Maximum age of lock and identity feedback, in seconds. */
  @:id(6) var maximumObservationAgeSeconds:Float;
  @:id(7) var tools:Array<SceneArtifactToolChangerTool>;
}

/** Generic geometric labels, with optional physical arm turn counts. */
@:wire typedef SceneArtifactArmConfiguration = {
  @:id(1) var shoulder:String;
  @:id(2) var elbow:String;
  @:id(3) var wrist:String;
  @:id(4) @:optional var turns:Array<Int>;
}

/** One digital output command owned by a cell controller. */
@:wire typedef SceneArtifactMissionSignal = {
  @:id(1) var name:String;
  @:id(2) var value:Bool;
}

/** A controller input condition with a simulation-time deadline. */
@:wire typedef SceneArtifactMissionWait = {
  @:id(1) var name:String;
  @:id(2) var value:Bool;
  @:id(3) var timeout:Float;
  /** Earlier output step to repeat after an operator removes the cause and resets the fault. */
  @:id(4) @:optional var retryStep:Int;
  /** The operator alarm code this wait raises when it times out; absent, a generic wait timeout. */
  @:id(5) @:optional var alarm:Int;
}

/** A waypoint is exactly one of a joint target or a robot-root-frame Cartesian pose. */
@:wire typedef SceneArtifactMissionWaypoint = {
  @:id(1) @:optional var joints:Array<SceneArtifactJointTarget>;
  @:id(2) @:optional var pose:SceneArtifactTorchPose;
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
 * - `weld`: weld a seam with the robot's torch; the seam rides in `extensions`.
 * - `screw`: pick and drive the named CAD fastening with the robot's screwdriver.
 * - `findWork`: measure the named work frame from contact probes on saved nominal CAD faces.
 * - `changeTool`: dock the current tool and select the named physical tool after measured lock feedback.
 * - `stow`: return the welding arm to its CAD ready posture using its measured joints and live cell clearance.
 */
@:wire typedef SceneArtifactMissionStep = {
  @:id(1) var kind:String;
  /** Hard pin for all arm motion in this step, including entry and return. */
  @:id(2) @:optional var configuration:SceneArtifactArmConfiguration;
  @:id(3) @:optional var pose:SceneArtifactFloorPose;
  @:id(4) @:optional var at:SceneArtifactPlace;
  /** Requested part heading in world radians; omission leaves tool spin free. */
  @:id(5) @:optional var yaw:Float;
  /**
   * Requested handling-tool roll in radians, independent of part heading.
   * Parallel jaws roll about the live grasp approach axis; other handling tools roll about world +Z.
   */
  @:id(6) @:optional var toolYaw:Float;
  /** The grasp an offline study certified this pick with; the player refuses a grasp of its own that differs. */
  @:id(7) @:optional var grasp:SceneArtifactGrasp;
  @:id(10) @:optional var joints:Array<SceneArtifactJointTarget>;
  @:id(11) @:optional var contactWork:SceneContactRegistration.SceneContactWork;
  @:id(12) @:optional var signal:SceneArtifactMissionSignal;
  @:id(13) @:optional var waitFor:SceneArtifactMissionWait;
  @:id(14) @:optional var poses:Array<SceneArtifactMissionWaypoint>;
  /** Simulation-time deadline for an asynchronous handling or motion step. */
  @:id(15) @:optional var timeoutSeconds:Float;
  /** Cartesian pickup/place approach height in metres. */
  @:id(16) @:optional var approachDistance:Float;
  /** Logical tool channel used when a robot has more than one handling tool. */
  @:id(17) @:optional var tool:String;
  /** Physical changer identity selected by a `changeTool` step. */
  @:id(18) @:optional var targetToolId:String;
  /** The camera view of a `look` step, or the camera a `solveCamera` step calibrates. */
  @:id(19) @:optional var look:SceneArtifactLook;
  /** Tool rotation in the robot-root frame, as an explicit xyzw quaternion. */
  @:id(20) @:optional var toolRotation:Array<Float>;
  /** Pickup/place approach in the robot-root frame, as a unit vector. */
  @:id(21) @:optional var approachAxis:Array<Float>;
  /** Process data for this step owned by a vertical package, such as a bend or a regrip. */
  @:id(22) @:optional var extensions:Array<SceneArtifactExtension>;
}

/**
 * A camera view of a marker target. `camera` is a robot camera's id (its streams are `camera/color` and
 * `camera/depth`); the target is the markers printed on the occurrences `markers`, all fixed to the occurrence
 * `target`, in whose frame it registers. A `calibrate` view adds one hand-eye observation of the target; a `measure`
 * view registers the target through the solved camera extrinsic and measures each of `sites`. A `solveCamera` step
 * names the camera and the target its calibration views saw, and no markers or sites.
 */
@:wire typedef SceneArtifactLook = {
  @:id(1) var camera:String;
  @:id(2) var target:String;
  @:id(3) var purpose:String;
  @:id(4) @:optional var markers:Array<String>;
  @:id(5) @:optional var sites:Array<SceneArtifactLookSite>;
}

/**
 * A place of a viewed target a `measure` view checks: the free part `part` is expected to sit at `at`, or, with no
 * part, the place must be empty. `regionMm` sizes the volume searched (x, y and z, in the place's frame), standing
 * on the place and centred over it. Once the target is registered, the place itself follows the registration.
 */
@:wire typedef SceneArtifactLookSite = {
  @:id(1) var at:SceneArtifactPlace;
  @:id(2) var regionMm:Array<Float>;
  @:id(3) @:optional var part:String;
}

/**
 * A gripper's grasp of a part, in the part's frame: the tool contact in metres and the tool's rotation relative
 * to the part (jaw axis +X, fingers along +Z), before any tool yaw.
 */
typedef SceneArtifactGrasp = materia.assembly.AssemblyRecord.AssemblyFrame;

/** Absolute mechanical joint position, in radians or metres. */
@:wire typedef SceneArtifactJointTarget = {
  @:id(1) var joint:String;
  @:id(2) var position:Float;
}

/** A pose in the assembly frame: position in metres and an xyzw rotation. */
@:wire typedef SceneArtifactTorchPose = {
  @:id(1) var position:Array<Float>;
  @:id(2) var rotation:Array<Float>;
}

/** A connector of an occurrence in the assembly. */
@:wire typedef SceneArtifactPlace = {
  @:id(1) var occurrence:String;
  @:id(2) var connector:String;
}

/** A pose on the floor: x and y in metres and the heading `yaw` in radians about +Z. */
