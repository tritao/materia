package materia.project.artifact;

import materia.project.SceneArtifact.SceneArtifactScrewEngagementMode;
import materia.project.SceneArtifactBend;
import materia.project.SceneArtifactBend.SceneArtifactRegrip;
import materia.project.artifact.SceneArtifactToolTypes.SceneArtifactFloorPose;
import materia.project.SceneBlowFeed;
import materia.project.SceneContactRegistration;
import materia.project.SceneScrewFeeder;
import materia.project.SceneScrewInvocation;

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
  /** Optional replenishing screw supplies, each declared once for its pickup nest. */
  @:id(1) @:optional var screwFeeders:Array<materia.project.SceneScrewFeeder>;
  @:id(2) @:optional var blowFeeds:Array<materia.project.SceneBlowFeed>;
  /** Optional simulated screw/thread reaction; absence keeps the qualified process model. */
  @:id(3) @:optional var screwEngagement:SceneArtifactScrewEngagement;
  /** Physical changer identity, dock and feedback contract for missions that swap tools. */
  @:id(4) @:optional var toolChanger:SceneArtifactToolChanger;
  /** Explicit commissioned force/spiral profile shared by the mission's CAD fastenings. */
  @:id(5) @:optional var screwEntrySearch:SceneArtifactScrewEntrySearch;
  @:id(6) var steps:Array<SceneArtifactMissionStep>;
  @:id(7) @:optional var loop:Bool;
  @:id(8) @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:id(9) @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:id(10) @:optional var controllerId:String;
  /** Nominal execution seconds predicted before running the mission. */
  @:id(11) @:optional var expectedDurationSeconds:Float;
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


/** Mission-level thread-reaction selection, independent of hole-search sensing. */
@:wire typedef SceneArtifactScrewEngagement = {
  @:id(1) var mode:SceneArtifactScrewEngagementMode;
  /** Required axial constraint-force cap for the physical simulation mode. */
  @:id(2) @:optional var maximumAxialForceN:Float;
  /** Required axial stiffness of the engaged thread for the physical simulation mode, in N/m. */
  @:id(3) @:optional var threadStiffnessNPerM:Float;
}

/**
 * Commissioning of a force-guided screw entry (`ScrewEntryController`). Axes are the fastening's: u and v span the
 * hole plane and n advances into the hole; `virtualMass` and `damping` give u, v, n and the rotations about them.
 * Lengths are metres, speeds m/s, forces N.
 */
