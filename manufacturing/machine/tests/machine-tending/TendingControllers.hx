import BenchMillPreview;
import PartTray.PartTrayChecks;
import TendingReach.TendingReachResult;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.robot.RobotScene;
import materia.cnc.controller.RobotInterfaceChannels;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.RobotController;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.DualArmGripperTool;
import materia.project.SceneArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import std.bytes.Bytes;

/** The independently controlled machines and production reach study of the tending cell. */
class TendingControllers extends MachineAssembly {
  /** Service clearance between the arm riser and the robot cabinet, mm. */
  public static inline final ROBOT_CABINET_SERVICE_GAP_MM:Float = 200;

  public final mill:EnclosedBenchMill;
  public final arm:CobotArm;
  public final reach:TendingReachResult;
  public final production:TendingCyclePlan;
  public final infeedTray:PartTray;
  public final outfeedTray:PartTray;
  public final cellTable:TendingCellTable;

  public function viseSeatPlace():SceneArtifact.SceneArtifactPlace return {
    occurrence: "mill/mill/vise/body",
    connector: "seat"
  };

  public function viseLoadPlace():SceneArtifact.SceneArtifactPlace return {
    occurrence: "mill/mill/vise/body",
    connector: "load"
  };

  /** The infeed slot's seat: where its blank sits, as a camera checks it. */
  public function infeedPlace(row:Int, column:Int):SceneArtifact.SceneArtifactPlace {
    final target = infeedTray.placeTarget(row, column);
    return {occurrence: 'infeedTray/${target.occurrence}', connector: target.connector};
  }

  public function outfeedPlace(row:Int, column:Int):SceneArtifact.SceneArtifactPlace {
    final target = outfeedTray.placeTarget(row, column);
    return {occurrence: 'outfeedTray/${target.occurrence}', connector: target.connector};
  }

