package materia.project;

import materia.project.SceneScrewDefinition.SceneScrew;

/** Per-joint physical qualification, SI units. Lead/travel and target/maximum
 * torque come from the same CAD job/program rather than a second copy.
 */
@:wire typedef PhysicalTighteningProfile = {
  @:id(1) var effectiveFrictionRadiusM:Float;
  @:id(2) var spindleVelocityDampingNmPerRadps:Float;
  @:id(3) var depthToleranceM:Float;
  @:id(4) var leadToleranceM:Float;
  @:id(5) var torqueToleranceNm:Float;
  @:id(6) var maximumRundownTorqueNm:Float;
  @:id(7) var minimumClampN:Float;
  @:id(8) var maximumClampN:Float;
  @:id(9) var stableSeconds:Float;
  @:id(10) var timeoutSeconds:Float;
  @:id(11) var maximumSampleAgeSeconds:Float;
  @:id(12) var restAngularSpeedRadps:Float;
  @:id(13) var restAxialSpeedMps:Float;
  @:id(14) var reverseToleranceRad:Float;
}

/** Saved-data validation; runtime compilation also constructs the domain's
 * immutable FasteningPolicy. ProjectKit has no robotics/runtime dependency.
 */
class ScenePhysicalTightening {
  public static function validate(job:SceneScrew):Void {
    var profile=job.physicalTightening;
    if (profile==null) throw "Physical tightening needs an explicit per-joint profile";
    if (!Math.isFinite(profile.effectiveFrictionRadiusM) || profile.effectiveFrictionRadiusM<0)
      throw "Physical tightening friction radius must be finite and nonnegative";
    for (value in [profile.spindleVelocityDampingNmPerRadps,profile.depthToleranceM,profile.leadToleranceM,
        profile.torqueToleranceNm,profile.maximumRundownTorqueNm,profile.minimumClampN,profile.maximumClampN,
        profile.stableSeconds,profile.timeoutSeconds,profile.maximumSampleAgeSeconds,
        profile.restAngularSpeedRadps,profile.restAxialSpeedMps,profile.reverseToleranceRad])
      if (!Math.isFinite(value) || value<=0) throw "Physical tightening needs finite positive qualification limits";
    var travel=SceneScrewDefinition.runDownMm(job)/1000;
    var program=job.program;
    if (program.targetTorqueSource==null || profile.minimumClampN>=profile.maximumClampN ||
        profile.depthToleranceM>=travel || profile.leadToleranceM>=travel ||
        profile.maximumRundownTorqueNm>=program.targetTorque-profile.torqueToleranceNm ||
        program.targetTorque+profile.torqueToleranceNm>=program.finalTorqueLimit ||
        2*profile.stableSeconds>=profile.timeoutSeconds || profile.maximumSampleAgeSeconds>=profile.stableSeconds ||
        profile.restAngularSpeedRadps>=program.runDownSpeed)
      throw "Physical tightening needs distinct travel, torque, clamp, timing and rest limits with an authored target source";
  }
}
