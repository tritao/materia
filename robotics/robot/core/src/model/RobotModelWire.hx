package materia.robot.model;

import materia.assembly.BeltCalibration;
import materia.hardware.ActuatorDriveSpec;
import materia.hardware.ContactSurfaceSpec.ContactFilter;
import materia.hardware.ContactSurfaceSpec.SurfaceResponseSpec;
import materia.hardware.ElasticSpecs.ComplianceSpringSpec;
import materia.hardware.ElasticSpecs.ElasticNetworkSpec;
import materia.hardware.EncoderSpec;
import materia.hardware.HardwareAssumption.QuantityAssumption;
import materia.hardware.JointLimitSpecs.JointLimitsSpec;
import materia.hardware.JointSwitchSpec;
import materia.hardware.MotorBrakeSpec.JointBrakeSpec;
import materia.hardware.ProcessVelocityDriveSpec;

/** `@:wire` geometry payload for a link's primitive collision shape. */
@:wire enum CollisionGeometryWire {
  @:id(1) Box(x:Float, y:Float, z:Float);
  @:id(2) Sphere(radius:Float);
  @:id(3) Capsule(radius:Float, half:Float);
  @:id(4) Cylinder(radius:Float, half:Float);
  @:id(5) Convex(points:Array<Float>);
}

@:wire typedef CollisionShapeWire = {
  @:id(1) var geometry:CollisionGeometryWire;
  @:id(2) var name:String;
  @:id(3) var inflation:Float;
  @:id(4) var position:Array<Float>;
  @:id(5) var rotation:Array<Float>;
  @:id(6) @:optional var surface:SurfaceResponseSpec;
  @:id(7) var contact:ContactFilter;
}

@:wire typedef LinkWire = {
  @:id(1) var id:String;
  @:id(2) var name:String;
  @:id(3) var mass:Float;
  @:id(4) var centerOfMass:Array<Float>;
  @:id(5) var inertiaTensor:Array<Float>;
  @:id(6) @:optional var visualGeometry:String;
  @:id(7) @:optional var collisionGeometry:String;
  @:id(8) var collisionShapes:Array<CollisionShapeWire>;
}

@:wire typedef JointDynamicsWire = {
  @:id(1) var armature:Float;
  @:id(2) var damping:Float;
  @:id(3) var frictionLoss:Float;
  @:id(4) var limitTimeConstant:Float;
  @:id(5) var limitDampingRatio:Float;
  @:id(6) var limitImpedance:Array<Float>;
  @:id(7) @:optional var biasForce:Float;
}

@:wire typedef JointWire = {
  @:id(1) var id:String;
  @:id(2) var name:String;
  @:id(3) var type:String;
  @:id(4) var parentLink:String;
  @:id(5) var childLink:String;
  @:id(6) @:optional var includePath:String;
  @:id(7) var limits:JointLimitsSpec;
  @:id(8) @:optional var mechanicalLimits:JointLimitsSpec;
  @:id(9) var parentFramePosition:Array<Float>;
  @:id(10) var parentFrameRotation:Array<Float>;
  @:id(11) var childFramePosition:Array<Float>;
  @:id(12) var childFrameRotation:Array<Float>;
  @:id(13) var axis:Array<Float>;
  @:id(14) var dynamics:JointDynamicsWire;
  @:id(15) @:optional var passive:Bool;
}

@:wire enum TransmissionWire {
  @:id(1) Simple(jointId:String, ratio:Float, offset:Float);
}

@:wire typedef ActuatorWire = {
  @:id(1) var id:String;
  @:id(2) @:optional var maxEffort:Float;
  @:id(3) @:optional var maxRate:Float;
  @:id(4) var servoStiffness:Float;
  @:id(5) var servoDamping:Float;
  @:id(6) var transmission:TransmissionWire;
  @:id(7) @:optional var positionLoopRate:Float;
  @:id(8) @:optional var servoBandwidthHz:Float;
  @:id(9) @:optional var servoDampingRatio:Float;
  @:id(10) @:optional var transmissionStiffness:Float;
  @:id(11) @:optional var servoEncoderPlacement:String;
  @:id(12) @:optional var speedLimiter:String;
  @:id(13) @:optional var encoder:String;
  @:id(14) @:optional var assumptions:Array<QuantityAssumption>;
  @:id(15) @:optional var assumed:Array<String>;
  @:id(16) @:optional var microsteps:Int;
  @:id(17) @:optional var maxStepRate:Float;
  @:id(18) @:optional var efficiency:Float;
  @:id(19) @:optional var processVelocity:ProcessVelocityDriveSpec;
  @:id(20) @:optional var drive:ActuatorDriveSpec;
}