  /**
   * `installed` places the trays as they were really set down, each relative to the frame the reach study certified,
   * about the tray's centre; the wrist camera finds them where they are.
   */
  public function new(?production:TendingCyclePlan, ?installed:{infeed:AssemblyFrame, outfeed:AssemblyFrame}) {
    super();
    this.production = production ?? TendingCyclePlan.bearingBlocks();
    // Tended stock enters as a free infeed blank; keep the vise empty in the machine body.
    mill = EnclosedBenchMill(false);
    reach = TendingReachLayout.certified(this.production);
    final infeed = [for (tray in reach.trays) if (tray.id == "infeedTray") tray][0];
    final outfeed = [for (tray in reach.trays) if (tray.id == "outfeedTray") tray][0];
    infeedTray = PartTray(this.production.rows,
      this.production.columns,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      infeed.pitchX,
      infeed.pitchY,
      {firstMarkerId: 0});
    outfeedTray = PartTray(this.production.rows,
      this.production.columns,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      outfeed.pitchX,
      outfeed.pitchY,
      {firstMarkerId: 4});
    cellTable = TendingCellTable(reach.tableWidth, reach.tableDepth, reach.tableTop, reach.tableOffset);
    arm = CobotArm(reach.cls, TendingReach.tendingTool());
    group("Machine");
    // The wrist camera reads the trays; there are no per-slot presence heads.
    final infeedBlanks = MachineAssembly();
    infeedBlanks.group("Material handling");
    for (slot in infeed.slots) {
      final local = AssemblyFrames.compose(AssemblyFrames.inverse(infeed.frame), slot.frame);
      infeedBlanks.addComponent('blank-${slot.row}-${slot.column}',
        TendingBlank(BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT),
        local);
    }
    include("mill", mill);
    exposePort("mains", "mill/mill/powerSupply", "mains");
    final baseX = reach.armPlacement.x, baseY = reach.armPlacement.y;
    final riserHeight = reach.riser;
    final cncNames = RobotInterfaceChannels.cncOutputs();
    final robotNames = RobotInterfaceChannels.robotRequests();
    final riserPose = AssemblyFrames.translation(baseX, baseY, 0);
    group("Robot");
    addComponent("armRiser", TendingCellRiser(riserHeight), riserPose);
    include("arm", arm, reach.armPlacement);
    addMemberConnector("armRiser", "armSeat", TendingCellRiser.armSeatFrame(arm, riserPose, reach.armPlacement));
    addMate("arm-riser", "fixed", "armRiser", "armSeat", "arm/baseFlange", "floor");
    addComponent(
      "robotController",
      RobotController(arm.modules.length, cncNames.length, robotNames.length,
        DualArmGripperTool.VALVE_COIL_OUTPUTS),
      // The robot cabinet stands beside the riser, a service gap away from it.
      AssemblyFrames.translation(baseX + TendingCellRiser.WIDTH / 2 + ROBOT_CABINET_SERVICE_GAP_MM
        + materia.machine.control.ControllerCabinet.WIDTH / 2,
        baseY,
        0)
    );
    final infeedFrame = installed == null ? infeed.frame : AssemblyFrames.compose(infeed.frame, installed.infeed);
    final outfeedFrame = installed == null ? outfeed.frame : AssemblyFrames.compose(outfeed.frame, installed.outfeed);
    group("Infeed");
    include(infeed.id, infeedTray, infeedFrame);
    include("infeed", infeedBlanks, infeedFrame);
    group("Outfeed");
    include(outfeed.id, outfeedTray, outfeedFrame);
    group("Support tables");
    include("cellTable", cellTable, reach.tableFrame);
    for (index in 0...arm.modules.length) {
      connectPorts('robot-axis${index + 1}',
        "robotController",
        'axis${index + 1}',
        'arm/driver${index + 1}',
        "bus");
    }
    connectPorts("robot-gripper-a-close-coil", "robotController", "valve1", "arm/tool/valveA", "coilA");
    connectPorts("robot-gripper-a-open-coil", "robotController", "valve2", "arm/tool/valveA", "coilB");
    connectPorts("robot-gripper-b-close-coil", "robotController", "valve3", "arm/tool/valveB", "coilA");
    connectPorts("robot-gripper-b-open-coil", "robotController", "valve4", "arm/tool/valveB", "coilB");
    connectPorts("robot-gripper-air", "mill/airManifold", "out3", "arm", "compressedAir");
    connectPorts(RobotInterfaceChannels.CNC_READY, "mill/cncController", "output1", "robotController", "input1");
    for (index in 1...cncNames.length) {
      connectPorts(cncNames[index],
        "mill/cncController",
        'output${index + 1}',
        "robotController",
        'input${index + 1}');
    }
    for (index in 0...robotNames.length) {
      connectPorts(robotNames[index],
        "robotController",
        'output${index + 1}',
        "mill/cncController",
        'input${mill.fieldInputCount + index + 1}');
    }
  }

  public static function preview():Bytes return TendingControllers().previewArtifact();

