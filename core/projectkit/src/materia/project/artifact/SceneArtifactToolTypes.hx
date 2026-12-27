package materia.project.artifact;

import materia.project.SceneArtifactSuction;
import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPlace;

@:wire typedef SceneArtifactRobotSensor = {
  @:id(1) var kind:String;
  @:id(2) var id:String;
  @:id(3) var mount:SceneArtifactPlace;
  @:id(4) @:optional var updateRate:Float;
  @:id(5) @:optional var lidar:SceneArtifactLidarModel;
  @:id(6) @:optional var camera:SceneArtifactCameraModel;
  @:id(7) @:optional var laser:SceneArtifactLaser;
}

/** Calibrated pinhole/laser sheet. Camera +X forward, +Z up; distances in metres. */
@:wire typedef SceneArtifactLaser = {
  @:id(1) var width:Int;
  @:id(2) var height:Int;
  @:id(3) var fovY:Float;
  @:id(4) var nearMeters:Float;
  @:id(5) var farMeters:Float;
  @:id(6) var sheetNormal:Array<Float>;
  @:id(7) var sheetOffsetMeters:Float;
  @:id(8) var transverseAxis:Array<Float>;
  @:id(9) var maxSurfaceStepMeters:Float;
  @:id(10) var deliveryLatencySeconds:Float;
}

/** `rayCount` rays round the full circle from the connector's +X axis, seeing out to `maxRange` metres. */
@:wire typedef SceneArtifactLidarModel = {
  @:id(1) var rayCount:Int;
  @:id(2) var maxRange:Float;
}

/**
 * A camera's pinhole model with RGB and depth: pixels with pixel centres at integer coordinates and the origin
 * at the top left, metres. `imageNoise` is the additive Gaussian image noise in normalized RGB units; depth error
 * has standard deviation `depthNoiseConstant + depthNoiseQuadratic * z^2` and is quantized to `depthQuantization`.
 */
