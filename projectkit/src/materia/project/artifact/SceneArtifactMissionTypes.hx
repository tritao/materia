package materia.project.artifact;

import materia.project.SceneArtifact.SceneArtifactScrewEngagementMode;
import materia.project.SceneArtifactBend;
import materia.project.SceneArtifactBend.SceneArtifactRegrip;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactFloorPose;
import materia.project.SceneBlowFeed;
import materia.project.SceneContactRegistration;
import materia.project.SceneScrewFeeder;
import materia.project.SceneScrewInvocation;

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