@:wire typedef SceneArtifactScrewEntrySearch = {
  @:id(1) var sensor:String;
  @:id(2) var maximumAgeSeconds:Float;
  /** Axial force regulated while the screw touches a surface. */
  @:id(3) var contactForceN:Float;
  /** Compression that, held for `confirmationSamples`, confirms contact. */
  @:id(4) var contactThresholdN:Float;
  @:id(5) var confirmationSamples:Int;
  @:id(6) var virtualMass:Array<Float>;
  @:id(7) var damping:Array<Float>;
  @:id(8) var maximumLinearSpeed:Float;
  @:id(9) var maximumAngularSpeed:Float;
  @:id(10) var maximumStepSeconds:Float;
  /** Free-space descent speed before and between contacts. */
  @:id(11) var approachSpeed:Float;
  /** Hard stops; the regulation never uses them. */
  @:id(12) var maximumForceN:Float;
  @:id(13) var maximumTorqueNm:Float;
  /** Maximum TCP displacement from the approach pose. */
  @:id(14) var maximumTravelMeters:Float;
  @:id(15) var maximumTravelRadians:Float;
  @:id(16) var maximumRunSeconds:Float;
  @:id(17) var regionHalfUMeters:Float;
  @:id(18) var regionHalfVMeters:Float;
  @:id(19) var spiralRadiusMeters:Float;
  /** Radial spacing of spiral turns, below the hole's capture diameter. */
  @:id(20) var spiralPitchMeters:Float;
  @:id(21) var spiralSpeed:Float;
  @:id(22) var spiralTrackingGainPerSecond:Float;
  /** Lag beyond the commanded compliance inside which the spiral advances. */
  @:id(23) var spiralTrackingToleranceMeters:Float;
  /** Depth past a touched surface, or past the CAD entry plane, that shows the screw is in a hole. */
  @:id(24) var entryAdvanceMeters:Float;
  /** Time the spiral may make no progress before the search fails. */
  @:id(25) var stallSeconds:Float;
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
 * - `weld`: weld the seam `weld` describes with the robot's torch.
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
  @:id(8) @:optional var weld:SceneArtifactWeld;
  @:id(9) @:optional var screw:SceneScrewInvocation.ScrewInvocation;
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
  @:id(22) @:optional var bend:SceneArtifactBend;
  @:id(23) @:optional var regrip:SceneArtifactRegrip;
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
@:wire typedef SceneArtifactWeld = {
  @:id(1) @:optional var frame:String;
  /** Select the CAD-mounted laser profiler for measured alignment and live tracking. */
  @:id(2) @:optional var trackingSensor:String;
  @:id(3) var metal:String;
  @:id(4) var path:Array<SceneArtifactWeldSegment>;
  @:id(5) var legSize:Float;
  @:id(6) var passes:Array<SceneArtifactWeldPass>;
}

/** Ordered passes over the CAD path. Offsets are metres along its two outward face normals. */
@:wire typedef SceneArtifactWeldPass = {
  @:id(1) var name:String;
  @:id(2) var offset:Array<Float>;
  @:id(3) var process:SceneArtifactWeldProcess;
  @:id(4) @:optional var weave:SceneArtifactWeldWeave;
  @:id(5) var interpassDwell:Float;
}

/** Frequency is spatial, so timing changes never change the authored weave. */
@:wire typedef SceneArtifactWeldWeave = {
  @:id(1) var pattern:String;
  @:id(2) var amplitude:Float;
  @:id(3) var cyclesPerMetre:Float;
  @:id(4) var edgeDwell:Float;
}

/** Physical CAD identity is separate from a seam's display name. */
@:wire typedef SceneArtifactWeldFace = {
  @:id(1) var member:String;
  @:id(2) var face:String;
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
@:wire typedef SceneArtifactWeldSegment = {
  @:id(1) var kind:String;
  @:id(2) var seam:String;
  @:id(3) var faces:Array<SceneArtifactWeldFace>;
  @:id(4) var joint:String;
  @:id(5) var start:SceneArtifactTorchPose;
  @:id(6) var stop:SceneArtifactTorchPose;
  @:id(7) var normals:Array<Array<Float>>;
}

/** A pose in the assembly frame: position in metres and an xyzw rotation. */
@:wire typedef SceneArtifactTorchPose = {
  @:id(1) var position:Array<Float>;
  @:id(2) var rotation:Array<Float>;
}

/**
 * How a seam is welded: the wire speed (metres per minute) and voltage (volts) of the arc, the travel
 * speed along the seam (metres per second), and the sequence around it. The torch approaches from `approach`
 * metres out along the wire, strikes the arc at the start and holds until it is established, dwells
 * `startDwell` seconds, travels the seam, dwells `craterDwell` seconds at its end to fill the crater, stops the
 * wire, lets the arc burn back for `burnback` seconds, and retracts.
 */
@:wire typedef SceneArtifactWeldProcess = {
  @:id(1) var wireSpeed:Float;
  @:id(2) var voltage:Float;
  @:id(3) var travelSpeed:Float;
  @:id(4) var approach:Float;
  @:id(5) var startDwell:Float;
  @:id(6) var craterDwell:Float;
  @:id(7) var burnback:Float;
}

/** A connector of an occurrence in the assembly. */
@:wire typedef SceneArtifactPlace = {
  @:id(1) var occurrence:String;
  @:id(2) var connector:String;
}

/** A pose on the floor: x and y in metres and the heading `yaw` in radians about +Z. */
