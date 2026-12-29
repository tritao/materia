package app;

import app.headless.GeneratedAssemblyScene;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.control.DigitalSensor;
import materia.machine.control.RobotController;
import materia.machine.milling.FixtureBlock;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robot.RobotScene;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.robotics.ParallelGripperSpec;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.testing.ScrewdrivingAssemblyPreviewFixture;
import materia.machine.testing.ScrewdrivingCellFixture;
import materia.machine.testing.ScrewdrivingPreviewFixture;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import std.bytes.Bytes;

/** Separate handling and fastening controllers, with fixed tools and sensed tray pockets. */
private class PickPlaceFastenCellFixture extends ScrewdrivingCellFixture {
  static inline final FIXTURE_LIFT_MM = 15.0;
  static inline final RELEASE_CLEARANCE_MM = 0.2;
  public static inline final HANDLING_CONTROLLER = "handlingController";
  public static inline final FASTENING_CONTROLLER = "fasteningController";
  public static inline final PART_READY = "part-ready";
  public static inline final FASTENED = "fastened";
  public final handling:RobotArmFixture;
  public final gripper:DualArmGripperTool;
  public final housingTray:PartTray;
  public final plateTray:PartTray;
  public final outfeedTray:PartTray;
  public private(set) var handlingPark:Array<Float> = [];
  final wiredPresenters:Map<String, Bool> = [];

