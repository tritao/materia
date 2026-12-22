package materia.project.artifact;

import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPlace;
import materia.project.SceneArtifactSuction;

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

typedef SceneArtifactFloorPose = {
  var x:Float;
  var y:Float;
  var yaw:Float;
}

/** A named, single-program machining mission, executed by the CNC player. */