@:wire typedef SceneArtifactCameraModel = {
  @:id(1) var width:Int;
  @:id(2) var height:Int;
  @:id(3) var fx:Float;
  @:id(4) var fy:Float;
  @:id(5) var cx:Float;
  @:id(6) var cy:Float;
  @:id(7) var nearPlane:Float;
  @:id(8) var farPlane:Float;
  @:id(9) var imageNoise:Float;
  @:id(10) var depthNoiseConstant:Float;
  @:id(11) var depthNoiseQuadratic:Float;
  @:id(12) var depthQuantization:Float;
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
@:wire typedef SceneArtifactRobotTool = {
  @:id(1) var kind:String;
  /**
   * The robot controller whose arm carries the tool; only that controller's program uses it. A scene without
   * modelled controllers is one robot with an implicit controller, and its tools name none.
   */
  @:id(2) @:optional var controller:String;
  /** Exact CAD members of the complete mounted tool, including its plate and services. */
  @:id(3) var members:Array<String>;
  @:id(4) var contact:SceneArtifactPlace;
  @:id(5) var channel:String;
  @:id(6) @:optional var sensor:String;
  @:id(7) @:optional var gripper:SceneArtifactGripper;
  @:id(8) @:optional var torch:SceneArtifactTorch;
  @:id(9) @:optional var screwdriver:SceneArtifactScrewdriver;
  @:id(10) @:optional var suction:SceneArtifactSuction;
  @:id(11) @:optional var suctionContacts:Array<SceneArtifactPlace>;
}

/** Nominal bit identity, portable without a dependency on MachineKit. */
@:wire typedef SceneArtifactScrewdriverBit = {
  @:id(1) var kind:String;
  @:id(2) var size:String;
}
/** Tool capacity in Nm and rad/s, travel in mm, spring rate in N/mm. Joint names identify real tool motion. */
@:wire typedef SceneArtifactScrewdriver = {
  @:id(1) var bit:SceneArtifactScrewdriverBit;
  /** Exact CAD occurrence of the replaceable bit, derived from the mounted spindle assembly. */
  @:id(2) var bitMember:String;
  @:id(3) var directionChannel:String;
  @:id(4) var programChannel:String;
  @:id(5) var vacuumChannel:String;
  @:id(6) var feedJoint:String;
  @:id(7) var spindleJoint:String;
  @:id(8) var strokeEncoder:String;
  @:id(9) var maxTorque:Float;
  @:id(10) var maxSpeed:Float;
  @:id(11) var strokeMm:Float;
  @:id(12) var springRate:Float;
}

/** Assumed physical limits used to choose and orient a grasp from the blank's planar faces. */
@:wire typedef SceneArtifactGripper = {
  /** Exact CAD members which may contact held stock. */
  @:id(1) var padMembers:Array<String>;
  /** Exact CAD members of this gripper's mechanical envelope. */
  @:id(2) var envelopeMembers:Array<String>;
  @:id(3) var minimumPartWidthMm:Float;
  @:id(4) var nominalPartWidthMm:Float;
  @:id(5) var maximumPartWidthMm:Float;
  @:id(6) var fingerLengthMm:Float;
  /** Assumed sliding coefficient of the physical finger pads. */
  @:id(7) var fingerPadFrictionCoefficient:Float;
  /** Assumed torsional friction of the pads: friction torque about their normal per newton pressing them, mm. */
  @:id(8) var fingerPadTorsionalFrictionMm:Float;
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
@:wire typedef SceneArtifactTorch = {
  @:id(1) var wireSpeedChannel:String;
  @:id(2) var voltageChannel:String;
  @:id(3) var groundedWork:Array<String>;
  @:id(4) var maxCurrentA:Float;
  @:id(5) var efficiency:Float;
  @:id(6) var wireDiameterMm:Float;
  @:id(7) var stickoutMm:Float;
  @:id(8) var maxWireSpeedMPerMin:Float;
  @:id(9) var depositionEfficiency:Float;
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
@:wire typedef SceneArtifactMobileBase = {
  @:id(1) var leftWheel:String;
  @:id(2) var rightWheel:String;
  @:id(3) var wheelRadius:Float;
  @:id(4) var trackWidth:Float;
  @:id(5) var maxLinearSpeed:Float;
  @:id(6) var maxAngularSpeed:Float;
  @:id(7) var maxLinearAcceleration:Float;
  @:id(8) var maxAngularAcceleration:Float;
  @:id(9) @:optional var footprintLength:Float;
  @:id(10) @:optional var footprintWidth:Float;
  @:id(11) @:optional var robot:String;
  @:id(12) @:optional var origin:SceneArtifactFloorPose;
  /** Battery, conversion, auxiliary-load and dock data derived from the CAD machine. */
  @:id(13) @:optional var energy:SceneArtifactMobileEnergy;
}

@:wire typedef SceneArtifactMobileEnergy = {
  /** Runtime scenario state; electrical ratings below come from the CAD pack and service components. */
  @:id(1) var initialChargeFraction:Float;
  @:id(2) var batteryOccurrence:String;
  @:id(3) var nominalVolts:Float;
  @:id(4) var capacityWh:Float;
  @:id(5) var fullVoltage:Float;
  @:id(6) var emptyVoltage:Float;
  @:id(7) var cutoffVoltage:Float;
  @:id(8) var internalResistanceOhms:Float;
  @:id(9) var maxDischargeCurrentA:Float;
  @:id(10) var maxChargePowerW:Float;
  @:id(11) var chargeEfficiency:Float;
  @:id(12) var inverterContinuousWatts:Float;
  @:id(13) var inverterEfficiency:Float;
  @:id(14) var armSupplyEfficiency:Float;
  @:id(15) var driveSupplyEfficiency:Float;
  @:id(16) var computerSupplyEfficiency:Float;
  /** Electrical output to mechanical joint power; explicit motor and driver model assumptions. */
  @:id(17) var armDriveEfficiency:Float;
  @:id(18) var driveMotorEfficiency:Float;
  @:id(19) var driveGearEfficiency:Float;
  @:id(20) var computerLoadWatts:Float;
  @:id(21) var chargerOccurrence:String;
  @:id(22) var chargerPowerWatts:Float;
  @:id(23) var dockPose:SceneArtifactFloorPose;
  /** Physical charging-contact alignment bounds, in metres and radians. */
  @:id(24) var dockPositionToleranceMeters:Float;
  @:id(25) var dockHeadingToleranceRadians:Float;
}

/*
 * Work the assembly's robot does on its own when the simulation runs: its
 * steps in order, starting over after the last when `loop`. Steps name what they act on in the
 * assembly, so where they lead follows the model. Picking and placing work the robot's one suction
 * tool (see SceneArtifactRobotTool).
 */
/** Physical initial displacement in SI units from the saved pose of a home-monitored joint. */

@:wire typedef SceneArtifactFloorPose = {
  @:id(1) var x:Float;
  @:id(2) var y:Float;
  @:id(3) var yaw:Float;
}

/** A named, single-program machining mission, executed by the CNC player. */