  public function new() {
    super({
      bit: ScrewdriverBit(HexSocket(5), 45, 6, 0.05),
      bearing: DeepGrooveBearing.metric("6003"),
      plateEdgeMargin: 30,
      fixtureHeight: 15,
      presenterX: 180,
      presenterY: -450,
      bearingFitted: false,
      fieldHeads: true,
      workSeatLiftMm: FIXTURE_LIFT_MM
    });
    final housing = work.flange.housing;
    gripper = DualArmGripperTool(32,
      housing.face,
      60,
      16,
      {
        fingerDepth: 12,
        fingerWidth: 6,
        secondSpec: ParallelGripperSpec(32, work.plate.width, 60, 16, {fingerDepth: 12, fingerWidth: 6})
      });
    handling = RobotArmFixture(false, gripper);
    housingTray = PartTray(1, 1, housing.face, housing.face, housing.face + 20, housing.face + 20, {firstMarkerId: 0});
    plateTray = PartTray(1,
      1,
      work.plate.width,
      work.plate.width,
      work.plate.width + 20,
      work.plate.width + 20,
      {firstMarkerId: 4});
    outfeedTray = PartTray(1,
      1,
      work.plate.width,
      work.plate.width,
      work.plate.width + 20,
      work.plate.width + 20,
      {firstMarkerId: 8});
    replaceComponent("table", ArmTable(800, 400, RobotArmFixture.TABLE_TOP));
    group("Handling robot");
    include("handling",
      handling,
      AssemblyFrame(-550, -450, 0, 0, 0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4)));
    group("Material handling");
    addComponent("handlingTable",
      ArmTable(800, 350, RobotArmFixture.TABLE_TOP), AssemblyFrames.translation(-400, -920, 0));
    include("housingTray", housingTray, AssemblyFrames.translation(-650, -850, RobotArmFixture.TABLE_TOP));
    include("plateTray", plateTray, AssemblyFrames.translation(-400, -850, RobotArmFixture.TABLE_TOP));
    include("outfeedTray", outfeedTray, AssemblyFrames.translation(-150, -850, RobotArmFixture.TABLE_TOP));
    addMemberConnector("work/plate", "grasp", AssemblyFrames.alongY(0, 0, work.plate.thickness, 0, 0, 1));
    addMemberConnector("work/flange/housing", "grasp", AssemblyFrames.alongY(0, 0, housing.depth, 0, 0, 1));
    addMemberConnector("table", "plateSeat", AssemblyFrames.translation(0, 20, workSeatZMm));
    addMemberConnector("work/plate", "housingSeat", AssemblyFrames.alongY(0, 0, work.plate.thickness, 0, 0, 1));
    addMemberConnector("table", "plateRelease", AssemblyFrames.translation(0, 20, workSeatZMm + RELEASE_CLEARANCE_MM));
    addMemberConnector("work/plate",
      "housingRelease",
      AssemblyFrames.alongY(0, 0, work.plate.thickness + RELEASE_CLEARANCE_MM, 0, 0, 1));
    addMemberConnector("outfeedTray/seat-r0-c0-x-1-y-1",
      "release",
      AssemblyFrames.compose(AssemblyFrames.translation(0, 0, RELEASE_CLEARANCE_MM),
      memberConnectorFrame("outfeedTray/seat-r0-c0-x-1-y-1", "seat")));
    group("Controls and services");
    addComponent(HANDLING_CONTROLLER, RobotController(6, 5, 1, 4), AssemblyFrames.translation(-1100, -450, 0));
    addComponent(FASTENING_CONTROLLER, RobotController(6, 9, 9, 0), AssemblyFrames.translation(-450, 200, 0));
    for (axis in 1...7) {
      connectPorts('handling-axis$axis', HANDLING_CONTROLLER, 'axis$axis', 'handling/driver$axis', "bus");
      connectPorts('fastening-axis$axis', FASTENING_CONTROLLER, 'axis$axis', 'arm/driver$axis', "bus");
    }
    for (index in 0...4) {
      connectPorts('handling-valve${index + 1}',
        HANDLING_CONTROLLER,
        'valve${index + 1}',
        index < 2 ? "handling/tool/valveA" : "handling/tool/valveB",
        index % 2 == 0 ? "coilA" : "coilB");
    }
    addComponent("handlingAir", AirSupply(), AssemblyFrames.translation(-1100, -250, 0));
    connectPorts("handling-air", "handlingAir", "air", "handling", "compressedAir");
    connectPorts(PART_READY, HANDLING_CONTROLLER, "output1", FASTENING_CONTROLLER, "input1");
    connectPorts(FASTENED, FASTENING_CONTROLLER, "output1", HANDLING_CONTROLLER, "input1");
    presence("housing-present", "housingTray", housing.face, housing.depth + 5, 2, gripper.spec.fingerDepth);
    presence("plate-present", "plateTray", work.plate.width, work.plate.thickness + 5, 3, gripper.specB.fingerDepth);
    presence("outfeed-present",
      "outfeedTray", work.plate.width, work.plate.thickness + 5, 4, gripper.specB.fingerDepth);
    final fixtureHeadX = gripper.specB.fingerDepth / 2 + DigitalSensor.BODY_WIDTH / 2 + 5;
    addComponent("fixturePresenceRiser",
      FixtureBlock(DigitalSensor.BODY_WIDTH, DigitalSensor.BODY_DEPTH, workSeatZMm - RobotArmFixture.TABLE_TOP),
      AssemblyFrames.translation(fixtureHeadX, -500 - work.plate.width / 2 - 9, RobotArmFixture.TABLE_TOP));
    addComponent("fixture-present",
      DigitalSensor("presence"),
      AssemblyFrames.translation(fixtureHeadX, -500 - work.plate.width / 2 - 9, workSeatZMm));
    addPresence("fixture-present", "table/plateSeat", work.plate.thickness + 5);
    connectPorts("fixture-presence-input", "fixture-present", "signal", HANDLING_CONTROLLER, "input5");
    configureSupplies();
  }

  override public function configureSupplies():Void {
    final names =
      [for (entry in components()) if (entry.id.endsWith("/escapement")) entry.id.removeSuffix("/escapement")];
    std.Comparison.sort(names);
    for (name in names) {
      if (!wiredPresenters.exists(name)) {
        final terminal = [for (_ in wiredPresenters) true].length + 2;
        connectPorts(name + "-gate-control", FASTENING_CONTROLLER, 'output$terminal', name + "/escapement", "control");
        connectPorts(name + "-presence-input", name + "/part-present", "signal", FASTENING_CONTROLLER,
          'input$terminal');
        wiredPresenters.set(name, true);
      }
    }
  }

  function presence(name:String, tray:String, depth:Float, range:Float, input:Int, fingerDepth:Float):Void {
    final seat = connector(tray + "/slot-0-0");
    final parentPose = solvedPoses().get(seat.instanceId);
    if (parentPose == null) throw 'Missing solved pose for "${seat.instanceId}"';
    final frame = AssemblyFrames.compose(parentPose,
      memberConnectorFrame(seat.instanceId, seat.connectorName));
    addComponent(name,
      DigitalSensor("presence"),
      AssemblyFrames.translation(frame.x + fingerDepth / 2 + DigitalSensor.BODY_WIDTH / 2 + 5,
      frame.y - depth / 2 - 9,
      frame.z));
    addPresence(name, tray + "/slot-0-0", range);
    connectPorts(name + "-input", name, "signal", HANDLING_CONTROLLER, 'input$input');
  }

  override public function initializeState(state:AssemblyState):Void {
    super.initializeState(state);
    final joints = [for (i in 1...7) 'handling/j$i'];
    final limits = [for (spec in handling.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    final park = materia.machine.robot.ToolAxisReach.solve(state,
      {
        joints: joints,
        limits: limits,
        occurrence: "handling/tool/gripperA/body",
        connector: "tcp"
      },
      {
        position: {x: -450, y: -850, z: 500},
        direction: {x: 0, y: 0, z: -1},
        xDirection: {x: -1, y: 0, z: 0}
      },
      [for (spec in handling.specs) spec.initial]);
    if (park == null) throw "Handling arm has no reachable park clear of the fastening fixture";
    handlingPark = park;
    for (i in 0...park.length) state.setJoint(joints[i], park[i]);
  }
}

/** In-process two-arm pick, place, and fasten fixture for app/MuJoCo tests. */
class PickPlaceFastenSceneFixture {
  static final HOUSING_DYNAMIC_PARTS:Array<String> = [
    "work/flange/screw1",
    "work/flange/screw2",
    "work/flange/screw3",
    "work/flange/screw4",
    "replacement/screw1",
    "replacement/screw2",
    "replacement/screw3",
    "replacement/screw4",
    "work/flange/housing"
  ];

  static final FULL_DYNAMIC_PARTS:Array<String> = [
    "work/flange/screw1",
    "work/flange/screw2",
    "work/flange/screw3",
    "work/flange/screw4",
    "replacement/screw1",
    "replacement/screw2",
    "replacement/screw3",
    "replacement/screw4",
    "work/plate",
    "work/flange/housing"
  ];

  static function handlingSteps(cell:PickPlaceFastenCellFixture, housingOnly:Bool):Array<SceneArtifactMissionStep> {
    final steps:Array<SceneArtifactMissionStep> = [];
    final housingTool = "handling/tool/gripperA/body.close";
    final plateTool = "handling/tool/gripperB/body.close";
    function wait(name:String, value:Bool, timeout:Float = 10):Void steps.push({
      kind: "waitFor",
      waitFor: {name: name, value: value, timeout: timeout}
    });
    function signal(name:String, value:Bool):Void steps.push({kind: "signal", signal: {name: name, value: value}});
    function pick(part:String, tool:String):Void steps.push({
      kind: "pick",
      at: {occurrence: part, connector: "grasp"},
      tool: tool,
      toolYaw: tool == plateTool ? Math.PI / 2 : Math.PI,
      approachDistance: 0.08,
      timeoutSeconds: 60
    });
    function place(part:String, connector:String, tool:String):Void steps.push({
      kind: "place",
      at: {occurrence: part, connector: connector},
      tool: tool,
      toolYaw: tool == plateTool ? Math.PI / 2 : Math.PI,
      approachDistance: 0.08,
      timeoutSeconds: 60
    });
    function park():Void steps.push({
      kind: "moveJoints",
      at: {
        occurrence: "handling/tool/gripperA/body",
        connector: "tcp"
      },
      joints: [for (i in 0...6) {
        joint: 'handling/j${i + 1}', position: cell.handlingPark[i]
      }],
      timeoutSeconds: 60
    });
    signal(PickPlaceFastenCellFixture.PART_READY, false);
    if (!housingOnly) {
      wait("plate-present", true);
      pick("work/plate", plateTool);
      place("table", "plateRelease", plateTool);
      wait("fixture-present", true);
    }
    wait("housing-present", true);
    pick("work/flange/housing", housingTool);
    place("work/plate", "housingRelease", housingTool);
    park();
    signal(PickPlaceFastenCellFixture.PART_READY, true);
    wait(PickPlaceFastenCellFixture.FASTENED, true, 300);
    signal(PickPlaceFastenCellFixture.PART_READY, false);
    wait(PickPlaceFastenCellFixture.FASTENED, false);
    if (!housingOnly) {
      wait("outfeed-present", false);
      pick("work/plate", plateTool);
      place("outfeedTray/seat-r0-c0-x-1-y-1", "release", plateTool);
      park();
      wait("outfeed-present", true);
    }
    return steps;
  }

  public static function cellBytes():Bytes {
    final cell = PickPlaceFastenCellFixture();
    var scene = AssemblyPreview.scene(cell, "pick-place-fasten");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: ScrewdrivingPreviewFixture.state(cell, "pick-place-fasten").record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool").concat(RobotScene.robotTools(cell.handling.tool,
        "handling/tool")),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    return SceneArtifact.encode(scene);
  }

  public static function cycleScene(housingOnly:Bool = false):SceneArtifactData {
    final equipment = PickPlaceFastenCellFixture();
    var scene = ScrewdrivingAssemblyPreviewFixture.scene(false, false, false, false, false, equipment);
    final robotTools = scene.robotTools;
    if (robotTools == null) throw "Assembly cycle lost its robot tools";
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
      robotTools: robotTools.concat(RobotScene.robotTools(equipment.handling.tool, "handling/tool")),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    var definition = scene.assemblyDefinition;
    final missions = scene.missions;
    if (definition == null || missions == null
      || missions.length != 1) {
      throw "Assembly cycle lost its fastening program or CAD definition";
    }
    final state = AssemblyState(definition, scene.assemblyState);
    final fastening = missions[0];
    final steps = fastening.steps;
    for (i in 0...steps.length) {
      final step = steps[i];
      if (step.screw != null) {
        switch step.screw {
          case Single(job):
            steps[i] = {
              kind: step.kind,
              configuration: step.configuration,
              pose: step.pose,
              at: step.at,
              yaw: step.yaw,
              toolYaw: step.toolYaw,
              grasp: step.grasp,
              weld: step.weld,
              screw: materia.project.SceneScrewInvocation.ScrewInvocation.Required(job),
              joints: step.joints,
              contactWork: step.contactWork,
              signal: step.signal,
              waitFor: step.waitFor,
              poses: step.poses,
              timeoutSeconds: step.timeoutSeconds,
              approachDistance: step.approachDistance,
              tool: step.tool,
              targetToolId: step.targetToolId,
              look: step.look,
              toolRotation: step.toolRotation,
              approachAxis: step.approachAxis,
              extensions: step.extensions
            };
          case Snug(_, _), Final(_), Required(_):
            throw "Assembly cycle expects independently qualified single-pass fastenings";
        }
      }
    }
    final screwPark = [for (i in 1...7) {
      joint: 'arm/j$i', position: state.joint('arm/j$i')
    }];
    steps.insert(0,
      {kind: "waitFor", waitFor: {name: PickPlaceFastenCellFixture.PART_READY, value: true, timeout: 180}});
    steps.push({
      kind: "moveJoints",
      at: {occurrence: "arm/toolFlange", connector: "face"},
      joints: screwPark,
      timeoutSeconds: 60
    });
    steps.push({kind: "signal", signal: {name: PickPlaceFastenCellFixture.FASTENED, value: true}});
    steps.push({kind: "waitFor",
      waitFor: {name: PickPlaceFastenCellFixture.PART_READY, value: false, timeout: 180}});
    steps.push({kind: "signal", signal: {name: PickPlaceFastenCellFixture.FASTENED, value: false}});
    missions[0] = {
      screwFeeders: fastening.screwFeeders,
      blowFeeds: fastening.blowFeeds,
      screwEngagement: {
        mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
        maximumAxialForceN: 200,
        threadStiffnessNPerM: 1.0e7
      },
      toolChanger: fastening.toolChanger,
      screwEntrySearch: fastening.screwEntrySearch,
      steps: steps,
      loop: fastening.loop,
      powerUpOffsets: fastening.powerUpOffsets,
      powerUpSideOffsets: fastening.powerUpSideOffsets,
      controllerId: fastening.controllerId,
      expectedDurationSeconds: fastening.expectedDurationSeconds
    };
    missions.push({
      controllerId: PickPlaceFastenCellFixture.HANDLING_CONTROLLER,
      loop: false,
      steps: handlingSteps(equipment, housingOnly)
    });
    final freed = ["work/flange/housing"];
    if (!housingOnly) freed.push("work/plate");
    final poses:Map<String, AssemblyFrame> = [
      "work/flange/housing" => state.worldConnector("housingTray/seat-r0-c0-x-1-y-1", "seat"),
      "work/plate" => state.worldConnector("plateTray/seat-r0-c0-x-1-y-1", "seat")
    ];
    final updatedOccurrences = [for (occurrence in definition.occurrences) {
      if (freed.contains(occurrence.id)) {
        final pose = poses.get(occurrence.id);
        if (pose == null) throw 'Missing initial pose for "${occurrence.id}"';
        {
          id: occurrence.id,
          definition: occurrence.definition,
          initialPose: pose,
          assembly: occurrence.assembly,
          grounded: occurrence.grounded,
          includePath: occurrence.includePath,
          visible: occurrence.visible,
          groupPath: occurrence.groupPath,
          selectionKinds: occurrence.selectionKinds,
          includeFolder: occurrence.includeFolder
        };
      } else {
        occurrence;
      }
    }];
    definition = {
      schemaVersion: definition.schemaVersion,
      id: definition.id,
      lengthUnit: definition.lengthUnit,
      definitions: definition.definitions,
      occurrences: updatedOccurrences,
      joints: [for (joint in definition.joints) if (!freed.contains(joint.parent)
        && !freed.contains(joint.child)) joint],
      couplings: definition.couplings,
      assemblies: definition.assemblies,
      exposedConnectors: definition.exposedConnectors,
      mates: definition.mates == null ? null : [for (mate in definition.mates) if (!freed.contains(mate.first)
        && !freed.contains(mate.second)) mate],
      actuators: definition.actuators,
      encoders: definition.encoders,
      elasticNetworks: definition.elasticNetworks,
      sensors: definition.sensors,
      switches: definition.switches
    };
    final previous = state.record();
    final execution = AssemblyState(definition,
      {
        schemaVersion: previous.schemaVersion,
        definition: definition.id,
        jointCoordinates: previous.jointCoordinates,
        rootPoses: [for (root in previous.rootPoses) if (!freed.contains(root.occurrence)) root]
      });
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: definition,
      assemblyState: execution.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return scene;
  }

  public static function loadCycle(housingOnly:Bool = false):GeneratedAssemblyScene
    return ScrewdrivingSceneFixture.loadWithDynamicParts(SceneArtifact.encode(cycleScene(housingOnly)),
      housingOnly ? HOUSING_DYNAMIC_PARTS : FULL_DYNAMIC_PARTS);
}