  /** Encode this cell instance so checks can use the geometry-derived load pose it owns. */
  public function previewArtifact():Bytes {
    final cell = this;
    var scene = AssemblyPreview.scene(cell, "tending-controllers");
    if (cell.arm.tool == null) throw "Tending cell has no physical gripper tool";
    final robotTools = RobotScene.robotTools(cell.arm.tool, "arm/tool");
    final robotSensors = RobotScene.robotSensors(cell.arm, "arm/");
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
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: robotTools,
      robotSensors: robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project
    };
    SceneArtifact.assignToolControllers(scene);
    final millProject = SceneArtifact.decode(BenchMillPreview.enclosed());
    final job = MachiningArtifact.machining(millProject.extensions);
    if (job == null || job.target == null) throw "Tending cell needs the bench mill's CNC job and target";
    final updatedJob:SceneArtifactMachining = {
      setupJoints: job.setupJoints,
      kinematicPreview: job.kinematicPreview,
      mission: job.mission,
      powerUpOffsets: job.powerUpOffsets,
      powerUpSideOffsets: job.powerUpSideOffsets,
      program: job.program,
      programFile: job.programFile,
      programSha256: job.programSha256,
      workOffsets: job.workOffsets,
      stockSpacing: job.stockSpacing,
      targets: job.targets,
      axes: [for (axis in job.axes) "mill/" + axis],
      rotaryAxis: job.rotaryAxis,
      spindle: "mill/" + job.spindle,
      channelScope: "mill/" + job.channelScope,
      workOffset: job.workOffset,
      tools: job.tools,
      stocks: [
        for (slot in reach.trays) if (slot.id == "infeedTray")
          for (blank in slot.slots) 'infeed/blank-${blank.row}-${blank.column}'
      ],
      sacrificial: job.sacrificial,
      toolPart: job.toolPart != null ? "mill/" + job.toolPart : null,
      loadedTool: job.loadedTool,
      target: job.target,
      loop: job.loop,
      controller: job.controller,
      controllerId: "mill/cncController",
      loadPosition: job.loadPosition
    };
    final target = [for (part in millProject.parts) if (part.id == updatedJob.target) part];
    if (target.length != 1) throw 'Tending mill target "${updatedJob.target}" is missing';
    scene.parts.push(target[0]);
    final definition = scene.assemblyDefinition;
    if (definition == null || scene.assemblyState == null)
      throw "Tending cell preview needs its assembled machine state";
    stateMillJerk(definition, millProject.assemblyDefinition);
    final state = AssemblyState(definition, scene.assemblyState);
    for (spec in cell.mill.mill.specs) state.setJoint('mill/mill/${spec.id}', spec.initial);
    final park = cell.reach.parkPose;
    if (park.length != 6) throw "Tending cell needs a six-axis arm parking pose";
    for (index in 0...6) state.setJoint('arm/j${index + 1}', park[index]);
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
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project
    };
    MachiningArtifact.attach(scene, updatedJob);
    return SceneArtifact.encode(scene);
  }

  /**
   * Gives the cell's mill the drive jerk limits its own project states, which the CNC job cannot be timed without. They
   * hold here too: the axes carry the same loads, whatever stands beside the mill.
   */
  static function stateMillJerk(cell:AssemblyDefinition, mill:Null<AssemblyDefinition>):Void {
    if (mill == null) throw "Tending cell needs the bench mill's assembly";
    var stated = 0;
    for (source in mill.joints) {
      final jerk = source.limits.jerk;
      if (jerk == null) continue;
      stated++;
      final index = cell.joints.findIndex(joint -> joint.id == "mill/" + source.id);
      if (index < 0) throw 'Tending cell lost the mill joint "${source.id}"';
      final joint = cell.joints[index];
      final limits = joint.limits;
      cell.joints[index] = {
        id: joint.id,
        type: joint.type,
        role: joint.role,
        parent: joint.parent,
        parentConnector: joint.parentConnector,
        child: joint.child,
        childConnector: joint.childConnector,
        axis: joint.axis,
        limits: {
          lower: limits.lower,
          upper: limits.upper,
          velocity: limits.velocity,
          effort: limits.effort,
          overtravel: limits.overtravel,
          acceleration: limits.acceleration,
          jerk: jerk,
          rackingTolerance: limits.rackingTolerance,
          assumptions: limits.assumptions,
          detents: limits.detents,
          rest: limits.rest
        },
        defaultValue: joint.defaultValue,
        closureTolerance: joint.closureTolerance,
        driven: joint.driven,
        includePath: joint.includePath,
        passive: joint.passive,
        stop: joint.stop,
        biasForce: joint.biasForce
      };
    }
    if (stated == 0) throw "The bench mill's project states no drive jerk limits";
  }
}

