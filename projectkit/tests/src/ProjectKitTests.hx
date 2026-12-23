import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.ScrewEntrySearchBounds;
import materia.sheetmetal.BoundaryOrigin;
import materia.sheetmetal.SheetDefinition.SheetSegmentDefinition;
import materia.sheetmetal.SheetDiagnosis;
import spatialkit.LengthUnit;
import std.bytes.Bytes;
import std.wire.JsonWire;
import std.wire.WireFailure;

class ProjectKitTests {
  static var assertions = 0;

  static function rejectsSheet(action:Void->Void, code:String):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      check(failure.code == code, "shared named sheet-material diagnosis");
      return;
    }
    throw 'Expected sheet material diagnosis $code';
  }
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-8,
    message);
  static function rejects(action:Void->Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  /** The message of the error `action` throws, or empty when it does not throw. */
  static function refusal(action:Void->Void):String {
    try action() catch (error:Exception) return '$error';
    return "";
  }

  /** Force-search commissioning data is explicit, sensor-bound and stable before it reaches a mission. */
  static function screwEntrySearchProfile():Void {
    var profile:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch = {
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
    var sensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "force_torque",
      id: "tool/force-torque",
      mount: {occurrence: "tool", connector: "tcp"}
    };
    var tool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "screwdriver",
      members: ["tool"],
      contact: {occurrence: "tool", connector: "tcp"},
      channel: "tool/start",
      screwdriver: {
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
      }
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      lengthUnit: "mm",
      parts: [],
      robotTools: [tool],
      robotSensors: [sensor]
    };
    function accepted(hasScrews:Bool, approachMeters:Float = 0.04):Bool {
      try {
        @:privateAccess SceneArtifact.validateScrewEntrySearch(profile,
          hasScrews,
          approachMeters,
          data,
          function(detail:String):Void throw detail);
        return true;
      } catch (_:Exception) return false;
    }
    var spiral = ScrewEntrySearchBounds.spiralLengthMeters(0.0016, 0.0004);
    check(Math.abs(spiral - Math.PI * 0.0016 * 0.0016 / 0.0004) < 0.0004,
      "an Archimedean spiral's length is close to the area it covers over its pitch");
    check(Math.abs(ScrewEntrySearchBounds.minimumRunSeconds(0.04,
      0.0003, 0.002, 0.0016, 0.0004, 0.002) - (20.15 + spiral / 0.002)) < 1e-9,
      "the run bound covers the guarded descent and one full spiral");
    check(accepted(true), "a bounded force-search profile matches one mounted screwdriver sensor");
    check(!accepted(false), "force-search profile requires a screw step");
    check(!accepted(true, 0.045), "force-search travel covers the authored approach, entry advance and region");
    profile.maximumRunSeconds = 30;
    check(!accepted(true), "force-search time covers the guarded descent and one full spiral");
    profile.maximumRunSeconds = 32;
    check(accepted(true), "a run bound just above the descent and spiral is accepted");
    profile.maximumRunSeconds = 60;
    profile.maximumAngularSpeed = 0.002;
    check(!accepted(true), "angular speed over the run cannot exceed the commissioned angular travel bound");
    profile.maximumAngularSpeed = 0.0008;
    profile.approachSpeed = 0.005;
    check(!accepted(true), "the guarded descent cannot exceed the linear speed bound");
    profile.approachSpeed = 0.002;
    profile.spiralSpeed = 0.005;
    check(!accepted(true), "spiral speed must fit the linear speed bound");
    profile.spiralSpeed = 0.002;
    sensor.id = "other-sensor";
    check(!accepted(true), "force-search profile rejects a missing named sensor");
    sensor.id = profile.sensor;
    sensor.mount.occurrence = "other-tool";
    check(!accepted(true), "force-search profile rejects a sensor mounted off the screwdriver");
    sensor.mount.occurrence = "tool";
    profile.maximumForceN = 4;
    check(!accepted(true), "the regulated contact force stays below the hard force bound");
    profile.maximumForceN = 25;
    profile.contactThresholdN = 5;
    check(!accepted(true), "contact is confirmed below the force the regulation holds");
    profile.contactThresholdN = 2;
    profile.maximumStepSeconds = 0.1;
    check(!accepted(true), "force-search profile rejects an unstable admittance step");
    profile.maximumStepSeconds = 0.01;
    profile.spiralRadiusMeters = 0.002;
    check(!accepted(true), "the spiral and its tracking tolerance fit the registered region");
    profile.spiralRadiusMeters = 0.0016;
    profile.spiralPitchMeters = 0.002;
    check(!accepted(true), "the spiral pitch is below its radius");
    profile.spiralPitchMeters = 0.0004;
    check(accepted(true), "the restored profile is accepted again");
    var engagement:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: 1.0e7
    };
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "screw"}],
      screwEntrySearch: profile,
      screwEngagement: engagement
    };
    var serialized = @:privateAccess SceneArtifact.encodeMission(mission);
    var decoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(serialized);
    check(decoded.screwEntrySearch != null && decoded.screwEntrySearch.sensor == profile.sensor
      && decoded.screwEntrySearch.contactForceN == 5 && decoded.screwEntrySearch.spiralPitchMeters == 0.0004
      && decoded.screwEntrySearch.entryAdvanceMeters == profile.entryAdvanceMeters
      && decoded.screwEntrySearch.stallSeconds == profile.stallSeconds && decoded.screwEntrySearch.damping[2] == 4000
      && decoded.screwEntrySearch.confirmationSamples == 2 && decoded.screwEngagement != null
      && decoded.screwEngagement.mode == engagement.mode && decoded.screwEngagement.maximumAxialForceN
      == engagement.maximumAxialForceN && decoded.screwEngagement.threadStiffnessNPerM == 1.0e7,
      "mission force-search and physical-thread selections survive their independent JSON fields");
    var toolChanger:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "robot/master", connector: "tool"},
      lockOutput: "changer.lock",
      lockedInput: "changer.locked",
      identityInputs: ["changer.id0", "changer.id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip.close",
          occurrence: "robot/gripper",
          connector: "mount",
          dock: {occurrence: "dock/gripper", connector: "seat"},
          identityCode: 1
        },
        {
          id: "screwdriver",
          channel: "driver.start",
          occurrence: "robot/driver",
          connector: "mount",
          dock: {occurrence: "dock/driver", connector: "seat"},
          identityCode: 2
        }
      ]
    };
    var changerMission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "changeTool", targetToolId: "screwdriver"}],
      toolChanger: toolChanger
    };
    var changerBytes = @:privateAccess SceneArtifact.encodeMission(changerMission);
    var changerDecoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(changerBytes);
    check(changerDecoded.toolChanger != null && changerDecoded.toolChanger.initialToolId == "gripper"
      && changerDecoded.toolChanger.identityInputs[1] == "changer.id1"
      && changerDecoded.toolChanger.tools[1].identityCode == 2 && changerDecoded.steps[0].targetToolId == "screwdriver",
      "tool changer CAD interfaces, measured identity and change step round trip independently");
    var changerJson = std.wire.JsonWire.encode(changerMission);
    rejects(() -> std.wire.JsonWire
      .decode<materia.project.SceneArtifact.SceneArtifactMission>(changerJson.replace('"6:identityCode",2',
      '"6:identityCode",2.5')).unwrap(),
      "tool changer decoder rejects fractional physical identity codes");
    var noThreadForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement =
      {mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread};
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(noThreadForce,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit force cap");
    engagement.maximumAxialForceN = 0;
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(engagement,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode rejects a non-positive force cap");
    engagement.maximumAxialForceN = 25;
    engagement.threadStiffnessNPerM = null;
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(engagement,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit thread stiffness");
    engagement.threadStiffnessNPerM = 1.0e7;
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(engagement,
      false,
      function(detail:String):Void throw detail),
      "Physical thread mode requires a screw mission");
    var processWithForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel,
      maximumAxialForceN: 25
    };
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(processWithForce,
      true,
      function(detail:String):Void throw detail),
      "Process-model mode cannot declare a physical thread force cap");
  }

  static function definition():AssemblyDefinition {
    var frame = AssemblyFrames.identity();
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "fixture",
      lengthUnit: "mm",
      definitions: [{id: "body", connectors: [{name: "pin", frame: frame}]}],
      occurrences: [
        {id: "base", definition: "body", initialPose: frame},
        {id: "arm", definition: "body", initialPose: frame}
      ],
      joints: [{
        id: "hinge",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: "arm",
        childConnector: "pin",
        axis: {x: 0.0, y: 0.0, z: 1.0},
        limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]
    };
  }

  static function assembly():Void {
    var frame = AssemblyFrames.identity();
    var model = definition();
    var decoded = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(decoded.joints[0].role == AssemblyJointRole.Tree, "tree role round trip");
    var jerkModel = definition();
    var statedJerk = {maximum: 35.0, source: "ProjectKit fixture explicit rotary drive bound"};
    jerkModel.joints[0].limits.jerk = statedJerk;
    jerkModel.joints[0].limits.detents = [-1.0, 0.0, 1.0];
    jerkModel.joints[0].limits.rest = 0.0;
    var savedJerk = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(jerkModel));
    var actualJerk = savedJerk.joints[0].limits.jerk;
    check(actualJerk != null && actualJerk.maximum == 35.0 && actualJerk.source == statedJerk.source,
      "stated jerk and provenance survive assembly transport");
    var savedDetents = savedJerk.joints[0].limits.detents;
    check(savedDetents != null && savedDetents.join(",") == "-1,0,1" && savedJerk.joints[0].limits.rest == 0.0,
      "jerk, detents and spring rest remain distinct transport fields");
    statedJerk.source = "";
    rejects(() -> AssemblyDefinitionCodec.encode(jerkModel), "jerk without provenance is rejected");
    check(decoded.occurrences[1].visible != false, "Legacy occurrences default visible");
    model.occurrences[1].visible = false;
    var hidden = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(hidden.occurrences[1].visible == false, "Authored occurrence visibility survives round trip");
    var springModel = definition();
    springModel.occurrences.push({id: "rotor", definition: "body", initialPose: frame});
    var motor = definition().joints[0];
    motor.id = "motor";
    motor.child = "rotor";
    springModel.joints.push(motor);
    var springStiffnessLaw = [{compliance: 0.001, coordinates: [{joint: "hinge", coefficient: 0.0001}]}];
    var springCouplings = [{
      id: "belt",
      source: "hinge",
      target: "motor",
      ratio: 2.0,
      offset: 0.0,
      stiffness: 4000.0,
      stiffnessLaw: springStiffnessLaw
    }];
    springModel.couplings = springCouplings;
    var savedSpring = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(springModel));
    var savedCouplings = savedSpring.couplings;
    var savedLaw = savedCouplings == null || savedCouplings.length == 0 ? null : savedCouplings[0].stiffnessLaw;
    if (savedLaw == null) throw "Saved assembly lost compliance law";
    near(savedLaw[0].coordinates[0].coefficient, 0.0001, "compliance wire round trip");
    var nestedSpring:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "printer", definition: springModel.id, assembly: springModel.id, initialPose: frame}],
      joints: [],
      assemblies: [{
        id: springModel.id,
        definitions: springModel.definitions,
        occurrences: springModel.occurrences,
        joints: springModel.joints,
        couplings: springModel.couplings
      }]
    };
    var flatSpring =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nestedSpring)));
    var flatCouplings = flatSpring.couplings;
    var flatLaw = flatCouplings == null || flatCouplings.length == 0 ? null : flatCouplings[0].stiffnessLaw;
    if (flatLaw == null) throw "Flattened assembly lost compliance law";
    check(flatLaw[0].coordinates[0].joint == "printer/hinge",
      "nested compliance coordinate follows joint scope");
    nestedSpring.occurrences[0].visible = false;
    var hiddenInclude =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nestedSpring)));
    for (occurrence in hiddenInclude.occurrences) check(occurrence.visible == false,
      "Hidden include propagates to leaf occurrences");
    flatLaw[0].coordinates[0].coefficient = 1.0;
    near(springStiffnessLaw[0].coordinates[0].coefficient,
      0.0001,
      "flattened compliance owns its data");
    var response:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 1.0};
    model.joints[0].stop = response;
    var stopped = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    var stop = stopped.joints[0].stop;
    if (stop == null) throw "Saved assembly lost its mechanical end stop";
    near(stop.timeConstantSec, 0.001, "end-stop response time round trip");
    near(stop.dampingRatio, 1, "end-stop damping round trip");
    var flattenedStop = AssemblyDefinitionFlattener.flatten(stopped).joints[0].stop;
    check(flattenedStop != null && flattenedStop.timeConstantSec == stop.timeConstantSec,
      "flattening retains the authored mechanical end stop");
    for (value in [0.0, -1.0, Math.NaN]) {
      var invalid = definition();
      var badResponse:AssemblyJointStop = {timeConstantSec: value, dampingRatio: 1.0};
      invalid.joints[0].stop = badResponse;
      rejects(() -> AssemblyDefinitionCodec.encode(invalid), "invalid mechanical stop response");
    }
    var undamped = definition();
    var noDamping:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 0.0};
    undamped.joints[0].stop = noDamping;
    rejects(() -> AssemblyDefinitionCodec.encode(undamped), "mechanical stop needs positive damping");
    var fixedStop = definition();
    fixedStop.joints[0].type = AssemblyJointType.Fixed;
    fixedStop.joints[0].stop = response;
    rejects(() -> AssemblyDefinitionCodec.encode(fixedStop), "fixed joint cannot have moving end stops");
    model.joints[0].passive = true;
    var passive = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(passive.joints[0].passive == true, "passive ownership round trip");
    model.joints[0].driven = true;
    rejects(() -> AssemblyDefinitionCodec.encode(model), "passive joint cannot be driven");
    model.joints[0].driven = false;
    model.joints[0].type = AssemblyJointType.Fixed;
    rejects(() -> AssemblyDefinitionCodec.encode(model), "fixed joint cannot be passive");
    model = definition();
    model.joints[0].role = AssemblyJointRole.Closure;
    check(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model)).joints[0].role
      == AssemblyJointRole.Closure,
      "closure role round trip");
    model = definition();
    var state:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: model.id,
      jointCoordinates: [{joint: "hinge", value: 0.25}],
      rootPoses: [{occurrence: "base", pose: AssemblyFrames.translation(1, 2, 3)}]
    };
    var restored = AssemblyDefinitionCodec.decodeState(model, AssemblyDefinitionCodec.encodeState(model, state));
    near(restored.jointCoordinates[0].value, 0.25, "state coordinate round trip");
    near(restored.rootPoses[0].pose.z, 3, "state root round trip");
    state.jointCoordinates[0].value = 2;
    rejects(() -> AssemblyDefinitionCodec.encodeState(model, state), "state outside joint limits");
    model.schemaVersion = 99;
    rejects(() -> AssemblyDefinitionCodec.encode(model), "bad definition version");
    model = definition();
    model.lengthUnit = "yards";
    rejects(() -> AssemblyDefinitionCodec.encode(model), "invalid definition unit");
    model = definition();
    model.occurrences[1].id = "base";
    rejects(() -> AssemblyDefinitionCodec.encode(model), "duplicate occurrence ID");
    model = definition();
    model.joints[0].axis.z = 0;
    rejects(() -> AssemblyDefinitionCodec.encode(model), "zero joint axis");
    model = definition();
    model.joints[0].limits.lower = 2;
    rejects(() -> AssemblyDefinitionCodec.encode(model), "inverted joint limits");
    model = definition();
    model.schemaVersion = AssemblyDefinitionCodec.VERSION;
    model.joints[0].type = AssemblyJointType.Prismatic;
    model.actuators = [{
      id: "air",
      joint: "hinge",
      maxEffort: 100.0,
      maxRate: 0.1,
      cylinder: {
        bore: 25.0,
        rod: 10.0,
        stroke: 20.0,
        pressurePa: 600000.0,
        channelA: "valve/coilA",
        extendSign: 1.0,
        control: Pneumatic(100.0, true, true),
        supply: "airSupply"
      }
    }];
    rejects(() -> AssemblyDefinitionCodec.encode(model),
      "a cylinder block without the cylinder drive kind is invalid");
  }

  static function homingDependencies():Void {
    var model = definition();
    model.joints[0].type = AssemblyJointType.Prismatic;
    model.occurrences.push({id: "tool", definition: "body", initialPose: AssemblyFrames.identity()});
    model.joints.push({
      id: "slide",
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: "arm",
      parentConnector: "pin",
      child: "tool",
      childConnector: "pin",
      axis: {x: 1.0, y: 0.0, z: 0.0},
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    });
    var switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [
      {
        id: "homeLift",
        joint: "hinge",
        part: "base",
        connector: "pin",
        trigger: "arm",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1
      },
      {
        id: "homeSlide",
        joint: "slide",
        part: "arm",
        connector: "pin",
        trigger: "tool",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1,
        homeAfter: ["hinge"]
      }
    ];
    model.switches = switches;
    var restored = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    var restoredSwitches = restored.switches;
    var restoredHomeAfter = restoredSwitches == null
      || restoredSwitches.length < 2 ? null : restoredSwitches[1].homeAfter;
    check(restoredHomeAfter != null && restoredHomeAfter[0] == "hinge",
      "home dependency survives assembly serialization");
    if (restoredSwitches == null || restoredSwitches.length < 2) throw "Restored assembly lost switches";
    var scoped = materia.assembly.AssemblyDefinitionFlattener.copySwitch(restoredSwitches[1], id -> "cell/" + id);
    var scopedHomeAfter = scoped.homeAfter;
    check(scoped.joint == "cell/slide" && scopedHomeAfter != null && scopedHomeAfter[0] == "cell/hinge",
      "included machines scope home dependencies with their joints");
    switches[0].homeAfter = ["slide"];
    rejects(() -> AssemblyDefinitionCodec.encode(model), "cyclic home dependencies are invalid design data");
    switches[0].homeAfter = ["missing"];
    rejects(() -> AssemblyDefinitionCodec.encode(model), "home prerequisites must have physical home switches");
    switches[0].homeAfter = new Array<String>();
    switches[1].homeAfter = ["hinge", "hinge"];
    rejects(() -> AssemblyDefinitionCodec.encode(model), "duplicate home prerequisites are invalid");
  }

  static function frames():Void {
    var turn = AssemblyFrames.axisMotion(AssemblyJointType.Revolute, {x: 0, y: 0, z: 1}, Math.PI / 2);
    near(turn.qz, Math.sin(Math.PI / 4), "quaternion z component");
    near(turn.qw, Math.cos(Math.PI / 4), "quaternion w component");
    near(turn.qx, 0, "quaternion x component");
    near(turn.qy, 0, "quaternion y component");
    var placed = AssemblyFrames.compose(AssemblyFrames.translation(2, 3, 4), turn);
    var point = AssemblyFrames.transformPoint(placed, 1, 0, 0);
    near(point.x, 2, "composed x");
    near(point.y, 4, "composed y");
    var rotatedVec = AssemblyFrames.transformVector(AssemblyFrames.compose(AssemblyFrames.translation(1e9, -2e9, 3e9),
      turn), 1, 2, 3);
    near(rotatedVec.x, -2, "transformVector x independent of large translation");
    near(rotatedVec.y, 1, "transformVector y independent of large translation");
    near(rotatedVec.z, 3, "transformVector z independent of large translation");
    var childComposed = AssemblyFrames.compose(placed, AssemblyFrames.translation(1, -2, 3));
    near(childComposed.x, 4, "inlined compose x");
    near(childComposed.y, 4, "inlined compose y");
    near(childComposed.z, 7, "inlined compose z");
    var identity = AssemblyFrames.compose(placed, AssemblyFrames.inverse(placed));
    near(identity.x, 0, "inverse x");
    near(identity.y, 0, "inverse y");
    near(identity.qw, 1, "inverse rotation");
    var shifted = AssemblyFrames.translated(placed, 10, -5, 2);
    near(shifted.x, 12, "translated x");
    near(shifted.y, -2, "translated y");
    near(shifted.z, 6, "translated z");
    near(shifted.qz, placed.qz, "translated preserves qz");
    near(shifted.qw, placed.qw, "translated preserves qw");
    near(placed.x, 2, "translated does not mutate input");
    var moved = AssemblyFrames.withTranslation(placed, -1, 0, 9);
    near(moved.x, -1, "withTranslation x");
    near(moved.y, 0, "withTranslation y");
    near(moved.z, 9, "withTranslation z");
    near(moved.qz, placed.qz, "withTranslation preserves qz");
    near(moved.qw, placed.qw, "withTranslation preserves qw");
    near(placed.z, 4, "withTranslation does not mutate input");
    var t = AssemblyFrames.toTransform(placed);
    near(t.x, placed.x, "toTransform x");
    near(t.y, placed.y, "toTransform y");
    near(t.z, placed.z, "toTransform z");
    near(t.qx, placed.qx, "toTransform qx");
    near(t.qy, placed.qy, "toTransform qy");
    near(t.qz, placed.qz, "toTransform qz");
    near(t.qw, placed.qw, "toTransform qw");
    var restored = AssemblyFrames.fromTransform(t);
    near(restored.x, placed.x, "fromTransform x");
    near(restored.y, placed.y, "fromTransform y");
    near(restored.z, placed.z, "fromTransform z");
    near(restored.qz, placed.qz, "fromTransform qz");
    near(restored.qw, placed.qw, "fromTransform qw");
    var inMetres = AssemblyFrames.toTransform(placed, LengthUnit.METRES_PER_MM);
    near(inMetres.x, 0.002, "toTransform mm to m x");
    near(inMetres.y, 0.003, "toTransform mm to m y");
    near(inMetres.z, 0.004, "toTransform mm to m z");
    var backMm = AssemblyFrames.fromTransform(inMetres, LengthUnit.MM_PER_METRE);
    near(backMm.x, 2, "fromTransform m to mm x");
    near(backMm.y, 3, "fromTransform m to mm y");
    near(backMm.z, 4, "fromTransform m to mm z");
    rejects(() -> AssemblyFrames.toTransform(placed, 0.0), "toTransform rejects zero scale");
    rejects(() -> AssemblyFrames.toTransform(placed, -0.001), "toTransform rejects negative scale");
    rejects(() -> AssemblyFrames.fromTransform(t, Math.NaN), "fromTransform rejects NaN scale");
  }

  static function hydraulicDefinition():AssemblyDefinition {
    var model = definition();
    model.id = "hydraulic-reference";
    model.joints[0].type = AssemblyJointType.Prismatic;
    model.joints[0].limits.lower = 0;
    model.joints[0].limits.upper = 100;
    model.actuators = [{
      id: "ram",
      joint: "hinge",
      drive: "cylinder",
      maxEffort: 201061.92982974676,
      maxRate: 80,
      cylinder: {
        bore: 160,
        rod: 100,
        stroke: 100,
        pressurePa: 10e6,
        channelA: "valve/coilA",
        channelB: "valve/coilB",
        extendSign: 1,
        control: Hydraulic(80, 8, 70, 68.5),
        supply: "hydraulicSupply"
      }
    }];
    return model;
  }

  static function rejectHydraulic(change:AssemblyCylinderDrive->Void, message:String):Void {
    var model = hydraulicDefinition();
    var actuators = model.actuators;
    var hydraulic = actuators == null || actuators.length == 0 ? null : actuators[0].cylinder;
    if (hydraulic == null) throw "Missing hydraulic fixture data";
    change(hydraulic);
    rejects(() -> AssemblyDefinitionCodec.encode(model), message);
  }

  static function hydraulic():Void {
    var model = hydraulicDefinition();
    var encoded = AssemblyDefinitionCodec.encode(model);
    var restored = AssemblyDefinitionCodec.decode(encoded);
    var restoredActuators = restored.actuators;
    if (restoredActuators == null || restoredActuators.length == 0) throw "Hydraulic round trip lost actuators";
    var h = restoredActuators[0].cylinder;
    if (h == null) throw "Hydraulic round trip lost its typed drive";
    check(restored.schemaVersion == AssemblyDefinitionCodec.VERSION && restoredActuators[0].drive == "cylinder",
      "current cylinder format");
    near(h.bore, 160, "hydraulic bore round trip");
    near(h.rod, 100, "hydraulic rod round trip");
    near(h.stroke, 100, "hydraulic stroke round trip");
    near(h.pressurePa, 10e6, "hydraulic pressure round trip");
    switch h.control {
      case Hydraulic(approach, working, back, change):
        near(approach, 80, "hydraulic approach speed round trip");
        near(working, 8, "hydraulic working speed round trip");
        near(back, 70, "hydraulic return speed round trip");
        near(change, 68.5, "hydraulic change point round trip");
      case Pneumatic(_, _, _):
        throw "Hydraulic round trip changed its control";
    }
    near(h.extendSign, 1, "hydraulic extension sign round trip");
    check(h.supply == "hydraulicSupply", "hydraulic supply round trip");
    var copy = AssemblyDefinitionFlattener.copyActuator(restoredActuators[0], "press/ram", "press/hinge", "press/");
    var copied = copy.cylinder;
    if (copied == null) throw "Hydraulic copy lost its drive";
    check(copied.channelA == "press/valve/coilA" && copied.channelB == "press/valve/coilB"
      && copied.supply == "press/hydraulicSupply",
      "hydraulic channels and supply follow nested member scope");
    copied.pressurePa = 1;
    near(h.pressurePa, 10e6, "hydraulic copies own their data");
    var nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "press", definition: model.id, assembly: model.id, initialPose: AssemblyFrames.identity()}],
      joints: [],
      assemblies: [{
        id: model.id,
        definitions: model.definitions,
        occurrences: model.occurrences,
        joints: model.joints,
        actuators: model.actuators
      }]
    };
    var flat =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested)));
    var flatActuators = flat.actuators;
    if (flatActuators == null || flatActuators.length == 0) throw "Flattening lost hydraulic actuators";
    check(flatActuators[0].joint == "press/hinge", "nested hydraulic joint scope");
    var flatDrive = flatActuators[0].cylinder;
    if (flatDrive == null) throw "Flattening lost hydraulic data";
    check(flatDrive.channelA == "press/valve/coilA" && flatDrive.channelB == "press/valve/coilB"
      && flatDrive.supply == "press/hydraulicSupply",
      "nested hydraulic valve channels and supply scope");
    var fixture = "fixtures/hydraulic-assembly.json";
    if (std.process.Environment.variable("PROJECTKIT_WRITE_FIXTURES") == "1") std.fs.Files.writeText(fixture,
      encoded + "\n").unwrap();
    check(AssemblyDefinitionCodec.encode(AssemblyDefinitionCodec.decode(std.fs.Files.readText(fixture).unwrap()))
      == encoded,
      "hydraulic fixture is generated by the current codec");
    for (version in 3...AssemblyDefinitionCodec.VERSION) {
      var old = hydraulicDefinition();
      old.schemaVersion = version;
      rejects(() -> AssemblyDefinitionCodec.encode(old), "old assembly definition rejected");
    }
    rejectHydraulic(c -> c.bore = 100, "hydraulic rod consumes its bore");
    rejectHydraulic(c -> c.control = Hydraulic(80, 0, 70, 68.5), "zero hydraulic working speed");
    rejectHydraulic(c -> c.control = Hydraulic(80, 8, 70, 101), "hydraulic change point past stroke");
    rejectHydraulic(c -> c.control = Hydraulic(80, 8, 70, -1), "negative hydraulic change point");
    rejectHydraulic(c -> c.pressurePa = -1, "negative hydraulic pressure");
    rejectHydraulic(c -> c.control = Hydraulic(80, 8, Math.NaN, 68.5), "nonfinite hydraulic return speed");
    rejectHydraulic(c -> c.channelB = null, "a hydraulic valve needs both coils");
    rejectHydraulic(c -> c.channelB = c.channelA, "hydraulic coils share a channel");
    rejectHydraulic(c -> c.extendSign = 0, "invalid hydraulic direction");
    rejectHydraulic(c -> c.supply = "", "missing cylinder supply");
    var passiveRam = hydraulicDefinition();
    passiveRam.joints[0].passive = true;
    rejects(() -> AssemblyDefinitionCodec.encode(passiveRam), "passive ram cannot have a hydraulic actuator");
    var rotating = hydraulicDefinition();
    rotating.joints[0].type = AssemblyJointType.Revolute;
    rejects(() -> AssemblyDefinitionCodec.encode(rotating), "hydraulic joint cannot rotate");
    var wrongKind = hydraulicDefinition();
    var wrongActuators = wrongKind.actuators;
    if (wrongActuators != null) wrongActuators[0].drive = "servo";
    rejects(() -> AssemblyDefinitionCodec.encode(wrongKind), "hydraulic data cannot describe an electric drive");
    var untyped = hydraulicDefinition();
    var untypedActuators = untyped.actuators;
    if (untypedActuators != null) untypedActuators[0].drive = null;
    rejects(() -> AssemblyDefinitionCodec.encode(untyped), "hydraulic data needs a declared drive kind");
    var shortGuide = hydraulicDefinition();
    shortGuide.joints[0].limits.upper = 99;
    rejects(() -> AssemblyDefinitionCodec.encode(shortGuide), "hydraulic stroke differs from guide travel");
    var lowCeiling = hydraulicDefinition();
    var lowActuators = lowCeiling.actuators;
    if (lowActuators != null) lowActuators[0].maxRate = 79;
    rejects(() -> AssemblyDefinitionCodec.encode(lowCeiling), "hydraulic phase speed exceeds ceiling");
  }

  static function sceneData():materia.project.SceneArtifact.SceneArtifactData {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "part",
        name: "Part",
        red: 0.2,
        green: 0.3,
        blue: 0.4,
        appearance: Appearances.machinedSteel(),
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: [],
        faceDescriptors: "[{\"index\":0}]",
        physicalMassKg: 2.4,
        physicalMassDeclared: true,
        physicalInertiaKgM2: [0.2, 0, 0, 0, 0.3, 0, 0, 0, 0.4]
      }],
      recipeDocument: "cube",
      recipeDiagnostics: ["ok"]
    };
    return data;
  }

  static function sourceLinks():Void {
    var data = sceneData();
    data.parts[0].id = "body";
    data.parts[0].faceRanges = [{faceIndex: 0, firstIndex: 0, indexCount: 12}];
    data.assemblyDefinition = definition();
    var map:materia.project.SceneSourceMap = {
      features: [{id: "seat", label: "Guide seat", occurrence: "base", faces: [0], whole: false}],
      members: [{occurrence: "arm", sources: ["seat"], shared: false}]
    };
    data.project = {
      dynamicParts: [],
      motions: [],
      sources: map,
      navigation: [{occurrence: "base", label: "Open mold", variant: "fixture-mold", target: "finished-casting"}]
    };
    var encoded = SceneArtifact.encode(data), decoded = SceneArtifact.decode(encoded);
    var project:materia.project.SceneArtifact.SceneArtifactProject = cast decoded.project;
    var copied:materia.project.SceneSourceMap = cast project.sources;
    check(materia.project.SceneSourceMap.SceneSourceMaps.tooling(copied, "seat")[0] == "arm",
      "Source resolves forming tooling");
    check(materia.project.SceneSourceMap.SceneSourceMaps.sources(copied, "arm")[0] == "seat",
      "Tooling resolves source intent");
    var projectNav = project.navigation;
    check(copied.features[0].faces[0] == 0 && projectNav != null && projectNav[0].target == "finished-casting",
      "Face and navigation links round trip");
    map.features[0].faces = [1];
    rejects(() -> SceneArtifact.encode(data), "Unknown source face rejected");
    map.features[0].faces = [0];
    map.members[0].sources = ["missing"];
    rejects(() -> SceneArtifact.encode(data), "Dangling source rejected");
    map.members[0].sources = ["seat"];
    map.members.push(map.members[0]);
    rejects(() -> SceneArtifact.encode(data), "Duplicate member provenance rejected");
    map.members.pop();
    map.members[0].shared = true;
    rejects(() -> SceneArtifact.encode(data), "Shared hardware cannot claim source ownership");
    map.members[0].shared = false;
    var sourceProject:materia.project.SceneArtifact.SceneArtifactProject = cast data.project;
    var navigation:Array<materia.project.SceneSourceMap.SceneNavigation> = cast sourceProject.navigation;
    navigation[0].occurrence = "missing";
    rejects(() -> SceneArtifact.encode(data), "Dangling navigation occurrence rejected");
  }

  static function scene():Void {
    var data = sceneData();
    var encoded = SceneArtifact.encode(data);
    check(encoded.getInt32(4) == SceneArtifact.VERSION, "current scene version");
    var legacy = Bytes.alloc(encoded.length - 4);
    legacy.blit(0, encoded, 0, legacy.length);
    var rejectedVersion = SceneArtifact.VERSION - 1;
    legacy.setInt32(4, rejectedVersion);
    var oldRefusal = refusal(() -> SceneArtifact.decodeView(legacy));
    check(oldRefusal.indexOf('schema v$rejectedVersion is unsupported') >= 0
      && oldRefusal.indexOf('expected v${SceneArtifact.VERSION}') >= 0,
      "clean scene format break rejects the previous schema and names the current version");
    data.parts[0].id = "body";
    data.assemblyDefinition = definition();
    var contactSensors:Array<materia.project.SceneArtifact.SceneArtifactRobotSensor> = [{
      kind: "tool_contact",
      id: "arm/tool/tip-contact",
      mount: {occurrence: "base", connector: "pin"}
    }];
    data.robotSensors = contactSensors;
    var decodedContactSensors = SceneArtifact.decode(SceneArtifact.encode(data)).robotSensors;
    if (decodedContactSensors == null || decodedContactSensors.length == 0) throw "Contact sensor was lost";
    var contactSensor = decodedContactSensors[0];
    check(contactSensor.kind == "tool_contact" && contactSensor.id == "arm/tool/tip-contact"
      && contactSensor.mount.occurrence == "base" && contactSensor.lidar == null && contactSensor.camera == null,
      "A mounted digital contact source round trips without LiDAR scan fields");
    contactSensors[0].updateRate = 10;
    rejects(() -> SceneArtifact.encode(data), "Digital contact sources cannot carry LiDAR scan settings");
    data.parts[0].id = "part";
    data.assemblyDefinition = null;
    data.robotSensors = null;
    var thread:materia.project.ThreadRenderData = {
      faceName: "bore:cyl.side",
      faceIndex: 7,
      spec: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 2,
        hand: materia.project.ThreadSpecData.ThreadHand.LeftHand,
        internal: true,
        toleranceClass: "6H",
        profile: materia.project.ThreadSpecData.ThreadProfile.Metric
      },
      origin: [4, 5, 6],
      xDirection: [1, 0, 0],
      direction: [0, 0, -1],
      length: 20,
      ringAtStart: false,
      ringAtEnd: true
    };
    data.parts[0].faceRanges = [{faceIndex: 7, firstIndex: 0, indexCount: 12}];
    data.parts[0].threads = [thread];
    var threaded = SceneArtifact.decodeView(SceneArtifact.encode(data)).parts[0].threads;
    check(threaded != null && threaded.length == 1 && threaded[0].faceName == thread.faceName
      && threaded[0].faceIndex == 7 && threaded[0].length == 20 && threaded[0].origin[2] == 6
      && threaded[0].direction[2] == -1 && threaded[0].ringAtEnd && !threaded[0].ringAtStart,
      "named thread interval and frame round trip");
    check(threaded != null && threaded[0].spec.starts == 2 && threaded[0].spec.pitch == 1
      && threaded[0].spec.hand == thread.spec.hand,
      "nominal thread facts round trip without a kernel");
    thread.faceIndex = 8;
    rejects(() -> SceneArtifact.encode(data), "thread must reference a base face range");
    thread.faceIndex = 7;
    thread.direction = [1, 0, 0];
    rejects(() -> SceneArtifact.encode(data), "thread frame must have perpendicular axes");
    thread.direction = [0, 0, -1];
    thread.origin[0] = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "thread frame must be finite");
    thread.origin[0] = 4;
    thread.length = 0;
    rejects(() -> SceneArtifact.encode(data), "thread display interval must be positive");
    thread.length = 20;
    thread.spec.pitch = 0;
    rejects(() -> SceneArtifact.encode(data), "nominal thread pitch must be positive");
    thread.spec.pitch = 1;
    // Cosmetic surface details (knurling, a scale) ride beside the threads and are validated the same way.
    var detail:materia.project.SurfaceDetailRenderData = {
      faceName: "wheel:side(seg.2)",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.KNURL,
      origin: [0, 0, 17],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 9,
      radius: 24.5,
      count: 120,
      depth: 0.5,
      numberedEvery: 0,
      surface: 9,
      radiusEnd: 24.5,
      width: 0.0,
      height: 0.0,
      source: "",
      profile: "",
      channel: "",
      round: false,
      bindings: []
    };
    data.parts[0].details = [detail];
    var detailed = SceneArtifact.decodeView(SceneArtifact.encode(data)).parts[0].details;
    check(detailed != null && detailed.length == 1 && detailed[0].faceName == detail.faceName
      && detailed[0].count == 120
      && detailed[0].depth == 0.5 && detailed[0].length == 9 && detailed[0].origin[2] == 17 && detailed[0].surface == 9,
      "surface detail round trips");
    detail.faceIndex = 8;
    rejects(() -> SceneArtifact.encode(data), "a surface detail must reference a base face range");
    detail.faceIndex = 7;
    detail.count = 1;
    rejects(() -> SceneArtifact.encode(data), "a surface detail needs at least two teeth or divisions");
    detail.count = 120;
    detail.direction = [1, 0, 0];
    rejects(() -> SceneArtifact.encode(data), "a surface detail frame must have perpendicular axes");
    detail.direction = [0, 0, 1];
    // A live display on a planar face rides the same way: a size and the source that fills it.
    var display:materia.project.SurfaceDetailRenderData = {
      faceName: "glass:box.+z",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY,
      origin: [0, 0, -3],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 29.49,
      radius: 28.505,
      count: 2,
      depth: 0.0,
      numberedEvery: 0,
      surface: 29.49,
      radiusEnd: 28.505,
      width: 57.01,
      height: 29.49,
      source: "pendant-oled",
      profile: "hobber",
      channel: "start",
      round: true,
      bindings: [{signal: "axis", joint: "selectors/axis/position"}]
    };
    data.parts[0].details = [display];
    var shown = SceneArtifact.decodeView(SceneArtifact.encode(data)).parts[0].details;
    check(shown != null && shown.length == 1
      && shown[0].kind == materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY && shown[0].width == 57.01
      && shown[0].height == 29.49 && shown[0].source == "pendant-oled" && shown[0].profile == "hobber"
      && shown[0].bindings.length == 1 && shown[0].bindings[0].joint == "selectors/axis/position",
      "a display round trips with its size, source, profile and bindings");
    check(shown != null && shown[0].channel == "start" && shown[0].round,
      "a display round trips with its channel and its shape");
    display.source = "";
    rejects(() -> SceneArtifact.encode(data), "a display needs a source");
    display.source = "pendant-oled";
    display.bindings = [{signal: "axis", joint: ""}];
    rejects(() -> SceneArtifact.encode(data), "a binding needs a joint");
    display.bindings = [{signal: "axis", joint: "selectors/axis/position"}];
    display.width = 0;
    rejects(() -> SceneArtifact.encode(data), "a display needs a positive size");
    data.parts[0].details = new Array<materia.project.SurfaceDetailRenderData>();
    SceneScrewTests.namedFace(data, thread);
    data.parts[0].threads = new Array<materia.project.ThreadRenderData>();
    data.parts[0].faceRanges.truncate(0);
    data.project = {variant: "fixture", dynamicParts: ["part"], motions: []};
    var bundled = SceneArtifact.decode(SceneArtifact.encode(data));
    check(bundled.project != null && bundled.project.variant == "fixture" && bundled.project.dynamicParts[0] == "part",
      "published project variant and dynamic parts round trip");
    var project = data.project;
    if (project == null) throw "The fixture has no project settings";
    project.dynamicParts = ["missing"];
    rejects(() -> SceneArtifact.encode(data), "project settings reject unknown dynamic parts");
    data.project = null;
    var moving = SceneArtifact.decode(encoded);
    moving.parts[0].id = "body";
    moving.assemblyDefinition = definition();
    var publishedMotion:materia.project.SceneArtifact.SceneArtifactProject = {
      dynamicParts: ["arm"],
      motions: [{
        joint: "hinge",
        loop: true,
        keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.25}, {time: 2.0, position: 0.0}]
      }]
    };
    moving.project = publishedMotion;
    var moved = SceneArtifact.decode(SceneArtifact.encode(moving));
    var movedProject:materia.project.SceneArtifact.SceneArtifactProject = cast moved.project;
    check(movedProject.motions[0].joint == "hinge" && movedProject.motions[0].keys[1].position == 0.25,
      "published joint motion round trips");
    publishedMotion.motions[0].joint = "missing";
    rejects(() -> SceneArtifact.encode(moving), "project settings reject unknown joints");
    publishedMotion.motions[0].joint = "hinge";
    publishedMotion.motions[0].keys[2].position = 0.3;
    rejects(() -> SceneArtifact.encode(moving), "project settings reject discontinuous loops");
    var restored = SceneArtifact.decode(encoded);
    check(restored.parts[0].id == "part", "scene part round trip");
    var inertia = restored.parts[0].physicalInertiaKgM2;
    check(restored.parts[0].physicalMassKg == 2.4 && restored.parts[0].physicalMassDeclared == true
      && inertia != null && inertia[0] == 0.2 && inertia[8] == 0.4,
      "resolved physical mass and inertia round trip");
    var appearance = restored.parts[0].appearance;
    check(appearance != null && appearance.finish == "machined-steel", "scene appearance round trip");
    check(restored.recipeDocument == "cube", "scene source round trip");
    check(restored.parts[0].faceDescriptors == "[{\"index\":0}]", "scene face descriptors round trip");
    var diagnostics = restored.recipeDiagnostics;
    check(diagnostics != null && diagnostics[0] == "ok", "scene diagnostics round trip");
    var truncated = Bytes.alloc(10);
    truncated.blit(0, encoded, 0, 10);
    rejects(() -> SceneArtifact.decode(truncated), "truncated scene");
    var previousVersion = Bytes.alloc(encoded.length);
    previousVersion.blit(0, encoded, 0, encoded.length);
    previousVersion.setInt32(4, SceneArtifact.VERSION - 1);
    rejects(() -> SceneArtifact.decode(previousVersion), "previous scene version is rejected");
    var invalidScale = Bytes.alloc(encoded.length);
    invalidScale.blit(0, encoded, 0, encoded.length);
    invalidScale.setDouble(8, -1);
    rejects(() -> SceneArtifact.decode(invalidScale), "invalid scene unit scale");
    var borrowed = SceneArtifact.decodeView(encoded);
    check(borrowed.parts[0].vertices.getDouble(24) == restored.parts[0].vertices.getDouble(24),
      "borrowed mesh matches copied decoding");
    check(borrowed.recipeDocument == restored.recipeDocument
      && borrowed.parts[0].faceDescriptors == restored.parts[0].faceDescriptors,
      "borrowed metadata round trip");
    borrowed.parts[0].vertices.setDouble(24, 2);
    check(SceneArtifact.decode(encoded).parts[0].vertices.getDouble(24) == 2,
      "borrowed meshes retain and share source storage");
    check(restored.parts[0].vertices.getDouble(24) == 1, "ordinary decoding owns independent mesh buffers");
    borrowed.parts[0].vertices.setDouble(24, Math.NaN);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects nonfinite vertices");
    borrowed.parts[0].vertices.setDouble(24, 1);
    borrowed.parts[0].indices.setInt32(0, -1);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects invalid indices");
    borrowed.parts[0].indices.setInt32(0, 0);
    for (length in [0, 3, 7, 15, encoded.length - 1]) {
      var short = Bytes.view(encoded, 0, length);
      rejects(() -> SceneArtifact.decode(short), "copied decoder rejects truncation");
      rejects(() -> SceneArtifact.decodeView(short), "borrowed decoder rejects truncation");
    }
    var original = definition();
    var beforeValidation = AssemblyDefinitionCodec.encode(original);
    AssemblyDefinitionCodec.validate(original);
    AssemblyDefinitionCodec.validateState(original,
      {schemaVersion: AssemblyDefinitionCodec.VERSION, definition: original.id, jointCoordinates: [], rootPoses: []});
    check(AssemblyDefinitionCodec.encode(original) == beforeValidation, "validation leaves its input unchanged");
    check(materia.assembly.AssemblyDefinitionFlattener.flattenView(original) == original,
      "flat read-only view borrows the definition");
    var independent = materia.assembly.AssemblyDefinitionFlattener.flatten(original);
    independent.id = "edited";
    check(original.id == "fixture", "flatten still returns an independent editable copy");
    var nestedAssemblies = [{
      id: "unit",
      definitions: original.definitions,
      occurrences: original.occurrences,
      joints: original.joints
    }];
    var nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: [{id: "cell", definition: "unit", assembly: "unit", initialPose: AssemblyFrames.identity()}],
      assemblies: nestedAssemblies
    };
    var nestedBefore = AssemblyDefinitionCodec.encode(nested);
    var expanded = materia.assembly.AssemblyDefinitionFlattener.flattenView(nested);
    check(expanded != nested && expanded.occurrences[0].id == "cell/base", "nested views still expand members");
    check(AssemblyDefinitionCodec.encode(nested) == nestedBefore, "nested view leaves its source unchanged");
    nestedAssemblies[0].joints[0].parent = "missing";
    rejects(() -> AssemblyDefinitionCodec.validate(nested), "nested views still reject missing joint members");

    var sheetScene = SceneArtifact.decode(encoded);
    sheetScene.parts[0].id = "body";
    var sheetDef = definition();
    sheetDef.joints = [];
    sheetScene.assemblyDefinition = sheetDef;
    var sheetProject:materia.project.SceneArtifact.SceneArtifactProject = {dynamicParts: ["arm"], motions: []};
    sheetScene.project = sheetProject;
    var points = [{x: 0.0, y: 0.0}, {x: 10.0, y: 0.0}, {x: 10.0, y: 20.0}, {x: 0.0, y: 20.0}];
    var stock:materia.project.SceneArtifactSheet = {
      occurrence: "arm",
      maximumErrorMm: 0.05,
      initialAngles: [],
      graph: {
        version: materia.sheetmetal.SheetDefinition.SheetDefinitions.VERSION,
        thickness: 1.0,
        placement: AssemblyFrames.identity(),
        material: {
          id: "steel",
          kFactors: [{ratio: 0.0, k: 0.33}],
          process: null,
          mechanical: {uts: 400, yield: 250, youngs: 205000},
          defaultRadiusRatio: null,
          minRadiusRatio: null,
          grainAngle: null
        },
        walls: [{
          id: 1,
          outline: {
            loops: [[for (i in 0...4) SheetSegmentDefinition.Line(points[i], points[(i + 1) % 4])]],
            identities: [["a", "b", "c", "d"]],
            origins: [[
              BoundaryOrigin.Authored,
              BoundaryOrigin.Authored,
              BoundaryOrigin.Authored,
              BoundaryOrigin.Authored
            ]]
          }
        }],
        bends: [],
        rips: []
      }
    };
    sheetScene.sheets = [stock];
    var sheetBytes = SceneArtifact.encode(sheetScene);
    var sheetCopy = SceneArtifact.decode(sheetBytes), sheetView = SceneArtifact.decodeView(sheetBytes);
    var copySheets = sheetCopy.sheets, viewSheets = sheetView.sheets;
    check(copySheets != null && copySheets[0].occurrence == "arm" && copySheets[0].graph.thickness == 1,
      "typed authored sheet metadata round trips with its occurrence");
    check(viewSheets != null && copySheets != null && JsonWire.encode(viewSheets) == JsonWire.encode(copySheets),
      "borrowed scene decoding retains the same typed authored sheet records");
    sheetScene.sheets = [stock, stock];
    rejects(() -> SceneArtifact.encode(sheetScene), "duplicate sheet occurrence");
    sheetScene.sheets = [stock];
    stock.occurrence = "missing";
    rejects(() -> SceneArtifact.encode(sheetScene), "unknown sheet occurrence");
    stock.occurrence = "arm";
    sheetProject.dynamicParts = [];
    rejects(() -> SceneArtifact.encode(sheetScene), "sheet stock cannot be static");
    sheetProject.dynamicParts = ["arm"];
    sheetDef.joints = definition().joints;
    rejects(() -> SceneArtifact.encode(sheetScene), "sheet stock cannot be a joint member");
    sheetDef.joints = [];
    stock.maximumErrorMm = Math.NaN;
    rejects(() -> SceneArtifact.encode(sheetScene), "sheet patch resolution must be finite");
    stock.maximumErrorMm = 0.05;
    stock.initialAngles = [{bend: 99, angle: 0.2}];
    rejects(() -> SceneArtifact.encode(sheetScene), "actual sheet angle must name an authored bend");
    stock.initialAngles = [];
    stock.graph.version = 0;
    rejects(() -> SceneArtifact.encode(sheetScene), "old authored sheet graph format is rejected");
    stock.graph.version = materia.sheetmetal.SheetDefinition.SheetDefinitions.VERSION;

    data.parts.push(data.parts[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate scene part ID");
    data.parts.pop();
    data.parts[0].indices.setInt32(0, 99);
    rejects(() -> SceneArtifact.encode(data), "out of range mesh index");
    data.parts[0].indices.setInt32(0, 0);

  }

  /** A mobile base names its robot's wheel joints and carries positive dimensions and limits. */
  /** Saved machine metadata stays typed, including nested output events and contact filters. */
  static function machineMetadata():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var surface:materia.project.SceneContactSurface = {
      friction: [0.3, 0, 0],
      frictionDimensions: 3,
      contactTimeConstant: 0.002,
      contactDampingRatio: 1,
      filter: materia.project.SceneContactFilter.PairsAndEnvironment
    };
    var contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [{occurrence: "arm",
      surface: surface}];
    var motion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: [],
      contacts: contacts,
      program: {axes: ["hinge"], waypoints: [[0.2]], loop: true},
      virtualDevice: true
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "Body",
        red: 0.2,
        green: 0.3,
        blue: 0.4,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: definition(),
      machineMotion: motion
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (restored == null) throw "Machine metadata disappeared";
    var restoredProgram = restored.program, restoredContacts = restored.contacts;
    if (restoredProgram == null || restoredContacts == null) throw "Machine metadata disappeared";
    near(restoredProgram.waypoints[0][0], 0.2, "typed axis waypoint round trip");
    check(restored.virtualDevice == true, "typed virtual axis device round trip");
    check(restoredContacts[0].surface.filter == materia.project.SceneContactFilter.PairsAndEnvironment,
      "typed hull contact filter round trip");
    near(restoredContacts[0].surface.contactTimeConstant, 0.002, "typed hull compliance round trip");
    motion.program = null;
    motion.virtualDevice = false;
    var digital:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 2,
      loop: false,
      events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: 1.5, channel: "valve/A", value: false}]
    };
    motion.digitalProgram = digital;
    var saved = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (saved == null) throw "Digital program disappeared";
    var savedProgram = saved.digitalProgram;
    if (savedProgram == null) throw "Digital program disappeared";
    check(savedProgram.events[1].channel == "valve/A" && !savedProgram.events[1].value,
      "typed digital terminal output round trip");
    near(savedProgram.durationSec, 2, "typed digital duration round trip");
    contacts.push(contacts[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate hull contact occurrence");
    contacts.pop();
    contacts[0].occurrence = "absent";
    rejects(() -> SceneArtifact.encode(data), "unknown hull contact occurrence");
    contacts[0].occurrence = "arm";
    surface.frictionDimensions = 2;
    rejects(() -> SceneArtifact.encode(data), "unsupported contact friction dimensions");
    surface.frictionDimensions = 3;
    surface.contactTimeConstant = -1;
    rejects(() -> SceneArtifact.encode(data), "negative contact compliance");
    surface.contactTimeConstant = 0.002;
    digital.events[1].timeSec = 0.05;
    rejects(() -> SceneArtifact.encode(data), "digital events out of order");
    digital.events[1].timeSec = 2;
    rejects(() -> SceneArtifact.encode(data), "digital terminal event at program end");
    digital.events[1].timeSec = 0.1;
    rejects(() -> SceneArtifact.encode(data), "digital output assigned twice at one time");
    digital.events[1].timeSec = 1.5;
    motion.program = {axes: ["hinge"], waypoints: [[0.2]], loop: false};
    rejects(() -> SceneArtifact.encode(data), "axis and digital program execution conflict");
    motion.program = null;
    motion.digitalProgram = null;
    var pressAssembly = definition(), frame = AssemblyFrames.identity();
    pressAssembly.joints[0].type = AssemblyJointType.Prismatic;
    pressAssembly.joints[0].limits.upper = 300;
    for (id in ["depth", "X"]) {
      pressAssembly.occurrences.push({id: id, definition: "body", initialPose: frame});
      pressAssembly.joints.push({
        id: id,
        type: AssemblyJointType.Prismatic,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: id,
        childConnector: "pin",
        axis: {x: 0.0, y: 0.0, z: 1.0},
        limits: {lower: 0.0, upper: 300.0, velocity: null, effort: null},
        defaultValue: 0.0
      });
    }
    pressAssembly.sensors = [for (id in ["top", "left", "right"]) {
      id: id, kind: "joint_switch", joint: "hinge", windowLower: -0.1, windowUpper: 0.1, hysteresis: 0.001
    }];
    data.assemblyDefinition = pressAssembly;
    var press:materia.project.SceneArtifact.SceneArtifactPressBrake = {
      ramJoint: "hinge",
      depthAxis: "depth",
      gaugeX: "X",
      topSwitch: "top",
      fingerSwitches: ["left", "right"],
      steps: [{station: "V12", gaugeXmm: 150, gaugeRmm: 0, clampTravelMm: 78.5, depthTravelMm: 83, withdrawalMm: 20}],
      positionToleranceMm: 0.05,
      requestTimeoutSeconds: 20,
      releaseTravelMm: 0.5,
      releaseClosingForceN: 5000
    };
    motion.pressBrake = press;
    var pressSaved = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (pressSaved == null || pressSaved.pressBrake == null) throw "Press controller disappeared";
    var savedPress = pressSaved.pressBrake;
    if (savedPress == null) throw "Press controller disappeared";
    near(savedPress.steps[0].depthTravelMm, 83, "typed press depth round trip");
    check(savedPress.extraction == null && savedPress.steps[0].holdAfterDecompression != true,
      "legacy press programs retain full opening without extraction wiring");
    press.steps[0].holdAfterDecompression = true;
    rejects(() -> SceneArtifact.encode(data), "hold mode requires measured extraction capability");
    press.extraction = {stationarySpeedMmPerSecond: 0.1, stationarySeconds: 0.02};
    var extractionSaved = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (extractionSaved == null || extractionSaved.pressBrake == null) throw "Extraction program disappeared";
    var savedExtractionPress = extractionSaved.pressBrake;
    if (savedExtractionPress == null || savedExtractionPress.extraction == null)
      throw "Extraction capability disappeared";
    var savedLimits = savedExtractionPress.extraction;
    if (savedLimits == null) throw "Extraction limits disappeared";
    check(savedExtractionPress.steps[0].holdAfterDecompression == true,
      "press-owned extraction mode and measured standstill capability round trip");
    near(savedLimits.stationarySeconds, 0.02, "standstill duration round trip");
    press.extraction = {stationarySpeedMmPerSecond: 0, stationarySeconds: 0.02};
    rejects(() -> SceneArtifact.encode(data), "extraction speed tolerance must be positive");
    press.extraction = {stationarySpeedMmPerSecond: 0.1, stationarySeconds: -1};
    rejects(() -> SceneArtifact.encode(data), "extraction dwell must be positive");
    press.extraction = null;
    press.steps[0].holdAfterDecompression = false;
    press.fingerSwitches[1] = "left";
    rejects(() -> SceneArtifact.encode(data), "press needs independent registration switches");
    press.fingerSwitches[1] = "right";
    press.depthAxis = "hinge";
    rejects(() -> SceneArtifact.encode(data), "press cannot alias ram and depth ownership");
    press.depthAxis = "depth";
    press.steps[0].depthTravelMm = 78;
    rejects(() -> SceneArtifact.encode(data), "press depth must follow clamp travel");
    press.steps[0].depthTravelMm = 83;
    press.steps[0].gaugeRmm = 1;
    rejects(() -> SceneArtifact.encode(data), "press cannot program an absent R axis");
    press.steps[0].gaugeRmm = 0;
    pressAssembly.occurrences.push({id: "R", definition: "body", initialPose: frame});
    pressAssembly.joints.push({
      id: "R",
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: "base",
      parentConnector: "pin",
      child: "R",
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: -25.0, upper: 120.0, velocity: null, effort: null},
      defaultValue: 0.0
    });
    press.gaugeR = "R";
    press.steps[0].gaugeRmm = -18.5;
    rejects(() -> SceneArtifact.encode(data), "negative gauge R needs its tooling clearance datum");
    press.gaugeClearanceRmm = 4.5;
    var lowMotion = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (lowMotion == null || lowMotion.pressBrake == null) throw "Press R axis disappeared";
    var lowGauge = lowMotion.pressBrake;
    check(lowGauge.gaugeClearanceRmm == 4.5 && lowGauge.steps[0].gaugeRmm == -18.5,
      "below-datum gauge registration and safe clearance survive round trip");
    press.steps[0].gaugeRmm = -25.1;
    rejects(() -> SceneArtifact.encode(data), "negative gauge R respects the physical lower stop");
    press.steps[0].gaugeRmm = -18.5;
    press.gaugeClearanceRmm = 120.1;
    rejects(() -> SceneArtifact.encode(data), "gauge clearance respects the physical upper stop");
    press.gaugeClearanceRmm = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "gauge clearance must be finite");
    press.gaugeClearanceRmm = null;
    press.gaugeR = null;
    press.steps[0].gaugeRmm = 0;
    pressAssembly.joints.pop();
    pressAssembly.occurrences.pop();
    motion.digitalProgram = digital;
    rejects(() -> SceneArtifact.encode(data), "press cannot share hydraulic output authority");
    motion.digitalProgram = null;
    press.controllerId = "absent";
    rejects(() -> SceneArtifact.encode(data), "press cannot name an absent cabinet");
    press.controllerId = null;
    press.steps[0].gaugeXmm = 290;
    rejects(() -> SceneArtifact.encode(data), "press withdrawal must fit bounded backgauge travel");
    press.steps[0].gaugeXmm = 150;
    press.controllerId = "press";
    data.controllers = [{
      id: "press",
      kind: CabinetKind.PressBrake,
      joints: ["hinge", "depth", "X"],
      sensors: ["top", "left", "right"],
      channels: [],
      analogChannels: []
    }];
    data.signals = [];
    var pressCtrls = data.controllers;
    if (pressCtrls != null) {
      pressCtrls[0].kind = CabinetKind.Cnc;
      rejects(() -> SceneArtifact.encode(data), "press program requires its press-brake cabinet kind");
      pressCtrls[0].kind = CabinetKind.PressBrake;
    }
    var cabinetPress = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    check(cabinetPress != null && cabinetPress.pressBrake != null && cabinetPress.pressBrake.controllerId == "press",
      "press controller ownership round trip");
    var pressControllers = data.controllers;
    if (pressControllers != null) {
      pressControllers[0].joints = ["hinge", "depth"];
      pressControllers.push({
        id: "robot",
        kind: CabinetKind.Robot,
        joints: ["X"],
        sensors: [],
        channels: [],
        analogChannels: []
      });
    }
    rejects(() -> SceneArtifact.encode(data), "press cannot drive another cabinet's gauge axis");
  }

  static function mobileBase():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var frame = AssemblyFrames.identity();
    function wheel(id:String,
        child:String, type:AssemblyJointType):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: "chassis",
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: {x: 0.0, y: 1.0, z: 0.0},
          limits: {lower: null, upper: null, velocity: 10.0, effort: 1.0},
          defaultValue: 0.0
        };
    var robot:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "robot",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "chassis",
        "left",
        "right",
        "mast"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        wheel("wheel_l", "left", AssemblyJointType.Continuous),
        wheel("wheel_r", "right", AssemblyJointType.Continuous),
        wheel("lift", "mast", AssemblyJointType.Prismatic)
      ]
    };
    var base:materia.project.SceneArtifact.SceneArtifactMobileBase = {
      leftWheel: "wheel_l",
      rightWheel: "wheel_r",
      wheelRadius: 0.075,
      trackWidth: 0.3,
      maxLinearSpeed: 0.8,
      maxAngularSpeed: 2.0,
      maxLinearAcceleration: 0.5,
      maxAngularAcceleration: 1.5,
      footprintLength: 0.6,
      footprintWidth: 0.44
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: robot,
      mobileBase: base
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).mobileBase;
    if (restored == null) throw "mobile base round trip lost the base";
    check(restored.leftWheel == "wheel_l" && restored.rightWheel == "wheel_r" && restored.wheelRadius == 0.075
      && restored.trackWidth == 0.3 && restored.maxAngularAcceleration == 1.5 && restored.footprintWidth == 0.44,
      "mobile base round trip");
    robot.occurrences.push({id: "battery", definition: "body", initialPose: frame});
    robot.occurrences.push({id: "charger", definition: "body", initialPose: frame});
    base.energy = {
      initialChargeFraction: 1.0,
      batteryOccurrence: "battery",
      nominalVolts: 48,
      capacityWh: 25000,
      fullVoltage: 54.6,
      emptyVoltage: 40,
      cutoffVoltage: 42,
      internalResistanceOhms: 0.02,
      maxDischargeCurrentA: 250,
      maxChargePowerW: 5000,
      chargeEfficiency: 0.95,
      inverterContinuousWatts: 10000,
      inverterEfficiency: 0.92,
      armSupplyEfficiency: 0.95,
      driveSupplyEfficiency: 0.95,
      computerSupplyEfficiency: 0.95,
      armDriveEfficiency: 0.72,
      driveMotorEfficiency: 0.68,
      driveGearEfficiency: 0.9,
      computerLoadWatts: 120,
      chargerOccurrence: "charger",
      chargerPowerWatts: 3000,
      dockPose: {x: -3.35, y: 0, yaw: Math.PI / 2},
      dockPositionToleranceMeters: 0.015,
      dockHeadingToleranceRadians: 0.02
    };
    var energyRestored = SceneArtifact.decode(SceneArtifact.encode(data)).mobileBase;
    if (energyRestored == null || energyRestored.energy == null) throw "mobile battery profile round trip lost data";
    check(energyRestored.energy.batteryOccurrence == "battery"
      && energyRestored.energy.chargerOccurrence == "charger" && energyRestored.energy.capacityWh == 25000
      && energyRestored.energy.inverterContinuousWatts == 10000 && energyRestored.energy.inverterEfficiency == 0.92
      && energyRestored.energy.dockPose.yaw == Math.PI / 2 && energyRestored.energy.dockPositionToleranceMeters == 0.015
      && energyRestored.energy.dockHeadingToleranceRadians == 0.02 && energyRestored.energy.initialChargeFraction == 1,
      "mobile battery, conversion and CAD dock profile round trip");
    var energy = base.energy;
    if (energy == null) throw "The mobile base fixture has no energy profile";
    energy.batteryOccurrence = "missing";
    rejects(() -> SceneArtifact.encode(data), "mobile energy profile with no battery occurrence");
    energy.batteryOccurrence = "battery";
    energy.dockPositionToleranceMeters = 0;
    rejects(() -> SceneArtifact.encode(data), "mobile energy profile with no physical dock alignment tolerance");
    energy.dockPositionToleranceMeters = 0.015;
    energy.dockHeadingToleranceRadians = Math.PI / 2;
    rejects(() -> SceneArtifact.encode(data), "mobile energy profile with unbounded dock heading tolerance");
    energy.dockHeadingToleranceRadians = 0.02;
    data.mobileBase = base;
    base.rightWheel = "lift";
    rejects(() -> SceneArtifact.encode(data), "mobile base wheel on a sliding joint");
    base.rightWheel = "wheel_l";
    rejects(() -> SceneArtifact.encode(data), "mobile base with one wheel twice");
    base.rightWheel = "missing";
    rejects(() -> SceneArtifact.encode(data), "mobile base wheel outside the assembly");
    base.rightWheel = "wheel_r";
    base.trackWidth = 0;
    rejects(() -> SceneArtifact.encode(data), "mobile base without a track");
    base.trackWidth = 0.3;
    base.footprintWidth = null;
    rejects(() -> SceneArtifact.encode(data), "mobile base footprint with one side");
    base.footprintWidth = 0.44;
    // A robot in a scene of its own: its subtree, where it stands, and where it drives.
    base.robot = "missing";
    rejects(() -> SceneArtifact.encode(data), "mobile base robot subtree without occurrences");
    base.robot = null;
    base.origin = {x: 1.0, y: -0.5, yaw: 0.25};
    var jointTargets = [{joint: "lift", position: 0.02}];
    var jointStep:materia.project.SceneArtifact.SceneArtifactMissionStep = {
      kind: "moveJoints",
      at: {occurrence: "mast", connector: "pin"},
      joints: jointTargets
    };
    var prediction:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [jointStep],
      expectedDurationSeconds: 12.5
    };
    data.missions = [prediction];
    var timedMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var timedMission = timedMissions == null ? null : timedMissions[0];
    check(timedMission != null && timedMission.expectedDurationSeconds == 12.5,
      "mission prediction survives artifact round trip");
    for (invalid in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      prediction.expectedDurationSeconds = invalid;
      rejects(() -> SceneArtifact.encode(data), "mission rejects an invalid duration prediction");
    }
    prediction.expectedDurationSeconds = null;
    var jointBackMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var jointBack = jointBackMissions == null ? null : jointBackMissions[0];
    var jointBackJoints = jointBack == null ? null : jointBack.steps[0].joints;
    check(jointBackJoints != null
      && jointBackJoints[0].position == 0.02 && jointBackJoints[0].joint == "lift",
      "absolute joint mission round trip in metres");
    jointStep.configuration = {shoulder: "front", elbow: "up", wrist: "no-flip", turns: [0, 0, 0, 0, 0, 2]};
    var pinnedMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var pinnedMission = pinnedMissions == null ? null : pinnedMissions[0];
    if (pinnedMission == null || pinnedMission.steps[0].configuration == null) throw "Mission configuration was lost";
    var restoredPin:materia.project.SceneArtifact.SceneArtifactArmConfiguration =
      cast pinnedMission.steps[0].configuration;
    var restoredTurns:Array<Int> = cast restoredPin.turns;
    check(restoredTurns[5] == 2, "mission configuration and physical turns round trip");
    var authoredPin:materia.project.SceneArtifact.SceneArtifactArmConfiguration = cast jointStep.configuration;
    authoredPin.turns = [0];
    rejects(() -> SceneArtifact.encode(data), "mission rejects malformed configuration turns");
    authoredPin.turns = null;
    authoredPin.shoulder = "left";
    rejects(() -> SceneArtifact.encode(data), "mission rejects an unknown shoulder configuration");
    jointStep.configuration = null;
    jointTargets.push({joint: "lift", position: 0.03});
    rejects(() -> SceneArtifact.encode(data), "joint mission repeats a joint");
    jointTargets.pop();
    jointTargets[0].joint = "missing";
    rejects(() -> SceneArtifact.encode(data), "joint mission names an unknown joint");
    jointTargets[0].joint = "lift";
    jointTargets[0].position = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "joint mission targets a nonfinite position");
    jointTargets[0].position = 0.02;
    robot.joints[2].limits.upper = 10.0;
    rejects(() -> SceneArtifact.encode(data), "joint mission respects millimetre mechanical limits");
    robot.joints[2].limits.upper = null;
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      loop: true,
      steps: [{kind: "goTo", pose: {x: 2.0, y: 1.0, yaw: Math.PI}}, {kind: "goTo", pose: {x: 0.0, y: 0.0, yaw: 0.0}}]
    };
    data.missions = [mission];
    var decoded = SceneArtifact.decode(SceneArtifact.encode(data));
    var placed = decoded.mobileBase, decodedMissions = decoded.missions;
    var restoredMission = decodedMissions == null ? null : decodedMissions[0];
    if (placed == null
      || placed.origin == null || restoredMission == null) throw "mobile base mission round trip lost data";
    var firstPose:materia.project.SceneArtifact.SceneArtifactFloorPose = cast restoredMission.steps[0].pose;
    var origin:materia.project.SceneArtifact.SceneArtifactFloorPose = cast placed.origin;
    check(origin.yaw == 0.25 && restoredMission.steps.length == 2
      && restoredMission.steps[0].kind == "goTo" && firstPose.yaw == Math.PI && restoredMission.loop == true,
      "mobile base origin and mission round trip");
    var secondPose:materia.project.SceneArtifact.SceneArtifactFloorPose = cast mission.steps[1].pose;
    secondPose.y = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "mission pose that is not finite");
    secondPose.y = 0.0;
    mission.steps[1].kind = "fly";
    rejects(() -> SceneArtifact.encode(data), "mission step of an unknown kind");
    mission.steps[1].kind = "goTo";
    // Picking and placing name connectors of occurrences, and the tool that holds.
    mission.steps.push({kind: "pick", at: {occurrence: "mast", connector: "pin"}, yaw: 0.3, toolYaw: Math.PI / 2});
    rejects(() -> SceneArtifact.encode(data), "picking mission without a suction tool");
    var robotTools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = [{
      kind: "suction",
      members: ["chassis"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "chassis", connector: "pin"},
      suctionContacts: [{occurrence: "chassis", connector: "pin"}],
      channel: "tool/cup.enable",
      sensor: "tool/sensor.pressureSignal"
    }];
    data.robotTools = robotTools;
    var picked = SceneArtifact.decode(SceneArtifact.encode(data));
    var pickedMissions = picked.missions;
    var picking = pickedMissions == null ? null : pickedMissions[0], tools = picked.robotTools;
    if (picking == null || tools == null || picking.steps[2].at == null) throw "picking mission round trip lost data";
    var pickAt:materia.project.SceneArtifact.SceneArtifactPlace = cast picking.steps[2].at;
    check(pickAt.occurrence == "mast" && picking.steps[2].yaw == 0.3
      && picking.steps[2].toolYaw == Math.PI / 2 && tools.length == 1 && tools[0].channel == "tool/cup.enable"
      && tools[0].contact.connector == "pin" && tools[0].sensor == "tool/sensor.pressureSignal",
      "picking mission and tool round trip");
    var model = robotTools[0].suction;
    if (model == null) throw "suction fixture lost its ideal pressure model";
    model.sealedVacuumKpa = 60.0;
    model.pickupPressDepthMetres = 0.0;
    mission.steps[2].yaw = null;
    mission.steps[2].toolYaw = null;
    mission.steps[2].toolRotation = [1.0, 0.0, 0.0, 0.0];
    mission.steps[2].approachAxis = [0.0, 0.0, -1.0];
    var oriented = SceneArtifact.decode(SceneArtifact.encode(data));
    var orientedMissions = oriented.missions, orientedTools = oriented.robotTools;
    if (orientedMissions == null || orientedTools == null || orientedTools[0].suction == null)
      throw "oriented handling round trip lost its model";
    var orientedRot = orientedMissions[0].steps[2].toolRotation;
    var orientedAxis = orientedMissions[0].steps[2].approachAxis;
    var orientedSuction = orientedTools[0].suction;
    check(orientedRot != null && orientedRot[0] == 1.0 && orientedAxis != null && orientedAxis[2] == -1.0
      && orientedSuction != null && orientedSuction.sealedVacuumKpa == 60.0
      && orientedSuction.pickupPressDepthMetres == 0.0,
      "oriented handling retains its explicit seal model and approach");
    mission.steps[2].toolYaw = 0.0;
    rejects(() -> SceneArtifact.encode(data), "quaternion handling cannot also override yaw");
    mission.steps[2].toolYaw = null;
    mission.steps[2].toolRotation = [0.0, 0.0, 0.0, 2.0];
    rejects(() -> SceneArtifact.encode(data), "handling quaternion must be unit length");
    mission.steps[2].toolRotation = [1.0, 0.0, 0.0, 0.0];
    mission.steps[2].approachAxis = [0.0, 0.0, 0.0];
    rejects(() -> SceneArtifact.encode(data), "handling approach must be unit length");
    mission.steps[2].approachAxis = null;
    mission.steps[2].toolRotation = null;
    model.graspThresholdKpa = 60.0;
    rejects(() -> SceneArtifact.encode(data), "grasp threshold must be below sealed pressure");
    model.graspThresholdKpa = 40.0;
    model.pickupPressDepthMetres = -0.001;
    rejects(() -> SceneArtifact.encode(data), "pickup penetration cannot be negative");
    model.pickupPressDepthMetres = 0.0;
    mission.steps[2].yaw = 0.3;
    mission.steps[2].toolYaw = Math.PI / 2;
    robotTools.push({
      kind: "suction",
      members: ["mast"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "mast", connector: "pin"},
      suctionContacts: [{occurrence: "mast", connector: "pin"}],
      channel: "tool/cup2.enable"
    });
    mission.steps[2].tool = "tool/cup2.enable";
    var selectedMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var selectedTool = selectedMissions == null ? null : selectedMissions[0];
    check(selectedTool != null && selectedTool.steps[2].tool == "tool/cup2.enable",
      "handling mission can select one of multiple physical tools");
    mission.steps[2].tool = null;
    rejects(() -> SceneArtifact.encode(data), "multi-tool handling step must select a tool");
    mission.steps[2].tool = "tool/cup.enable";
    robotTools.pop();
    mission.steps[2].toolYaw = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "handling mission has a finite tool yaw");
    mission.steps[2].toolYaw = Math.PI / 2;
    mission.steps[1].toolYaw = 0.0;
    rejects(() -> SceneArtifact.encode(data), "non-handling mission cannot set a tool yaw");
    mission.steps[1].toolYaw = null;
    mission.steps.push({kind: "place", at: {occurrence: "mast", connector: "seat"}});
    rejects(() -> SceneArtifact.encode(data), "placing on a connector the occurrence lacks");
    mission.steps.pop();
    robotTools[0].contact.connector = "nowhere";
    rejects(() -> SceneArtifact.encode(data), "suction tool touching with a missing connector");
    robotTools[0].contact.connector = "pin";
    robotTools.push({
      kind: "suction",
      members: ["mast"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "mast", connector: "pin"},
      suctionContacts: [{occurrence: "mast", connector: "pin"}],
      channel: "tool/cup.enable"
    });
    rejects(() -> SceneArtifact.encode(data), "two tools on one channel");
    robotTools.pop();
    mission.steps.pop();
    data.robotTools = null;
    // Sensors name the connector they scan from.
    var robotSensors:Array<materia.project.SceneArtifact.SceneArtifactRobotSensor> = [{
      kind: "lidar",
      id: "chassis/scanner",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 10.0,
      lidar: {rayCount: 64, maxRange: 6.0}
    }];
    data.robotSensors = robotSensors;
    var sensed = SceneArtifact.decode(SceneArtifact.encode(data)).robotSensors;
    if (sensed == null || sensed.length != 1) throw "robot sensor round trip lost data";
    var sensedLidar = sensed[0].lidar;
    check(sensed[0].id == "chassis/scanner" && sensed[0].mount.connector == "pin"
      && sensedLidar != null && sensedLidar.rayCount == 64 && sensedLidar.maxRange == 6.0
      && sensed[0].updateRate == 10.0 && sensed[0].camera == null,
      "robot sensor round trip");
    robotSensors[0].mount.connector = "nowhere";
    rejects(() -> SceneArtifact.encode(data), "sensor mounted on a missing connector");
    robotSensors[0].mount.connector = "pin";
    robotSensors[0].lidar = {rayCount: 361, maxRange: 6.0};
    rejects(() -> SceneArtifact.encode(data), "sensor with more rays than a runtime reports");
    robotSensors[0].lidar = {rayCount: 64, maxRange: 6.0};
    robotSensors.push({
      kind: "lidar",
      id: "chassis/scanner",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 10.0,
      lidar: {rayCount: 64, maxRange: 6.0}
    });
    rejects(() -> SceneArtifact.encode(data), "two sensors with one id");
    robotSensors.pop();
    // A camera carries its pinhole model, and only a camera does.
    var cameraModel:materia.project.SceneArtifact.SceneArtifactCameraModel = {
      width: 640,
      height: 480,
      fx: 600,
      fy: 600,
      cx: 319.5,
      cy: 239.5,
      nearPlane: 0.05,
      farPlane: 2.0,
      imageNoise: 0.01,
      depthNoiseConstant: 0.0005,
      depthNoiseQuadratic: 0.001,
      depthQuantization: 0.0001
    };
    robotSensors.push({
      kind: "camera",
      id: "chassis/camera",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 5.0,
      camera: cameraModel
    });
    var seen = SceneArtifact.decode(SceneArtifact.encode(data)).robotSensors;
    var seenCamera = seen == null || seen.length != 2 ? null : seen[1].camera;
    check(seen != null && seenCamera != null && seenCamera.fx == 600 && seenCamera.cy == 239.5
      && seenCamera.depthNoiseQuadratic == 0.001 && seen[1].lidar == null,
      "camera sensor round trip");
    robotSensors[1].lidar = {rayCount: 64, maxRange: 6.0};
    rejects(() -> SceneArtifact.encode(data), "camera carrying a lidar model");
    robotSensors[1].lidar = null;
    robotSensors[1].camera = {
      width: 640,
      height: 480,
      fx: 0,
      fy: 600,
      cx: 319.5,
      cy: 239.5,
      nearPlane: 0.05,
      farPlane: 2.0,
      imageNoise: 0,
      depthNoiseConstant: 0,
      depthNoiseQuadratic: 0,
      depthQuantization: 0
    };
    rejects(() -> SceneArtifact.encode(data), "camera without a focal length");
    robotSensors.pop();
    var laser:materia.project.SceneArtifact.SceneArtifactLaser = {
      width: 256,
      height: 64,
      fovY: 0.6,
      nearMeters: 0.02,
      farMeters: 0.3,
      sheetNormal: [0, 0, 1],
      sheetOffsetMeters: 0,
      transverseAxis: [0, -1, 0],
      maxSurfaceStepMeters: 0.01,
      deliveryLatencySeconds: 0.02
    };
    robotSensors.push({
      kind: "laser",
      id: "chassis/profiler",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 50,
      laser: laser
    });
    var restoredSensors = SceneArtifact.decode(SceneArtifact.encode(data)).robotSensors;
    var restoredLaser = restoredSensors == null || restoredSensors.length != 2 ? null : restoredSensors[1].laser;
    check(restoredSensors != null && restoredSensors[1].kind == "laser" && restoredSensors[1].lidar == null
      && restoredLaser != null && restoredLaser.width == 256 && restoredLaser.height == 64
      && restoredLaser.sheetNormal[2] == 1 && restoredLaser.transverseAxis[1] == -1
      && restoredLaser.deliveryLatencySeconds == 0.02,
      "CAD laser mounting and metric calibration round trip");
    laser.width = 1;
    rejects(() -> SceneArtifact.encode(data), "Laser with invalid depth dimensions");
    laser.width = 256;
    laser.sheetNormal[0] = 0.1;
    rejects(() -> SceneArtifact.encode(data), "Laser sheet with a nonunit normal");
    laser.sheetNormal[0] = 0;
    laser.transverseAxis = [0, 0, 1];
    rejects(() -> SceneArtifact.encode(data), "Laser transverse axis outside its sheet");
    laser.transverseAxis = [0, -1, 0];
    robotSensors[1].lidar = {rayCount: 64, maxRange: 6.0};
    rejects(() -> SceneArtifact.encode(data), "Sensor carrying two kind payloads");
    robotSensors[1].lidar = null;
    laser.deliveryLatencySeconds = -0.01;
    rejects(() -> SceneArtifact.encode(data), "Laser delivery preceding capture");
    laser.deliveryLatencySeconds = 0.02;
    robotSensors.pop();
    // A robot zone's field is the union of its boxes, each a centre and three positive half extents.
    var zoneSensor:materia.assembly.AssemblyDefinition.AssemblySensor = {
      id: "chassis/zone",
      kind: "robot_zone",
      occurrence: "chassis",
      connector: "pin",
      zoneBoxes: [0, 0, 0, 10, 20, 30, 50, 0, 5, 5, 5, 5]
    };
    robot.sensors = [zoneSensor];
    var zoneDefinition = SceneArtifact.decode(SceneArtifact.encode(data)).assemblyDefinition;
    var zoneSensors = zoneDefinition == null ? null : zoneDefinition.sensors;
    var zoneBoxes = zoneSensors == null || zoneSensors.length != 1 ? null : zoneSensors[0].zoneBoxes;
    check(zoneBoxes != null && zoneBoxes.length == 12 && zoneBoxes[6] == 50 && zoneBoxes[11] == 5,
      "robot zone round trip keeps every box");
    zoneSensor.zoneBoxes = [0, 0, 0, 10, 20];
    rejects(() -> SceneArtifact.encode(data), "robot zone box of fewer than six numbers");
    zoneSensor.zoneBoxes = [0, 0, 0, 10, -20, 30];
    rejects(() -> SceneArtifact.encode(data), "robot zone box with a negative half extent");
    zoneSensor.zoneBoxes = null;
    rejects(() -> SceneArtifact.encode(data), "robot zone without boxes");
    robot.sensors = [{
      id: "chassis/presence",
      kind: "presence",
      occurrence: "chassis",
      connector: "pin",
      range: 0.02,
      zoneBoxes: [0, 0, 0, 1, 1, 1]
    }];
    rejects(() -> SceneArtifact.encode(data), "presence sensor with zone boxes");
    robot.sensors = [{id: "chassis/presence", kind: "presence", occurrence: "chassis", connector: "pin", range: 0.02}];
    data.controllers = [{
      id: "robotController",
      kind: CabinetKind.Robot,
      joints: ["wheel_l", "wheel_r", "lift"],
      sensors: ["chassis/presence"],
      channels: [],
      analogChannels: []
    }];
    data.signals = [];
    var localWaitMission:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "robotController",
      steps: [{kind: "waitFor", waitFor: {name: "chassis/presence", value: true, timeout: 1.0}}]
    };
    data.missions = [localWaitMission];
    var localSensorMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var localSensorMission = localSensorMissions == null ? null : localSensorMissions[0];
    var localSensorWaitName = "";
    if (localSensorMission != null && localSensorMission.steps.length > 0) {
      var localSensorWait = localSensorMission.steps[0].waitFor;
      if (localSensorWait != null) localSensorWaitName = localSensorWait.name;
    }
    check(localSensorWaitName == "chassis/presence", "robot mission can wait on a locally owned field sensor");
    var localInputWait = localWaitMission.steps[0].waitFor;
    if (localInputWait == null) throw "local sensor wait fixture was not retained";
    localInputWait.name = "unowned/presence";
    var unownedInput = refusal(() -> SceneArtifact.encode(data));
    check(unownedInput.indexOf("reads no input signal or sensor") >= 0,
      "robot mission cannot wait on an input owned by no signal or sensor");
    data.missions = [mission];
    data.controllers = null;
    data.signals = null;
    robot.sensors = null;
    data.mobileBase = null;
    rejects(() -> SceneArtifact.encode(data), "driving mission without a mobile base");
    data.mobileBase = base;
    data.missions = null;
    data.assemblyDefinition = null;
    rejects(() -> SceneArtifact.encode(data), "mobile base without its robot");
  }

  /** Each robot controller runs its own program with its own tools; programs meet only through wired signals. */
  static function perControllerPrograms():Void {
    var data = sceneData();
    data.parts[0].id = "body";
    var assembly = definition();
    var frame = AssemblyFrames.identity();
    for (id in ["arm2", "toolA", "toolB", "fixture"]) assembly.occurrences.push({
      id: id,
      definition: "body",
      initialPose: frame
    });
    assembly.joints.push({
      id: "hinge2",
      type: AssemblyJointType.Revolute,
      role: AssemblyJointRole.Tree,
      parent: "base",
      parentConnector: "pin",
      child: "arm2",
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    });
    for (mount in [["arm", "toolA"], ["arm2", "toolB"]]) assembly.joints.push({
      id: mount[1] + "-mount",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: mount[0],
      parentConnector: "pin",
      child: mount[1],
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    data.assemblyDefinition = assembly;
    data.controllers = [
      {id: "handler", kind: CabinetKind.Robot, joints: ["hinge"], sensors: [], channels: ["placed"],
        analogChannels: []},
      {id: "driver", kind: CabinetKind.Robot, joints: ["hinge2"], sensors: [], channels: [], analogChannels: []}
    ];
    data.signals = [{
      name: "placed",
      analog: false,
      from: {controller: "handler", port: "placed"},
      to: {controller: "driver", port: "placed"}
    }];
    var programTools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = [
      {
        kind: "suction",
        members: ["toolA"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolA", connector: "pin"},
        suctionContacts: [{occurrence: "toolA", connector: "pin"}],
        channel: "grip-a"
      },
      {
        kind: "suction",
        members: ["toolB"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolB", connector: "pin"},
        suctionContacts: [{occurrence: "toolB", connector: "pin"}],
        channel: "grip-b"
      }
    ];
    data.robotTools = programTools;
    materia.project.SceneArtifact.assignToolControllers(data);
    check(programTools[0].controller == "handler" && programTools[1].controller == "driver",
      "Each tool belongs to the controller whose arm carries it");
    var handling:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "handler",
      steps: [
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}},
        {kind: "signal", signal: {name: "placed", value: true}}
      ]
    };
    var driving:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "driver",
      steps: [
        {kind: "waitFor", waitFor: {name: "placed", value: true, timeout: 30}},
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}}
      ]
    };
    data.missions = [handling, driving];
    var back = SceneArtifact.decode(SceneArtifact.encode(data));
    var backTools = back.robotTools;
    check(back.missions != null && back.missions.length == 2 && back.missions[0].controllerId == "handler"
      && back.missions[1].controllerId == "driver" && backTools != null && backTools[1].controller == "driver",
      "Two robot controllers keep their own programs and tools through the wire");
    driving.steps[1].tool = "grip-a";
    rejects(() -> SceneArtifact.encode(data), "A program cannot use another controller's tool");
    driving.steps[1].tool = null;
    data.missions = [
      handling,
      {controllerId: "handler", steps: [{kind: "pick", at: {occurrence: "fixture", connector: "pin"}}]}
    ];
    rejects(() -> SceneArtifact.encode(data), "A controller runs one program");
    data.missions = [handling, driving];
    programTools[1].controller = "handler";
    rejects(() -> SceneArtifact.encode(data), "A tool cannot name a controller that does not carry it");
    programTools[1].controller = "driver";
    data.controllers = null;
    data.signals = null;
    for (tool in programTools) tool.controller = null;
    data.missions = [{steps: handling.steps.slice(0, 1)}, {steps: driving.steps.slice(1)}];
    rejects(() -> SceneArtifact.encode(data), "Without controllers the scene's one robot runs one program");
  }

  static function toolChangerMission():Void {
    var data = sceneData();
    data.parts[0].id = "body";
    var assembly = definition();
    var frame = AssemblyFrames.identity();
    for (id in ["master", "toolA", "toolB", "dockA", "dockB"]) assembly.occurrences.push({
      id: id,
      definition: "body",
      initialPose: frame
    });
    // The changer master is fixed on the arm; changeable tools ride it.
    assembly.joints.push({
      id: "master-mount",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "arm",
      parentConnector: "pin",
      child: "master",
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    assembly.sensors = [
      {id: "changer/locked", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id0", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id1", kind: "presence", occurrence: "master", connector: "pin", range: 0.01}
    ];
    data.assemblyDefinition = assembly;
    data.robotTools = [
      {
        kind: "suction",
        controller: "robotController",
        members: ["toolA"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolA", connector: "pin"},
        suctionContacts: [{occurrence: "toolA", connector: "pin"}],
        channel: "grip-a"
      },
      {
        kind: "suction",
        controller: "robotController",
        members: ["toolB"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolB", connector: "pin"},
        suctionContacts: [{occurrence: "toolB", connector: "pin"}],
        channel: "grip-b"
      }
    ];
    data.controllers = [{
      id: "robotController",
      kind: CabinetKind.Robot,
      joints: ["hinge"],
      sensors: ["changer/locked", "changer/id0", "changer/id1"],
      channels: ["changer.lock"],
      analogChannels: []
    }];
    data.signals = [{
      name: "changer.lock",
      analog: false,
      from: {controller: "robotController", port: "lock"},
      to: {controller: "robotController", port: "lock-command"}
    }];
    var changer:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "master", connector: "pin"},
      lockOutput: "changer.lock",
      lockedInput: "changer/locked",
      identityInputs: ["changer/id0", "changer/id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip-a",
          occurrence: "toolA",
          connector: "pin",
          dock: {occurrence: "dockA", connector: "pin"},
          identityCode: 1
        },
        {
          id: "cup",
          channel: "grip-b",
          occurrence: "toolB",
          connector: "pin",
          dock: {occurrence: "dockB", connector: "pin"},
          identityCode: 2
        }
      ]
    };
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "robotController",
      toolChanger: changer,
      steps: [
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}},
        {kind: "changeTool", targetToolId: "cup", timeoutSeconds: 30},
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}}
      ]
    };
    data.missions = [mission];
    var restoredMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var restored = restoredMissions == null ? null : restoredMissions[0];
    check(restored != null && restored.toolChanger != null && restored.steps.length == 3
      && restored.steps[1].kind == "changeTool" && restored.steps[1].targetToolId == "cup",
      "CAD tool changer validates and round trips an explicit handling-tool exchange");

    assembly.occurrences.push({id: "toolB/tip", definition: "body", initialPose: frame});
    assembly.joints.push({
      id: "parked-tool",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "dockB",
      parentConnector: "pin",
      child: "toolB",
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    assembly.joints.push({
      id: "tool-tip",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "toolB",
      parentConnector: "pin",
      child: "toolB/tip",
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    var tools = data.robotTools;
    if (tools == null) throw "Expected robot tools";
    tools[1].contact = {occurrence: "toolB/tip", connector: "pin"};
    tools[1].members.push("toolB/tip");
    SceneArtifact.assignToolControllers(data);
    var decodedTools = SceneArtifact.decode(SceneArtifact.encode(data)).robotTools;
    check(tools[1].controller == "robotController" && decodedTools != null
      && decodedTools[1].contact.occurrence == "toolB/tip",
      "A parked tool's nested TCP belongs to the changer arm, not the dock's kinematic tree");

    mission.steps[2].tool = "grip-a";
    rejects(() -> SceneArtifact.encode(data), "handling step cannot select a parked physical tool channel");
    mission.steps[2].tool = null;
    mission.steps[1].targetToolId = "gripper";
    rejects(() -> SceneArtifact.encode(data), "tool changer cannot exchange to its already-mounted identity");
    mission.steps[1].targetToolId = "cup";
    changer.tools[1].identityCode = 1;
    rejects(() -> SceneArtifact.encode(data), "tool changer identity codes are unique");
    changer.tools[1].identityCode = 2;
    data.signals = [];
    rejects(() -> SceneArtifact.encode(data), "tool changer lock command must be wired from the robot controller");
  }

  /** A torch tool carries its welder with it, and names only what the assembly has. */
  static function torchTool():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var frame = AssemblyFrames.identity();
    var cell:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "tcp", frame: frame}]
      }],
      occurrences: [for (id in [
        "torch",
        "plate",
        "upright"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: []
    };
    function welder():materia.project.SceneArtifact.SceneArtifactTorch return {
      wireSpeedChannel: "tool/torch.wire_speed",
      voltageChannel: "tool/torch.voltage",
      groundedWork: ["plate", "upright"],
      maxCurrentA: 350.0,
      efficiency: 0.88,
      wireDiameterMm: 1.2,
      stickoutMm: 15.0,
      maxWireSpeedMPerMin: 20.0,
      depositionEfficiency: 0.95
    };
    function torch():materia.project.SceneArtifact.SceneArtifactRobotTool return {
      kind: "torch",
      members: ["torch"],
      contact: {occurrence: "torch", connector: "tcp"},
      channel: "tool/torch.arc",
      sensor: "tool/torch.weld",
      torch: welder()
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: cell,
      robotTools: [torch()]
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).robotTools;
    if (restored == null
      || restored.length != 1 || restored[0].torch == null) throw "torch tool round trip lost the tool";
    var back:materia.project.SceneArtifact.SceneArtifactTorch = cast restored[0].torch;
    check(restored[0].kind == "torch" && restored[0].channel == "tool/torch.arc"
      && restored[0].sensor == "tool/torch.weld"
      && restored[0].contact.connector == "tcp" && back.wireSpeedChannel == "tool/torch.wire_speed"
      && back.voltageChannel == "tool/torch.voltage" && back.groundedWork.join(",") == "plate,upright"
      && back.maxCurrentA == 350.0 && back.efficiency == 0.88 && back.wireDiameterMm == 1.2 && back.stickoutMm == 15.0,
      "torch tool round trip");
    // A suction tool beside it keeps working, and the torch's channels may not collide with it.
    data.robotTools = [
      torch(),
      {
        kind: "suction",
        members: ["plate"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "plate", connector: "tcp"},
        suctionContacts: [{occurrence: "plate", connector: "tcp"}],
        channel: "cup.enable"
      }
    ];
    var both = SceneArtifact.decode(SceneArtifact.encode(data)).robotTools;
    check(both != null && both.length == 2, "torch beside a suction tool");
    data.robotTools = [torch()];
    function bad(change:(materia.project.SceneArtifact.SceneArtifactRobotTool,
      materia.project.SceneArtifact.SceneArtifactTorch) -> Void,
        message:String):Void {
      var tool = torch(), welding = welder();
      tool.torch = welding;
      change(tool, welding);
      data.robotTools = [tool];
      rejects(() -> SceneArtifact.encode(data), message);
    }
    bad((tool, w) -> tool.torch = null, "torch without its welder");
    bad((tool, w) -> tool.sensor = null, "torch without its weld sensor");
    bad((tool, w) -> tool.contact.connector = "nowhere", "torch whose wire tip is no connector");
    bad((tool, w) -> w.groundedWork = [], "torch with no grounded work");
    bad((tool, w) -> w.groundedWork = ["plate", "ghost"], "torch grounded on an occurrence the assembly lacks");
    bad((tool, w) -> w.groundedWork = ["plate", "plate"], "torch grounded on one occurrence twice");
    bad((tool, w) -> w.voltageChannel = "tool/torch.arc", "torch whose voltage shares the arc channel");
    bad((tool, w) -> w.wireSpeedChannel = "", "torch with an unnamed wire speed channel");
    bad((tool, w) -> w.maxCurrentA = 0, "torch with no supply rating");
    bad((tool, w) -> w.efficiency = 1.2, "torch with a supply that gives more than it takes");
    bad((tool, w) -> w.wireDiameterMm = Math.NaN, "torch with a wire that is not a number");
    bad((tool, w) -> w.stickoutMm = 0, "torch with no stickout");
    bad((tool, w) -> w.depositionEfficiency = 1.5, "torch whose wire deposits more than it melts");
    bad((tool, w) -> w.maxWireSpeedMPerMin = 0, "torch whose feeder cannot feed");
    bad((tool, w) -> tool.kind = "plasma", "tool of an unknown kind");
    data.robotTools = [torch(), torch()];
    data.robotTools[1].channel = "tool/other.arc";
    data.robotTools[1].torch = {
      wireSpeedChannel: "w2",
      voltageChannel: "v2",
      groundedWork: ["plate"],
      maxCurrentA: 350.0,
      efficiency: 0.88,
      wireDiameterMm: 1.2,
      stickoutMm: 15.0,
      maxWireSpeedMPerMin: 20.0,
      depositionEfficiency: 0.95
    };
    rejects(() -> SceneArtifact.encode(data), "a second torch");
    data.robotTools = [{
      kind: "suction",
      members: ["plate"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "plate", connector: "tcp"},
      suctionContacts: [{occurrence: "plate", connector: "tcp"}],
      channel: "cup.enable",
      torch: welder()
    }];
    rejects(() -> SceneArtifact.encode(data), "a suction tool with a welder");
    ContactWorkTests.run(data, torch());
    weldMission(data, torch);
  }

  /**
   * A `weld` step is a path of line segments, each naming the seam of two occurrences it lies along, relative to the
   * workpiece's reference member; it carries its process, and needs the robot's torch.
   */
  static function weldMission(data:materia.project.SceneArtifact.SceneArtifactData,
      torch:Void->materia.project.SceneArtifact.SceneArtifactRobotTool):Void {
    // Wires pointing down into the corner from the open side: 30 degrees off the plate's normal toward the upright (or the
    // second upright, whose face looks along -X).
    var intoY = [0.96593, 0.0, 0.0, -0.25882];
    var intoX = [0.0, 0.96593, 0.0, 0.25882];
    function segment(seam:String,
        faces:Array<materia.project.SceneArtifact.SceneArtifactWeldFace>,
        from:Array<Float>,
        to:Array<Float>,
        normals:Array<Array<Float>>,
        rotation:Array<Float>):materia.project.SceneArtifact.SceneArtifactWeldSegment return {
          kind: "line",
          seam: seam,
          faces: faces,
          joint: "fillet",
          start: {position: from, rotation: rotation},
          stop: {position: to, rotation: rotation},
          normals: normals
        };
    function line():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|upright:f7",
      [{member: "plate", face: "f3"}, {member: "upright", face: "f7"}],
      [0.0, 0.0, 0.01],
      [0.18, 0.0, 0.01],
      [[0.0, 0.0, 1.0], [0.0, -1.0, 0.0]],
      intoY);
    function second():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|plate:f9",
      [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
      [0.18, 0.0, 0.01],
      [0.18, 0.06, 0.01],
      [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
      intoX);
    function seam():materia.project.SceneArtifact.SceneArtifactWeld return {
      frame: "plate",
      metal: "plate",
      path: [line()],
      legSize: 0.005,
      passes: [{
        name: "single",
        offset: [0.0, 0.0],
        interpassDwell: 0.0,
        process: {
          wireSpeed: 8.0,
          voltage: 24.0,
          travelSpeed: 0.01,
          approach: 0.05,
          startDwell: 0.2,
          craterDwell: 0.3,
          burnback: 0.1
        }
      }]
    };
    function mission(weld:materia.project.SceneArtifact.SceneArtifactWeld):materia.project.SceneArtifact
      .SceneArtifactMission return {steps: [{
        kind: "weld",
        weld: weld
      }]};
    data.robotTools = [torch()];
    data.missions = [mission(seam())];
    var backMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var back = backMissions == null ? null : backMissions[0];
    if (back == null
      || back.steps.length != 1 || back.steps[0].weld == null) throw "weld mission round trip lost the weld";
    var weld:materia.project.SceneArtifact.SceneArtifactWeld = cast back.steps[0].weld;
    check(weld.frame == "plate" && weld.path.length == 1 && weld.path[0].seam == "plate:f3|upright:f7"
      && weld.path[0].joint == "fillet" && weld.path[0].faces[0].member == "plate" && weld.path[0].faces[1].face == "f7"
      && weld.path[0].kind == "line" && weld.metal == "plate" && weld.path[0].stop.position[0] == 0.18
      && weld.path[0].normals[1][1] == -1.0 && weld.legSize == 0.005 && weld.passes[0].process.wireSpeed == 8.0
      && weld.passes[0].process.travelSpeed == 0.01 && weld.passes[0].process.startDwell == 0.2
      && weld.passes[0].process.craterDwell == 0.3 && weld.passes[0].process.burnback == 0.1,
      "weld mission round trip including both dwells");
    var tracked = seam();
    tracked.trackingSensor = "torch/profiler";
    data.missions = [mission(tracked)];
    rejects(() -> SceneArtifact.encode(data), "Tracked weld without its CAD laser sensor");
    data.robotSensors = [{
      kind: "laser",
      id: "torch/profiler",
      mount: {occurrence: "torch", connector: "tcp"},
      updateRate: 50.0,
      laser: {
        width: 256,
        height: 64,
        fovY: 0.4,
        nearMeters: 0.02,
        farMeters: 0.25,
        sheetNormal: [0.0, 0.0, 1.0],
        sheetOffsetMeters: 0.0,
        transverseAxis: [0.0, -1.0, 0.0],
        maxSurfaceStepMeters: 0.01,
        deliveryLatencySeconds: 0.02
      }
    }];
    var trackedMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var trackedBack = trackedMissions == null ? null : trackedMissions[0];
    if (trackedBack == null) throw "Tracked mission was lost";
    var restoredTracked:materia.project.SceneArtifact.SceneArtifactWeld = cast trackedBack.steps[0].weld;
    check(restoredTracked.trackingSensor == "torch/profiler", "Tracked weld keeps its CAD sensor binding");
    tracked.trackingSensor = "missing";
    rejects(() -> SceneArtifact.encode(data), "Tracked weld bound to an unknown sensor");
    data.robotSensors = null;
    data.missions = [{steps: [{kind: "weld", weld: seam()}, {kind: "stow"}]}];
    var stowMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var stowBack = stowMissions == null ? null : stowMissions[0];
    check(stowBack != null && stowBack.steps.length == 2 && stowBack.steps[1].kind == "stow",
      "welding stow mission round trip");
    // A chained seam is one weld of several segments, each with its own faces.
    var chain = seam();
    chain.path = [line(), second()];
    data.missions = [mission(chain)];
    var chainMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var chainBack = chainMissions == null ? null : chainMissions[0];
    if (chainBack == null) throw "chained weld round trip lost the mission";
    var chained:materia.project.SceneArtifact.SceneArtifactWeld = cast chainBack.steps[0].weld;
    check(chained.path.length == 2 && chained.path[1].normals[1][0] == -1.0 && chained.path[1].stop.position[1] == 0.06,
      "a chained weld keeps its segments");
    // A weld without a path is rejected.
    var legacy =
      '{"seam":"plate:f3|upright:f7","joint":"fillet","metal":"plate","start":{"position":[0,0,0.01],"rotation":[0.96593,0,0,-0.25882]},'
      + '"stop":{"position":[0.18,0,0.01],"rotation":[0.96593,0,0,-0.25882]},"normals":[[0,0,1],[0,-1,0]],"legSize":0.005,'
      + '"process":{"wireSpeed":8,"voltage":24,"travelSpeed":0.01,"approach":0.05,"startDwell":0.2,"craterDwell":0.3,"burnback":0.1}}';
    rejects(() -> {
      std.wire.JsonWire
        .decode<materia.project.SceneArtifact.SceneArtifactMission>('{"version":1,"value":[["1:steps",[{"version":1,"value":[["1:kind","weld"],["7:weld",'
        + legacy + ']]}]]]}')
        .unwrap();
    }, "a weld without a path");
    function first(w:materia.project.SceneArtifact.SceneArtifactWeld):materia.project.SceneArtifact
      .SceneArtifactWeldSegment return w.path[0];
    function bad(change:materia.project.SceneArtifact.SceneArtifactWeld->Void, message:String):Void {
      var candidateWeld = seam();
      change(candidateWeld);
      data.missions = [mission(candidateWeld)];
      rejects(() -> SceneArtifact.encode(data), message);
    }
    bad(w -> {
      var g = first(w);
      g.faces = [{member: "plate", face: "f3"}];
    }, "weld of a seam with one face");
    bad(w -> {
      var g = first(w);
      g.faces[0].member = "ghost";
    }, "weld of a seam on an occurrence the assembly lacks");
    bad(w -> {
      var g = first(w);
      g.joint = "butt";
    }, "weld of a joint that is not deposited");
    bad(w -> {
      var g = first(w);
      g.kind = "arc";
    }, "weld of a segment that is not a line");
    bad(w -> w.metal = "ghost", "weld metal on an occurrence the assembly lacks");
    bad(w -> w.frame = "ghost", "weld placed by an occurrence the assembly lacks");
    bad(w -> w.path = [], "weld of no path");
    bad(w -> {
      var g = first(w);
      g.stop.position = [0.0, 0.0, 0.01];
    }, "weld of a seam with no length");
    bad(w -> {
      var g = first(w);
      g.start.rotation = [0.0, 0.0, 0.0, 2.0];
    }, "weld whose rotation is not a unit quaternion");
    bad(w -> {
      var g = first(w);
      g.normals = [[0.0, 0.0, 1.0]];
    }, "weld with one face normal");
    bad(w -> {
      var g = first(w);
      g.normals[0] = [0.0, 0.0, 2.0];
    }, "weld with a face normal that is not a unit vector");
    bad(w -> {
      var g = first(w);
      g.normals = [[0.0, 0.0, 1.0], [0.0, 0.0, -1.0]];
    }, "weld between parallel faces");
    bad(w -> {
      var g = first(w);
      g.normals = [[0.0, 0.0, 1.0], [0.0, 0.0, 1.0]];
    }, "weld between the same face twice");
    bad(w -> {
      var g = first(w);
      g.start.rotation = [0.0, 0.0, 0.0, 1.0];
      g.stop.rotation = [0.0, 0.0, 0.0, 1.0];
    }, "weld whose wire points out of the corner");
    bad(w -> w.path = [
      line(),
      segment("plate:f3|plate:f9",
        [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
        [0.5, 0.0, 0.01],
        [0.5, 0.06, 0.01],
        [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
        intoX)
    ],
      "a path whose segments do not join");
    bad(w -> w.legSize = 0.0, "weld with no leg");
    bad(w -> w.passes = [], "weld with no passes");
    bad(w -> {
      var pass = w.passes[0];
      pass.offset = [0.0];
    }, "pass with one face offset");
    bad(w -> {
      var pass = w.passes[0];
      pass.offset = [-0.001, 0.0];
    }, "pass inside a face");
    bad(w -> {
      var pass = w.passes[0];
      pass.interpassDwell = Math.NaN;
    }, "nonfinite interpass dwell");
    bad(w -> {
      var pass = w.passes[0];
      pass.weave = {pattern: "unknown", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05};
    }, "unknown weave pattern");
    bad(w -> {
      var pass = w.passes[0];
      pass.weave = {pattern: "sine", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 1.0};
    }, "edge dwells consume the weave period");
    var multipass = seam();
    multipass.passes.push({
      name: "cap",
      offset: [0.002, 0.003],
      interpassDwell: 0.5,
      process: multipass.passes[0].process,
      weave: {pattern: "triangle", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05}
    });
    data.missions = [mission(multipass)];
    var passesMissions = SceneArtifact.decode(SceneArtifact.encode(data)).missions;
    var passesBack = passesMissions == null ? null : passesMissions[0];
    if (passesBack == null || passesBack.steps[0].weld == null) throw "multi-pass weld lost";
    var restored:materia.project.SceneArtifact.SceneArtifactWeld = cast passesBack.steps[0].weld;
    var cap = restored.passes[1];
    check(restored.passes.length == 2 && cap.name == "cap" && cap.offset[1] == 0.003 && cap.interpassDwell == 0.5
      && cap.weave != null && cap.weave.pattern == "triangle" && cap.weave.cyclesPerMetre == 100,
      "pass schedule round trip");

    bad(w -> {
      var process = w.passes[0].process;
      process.wireSpeed = 0.0;
    }, "weld with no wire speed");
    bad(w -> {
      var process = w.passes[0].process;
      process.wireSpeed = 25.0;
    }, "weld that asks the feeder for more wire than it can feed");
    bad(w -> {
      var process = w.passes[0].process;
      process.travelSpeed = Math.NaN;
    }, "weld that travels at no number");
    bad(w -> {
      var process = w.passes[0].process;
      process.approach = 0.0;
    }, "weld with no approach");
    bad(w -> {
      var process = w.passes[0].process;
      process.craterDwell = -1.0;
    }, "weld with a negative crater dwell");
    bad(w -> {
      var process = w.passes[0].process;
      process.burnback = 0.0;
    }, "weld with no burnback");
    data.missions = [mission(seam())];
    // The robot's arm carries one tool: a mission cannot both pick and weld.
    data.missions = [{steps: [{kind: "weld",
      weld: seam()}, {kind: "pick", at: {occurrence: "plate", connector: "tcp"}}]}];
    data.robotTools = [
      torch(),
      {
        kind: "suction",
        members: ["upright"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "upright", connector: "tcp"},
        suctionContacts: [{occurrence: "upright", connector: "tcp"}],
        channel: "cup.enable"
      }
    ];
    rejects(() -> SceneArtifact.encode(data), "a mission that picks and welds");
    data.missions = [mission(seam())];
    data.robotTools = null;
    rejects(() -> SceneArtifact.encode(data), "weld mission without a torch");
    data.missions = null;
  }

  /** A machining job travels with its machine and names only what the scene has. */
  static function machining():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    function part(id:String):materia.project.SceneArtifact.SceneArtifactPart return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    };
    var frame = AssemblyFrames.identity();
    function slide(id:String, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
      id: id,
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: parent,
      parentConnector: "pin",
      child: child,
      childConnector: "pin",
      axis: {x: 0.0, y: 0.0, z: 1.0},
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    };
    var machine:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "machine",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "spindle",
        "rotary"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        slide("y", "bed", "gantry"),
        slide("x", "gantry", "carriage"),
        slide("z", "carriage", "spindle"),
        slide("a", "bed", "rotary")
      ]
    };
    var job:materia.project.SceneArtifact.SceneArtifactMachining = {
      program: "G0 X1\nM2\n",
      axes: ["x", "y", "z"],
      spindle: "spindle",
      channelScope: "cabinet/process",
      workOffset: [0.1, 0.1, -0.05],
      tools: [{
        number: 1,
        length: 0.03,
        profile: [[0.0, 0.0, 0.0, 0.0, 0.003, 0.0], [0.0, 0.0, 0.003, 0.0, 0.003, 0.02]]
      }],
      stocks: ["bed"],
      sacrificial: ["gantry"],
      toolPart: "spindle",
      loadedTool: 1,
      target: "finished",
      loop: true,
      controller: {stepTickHz: 40000},
      rotaryAxis: "a"
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [part("body"), part("finished")],
      assemblyDefinition: machine,
      machining: job
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).machining;
    if (restored == null) throw "machining job round trip lost the job";
    var restoredSacrificial = restored.sacrificial;
    check(restored.program == job.program && restored.axes.join(",") == "x,y,z"
      && restored.channelScope == "cabinet/process" && restored.spindle == "spindle" && restored.toolPart == "spindle"
      && restored.loadedTool == 1 && restored.stocks.length == 1 && restored.stocks[0] == "bed"
      && restoredSacrificial != null && restoredSacrificial[0] == "gantry" && restored.target == "finished"
      && restored.loop == true && restored.rotaryAxis == "a",
      "machining job round trip");
    job.rotaryAxis = "x";
    rejects(() -> SceneArtifact.encode(data), "a rotary axis that is one of the linear axes");
    job.rotaryAxis = "a";
    check(restored.tools.length == 1
      && restored.tools[0].number == 1 && restored.tools[0].length == 0.03 && restored.tools[0].profile[1][5] == 0.02,
      "machining tool table round trip");
    var wiring = restored.controller;
    check(wiring != null && wiring.stepTickHz == 40000, "machining controller round trip");
    check(materia.project.CanonicalJson.write(restored.controller).indexOf("microsteps") < 0,
      "machining jobs do not save driver microstepping");
    job.controller = {stepTickHz: 0};
    rejects(() -> SceneArtifact.encode(data), "machining controller with no step rate");
    job.controller = null;
    var bare = SceneArtifact.decode(SceneArtifact.encode(data)).machining;
    check(bare != null && bare.controller == null, "a job names no controller unless it is given one");
    job.controller = {stepTickHz: 40000};
    job.spindle = "missing";
    rejects(() -> SceneArtifact.encode(data), "machining spindle outside the assembly");
    job.spindle = "spindle";
    job.axes = ["x", "x", "z"];
    rejects(() -> SceneArtifact.encode(data), "repeated machining axis");
    job.axes = ["x", "y", "z"];
    job.tools.push(job.tools[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate machining tool number");
    job.tools.pop();
    job.loadedTool = 2;
    rejects(() -> SceneArtifact.encode(data), "machining job starting with a tool it lacks");
    job.loadedTool = 1;
    job.target = "absent";
    rejects(() -> SceneArtifact.encode(data), "machining target outside the scene");
    job.target = null;
    var workOffsets = [{number: 55, offset: [0.2, 0.3, 0.4]}];
    job.workOffsets = workOffsets;
    job.stockSpacing = 0.001;
    var machiningTargets = [{
      id: "door-1",
      part: "finished",
      stock: "bed",
      position: [0.1, 0.2, 0.0],
      angle: 1.5707963267948966
    }];
    job.targets = machiningTargets;
    var sheet:materia.project.SceneArtifact.SceneArtifactMachining =
      cast SceneArtifact.decode(SceneArtifact.encode(data)).machining;
    var sheetOffsets = sheet.workOffsets;
    var sheetTargets = sheet.targets;
    check(sheetOffsets != null && sheetOffsets[0].number == 55 && sheetOffsets[0].offset[2] == 0.4
      && sheet.stockSpacing == 0.001 && sheetTargets != null && sheetTargets[0].id == "door-1"
      && sheetTargets[0].position[0] == 0.1,
      "sheet machining metadata round trip");
    workOffsets.push(workOffsets[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate work offsets");
    workOffsets.pop();
    job.stockSpacing = 0;
    rejects(() -> SceneArtifact.encode(data), "zero stock spacing");
    job.stockSpacing = 0.0005;
    machiningTargets[0].stock = "absent";
    rejects(() -> SceneArtifact.encode(data), "target outside declared blanks");
    machiningTargets[0].stock = "bed";
    job.program = null;
    job.programFile = "programs/cabinet.nc";
    var program = Bytes.alloc(20000000);
    for (i in 0...program.length) program.set(i, i % 10 == 9 ? 10 : 32);
    job.programSha256 = materia.project.SceneArtifactProgram.digest(program);
    var packet = SceneArtifact.encode(data);
    check(packet.length < 100000, "large program is outside the metadata section");
    sheet = cast SceneArtifact.decode(packet).machining;
    check(materia.project.SceneArtifactProgram.resolve(sheet, p -> program).length == 20000000,
      "20 MB program loads by checked sidecar");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet, p -> Bytes.ofString("changed")),
      "changed program digest");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet), "missing program reader");
    job.programFile = "../cabinet.nc";
    rejects(() -> SceneArtifact.encode(data), "program path traversal");
    job.programFile = "programs/cabinet.nc";
    job.program = "M2";
    rejects(() -> SceneArtifact.encode(data), "ambiguous program source");
    job.programFile = null;
    job.programSha256 = null;
    data.assemblyDefinition = null;
    rejects(() -> SceneArtifact.encode(data), "machining job without its machine");
  }


  /** A print job travels with its printer: its axes, extruder and heaters name only what the assembly has. */
  static function printing():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    function part(id:String):materia.project.SceneArtifact.SceneArtifactPart return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    };
    var frame = AssemblyFrames.identity();
    function joint(id:String,
        type:AssemblyJointType, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: {x: 0.0, y: 0.0, z: 1.0},
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        };
    var printer:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "printer",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "block",
        "gear",
        "sensor",
        "bedSensor"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        joint("y", AssemblyJointType.Prismatic, "bed", "gantry"),
        joint("x", AssemblyJointType.Prismatic, "gantry", "carriage"),
        joint("z", AssemblyJointType.Prismatic, "carriage", "block"),
        joint("e", AssemblyJointType.Continuous, "block", "gear")
      ]
    };
    function heater(name:String,
        slot:Int, mount:String, ?fan:String):materia.project.SceneArtifact.SceneArtifactHeater {
      var made:materia.project.SceneArtifact.SceneArtifactHeater = {
        name: name,
        sensor: name,
        slot: slot,
        mount: mount,
        target: 'heater.$name.target',
        feedsExtruder: name == "hotend",
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.06,
        ki: 0.004,
        kd: 0.0,
        maxDuty: 1.0,
        maxTemperature: 275.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 28.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 15.0,
        hysteresisWindowSeconds: 10.0,
        heatCapacity: 13.5,
        power: 40.0,
        loss: 0.12,
        fanLoss: 0.05,
        ambient: 22.0
      };
      if (fan != null) made.fan = fan;
      return made;
    }
    var job:materia.project.SceneArtifact.SceneArtifactPrinting = {
      source: "G21\nG90\nM83\nG1 X10 Y10 E0.5 F1200\n",
      axes: ["x", "y", "z"],
      extruder: "e",
      filamentDiameter: 1.75e-3,
      gearRadius: 3.65e-3,
      maxFlow: 15e-9,
      pressureAdvance: 0.04,
      pressureAdvanceWindow: 0.04,
      meltLag: 0.04,
      rampLength: 0.0005,
      minExtrusionTemperature: 170.0,
      heaters: [heater("hotend", 0, "sensor", "fan.part"), heater("bed", 1, "bedSensor")],
      controller: {stepTickHz: 40000}
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [part("body")],
      assemblyDefinition: printer,
      printing: job
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).printing;
    if (restored == null) throw "print job round trip lost the job";
    check(restored.source == job.source && restored.axes.join(",") == "x,y,z"
      && restored.extruder == "e" && restored.filamentDiameter == 1.75e-3 && restored.gearRadius == 3.65e-3
      && restored.maxFlow == 15e-9 && restored.pressureAdvance == 0.04 && restored.meltLag == 0.04
      && restored.minExtrusionTemperature == 170.0 && restored.controller.stepTickHz == 40000,
      "print job round trip");
    check(restored.heaters.length == 2 && restored.heaters[0].fan == "fan.part" && restored.heaters[1].fan == null
      && restored.heaters[0].feedsExtruder && !restored.heaters[1].feedsExtruder && restored.heaters[1].slot == 1
      && restored.heaters[0].heatCapacity == 13.5 && restored.heaters[0].mount == "sensor",
      "print job heaters round trip");
    check(restored.shaping == null, "a job without shapers has none");
    job.shaping = [
      {axis: "x", kind: "mzv", frequency: 52.5, damping: 0.1},
      {axis: "y", kind: "ei", frequency: 40.0, damping: 0.05}
    ];
    var shaped = SceneArtifact.decode(SceneArtifact.encode(data)).printing;
    check(shaped != null && shaped.shaping != null && shaped.shaping.length == 2 && shaped.shaping[0].axis == "x"
      && shaped.shaping[0].kind == "mzv" && shaped.shaping[0].frequency == 52.5 && shaped.shaping[1].damping == 0.05,
      "input shapers round trip");
    job.shaping = [{axis: "e", kind: "mzv", frequency: 50.0, damping: 0.1}];
    rejects(() -> SceneArtifact.encode(data), "a shaper on a joint that is no print axis");
    job.shaping = [
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1},
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1}
    ];
    rejects(() -> SceneArtifact.encode(data), "an axis shaped twice");
    job.shaping = [{axis: "x", kind: "wiggle", frequency: 50.0, damping: 0.1}];
    rejects(() -> SceneArtifact.encode(data), "a shaper of unknown kind");
    job.shaping = [{axis: "x", kind: "zv", frequency: 0.0, damping: 0.1}];
    rejects(() -> SceneArtifact.encode(data), "a shaper with no frequency");
    job.shaping = [{axis: "x", kind: "zv", frequency: 50.0, damping: 1.0}];
    rejects(() -> SceneArtifact.encode(data), "a shaper with a damping ratio of one");
    job.shaping = null;
    // The job's own rules.
    job.axes = ["x", "y", "e"];
    rejects(() -> SceneArtifact.encode(data), "a print axis that does not slide");
    job.axes = ["x", "x", "z"];
    rejects(() -> SceneArtifact.encode(data), "a repeated print axis");
    job.axes = ["x", "y", "z"];
    job.extruder = "x";
    rejects(() -> SceneArtifact.encode(data), "an extruder that is an axis");
    job.extruder = "e";
    job.heaters[1] = heater("bed", 0, "bedSensor");
    rejects(() -> SceneArtifact.encode(data), "two heaters on one sensor slot");
    job.heaters[1] = heater("bed", 1, "nowhere");
    rejects(() -> SceneArtifact.encode(data), "a heater mounted on no occurrence");
    job.heaters[1] = heater("bed", 1, "bedSensor", "fan.part");
    rejects(() -> SceneArtifact.encode(data), "two heaters sharing a channel");
    job.heaters[1] = heater("bed", 1, "bedSensor");
    job.heaters[0].kp = Math.NaN;
    rejects(() -> SceneArtifact.encode(data), "a heater with a tuning that is not a number");
    job.heaters[0].kp = 0.06;
    job.gearRadius = 0.0;
    rejects(() -> SceneArtifact.encode(data), "an extruder gear with no radius");
    job.gearRadius = 3.65e-3;
    job.pressureAdvance = 2.0;
    rejects(() -> SceneArtifact.encode(data), "a pressure advance of seconds");
    job.pressureAdvance = 0.04;
    job.heaters = [];
    rejects(() -> SceneArtifact.encode(data), "a print job with no heaters");
    job.heaters = [heater("hotend", 0, "sensor", "fan.part")];
    data.machining = {
      program: "M2\n",
      axes: ["x", "y", "z"],
      spindle: "gear",
      channelScope: "",
      workOffset: [0.0, 0.0, 0.0],
      tools: [],
      stocks: [],
      controller: {stepTickHz: 40000}
    };
    rejects(() -> SceneArtifact.encode(data), "machining and printing together");
    data.machining = null;
    data.assemblyDefinition = null;
    rejects(() -> SceneArtifact.encode(data), "a print job without its printer");
  }

  static function bodies():Void {
    var frame = AssemblyFrames.identity();
    function joint(id:String, type:AssemblyJointType,
        parent:String, child:String,
        ?role:AssemblyJointRole):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: role == null ? AssemblyJointRole.Tree : role,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: {x: 0.0, y: 0.0, z: 1.0},
          limits: {lower: null, upper: null, velocity: null, effort: null},
          defaultValue: 0.0
        };
    var chain:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "chain",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "tip",
        "base",
        "plate",
        "arm",
        "spare"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      // Listed out of order on purpose: a body's root need not be its first occurrence.
      joints: [
        joint("tip-seat", AssemblyJointType.Fixed, "arm", "tip"),
        joint("plate-seat", AssemblyJointType.Fixed, "base", "plate"),
        joint("hinge", AssemblyJointType.Revolute, "plate", "arm"),
        joint("loop", AssemblyJointType.Revolute, "tip", "base", AssemblyJointRole.Closure)
      ]
    };
    var found = AssemblyBodies.of(chain);
    check(found.length == 3, "fixed joints merge occurrences into bodies");
    var byId = new Map<String, materia.assembly.AssemblyBodies.AssemblyBody>();
    for (body in found) byId.set(body.id, body);
    function named(id:String):materia.assembly.AssemblyBodies.AssemblyBody {
      var body = byId.get(id);
      if (body == null) throw 'missing body "$id"';
      return body;
    }
    check(named("base").occurrences.join(",") == "base,plate" && named("base").parent == null,
      "a body lists its root first and has no parent when nothing carries it");
    check(named("arm").occurrences.join(",") == "arm,tip" && named("arm").parent == "base"
      && named("arm").joint == "hinge" && named("arm").jointType == AssemblyJointType.Revolute,
      "a moving joint separates bodies and names the parent");
    check(named("spare").occurrences.join(",") == "spare" && named("spare").parent == null,
      "an unjoined occurrence is a body of its own");
    check(found[0].id == "arm", "bodies follow the order their first occurrence appears");
    check(AssemblyBodies.displayName("upperArm") == "Upper arm", "camel case words");
    check(AssemblyBodies.displayName("joint1") == "Joint 1", "trailing digits");
    check(AssemblyBodies.displayName("joint12") == "Joint 12", "multi-digit numbers stay together");
    check(AssemblyBodies.displayName("tool/suctionCup") == "Tool › Suction cup", "path segments");
    check(AssemblyBodies.displayName("rack-frame_2") == "Rack frame 2", "separators");
    check(AssemblyBodies.displayName("ARM") == "Arm", "capitals in a row stay one word");
    var roleIds = ["machine/rightHanger1", "machine/railYLeft", "machine/enclosure-seat00-bolt2"];
    var roles = AssemblyBodies.occurrenceLabels(roleIds);
    check(roles.get(roleIds[0]) == "Right hanger 1", "role omits the occurrence path");
    check(roles.get(roleIds[1]) == "Rail Y left", "role splits axis words");
    check(roles.get(roleIds[2]) == "Enclosure seat 00 bolt 2", "role retains local indices");
    check(AssemblyBodies.displayName("XYZDrive") == "Xyz drive", "acronym before a word");
    check(AssemblyBodies.displayName("rail--z_left") == "Rail Z left", "axis words and repeated separators");
    var duplicates = AssemblyBodies.occurrenceLabels(["left/bolt", "right/bolt"]);
    check(duplicates.get("left/bolt") == "Bolt (1)" && duplicates.get("right/bolt") == "Bolt (2)",
      "duplicate sibling roles use short suffixes");
    var normalized = AssemblyBodies.occurrenceLabels(["group/rail-left", "group/railLeft"]);
    check(normalized.get("group/rail-left") == "Rail left (1)"
      && normalized.get("group/railLeft") == "Rail left (2)", "normalized sibling spellings remain distinct");
    var reordered = AssemblyBodies.occurrenceLabels(["right/bolt", "left/bolt"]);
    check(duplicates.get("left/bolt") == reordered.get("left/bolt"), "suffixes do not depend on traversal order");
  }

  static function main():Void {
    PresentationTests.run();
    assertions += LaunchPathsTests.run();
    assertions += DrawingProjectionTests.run();
    assertions += CanonicalJsonTests.run(sceneData());
    SceneScrewTests.run();
    SceneScrewFeederTests.run();
    SceneBlowFeedTests.run();
    near(LengthUnit.metresPerUnit("mm"), 0.001, "millimetres");
    near(LengthUnit.metresPerUnit("in"), 0.0254, "inches");
    check(LengthUnit.fromScale(0.01) == "cm", "scale to centimetres");
    rejects(() -> LengthUnit.metresPerUnit("feet"), "unsupported unit");
    assembly();
    hydraulic();
    homingDependencies();
    frames();
    sourceLinks();
    scene();
    screwEntrySearchProfile();
    machineMetadata();
    machining();
    printing();
    assertions += SceneWireCuttingTests.run();
    mobileBase();
    toolChangerMission();
    perControllerPrograms();
    torchTool();
    bodies();
    check(MaterialLibrary.require("steel-c45").physical.density == 7850, "steel density");
    check(MaterialLibrary.fromSpec("steel C45") == "steel-c45", "material lookup");
    check(MaterialLibrary.require("steel-c45").physical.conductive == true
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("steel-c45")), "steel conducts");
    check(MaterialLibrary.require("copper").physical.density == 8960
      && MaterialLibrary.require("copper").physical.conductive == true, "copper conducts");
    check(MaterialLibrary.require("neutral").physical.conductive == null
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("neutral")),
      "unspecified material counts as conducting");
    for (id in ["phenolic", "ptfe", "eps", "xps", "rubber"]) {
      var mat = MaterialLibrary.require(id);
      check(mat.physical.conductive == false && MaterialLibrary.isInsulator(mat), '$id is an insulator');
    }
    check(MaterialLibrary.require("eps").physical.density == 20
      && MaterialLibrary.require("xps").physical.density == 35,
      "EPS and XPS nominal foam densities");
    check(MaterialLibrary.fromSpec("EPS") == "eps" && MaterialLibrary.fromSpec("XPS") == "xps"
      && MaterialLibrary.fromSpec("phenolic laminate") == "phenolic" && MaterialLibrary.fromSpec("PTFE") == "ptfe",
      "foam and insulator spec lookups");
    var foamEncoded = JsonWire.encode([MaterialLibrary.require("eps"), MaterialLibrary.require("copper")]);
    var foamDecoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(foamEncoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(foamDecoded.length == 2 && foamDecoded[0].physical.conductive == false
      && foamDecoded[1].physical.conductive == true, "material conductive flag survives typed wire round trip");
    // Verify typed Result<SceneArtifactData, SceneArtifactError> decode seams.
    var validBytes = SceneArtifact.encode(sceneData());
    switch SceneArtifact.tryDecode(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecode returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecode failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecodeView(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecodeView returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecodeView failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecode(std.bytes.Bytes.ofString("BAD!")) {
      case Err(InvalidHeader(_)): check(true, "tryDecode reports InvalidHeader on bad magic");
      case other: check(false, 'expected InvalidHeader, got $other');
    }
    var badVersion = std.bytes.Bytes.alloc(validBytes.length);
    badVersion.blit(0, validBytes, 0, validBytes.length);
    badVersion.setInt32(4, SceneArtifact.VERSION - 1);
    switch SceneArtifact.tryDecode(badVersion) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == SceneArtifact.VERSION - 1 && expected == SceneArtifact.VERSION,
          "tryDecode reports UnsupportedVersion with found and expected");
      case other: check(false, 'expected UnsupportedVersion, got $other');
    }
    var truncated = std.bytes.Bytes.alloc(12);
    truncated.blit(0, validBytes, 0, 12);
    switch SceneArtifact.tryDecode(truncated) {
      case Err(InvalidHeader(_) | MalformedData(_)):
        check(true, "tryDecode rejects truncated artifact without throwing");
      case other: check(false, 'expected truncation error, got $other');
    }
    // Home switch limitOnceReferenced validation, codec round trip, and flattening.
    var switchFrame = AssemblyFrames.identity();
    var switchAssembly:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "home-limit-test",
      lengthUnit: "mm",
      definitions: [{id: "part", connectors: [{name: "a", frame: switchFrame}, {name: "b", frame: switchFrame}]}],
      occurrences: [
        {id: "base", definition: "part", initialPose: switchFrame},
        {id: "carriage", definition: "part", initialPose: switchFrame}
      ],
      joints: [{
        id: "x",
        type: Prismatic,
        role: Tree,
        parent: "base",
        child: "carriage",
        parentConnector: "a",
        childConnector: "a",
        axis: {x: 1, y: 0, z: 0},
        limits: {lower: 0, upper: 100, velocity: null, effort: null},
        defaultValue: 0
      }],
      switches: [{
        id: "x-home",
        joint: "x",
        part: "base",
        connector: "b",
        trigger: "carriage",
        triggerConnector: "b",
        role: "home",
        side: -1,
        trip: 0.0,
        hysteresis: 0.5,
        repeatability: 0.05,
        seed: 7,
        limitOnceReferenced: true
      }]
    };
    var decodedSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    var decodedSwitches = decodedSwitchAssembly.switches;
    check(decodedSwitches != null && decodedSwitches.length == 1 && decodedSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionCodec round trip");
    var flatSwitchAssembly = AssemblyDefinitionFlattener.flatten(decodedSwitchAssembly);
    var flatSwitches = flatSwitchAssembly.switches;
    check(flatSwitches != null && flatSwitches.length == 1 && flatSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionFlattener");
    var badSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    if (badSwitchAssembly.switches != null) badSwitchAssembly.switches[0].role = "limit";
    rejects(() -> AssemblyDefinitionCodec.validate(badSwitchAssembly),
      "non-home switch cannot declare limitOnceReferenced");
    rejects(() -> MaterialLibrary.require("unknown"), "unknown material");
    var custom:MaterialDef = {
      id: "custom-bronze",
      name: "Custom bronze",
      visual: {baseColor: [0.5, 0.3, 0.2], metallic: 0.7, roughness: 0.4},
      physical: {density: 8700.0, spec: "custom bronze", friction: 0.35}
    };
    MaterialLibrary.validateCustom([custom]);
    check(true, "valid custom material");
    rejects(() -> MaterialLibrary.validateCustom([custom, custom]), "duplicate custom material");
    var machined = MaterialLibrary.require("aluminium").machining;
    check(machined != null && machined.specificCuttingForce == 800, "6061 carries its assumed specific cutting force");
    custom.machining = {specificCuttingForce: -1};
    rejects(() -> MaterialLibrary.validateCustom([custom]), "negative specific cutting force");
    custom.machining = null;
    var sheetGrades = MaterialLibrary.sheetMaterials();
    check(sheetGrades.length == 2, "specific sheet grades have development defaults");
    check(MaterialLibrary.require("painted").mechanical == null, "visual steel does not infer a structural grade");
    var steel = MaterialLibrary.require("mild-steel");
    MaterialLibrary.validateSheetProperties(steel);
    var mechanical = steel.mechanical;
    if (mechanical == null) throw "missing steel properties";
    near(mechanical.uts, 400, "plan material A UTS in MPa");
    near(mechanical.youngs, 205000, "plan material A modulus in MPa");
    var aluminium = MaterialLibrary.require("aluminium-5052-h32");
    var aluminiumMechanical = aluminium.mechanical;
    if (aluminiumMechanical == null) throw "missing aluminium properties";
    near(aluminiumMechanical.yield, 193, "plan material B yield in MPa");
    var encoded = JsonWire.encode(sheetGrades);
    var decoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(encoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(decoded.length == 2, "typed material array round trip");
    var decodedSheet = decoded[0].sheet;
    if (decodedSheet == null) throw "missing decoded sheet defaults";
    near(decodedSheet.kFactorTable[1].k, 0.38, "typed sheet defaults round trip");
    check(decodedSheet.grain, "rolling-direction requirement round trip");
    custom.mechanical = {uts: 200, yield: 300, youngs: 70000};
    rejectsSheet(() -> MaterialLibrary.validateCustom([custom]), "sheet.invalid-mechanical-data");
    custom.mechanical = null;
    custom.sheet = {
      kFactorTable: [{ratio: 1, k: 0.4}, {ratio: 1, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    };
    rejectsSheet(() -> MaterialLibrary.validateCustom([custom]), "sheet.invalid-k-table");
    var customSheet = custom.sheet;
    if (customSheet == null) throw "missing custom sheet";
    customSheet.kFactorTable = [{ratio: 0, k: 0.6}];
    rejectsSheet(() -> MaterialLibrary.validateCustom([custom]), "sheet.invalid-k-table");
    customSheet.kFactorTable = [{ratio: 0, k: 0.4}];
    customSheet.minRadiusRatio = 2;
    rejects(() -> MaterialLibrary.validateCustom([custom]), "default radius below minimum rejected");
    check(Appearances.same(Appearances.neutral(), null), "default appearance");
    check(Appearances.preset("rubber") != null, "appearance preset");
    HardwareWireTests.run();
    AssemblyHxdTests.run();
    AssemblyDefinitionCodecResultTests.run();
    println('ProjectKit tests passed ($assertions assertions)');
  }
}
