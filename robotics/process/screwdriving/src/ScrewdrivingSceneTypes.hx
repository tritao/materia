package materia.process.screwdriving;

import materia.process.screwdriving.SceneBlowFeed;
import materia.process.screwdriving.SceneScrewFeeder;

/** The screwdriving records a scene artifact carries in its extensions; see ScrewdrivingArtifact. */

/** Selects whether thread reaction comes from the qualified process model or a physical coupled screw joint. */
enum abstract SceneArtifactScrewEngagementMode(String) from String to String {
  var ProcessModel = "process_model";
  var PhysicalThread = "physical_thread";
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

/** One program's screw supplies and screwdriving commissioning, shared by its CAD fastenings. */
@:wire typedef SceneScrewdrivingMission = {
  /** Optional replenishing screw supplies, each declared once for its pickup nest. */
  @:id(1) @:optional var screwFeeders:Array<SceneScrewFeeder>;
  @:id(2) @:optional var blowFeeds:Array<SceneBlowFeed>;
  /** Optional simulated screw/thread reaction; absence keeps the qualified process model. */
  @:id(3) @:optional var screwEngagement:SceneArtifactScrewEngagement;
  /** Explicit commissioned force/spiral profile shared by the mission's CAD fastenings. */
  @:id(4) @:optional var screwEntrySearch:SceneArtifactScrewEntrySearch;
}