class TendingControllerChecks {
  public static function run():Void {
    final cell = TendingControllers();
    final scene = SceneArtifact.decode(cell.previewArtifact());
    final sceneDefinition = scene.assemblyDefinition;
    if (sceneDefinition == null) throw "Tending cell has no assembly definition";
    final controllers = scene.controllers;
    final signals = scene.signals;
    if (controllers == null || controllers.length != 2 || signals == null
      || signals.length != RobotInterfaceChannels.cncOutputs().length
      + RobotInterfaceChannels.robotRequests().length) {
      throw "Tending cell needs two controllers and every robot-interface signal wire";
    }
    if (scene.robotTools == null || scene.robotTools.length != 2) throw "Tending cell must save both mounted grippers";
    for (tool in scene.robotTools) {
      if (tool.kind != "gripper" || tool.gripper == null || tool.sensor == null)
        throw "Each tending gripper needs physical jaw limits and feedback";
    }
    final owners = Map<String, String>();
    for (control in controllers) {
      for (joint in control.joints) {
        if (owners.exists(joint)) throw 'Joint "$joint" belongs to two controllers';
        owners.set(joint, control.id);
      }
    }
    if (owners.get("mill/mill/x") != "mill/cncController" || owners.get("arm/j1") != "robotController")
      throw "Cabinet wiring did not own the CNC and robot axes";
    for (name in RobotInterfaceChannels.cncOutputs()) {
      if (signals.count(wire -> wire.name == name) != 1)
        throw 'Cell wiring must publish CNC output "$name" exactly once';
    }
    for (name in RobotInterfaceChannels.robotRequests()) {
      if (signals.count(wire -> wire.name == name)
        != 1) {
        throw 'Cell wiring must publish robot request "$name" exactly once';
      }
    }
    for (control in controllers) {
      if (control.id == "mill/cncController") {
        for (sensor in [
          "mill/door-closed",
          "mill/door-open",
          "mill/vise-open",
          "mill/vise-clamped",
          "mill/stock-present"
        ]) {
          if (!control.sensors.contains(sensor)) throw 'Cabinet input wiring did not own sensor "$sensor"';
        }
      }
    }
    final infeedStockIds = [
      for (item in materia.assembly.AssemblyDefinitionFlattener.flatten(sceneDefinition).occurrences)
        if (item.id.startsWith("infeed/blank-")) item.id
    ];
    final tendingJob = MachiningArtifact.machining(scene.extensions);
    final fixedViseStock = [
      for (item in materia.assembly.AssemblyDefinitionFlattener.flatten(sceneDefinition).occurrences)
        if (item.id == "mill/mill/stock") item.id
    ];
    if (fixedViseStock.length != 0)
      throw "A tending cell starts with an empty vise; its stock arrives as a free infeed blank";
    if (tendingJob == null || infeedStockIds.length != 6 || tendingJob.stocks.length != infeedStockIds.length)
      throw "The tending CNC job needs every dynamic infeed blank as a stock source";
    for (axis in tendingJob.axes) {
      if (sceneDefinition.joints.count(joint -> joint.id == axis && joint.limits.jerk != null) != 1)
        throw 'The tending CNC axis "$axis" needs its drive jerk limit';
    }
    for (id in infeedStockIds) {
      if (!tendingJob.stocks.contains(id))
        throw 'The tending CNC job omits infeed stock "$id"';
    }
    final mill = [for (control in controllers) if (control.id == "mill/cncController") control][0];
    final robot = [for (control in controllers) if (control.id == "robotController") control][0];
    for (channel in [
      "arm/tool/valveA/coilA",
      "arm/tool/valveA/coilB",
      "arm/tool/valveB/coilA",
      "arm/tool/valveB/coilB"
    ]) {
      if (!robot.channels.contains(channel)) throw 'Robot cabinet must own gripper coil "$channel"';
    }
    if (robot.joints.count(joint -> joint.endsWith("gripperA/jaw-left-slide")) != 1
      || robot.joints.count(joint -> joint.endsWith("gripperB/jaw-left-slide")) != 1) {
      throw "Robot cabinet must own both gripper cylinder joints";
    }
    PartTrayChecks.run();
    if (sceneDefinition.occurrences.count(item -> item.id.startsWith("infeed/blank-")) != 6)
      throw "Tending cell needs six free infeed blank identities";
    final cameras = scene.robotSensors == null ? []
      : [for (sensor in scene.robotSensors) if (sensor.kind == "camera") sensor];
    if (cameras.length != 1 || cameras[0].mount.occurrence != "arm/tool/camera")
      throw "Tending cell needs its one wrist camera on the tool";
    final printed = scene.machineMotion == null || scene.machineMotion.printedPatterns == null ? []
      : scene.machineMotion.printedPatterns;
    for (tray in ["infeedTray", "outfeedTray"]) {
      for (index in 0...4) {
        if (printed.count(pattern -> pattern.occurrence == '$tray/${PartTray.markerOccurrence(index)}'
          && pattern.marker != null) != 1) {
          throw 'Tray "$tray" needs its corner marker $index';
        }
      }
    }
    final sensor = "mill/door-closed";
    mill.sensors.remove(sensor);
    robot.sensors.push(sensor);
    rejects(scene, "observes joint", "A field sensor wired away from its joint owner needs a cell signal");
    robot.sensors.remove(sensor);
    mill.sensors.push(sensor);
    robot.sensors.push(sensor);
    rejects(scene, "unique owner", "A sensor cannot belong to both runtimes");
    robot.sensors.remove(sensor);
    final channel = mill.channels[0];
    mill.channels.push(channel);
    rejects(scene, "duplicate or empty channel",
      "Controller channels must be unique after shared-valve deduplication");
    mill.channels.pop();
    SceneArtifact.encode(scene);
    final assemblyState = scene.assemblyState;
    if (assemblyState == null) throw "Tending cell has no arm parking state";
    final parking = AssemblyState(sceneDefinition, assemblyState);
    for (index in 0...6) {
      if (Math.abs(parking.joint('arm/j${index + 1}') - cell.reach.parkPose[index]) > 1e-9)
        throw "Tending cell start state differs from the arm's checked mill-clear park pose";
    }
    final layout = cell.reach;
    if (layout.cls != TendingReach.ARM_CLASS || layout.riser != TendingReach.RISER_HEIGHT_MM
      || layout.poses.length != TendingReach.expectedPoseCount(cell.production) || layout.jointMargin < 0.1
      || layout.wristSine < 0.2 || cell.arm.cls != layout.cls) {
      throw 'Tending cell must use the asserted reach result: '
        + '${layout.cls}/${layout.riser}/${layout.poses.length}, joint=${layout.jointMargin}, wrist=${layout.wristSine}';
    }
    final cellScene = AssemblyPreview.scene(cell, "tending-cell-layout");
    final cellDefinition = cellScene.assemblyDefinition;
    if (cellDefinition == null) throw "Tending cell layout preview has no assembly definition";
    if (cell.cellTable.bankWidth != layout.tableWidth || cell.cellTable.depth != layout.tableDepth
      || cell.cellTable.topHeight != layout.tableTop
      || cellDefinition.occurrences.count(item -> item.id.startsWith("cellTable/")) != 378) {
      throw "Both tray banks need complete extrusion tables with tops, rails, brackets and feet";
    }
    final state = AssemblyState(cellDefinition, cellScene.assemblyState);
    final baseFloor = state.worldConnector("arm/baseFlange", "floor");
    final expectedFloor = TendingCellRiser.armFloorFrame(cell.arm, layout.armPlacement);
    if (!sameFrame(baseFloor, expectedFloor))
      throw "Tending cell riser seat differs from the reach-study arm placement";
    final baseFlange = state.worldPose("arm/baseFlange");
    if (!sameFrame(baseFlange, layout.armBaseFlange))
      throw "Tending cell base-flange frame differs from the fixed mount used by its reach study";
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    if (owners.keys().hasNext() == false) throw "Tending cell has no moving joints";
  }

  static function sameFrame(first:AssemblyFrame, second:AssemblyFrame):Bool {
    final dot = first.qx * second.qx + first.qy * second.qy + first.qz * second.qz + first.qw * second.qw;
    return Math.abs(first.x - second.x) <= 1e-6 && Math.abs(first.y - second.y) <= 1e-6
      && Math.abs(first.z - second.z) <= 1e-6 && 1 - Math.abs(dot) <= 1e-9;
  }

  static function rejects(scene:SceneArtifact.SceneArtifactData, expected:String, message:String):Void {
    var rejected = false;
    try SceneArtifact.encode(scene) catch (error:Exception) rejected = '$error'.contains(expected);
    if (!rejected) throw message;
  }
}
