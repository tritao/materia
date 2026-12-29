import materia.process.screwdriving.ScrewEntrySearchBounds;
import materia.process.screwdriving.ScrewdrivingArtifact;

/** Screwdriving and suction records on scene artifacts, checked by the packages that own them. */
class ScrewdrivingSchemaTests {
  static var checks = 0;

  static function main():Void {
    SceneScrewTests.run();
    SceneScrewFeederTests.run();
    SceneBlowFeedTests.run();
    screwEntrySearchProfile();
    println('Screw entry search and engagement: $checks checks passed');
    SuctionArtifactTests.run();
    WeldingArtifactTests.run();
  }

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  /** Force-search commissioning data is explicit, sensor-bound and stable before it reaches a mission. */
  static function screwEntrySearchProfile():Void {
    final profile:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch = {
      sensor: "tool/force-torque",
      maximumAgeSeconds: 0.02,
      contactForceN: 5,
      contactThresholdN: 2,
      confirmationSamples: 2,
      virtualMass: [80, 80, 80, 1, 1, 1],
      damping: [4000, 4000, 4000, 20, 20, 20],
      maximumLinearSpeed: 0.004,
      maximumAngularSpeed: 0.0008,
      maximumStepSeconds: 0.01,
      approachSpeed: 0.002,
      maximumForceN: 25,
      maximumTorqueNm: 2,
      maximumTravelMeters: 0.045,
      maximumTravelRadians: 0.06,
      maximumRunSeconds: 60,
      regionHalfUMeters: 0.0021,
      regionHalfVMeters: 0.0021,
      spiralRadiusMeters: 0.0016,
      spiralPitchMeters: 0.0004,
      spiralSpeed: 0.002,
      spiralTrackingGainPerSecond: 10,
      spiralTrackingToleranceMeters: 0.00015,
      entryAdvanceMeters: 0.0003,
      stallSeconds: 5
    };
    final sensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "force_torque",
      id: "tool/force-torque",
      mount: {occurrence: "tool", connector: "tcp"}
    };
    final tool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "screwdriver",
      members: ["tool"],
      contact: {occurrence: "tool", connector: "tcp"},
      channel: "tool/start",
      extensions: [ScrewdrivingArtifact.screwdriverExtension({
        bit: {kind: "hex", size: "5"},
        bitMember: "tool",
        directionChannel: "tool/direction",
        programChannel: "tool/program",
        vacuumChannel: "tool/vacuum",
        feedJoint: "tool/feed",
        spindleJoint: "tool/spindle",
        strokeEncoder: "tool/stroke",
        maxTorque: 20,
        maxSpeed: 1,
        strokeMm: 20,
        springRate: 10
      })]
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      lengthUnit: "mm",
      parts: [],
      robotTools: [tool],
      robotSensors: [sensor]
    };
    function withSensors(sensors:Array<materia.project.SceneArtifact.SceneArtifactRobotSensor>):materia.project.SceneArtifact.SceneArtifactData return {
      metresPerUnit: data.metresPerUnit,
      lengthUnit: data.lengthUnit,
      parts: data.parts,
      robotTools: data.robotTools,
      robotSensors: sensors
    };
    function withProfile(p:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch,
        ?maximumAngularSpeed:Float, ?maximumStepSeconds:Float, ?approachSpeed:Float, ?maximumForceN:Float,
        ?contactThresholdN:Float, ?maximumRunSeconds:Float, ?spiralRadiusMeters:Float, ?spiralPitchMeters:Float,
        ?spiralSpeed:Float):materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch return {
          sensor: p.sensor,
          maximumAgeSeconds: p.maximumAgeSeconds,
          contactForceN: p.contactForceN,
          contactThresholdN: contactThresholdN ?? p.contactThresholdN,
          confirmationSamples: p.confirmationSamples,
          virtualMass: p.virtualMass,
          damping: p.damping,
          maximumLinearSpeed: p.maximumLinearSpeed,
          maximumAngularSpeed: maximumAngularSpeed ?? p.maximumAngularSpeed,
          maximumStepSeconds: maximumStepSeconds ?? p.maximumStepSeconds,
          approachSpeed: approachSpeed ?? p.approachSpeed,
          maximumForceN: maximumForceN ?? p.maximumForceN,
          maximumTorqueNm: p.maximumTorqueNm,
          maximumTravelMeters: p.maximumTravelMeters,
          maximumTravelRadians: p.maximumTravelRadians,
          maximumRunSeconds: maximumRunSeconds ?? p.maximumRunSeconds,
          regionHalfUMeters: p.regionHalfUMeters,
          regionHalfVMeters: p.regionHalfVMeters,
          spiralRadiusMeters: spiralRadiusMeters ?? p.spiralRadiusMeters,
          spiralPitchMeters: spiralPitchMeters ?? p.spiralPitchMeters,
          spiralSpeed: spiralSpeed ?? p.spiralSpeed,
          spiralTrackingGainPerSecond: p.spiralTrackingGainPerSecond,
          spiralTrackingToleranceMeters: p.spiralTrackingToleranceMeters,
          entryAdvanceMeters: p.entryAdvanceMeters,
          stallSeconds: p.stallSeconds
        };
    function accepted(hasScrews:Bool, approachMeters:Float = 0.04,
        ?p:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch,
        ?d:materia.project.SceneArtifact.SceneArtifactData):Bool {
      try {
        ScrewdrivingArtifact.validateScrewEntrySearch(p ?? profile,
          hasScrews,
          approachMeters,
          d ?? data,
          function(detail:String):Void throw detail);
        return true;
      } catch (_:Exception) return false;
    }
    final spiral = ScrewEntrySearchBounds.spiralLengthMeters(0.0016, 0.0004);
    check(Math.abs(spiral - Math.PI * 0.0016 * 0.0016 / 0.0004) < 0.0004,
      "an Archimedean spiral's length is close to the area it covers over its pitch");
    check(Math.abs(ScrewEntrySearchBounds.minimumRunSeconds(0.04,
      0.0003, 0.002, 0.0016, 0.0004, 0.002) - (20.15 + spiral / 0.002)) < 1e-9,
      "the run bound covers the guarded descent and one full spiral");
    check(accepted(true), "a bounded force-search profile matches one mounted screwdriver sensor");
    check(!accepted(false), "force-search profile requires a screw step");
    check(!accepted(true, 0.045), "force-search travel covers the authored approach, entry advance and region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 30)),
      "force-search time covers the guarded descent and one full spiral");
    check(accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 32)),
      "a run bound just above the descent and spiral is accepted");
    check(!accepted(true, 0.04, withProfile(profile, 0.002)),
      "angular speed over the run cannot exceed the commissioned angular travel bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, 0.005)),
      "the guarded descent cannot exceed the linear speed bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, null, 0.005)),
      "spiral speed must fit the linear speed bound");
    check(!accepted(true, 0.04, profile, withSensors([{kind: sensor.kind, id: "other-sensor", mount: sensor.mount}])),
      "force-search profile rejects a missing named sensor");
    check(!accepted(true, 0.04, profile, withSensors([{
      kind: sensor.kind,
      id: profile.sensor,
      mount: {occurrence: "other-tool", connector: sensor.mount.connector}
    }])),
      "force-search profile rejects a sensor mounted off the screwdriver");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, 4)),
      "the regulated contact force stays below the hard force bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, 5)),
      "contact is confirmed below the force the regulation holds");
    check(!accepted(true, 0.04, withProfile(profile, null, 0.1)),
      "force-search profile rejects an unstable admittance step");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, 0.002)),
      "the spiral and its tracking tolerance fit the registered region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, 0.002)),
      "the spiral pitch is below its radius");
    check(accepted(true), "the restored profile is accepted again");
    final engagement:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagement = {
      mode: materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.PhysicalThread,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: 1.0e7
    };
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "screw"}],
      extensions: [ScrewdrivingArtifact.missionExtension({screwEntrySearch: profile, screwEngagement: engagement})]
    };
    final serialized = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    final decoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess materia.project.SceneArtifact.decodeMission(serialized);
    final settings = ScrewdrivingArtifact.settings(decoded);
    final search = settings.screwEntrySearch;
    final thread = settings.screwEngagement;
    check(search != null && search.sensor == profile.sensor && search.contactForceN == 5
      && search.spiralPitchMeters == 0.0004 && search.entryAdvanceMeters == profile.entryAdvanceMeters
      && search.stallSeconds == profile.stallSeconds && search.damping[2] == 4000 && search.confirmationSamples == 2,
      "mission force-search selection survives the artifact wire");
    check(thread != null && thread.mode == engagement.mode && thread.maximumAxialForceN
      == engagement.maximumAxialForceN && thread.threadStiffnessNPerM == 1.0e7,
      "mission physical-thread selection survives the artifact wire");
    final noThreadForce:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagement =
      {mode: materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.PhysicalThread};
    rejects(() -> ScrewdrivingArtifact.validateScrewEngagement(noThreadForce,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit force cap");
    rejects(() -> ScrewdrivingArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 0,
      threadStiffnessNPerM: engagement.threadStiffnessNPerM
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode rejects a non-positive force cap");
    rejects(() -> ScrewdrivingArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: null
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit thread stiffness");
    rejects(() -> ScrewdrivingArtifact.validateScrewEngagement(engagement,
      false,
      function(detail:String):Void throw detail),
      "Physical thread mode requires a screw mission");
    final processWithForce:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagement = {
      mode: materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.ProcessModel,
      maximumAxialForceN: 25
    };
    rejects(() -> ScrewdrivingArtifact.validateScrewEngagement(processWithForce,
      true,
      function(detail:String):Void throw detail),
      "Process-model mode cannot declare a physical thread force cap");
  }
}
