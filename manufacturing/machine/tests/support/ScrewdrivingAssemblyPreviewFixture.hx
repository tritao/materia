package materia.machine.testing;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cadbridge.robot.RobotScene;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.process.screwdriving.ScrewdrivingMission;
import materia.machine.process.screwdriving.ScrewdrivingScene;
import materia.machine.screwdriving.ScrewPresenter;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/** CAD design and qualification before free-body staging; derived afresh for each rebuild. */
typedef ScrewdrivingDesign = {
  var cell:ScrewdrivingCellFixture;
  var scene:SceneArtifactData;
  var state:AssemblyState;
  var found:materia.machine.screwdriving.Fastenings.FasteningsResult;
  var jobs:Array<SceneScrew>;
  var staging:Array<ScrewdrivingExecutionFixture.ScrewStaging>;
}

/** Every flange fastening has its own supported supply and one physically separate replacement. */
class ScrewdrivingAssemblyPreviewFixture {
  public static function design(bowlFed:Bool = false,
      blowFed:Bool = false,
      registered:Bool = false,
      forceSearch:Bool = false,
      ?equipment:ScrewdrivingCellFixture):ScrewdrivingDesign {
    final bitLength = forceSearch ? 85 : 45;
    final cell = equipment
      ?? ScrewdrivingCellFixture({
        bit: materia.machine.screwdriving.ScrewdriverBit(HexSocket(5), bitLength, 6, 0.05),
        bearing: materia.machine.standard.DeepGrooveBearing.metric("6003"),
        automaticSupply: bowlFed,
        blowSupply: blowFed,
        plateEdgeMargin: registered ? 80 : 10,
        fixtureHeight: registered ? 80 : 15,
        presenterX: registered ? 300 : 180,
        presenterY: -450,
        registrationDatums: registered
      });
    final positions = registered ? [
      [-300.0, -360.0],
      [-220.0, -360.0],
      [-140.0, -360.0],
      [-60.0, -360.0],
      [60.0, -360.0],
      [140.0, -360.0],
      [220.0, -360.0]
    ] : [
      [250.0, -450.0],
      [180.0, -380.0],
      [250.0, -380.0],
      [100.0, -450.0],
      [110.0, -380.0],
      [320.0, -450.0],
      [320.0, -380.0]
    ];
    final reservePositions = registered ? [positions[3], positions[4], positions[5], positions[6]] : [
      [320.0, -520.0],
      [320.0, -450.0],
      [320.0, -380.0],
      [320.0, -340.0]
    ];
    final supplyNames = bowlFed || blowFed ? ["presenter", "presenter", "presenter", "presenter"] : [
      "presenter",
      "supply2",
      "supply3",
      "supply4"
    ];
    final spareNames = ["reserve1", "reserve2", "reserve3", "reserve4"];
    final additional = bowlFed || blowFed ? spareNames.copy() : supplyNames.slice(1).concat(spareNames);
    if (bowlFed || blowFed) {
      cell.include("feeder",
        materia.machine.screwdriving.ScrewBowlFeeder(cell.presenter.screw),
        AssemblyFrames.translation(180, -650, RobotArmFixture.TABLE_TOP));
      cell.exposePort("feederControl", "feeder/drive", "control");
    }
    if (blowFed) {
      final tool = cast(cell.tool, materia.machine.screwdriving.BlowFeedTool);
      cell.addComponent("blowMeter", materia.machine.screwdriving.BlowFeedMeter(tool.outerDiameter));
      cell.addMate("blow-meter-track", "fixed", "feeder/trackLeft", "outlet", "blowMeter", "inlet");
      cell.connectPorts("screw-delivery-tube", "blowMeter", "screw", "arm/tool/feedTube", "input");
      cell.exposePort("blowAir", "blowMeter", "air");
      cell.exposePort("blowControl", "blowMeter", "control");
    }
    for (i in 0...additional.length) {
      final name = additional[i];
      final reserve = spareNames.indexOf(name);
      final position = reserve < 0 ? positions[i] : reservePositions[reserve];
      cell.include(name,
        ScrewPresenter(cell.presenter.screw, cell.fieldHeads),
        AssemblyFrames.translation(position[0], position[1], RobotArmFixture.TABLE_TOP));
      cell.exposePort(name + "Control", name + "/escapement", "control");
    }
    cell.include("reject", ScrewRejectBin(), AssemblyFrames.translation(-300, -450, RobotArmFixture.TABLE_TOP));
    cell.configureSupplies();
    final initial = cell.work.fastenings().require();
    for (fastening in initial) {
      cell.work.declareFastening(fastening.screw.member,
        null,
        {minimum: 0.2, maximum: 1.0},
        {torqueNm: 9.9, source: "simulation-reference:robot-screwdriver/M6"});
    }
    ScrewdrivingChecksFixture.check(cell);
    final found = cell.work.fastenings();
    final ordered = ScrewdrivingMission.order(found.require());
    var scene = AssemblyPreview.scene(cell, "screwdriving-assembly");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: ScrewdrivingPreviewFixture.state(cell, "screwdriving-assembly").record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    SceneArtifact.assignToolControllers(scene);
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: RobotScene.robotSensors(cell, ""),
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Whole screw cell lost its assembly";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(flat, scene.assemblyState);
    if (!registered && !bowlFed && !blowFed) {
      for (name in spareNames)
        println('Reserve diagnostic $name ${materia.project.CanonicalJson.write(state.worldPose(name + "/screw"))}');
    }
    ScrewdrivingExecutionFixture.align(cell, state, blowFed ? null : "presenter/screw");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    final jobs:Array<SceneScrew> = [];
    final staging:Array<ScrewdrivingExecutionFixture.ScrewStaging> = [];
    for (index in 0...ordered.length) {
      final fastening = ordered[index];
      final supply = supplyNames[index];
      final reserve = spareNames[index];
      var job = ScrewdrivingScene.fromFastening(cell.work,
        fastening,
        "work/",
        scene,
        {
          presenter: supply + "/nest",
          presentedScrew: supply + "/screw",
          presentSensor: supply + "/part-present",
          slot: 1
        },
        {
          policy: {
            runDownSpeed: 20,
            finalSpeed: 2,
            runDownTorqueLimit: 1,
            finalTorqueLimit: 19.5,
            maximumRunDownAngle: 180,
            minimumStroke: 2,
            maximumStroke: 18
          },
          simulation: {
            leadInMm: 0.5,
            maximumAxisAngle: 0.1,
            prevailingTorque: 0.2,
            stiffnessNmPerRad: 40,
            stripTorque: 22
          }
        });
      var pickup = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(reserve + "/nest")),
        AssemblyFrames.compose(state.worldPose(reserve + "/screw"), cell.presenter.screw.driveFrame()));
      pickup = AssemblyFrames.withTranslation(pickup,
        pickup.x * scene.metresPerUnit,
        pickup.y * scene.metresPerUnit,
        pickup.z * scene.metresPerUnit);
      final spare = 'replacement/screw${index + 1}';
      final recovery:materia.process.screwdriving.SceneScrewDefinition.ScrewRecovery = {
        replacement: {
          screw: spare,
          presenter: reserve + "/nest",
          presentSensor: reserve + "/part-present",
          pickup: pickup
        },
        rejectMember: "reject/floor",
        reject: AssemblyFrame(0, 0, 0.1, 1, 0, 0, 0)
      };
      job = {
        fastening: job.fastening,
        screw: job.screw,
        frame: job.frame,
        threadFace: job.threadFace,
        presenter: blowFed ? null : job.presenter,
        presentSensor: blowFed ? null : job.presentSensor,
        socket: job.socket,
        pickup: blowFed ? null : job.pickup,
        entry: job.entry,
        seat: job.seat,
        hole: job.hole,
        leadMm: job.leadMm,
        hand: job.hand,
        slot: job.slot,
        program: job.program,
        simulation: job.simulation,
        approach: job.approach,
        recovery: recovery,
        delivery: blowFed ? BlowFeed("blow") : job.delivery,
        clamped: job.clamped
      };
      jobs.push(job);
      staging.push({body: job.screw, template: supply + "/screw", like: job.screw});
      staging.push({body: spare, template: reserve + "/screw", like: job.screw});
    }
    return {cell: cell, scene: scene, state: state, found: found, jobs: jobs, staging: staging};
  }

  public static function scene(twoStage:Bool = false,
      bowlFed:Bool = false,
      blowFed:Bool = false,
      registered:Bool = false,
      forceSearch:Bool = false,
      ?equipment:ScrewdrivingCellFixture):SceneArtifactData {
    final design = design(bowlFed,
      blowFed, registered, forceSearch, equipment);
    final cell = design.cell;
    var scene = design.scene;
    final state = design.state;
    final jobs = design.jobs;
    final staging = design.staging;
    final found = design.found;
    final robotTools = scene.robotTools;
    if (robotTools == null) throw "Whole screw access lost its robot tools";
    final tools = [for (tool in robotTools) if (ScrewdrivingArtifact.screwdriver(tool) != null) tool];
    if (tools.length != 1) throw "Whole screw access lost its feed capability";
    final parts = materia.machine.assembly.PosedParts();
    final access = ScrewdrivingAccessFixture(cell, state, jobs, staging, parts, scene.metresPerUnit, tools[0]);
    var mission:ScrewdrivingMission;
    {
      defer parts.close();
      mission = ScrewdrivingMission.generate(found,
        (fastening) -> {
          final candidates = [for (job in jobs) if (job.fastening == fastening.name()) job];
          if (candidates.length != 1) throw "Whole screw cell lost a qualified connection";
          return candidates[0];
        }, access, twoStage ? (_) -> 2 : null);
    }
    scene = ScrewdrivingExecutionFixture.stage(scene, staging);
    var primaryMission:materia.project.SceneArtifact.SceneArtifactMission = {steps: mission.require()};
    var screwFeeders:Null<Array<materia.process.screwdriving.SceneScrewFeeder>> = null;
    var blowFeeds:Null<Array<materia.process.screwdriving.SceneBlowFeed>> = null;
    if (bowlFed || blowFed) {
      final metres = scene.metresPerUnit;
      var deposit = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose("presenter/nest")),
        state.worldPose("presenter/screw"));
      deposit = AssemblyFrames.withTranslation(deposit, deposit.x * metres, deposit.y * metres, deposit.z * metres);
      if (bowlFed) {
        screwFeeders = [{
          id: "bowl",
          presenter: "presenter/nest",
          presentSensor: "presenter/part-present",
          inventory: [for (job in jobs) job.screw],
          deposit: deposit,
          bufferCapacity: 2,
          trackDelay: 0.2,
          deliveryDelay: 0.3,
          deliveryTimeout: 3
        }];
      }
      if (blowFed) {
        final tool = cast(cell.tool, materia.machine.screwdriving.BlowFeedTool);
        blowFeeds = [{
          id: "blow",
          receiver: "arm/tool/receiver",
          socketConnector: "receipt",
          receiptSensor: "arm/tool/screw-receipt",
          inventory: [for (job in jobs) job.screw],
          bufferCapacity: 2,
          trackDelay: 0.2,
          deliveryDelay: 0.4,
          deliveryTimeout: 3,
          airPulse: 0.2,
          airPressureBar: 4,
          tube: "arm/tool/feedTube",
          externalTubeLengthMm: tool.externalTubeLength,
          minimumBendRadiusMm: tool.minimumBendRadius,
          receivingAngularSpeed: 0.01,
          receivingFeedSpeed: 0.001
        }];
      }

      final flat = scene.assemblyDefinition;
      if (flat == null) throw "Fed cell lost its independent supplies";
      final execution = AssemblyState(flat, scene.assemblyState);
      for (i in 0...jobs.length) {
        final stored = AssemblyFrames.withTranslation(state.worldPose("presenter/screw"),
          180 + (i - 1.5) * (cell.presenter.screw.spec.headDiameter + 5),
          -650,
          RobotArmFixture.TABLE_TOP + 15 + 4 + cell.presenter.screw.length);
        execution.setRootPose(jobs[i].screw, stored);
      }
      scene = {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: execution.record(),
        presentation: scene.presentation,
        recipeDocument: scene.recipeDocument,
        recipeDiagnostics: scene.recipeDiagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing
      };
    }
    if (registered) {
      final stagedDefinition = scene.assemblyDefinition;
      if (stagedDefinition == null) throw "Registered screw cell lost its staged assembly";
      final parked = AssemblyState(AssemblyDefinitionFlattener.flatten(stagedDefinition), scene.assemblyState);
      final ready = cell.readyPose();
      for (index in 0...ready.length) parked.setJoint('arm/j${index + 1}', ready[index]);
      scene = {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: parked.record(),
        presentation: scene.presentation,
        recipeDocument: scene.recipeDocument,
        recipeDiagnostics: scene.recipeDiagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing
      };
      final probeTools = [for (tool in robotTools) if (tool.kind == "screwdriver") tool];
      if (probeTools.length != 1) throw "Registered screw cell needs its one mounted screwdriver and mission";
      primaryMission.steps.insert(0,
        {kind: "findWork", at: probeTools[0].contact, contactWork: contactWork(cell, state, scene)});
    }
    var controllerId:Null<String> = null;
    final controllers = scene.controllers;
    if (controllers != null) {
      final owners = [for (controller in controllers) if (controller.kind == "robot"
        && controller.joints.contains("arm/j1")) controller];
      if (owners.length != 1) throw "Whole screw cell lost its arm controller";
      controllerId = owners[0].id;
    }
    var screwEntrySearch:Null<materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch> = null;
    if (forceSearch) {
      if (scene.robotSensors == null) throw "Force-search example lost its screwdriver, sensors or mission";
      final drivers = [for (tool in robotTools) if (tool.kind == "screwdriver") tool];
      if (drivers.length != 1) throw "Force-search example needs its unique screwdriver";
      final contact = drivers[0].contact;
      final sensorId = "arm/tool/force-torque";
      scene.robotSensors.push({kind: "force_torque", id: sensorId, mount: contact});
      screwEntrySearch = forceSearchProfile(sensorId);
    }
    primaryMission = {
      extensions: [
        ScrewdrivingArtifact.missionExtension({
          screwFeeders: screwFeeders,
          blowFeeds: blowFeeds,
          screwEngagement: ScrewdrivingArtifact.settings(primaryMission).screwEngagement,
          screwEntrySearch: screwEntrySearch
        })
      ],
      toolChanger: primaryMission.toolChanger,
      steps: primaryMission.steps,
      loop: primaryMission.loop,
      powerUpOffsets: primaryMission.powerUpOffsets,
      powerUpSideOffsets: primaryMission.powerUpSideOffsets,
      controllerId: controllerId,
      expectedDurationSeconds: primaryMission.expectedDurationSeconds
    };
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [primaryMission],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    return scene;
  }

  public static function assembly():Bytes return SceneArtifact.encode(scene());
  public static function staged():Bytes return SceneArtifact.encode(scene(true));
  public static function fed():Bytes return SceneArtifact.encode(scene(false, true));
  public static function blown():Bytes return SceneArtifact.encode(scene(false, false, true));
  public static function registered():Bytes return SceneArtifact.encode(scene(false, false, false, true));
  public static function registeredForceSearch():Bytes return SceneArtifact.encode(scene(false,
    false,
    false,
    true,
    true));
  public static function forceSearch():Bytes return SceneArtifact.encode(scene(false, false, false, false, true));

  static function forceSearchProfile(sensor:String):materia.process
    .screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEntrySearch {
    final axial = 400.0;
    final lateral = 4000.0;
    final relaxationSeconds = 0.02;
    return {
      sensor: sensor,
      maximumAgeSeconds: 0.02,
      contactForceN: 5,
      contactThresholdN: 2,
      confirmationSamples: 2,
      virtualMass: [lateral * relaxationSeconds, lateral * relaxationSeconds, axial * relaxationSeconds, 1, 1, 1],
      damping: [lateral, lateral, axial, 20, 20, 20],
      maximumLinearSpeed: 0.004,
      maximumAngularSpeed: 0.0002,
      maximumStepSeconds: 0.01,
      approachSpeed: 0.002,
      maximumForceN: 25,
      maximumTorqueNm: 2,
      maximumTravelMeters: 0.045,
      maximumTravelRadians: 0.05,
      maximumRunSeconds: 120,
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
  }

  static function contactWork(cell:ScrewdrivingCellFixture,
      state:AssemblyState, scene:SceneArtifactData):materia.project.SceneContactRegistration.SceneContactWork {
    final frame = "work/plate";
    final parts:Map<String, Part> = Map();
    parts.set(frame, cell.work.plate.geometry(materia.machine.component.ComponentDetail.Envelope));
    final inverse = AssemblyFrames.inverse(state.worldPose(frame));
    for (name in ["fixtureLeft", "fixtureRight"]) {
      final matches = [for (item in cell.components()) if (item.id == name) item];
      if (matches.length != 1) {
        for (part in parts) part.close();
        throw 'Touch registration needs one CAD reference stop named "$name"';
      }
      final relative = AssemblyFrames.compose(inverse, state.worldPose(name));
      final x = AssemblyFrames.transformVector(relative, 1, 0, 0);
      final z = AssemblyFrames.transformVector(relative, 0, 0, 1);
      final local = matches[0].component.geometry(materia.machine.component.ComponentDetail.Envelope);
      var placed:Part;
      try placed = local.placed(Location(Plane(Vector(relative.x, relative.y, relative.z),
        Vector(x.x, x.y, x.z),
        Vector(z.x, z.y, z.z)))) catch (error:Exception) {
          local.close();
          for (part in parts) part.close();
          throw error;
        }
      local.close();
      parts.set(name, placed);
    }
    var faces:Array<materia.project.SceneContactRegistration.SceneContactFace>;
    {
      defer {
        for (part in parts) part.close();
      }
      faces = materia.machine.welding.WeldProbeGeometry.of(parts,
        ["work/plate", "fixtureLeft", "fixtureRight"]).contactFaces(scene.metresPerUnit);
    }
    final pose = state.worldPose(frame);
    final scale = scene.metresPerUnit;
    final measurementError = 0.00001;
    return {
      frame: frame,
      nominal: AssemblyFrame(pose.x * scale, pose.y * scale, pose.z * scale, pose.qx, pose.qy, pose.qz, pose.qw),
      translation: [0.02, 0.02, measurementError],
      rotation: [0, 0, 2 * Math.PI / 180],
      measurementError: measurementError,
      calibratedError: 0.0,
      contactOffset: 0.0,
      faces: faces
    };
  }
}

/** Rigid open bin; its named floor carries all four walls. */
private class ScrewRejectBin extends MachineAssembly {
  public function new() {
    super();
    group("Reject bin");
    addComponent("floor", ArmBlock(80, 80, 4, "steel", "Reject bin floor"));
    for (side in [-1, 1]) {
      final label = side < 0 ? "Left" : "Right";
      for (axis in ["x", "y"]) {
        final name = axis + label;
        addComponent(name, ArmBlock(axis == "x" ? 4 : 72, axis == "x" ? 80 : 4, 40, "steel", "Reject bin wall"));
        addMemberConnector("floor",
          name,
          AssemblyFrames.translation(axis == "x" ? side * 38 : 0, axis == "y" ? side * 38 : 0, 4));
        addMate(name + "-fixed", "fixed", "floor", name, name, "base");
      }
    }
  }
}