@:wire typedef CouplingWire = {
  @:id(1) var id:String;
  @:id(2) var leader:String;
  @:id(3) var follower:String;
  @:id(4) var ratio:Float;
  @:id(5) var offset:Float;
  @:id(6) var efficiency:Float;
  @:id(7) @:optional var calibration:BeltCalibration;
  @:id(8) @:optional var stiffnessLaw:Array<ComplianceSpringSpec>;
  @:id(9) @:optional var stiffness:Float;
  @:id(10) @:optional var dampingRatio:Float;
  @:id(11) @:optional var backlash:Float;
  @:id(12) @:optional var drag:Float;
  @:id(13) @:optional var assumptions:Array<QuantityAssumption>;
  @:id(14) @:optional var assumed:Array<String>;
}

@:wire typedef FrameWire = {
  @:id(1) var id:String;
  @:id(2) var name:String;
  @:id(3) var link:String;
  @:id(4) var position:Array<Float>;
  @:id(5) var rotation:Array<Float>;
  @:id(6) @:optional var flangeIncludePath:String;
}

@:wire typedef CameraIntrinsicsWire = {
  @:id(1) var width:Int;
  @:id(2) var height:Int;
  @:id(3) var fx:Float;
  @:id(4) var fy:Float;
  @:id(5) var cx:Float;
  @:id(6) var cy:Float;
}

@:wire typedef SensorWire = {
  @:id(1) var id:String;
  @:id(2) var name:String;
  @:id(3) var kind:String;
  @:id(4) var updateRate:Float;
  @:id(5) @:optional var frame:String;
  @:id(6) var rayCount:Int;
  @:id(7) var maxRange:Float;
  @:id(8) var startAngleRadians:Float;
  @:id(9) var fieldOfViewRadians:Float;
  @:id(10) var noiseStddev:Float;
  @:id(11) var noiseSeed:Int;
  @:id(12) @:optional var joint:String;
  @:id(13) @:optional var supply:String;
  @:id(14) @:optional var windowLower:Float;
  @:id(15) @:optional var windowUpper:Float;
  @:id(16) @:optional var hysteresis:Float;
  @:id(17) @:optional var zoneBoxes:Array<Float>;
  @:id(18) @:optional var role:String;
  @:id(19) @:optional var camera:CameraIntrinsicsWire;
}

@:wire typedef ContactPairWire = {
  @:id(1) var linkA:String;
  @:id(2) var shapeA:Int;
  @:id(3) var linkB:String;
  @:id(4) var shapeB:Int;
  @:id(5) var surface:SurfaceResponseSpec;
}

@:wire typedef RobotModelWire = {
  @:id(1) var schemaVersion:Int;
  @:id(2) var name:String;
  @:id(3) var collisionApproximation:String;
  @:id(4) var floatingBase:Bool;
  @:id(5) var links:Array<LinkWire>;
  @:id(6) var joints:Array<JointWire>;
  @:id(7) var actuators:Array<ActuatorWire>;
  @:id(8) var couplings:Array<CouplingWire>;
  @:id(9) var frames:Array<FrameWire>;
  @:id(10) var sensors:Array<SensorWire>;
  @:id(11) var contactPairs:Array<ContactPairWire>;
  @:id(12) @:optional var elasticNetworks:Array<ElasticNetworkSpec>;
  @:id(13) @:optional var encoders:Array<EncoderSpec>;
  @:id(14) @:optional var switches:Array<JointSwitchSpec>;
  @:id(15) @:optional var brakes:Array<JointBrakeSpec>;
}
