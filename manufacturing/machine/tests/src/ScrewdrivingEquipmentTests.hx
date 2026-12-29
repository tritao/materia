import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.cadbridge.EndEffectorRuntimeBridge;
import materia.cadbridge.robot.EndEffectorControls;
import materia.cadbridge.robot.RobotScene;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.screwdriving.TighteningController;
import materia.machine.screwdriving.TighteningSupplyFacet;
import materia.machine.testing.ScrewdrivingCellFixture;
import materia.machine.testing.ScrewdrivingChecksFixture;
import materia.machine.testing.ScrewdrivingPreviewFixture;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact;

/** Equipment identity, real joints and rejected cell designs; no tightening outcomes yet. */
class ScrewdrivingEquipmentTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function rejects(run:() -> Void, message:String):Void {
    var refusal = "";
    try run() catch (error:Exception) refusal = '$error';
    check(refusal.contains(message), 'Expected "$message", got "$refusal"');
  }
  public static function run():Void {
    count = 0;
    final cell = ScrewdrivingCellFixture();
    ScrewdrivingChecksFixture.check(cell);
    check(cell.work.fastenings().require().length == 4, "All four CAD connections are accessible");
    final controls = EndEffectorControls.derive(cell.arm.tool, "arm/tool");
    check(controls.drivers.length == 1
      && controls.controls.length == 1 && controls.arcs.length == 0 && controls.suctions.length == 0,
      "The driver owns one control and is not a suction or torch tool");
    final driver = controls.drivers[0];
    check(driver.channel == "arm/tool/driver/carrier.drive"
      && driver.directionChannel == "arm/tool/driver/carrier.direction" && driver.programChannel
      == "arm/tool/driver/carrier.program" && driver.vacuumChannel == "arm/tool/driver/carrier.vacuum",
      "All four channels follow the capability member");
    check(driver.feedJoint == "arm/tool/driver/feed"
      && driver.spindleJoint == "arm/tool/driver/spindle" && driver.strokeEncoder == "arm/tool/driver/stroke",
      "The real joints and encoder are named within the driver scope");
    final state = ScrewdrivingPreviewFixture.state(cell);
    final initial = state.worldConnector("arm/tool/driver/carrier", "tcp");
    state.setJoint(driver.feedJoint, -10);
    final retracted = state.worldConnector("arm/tool/driver/carrier", "tcp");
    final axis = AssemblyFrames.transformVector(initial, 0, 0, 1);
    check(Math.abs((retracted.x
      - initial.x) * axis.x + (retracted.y - initial.y) * axis.y + (retracted.z - initial.z) * axis.z + 10) < 1e-6,
      "The feed moves the TCP ten mm backward on its own axis");
    state.setJoint(driver.spindleJoint, Math.PI / 2);
    final turned = state.worldConnector("arm/tool/driver/carrier", "tcp");
    check(Math.abs(turned.x - retracted.x) + Math.abs(turned.y - retracted.y) + Math.abs(turned.z - retracted.z) < 1e-6,
      "Spindle rotation retains the axial TCP");
    function withRobotTools(s:materia.project.SceneArtifact.SceneArtifactData,
        tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):SceneArtifact.SceneArtifactData return {
          extensions: s.extensions,
          lengthUnit: s.lengthUnit,
          metresPerUnit: s.metresPerUnit,
          parts: s.parts,
          assemblyDefinition: s.assemblyDefinition,
          assemblyState: s.assemblyState,
          presentation: s.presentation,
          recipeDocument: s.recipeDocument,
          recipeDiagnostics: s.recipeDiagnostics,
          machining: s.machining,
          mobileBase: s.mobileBase,
          missions: s.missions,
          robotTools: tools,
          robotSensors: s.robotSensors,
          machineMotion: s.machineMotion,
          controllers: s.controllers,
          signals: s.signals,
          project: s.project,
          printing: s.printing
        };
    function withDef(s:materia.project.SceneArtifact.SceneArtifactData,
        def:materia.assembly.AssemblyDefinition):materia.project.SceneArtifact.SceneArtifactData return {
          extensions: s.extensions,
          lengthUnit: s.lengthUnit,
          metresPerUnit: s.metresPerUnit,
          parts: s.parts,
          assemblyDefinition: def,
          assemblyState: s.assemblyState,
          presentation: s.presentation,
          recipeDocument: s.recipeDocument,
          recipeDiagnostics: s.recipeDiagnostics,
          machining: s.machining,
          mobileBase: s.mobileBase,
          missions: s.missions,
          robotTools: s.robotTools,
          robotSensors: s.robotSensors,
          machineMotion: s.machineMotion,
          controllers: s.controllers,
          signals: s.signals,
          project: s.project,
          printing: s.printing
        };
    function withDriver(t:materia.project.SceneArtifact.SceneArtifactRobotTool,
        d:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver,
        keepSensor:Bool = true):materia.project.SceneArtifact.SceneArtifactRobotTool return {
          kind: t.kind,
          controller: t.controller,
          members: t.members,
          contact: t.contact,
          channel: t.channel,
          sensor: keepSensor ? t.sensor : null,
          gripper: t.gripper,
          torch: t.torch,
          extensions: [ScrewdrivingArtifact.screwdriverExtension(d)]
        };
    function patchDriver(d:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver,
        ?bitSize:String, ?bitMember:String,
        ?directionChannel:String, ?feedJoint:String, ?strokeEncoder:String, ?maxTorque:Float, ?strokeMm:Float,
        ?springRate:Float):materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver return {
          bit: bitSize != null ? {kind: d.bit.kind, size: bitSize} : d.bit,
          bitMember: bitMember ?? d.bitMember,
          directionChannel: directionChannel ?? d.directionChannel,
          programChannel: d.programChannel,
          vacuumChannel: d.vacuumChannel,
          feedJoint: feedJoint ?? d.feedJoint,
          spindleJoint: d.spindleJoint,
          strokeEncoder: strokeEncoder ?? d.strokeEncoder,
          maxTorque: maxTorque ?? d.maxTorque,
          maxSpeed: d.maxSpeed,
          strokeMm: strokeMm ?? d.strokeMm,
          springRate: springRate ?? d.springRate
        };
    final scene = withRobotTools(AssemblyPreview.scene(cell, "screwdriver-test"),
      RobotScene.robotTools(cell.arm.tool, "arm/tool"));
    final encoded = SceneArtifact.encode(scene);
    final restored = SceneArtifact.decode(encoded);
    final tools = restored.robotTools;
    if (tools == null || tools.length != 1) throw "Missing driver after artifact round trip";
    final tool = tools[0];
    final data = ScrewdrivingArtifact.screwdriver(tool);
    if (data == null) throw "Missing driver capability after artifact round trip";
    check(tool.kind == "screwdriver" && tool.sensor == driver.sensor
      && data.springRate == driver.springRate && data.strokeMm == driver.strokeMm && data.bit.kind == driver.bit.kind
      && data.bit.size == driver.bit.size && data.bitMember == "arm/tool/driver/bit",
      "Driver, exact CAD bit member, spring and sensed stroke survive the current artifact format");
    // A portable stroke is in mm even when its mechanical joint uses metres.
    var metric = SceneArtifact.decode(encoded);
    final flatDef = AssemblyDefinitionFlattener.flatten(metric.assemblyDefinition
      ?? throw Exception("Missing assembly definition"));
    final metricJoints = [for (joint in flatDef.joints) joint.id != driver.feedJoint ? joint : {final l = joint.limits;
    {
      id: joint.id,
      type: joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: {
        lower: -driver.strokeMm / 1000,
        upper: 0.0,
        velocity: l.velocity,
        effort: l.effort,
        overtravel: l.overtravel,
        acceleration: l.acceleration,
        jerk: l.jerk,
        rackingTolerance: l.rackingTolerance,
        assumptions: l.assumptions,
        detents: l.detents,
        rest: l.rest
      },
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      driven: joint.driven,
      includePath: joint.includePath,
      passive: joint.passive,
      stop: joint.stop,
      biasForce: joint.biasForce
    };
    }];
    final metricDefinition:materia.assembly.AssemblyDefinition = {
      schemaVersion: flatDef.schemaVersion,
      id: flatDef.id,
      lengthUnit: "m",
      definitions: flatDef.definitions,
      occurrences: flatDef.occurrences,
      joints: metricJoints,
      couplings: flatDef.couplings,
      assemblies: flatDef.assemblies,
      exposedConnectors: flatDef.exposedConnectors,
      mates: flatDef.mates,
      actuators: flatDef.actuators,
      encoders: flatDef.encoders,
      elasticNetworks: flatDef.elasticNetworks,
      sensors: flatDef.sensors,
      switches: flatDef.switches
    };
    metric = withDef(metric, metricDefinition);
    final metricCopy = SceneArtifact.decode(SceneArtifact.encode(metric));
    final metricTools = metricCopy.robotTools;
    if (metricTools == null || metricTools.length != 1) throw "Missing metre fixture tool";
    final metricDriver = ScrewdrivingArtifact.screwdriver(metricTools[0]);
    if (metricDriver == null) throw "Missing metre fixture driver";
    check(metricDriver.strokeMm == driver.strokeMm,
      "Feed limits use the assembly's length unit while the capability retains mm");
    final previous = encoded.sub(0, encoded.length);
    previous.setInt32(4, 28);
    rejects(() -> {
      SceneArtifact.decode(previous);
    }, "schema v28 is unsupported");
    final robotTools = scene.robotTools;
    if (robotTools == null) throw "Missing fixture robot tools";
    final badTool = robotTools[0];
    final rawBad = ScrewdrivingArtifact.screwdriver(badTool);
    if (rawBad == null) throw "Missing fixture driver";
    final bad:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver = rawBad;
    final refData:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver = data;
    function sceneWith(d:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver,
        keepSensor:Bool = true)
      return withRobotTools(scene, [withDriver(badTool, d, keepSensor)]);
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, "arm/tool/driver/carrier")));
    }, "fixed directly to the spindle");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, null, null, null, null, 0)));
    }, "finite positive");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, null, null, refData.maxTorque + 1)));
    }, "spindle limits");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, null, null, null, null,
        refData.springRate + 1)));
    }, "feed effort");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, null, null, null,
        refData.strokeMm + 1)));
    }, "feed limits");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, "arm/j1")));
    }, "real feed");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, null, null, "missing")));
    }, "stroke encoder");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, null, null, badTool.channel)));
    }, "distinct driver channels");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(patchDriver(bad, "-1")));
    }, "numeric bit size");
    rejects(() -> {
      ScrewdrivingArtifact.validate(sceneWith(bad, false));
    }, "needs one screwdriver");
    final supply = TighteningSupplyFacet.of(cell.controller);
    check(supply != null && supply.programs.length == 4, "Controller supplies four named program slots");
    rejects(() -> {
      TighteningController([1, 1]);
    }, "duplicate program");
    rejects(() -> {
      TighteningController([]);
    }, "needs programs");
    rejects(() -> {
      ScrewdriverBit(HexSocket(0));
    }, "positive drive size");
    check(ScrewdriverBit(HexSocket(5)).matches(HexSocket(5))
      && !ScrewdriverBit(HexSocket(5)).matches(HexHead(5)),
      "Drive kind and size both determine bit fit");
    rejects(() -> ScrewdrivingChecksFixture.check(ScrewdrivingCellFixture({bit: ScrewdriverBit(HexSocket(99))})),
      "Bit does not match fastening:");
    rejects(() -> ScrewdrivingChecksFixture.check(ScrewdrivingCellFixture({workX: 2000})), "unreachable");
    final declarations = materia.robot.tool.ScrewdriverChannels("start", "reverse", "program", "vacuum").declarations();
    check(declarations.length == 4 && !declarations[0].keepOnStop
      && !declarations[1].keepOnStop && !declarations[2].keepOnStop && declarations[3].keepOnStop,
      "Stops disable the spindle while commanded stops retain vacuum");
    final set = EndEffectorSet();
    set.addComponent("base", DriverServiceSource());
    set.mount("base", "mount");
    set.exposePort("power", "base", "power");
    set.exposePort("control", "base", "control");
    set.exposePort("vacuum", "base", "vacuum");
    set.changer("manual",
      "base",
      "mount",
      [{robot: "power", tool: "power"}, {robot: "control", tool: "control"}, {robot: "vacuum", tool: "vacuum"}]);
    set.addTool("driver", cell.arm.tool);
    final bundle = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "driver", "tcp");
    check(bundle.bindings.controls.length == 1 && bundle.runtime.vacuum == null,
      "The bridge preserves the driver binding without creating a suction runtime");
    switch bundle.bindings.controls[0] {
      case Driver(start, direction, program, vacuum, member, port):
        check(start == "driver/tool/driver/carrier.drive"
          && direction == "driver/tool/driver/carrier.direction" && program == "driver/tool/driver/carrier.program"
          && vacuum == "driver/tool/driver/carrier.vacuum" && member == "tool/driver/carrier" && port == "control",
          "The bridge retains all four driver channels and the inlet");
      case _:
        throw "The bridge lost its driver variant";
    }
    println('Screwdriving equipment: $count checks passed');
  }
}

/** Source fixture for a manually coupled driver: both services remain real connected ports. */
private class DriverServiceSource extends materia.machine.component.MachineComponent {
  public function new() {
    super("DRIVER-TEST-SOURCE", "Driver service test source", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({
      name: "power",
      kind: ElectricalPower,
      role: Supply,
      iface: materia.machine.screwdriving.ScrewdrivingInterfaces.tool(),
      required: false
    });
    addPort({
      name: "control",
      kind: Signal,
      role: Supply,
      iface: materia.machine.screwdriving.ScrewdrivingInterfaces.tool(),
      required: false
    });
    addPort({
      name: "vacuum",
      kind: Vacuum,
      role: Supply,
      iface: materia.machine.screwdriving.ScrewdrivingInterfaces.vacuum(),
      required: false
    });
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:materia.machine.component.ComponentDetail):Null<materia.cad.parametric.Feature> return b.block(20, 20, 20);
}
