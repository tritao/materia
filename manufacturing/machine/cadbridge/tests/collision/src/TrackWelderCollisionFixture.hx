import materia.machine.testing.ArmWeldingToolFixture;
import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.CellCollisionSnapshot;
import materia.cad.modeling.AssemblyState;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.robot.RobotScene;
import materia.machine.welding.GasCylinder;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.WeldingRecipe;
import materia.machine.welding.Weldment;
import materia.machine.welding.WireFeeder;
import materia.machine.welding.WorkClamp;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import std.bytes.Bytes;

private class TrackWelderAssembly extends materia.machine.gantry.LinearTrack {
  public final arm:RobotArmFixture;
  public final feeder = WireFeeder(150, 240, 180);
  public final source = WeldingPowerSource();
  public final cylinder = GasCylinder();
  public final clamp = WorkClamp();

  public function new() {
    super(3000);
    arm = RobotArmFixture(false, ArmWeldingToolFixture());
    group("Robot");
    includeArm("arm", arm);
    final top = RobotArmFixture.TABLE_TOP + mountZero.z;
    group("Workholding");
    addComponent("table", ArmTable(3500, 500, top),
      AssemblyFrames.translation(1500, RobotArmFixture.TABLE_CENTRE_Y, 0));
    addMemberConnector("table", "workSeat", AssemblyFrames.axial(0, 0, top));
    final work = MachineAssembly();
    work.group("Weldment");
    work.addComponent("basePlate", ArmBlock(3000, 180, 10, "steel", "Long base plate", true));
    work.addComponent("upright", ArmBlock(2600, 8, 80, "steel", "Long upright", true));
    work.addMate("upright-mate", "fixed", "basePlate", "top", "upright", "base");
    work.addComponent("weldMetal", WeldMetal());
    work.addMate("metal-mate", "fixed", "basePlate", "base", "weldMetal", "base");
    include("work", work);
    addMate("work-mate", "fixed", "table", "workSeat", "work/basePlate", "base");
    addMemberConnector("work/basePlate", "clampSeat", AssemblyFrames.axial(-1400, 75, 10));
    addComponent("clamp", clamp);
    addMate("clamp-mate", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");
    group("Welding services");
    addComponent("source", source, AssemblyFrames.translation(-800, 100, 0));
    addComponent("feeder", feeder, AssemblyFrames.translation(-700, 300, 0));
    addComponent("cylinder", cylinder, AssemblyFrames.translation(-800, 500, 0));
    connectPorts("gas-hose", "cylinder", "gas", "source", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(6));
    connectPorts("weld-cable",
      "source",
      "weldPositive",
      "feeder",
      "power",
      materia.machine.welding.WeldingServiceStock.powerLead(false, 6, 35));
    connectPorts("feeder-gas", "source", "gasOut", "feeder", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(6));
    connectPorts("feeder-control",
      "source",
      "feederControl",
      "feeder",
      "control",
      materia.machine.welding.WeldingServiceStock.controlLead(6, 12));
    connectPorts("work-lead",
      "source",
      "weldNegative",
      "clamp",
      "lead",
      materia.machine.welding.WeldingServiceStock.powerLead(true, 6, 35));
    connectPorts("torch-power", "feeder", "torchPower", "arm/tool/torch", "power");
    connectPorts("torch-gas", "feeder", "torchGas", "arm/tool/torch", "gas");
    connectPorts("torch-wire", "feeder", "torchWire", "arm/tool/torch", "wire");
    connectPorts("torch-control", "feeder", "torchControl", "arm/tool/torch", "control");
    addBomItem(materia.machine.welding.WeldingServiceStock.torchPack("TRACK", 6));
    exposePort("mains", "source", "mains");
    exposePort("control", "source", "control");
  }

  public function weldment():Weldment return Weldment("work/basePlate",
    ["work/basePlate", "work/upright"]).join("work/basePlate", "work/upright", 5, 1);

  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);

  public static function cell():Bytes {
    final cell = TrackWelderAssembly();
    cell.check().throwIfErrors();
    var scene = AssemblyPreview.scene(cell, "track-welder");
    final robotTools = RobotScene.robotTools(cell.arm.tool, "arm/tool", cell.equipment());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Track welder fixture has no assembly definition";
    final state = AssemblyState(definition);
    final ready = [0.0, 0.25, Math.PI / 2 - 1.4, 0.0, Math.PI - 0.25 - 1.4, 0.0];
    for (i in 0...ready.length) state.setJoint("arm/" + cell.arm.specs[i].id, ready[i]);
    state.forwardKinematics();
    final weldment = cell.weldment();
    final found = weldment.findIn(cell, cell.solvedPoses(state)).require();
    final seams =
      [for (seam in found) if (seam.name() == "work/basePlate:block:box.+z|work/upright:block:box.+y") seam];
    if (seams.length != 1) throw "The long T-joint must have one near-side seam";
    final feeder = cell.feeder;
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
      missions: [{steps: [WeldingRecipe.passStep(5,
        {
          diameterMm: feeder.wireDiameterMm,
          depositionEfficiency: feeder.depositionEfficiency,
          maxSpeedMPerMin: feeder.maxSpeedMPerMin
        },
        seams,
        weldment.reference,
        WeldMetal.carrierOf(cell, weldment),
        scene.metresPerUnit)]}],
      robotTools: robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}

private typedef TrackInterfaceFixture = {
  var first:String;
  var second:String;
  var distance:Float;
  var margin:Float;
  var clear:Bool;
}

/** The shipped track-welder geometry and typed weld interfaces, rather than surrogate boxes. */
class TrackWelderCollisionFixture {
  static final interfaces:Array<TrackInterfaceFixture> = [{
    first: "rackSupport",
    second: "motorPlate",
    distance: 0.009,
    margin: materia.process.WeldPathPlanner.AIR_MARGIN,
    clear: true
  }];
  public static function run(check:(Bool, String) -> Void):Void {
    final artifact = SceneArtifact.decode(TrackWelderAssembly.cell());
    final definition = artifact.assemblyDefinition;
    final missions = artifact.missions;
    final mission = missions == null || missions.length == 0 ? null : missions[0];
    final tools = artifact.robotTools;
    if (definition == null || mission == null || tools == null
      || tools.length != 1) {
      throw "Track-welder corpus needs its CAD definition, weld mission and physical tool";
    }
    final weld = mission.steps[0].weld;
    if (weld == null) throw "Track-welder corpus lost its typed CAD weld faces";
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(artifact);
    final converted = AssemblySimulationBridge.toRobotModel(definition, physical, artifact.assemblyState);
    final tool = tools[0];
    final carrier = converted.partLinks.get(tool.contact.occurrence);
    if (carrier == null) throw "Track-welder corpus lost its tool carrier";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final componentIds = [for (occurrence in flat.occurrences) if (occurrence.id
      == tool.contact.occurrence) occurrence.definition];
    if (componentIds.length != 1) throw "Track-welder corpus needs one tool occurrence";
    final connectors = [for (component in flat.definitions) if (component.id
      == componentIds[0]) for (connector in component.connectors) if (connector.name
      == tool.contact.connector) connector.frame];
    if (connectors.length != 1) throw "Track-welder corpus needs one contact connector";
    final source = connectors[0];
    final scale = artifact.metresPerUnit;
    final tcp = AssemblyFrames.compose(carrier.offset,
      AssemblyFrame(source.x * scale, source.y * scale, source.z * scale, source.qx, source.qy, source.qz,
      source.qw));
    final frame = converted.model.addFrame(Frame("corpus-contact", converted.model.links[carrier.link]));
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    final arm = Manipulator(converted.model, converted.model.links[0].id, frame.id);
    final reference = [for (_ in 0...arm.group.count()) 0.0];
    final state = AssemblyState(definition, artifact.assemblyState);
    final captured = CellCollisionSnapshot.fromAssembly("track-welder",
      definition,
      physical,
      state,
      converted,
      [weld.metal],
      tool.members);
    final scene = captured.describe(arm, reference, 0.005);
    final members:Array<String> = [];
    for (segment in weld.path) {
      for (face in segment.faces) {
        if (!members.contains(face.member)) members.push(face.member);
      }
    }
    materia.process.WeldCollisionPolicy.apply(scene,
      scene.memberObjects(members),
      materia.process.WeldPathPlanner.AIR_MARGIN,
      materia.robot.collision.CollisionClearance.CONTACT_MARGIN);
    final build = scene.build(NativeCollisionWorld());
    defer build.world.dispose();
    for (fixture in interfaces) {
      final first = scene.memberObjects([fixture.first]);
      final second = scene.memberObjects([fixture.second]);
      if (first.length == 0 || second.length == 0) throw "Track-welder corpus lost a physical interface member";
      final pairs:Array<materia.collision.CollisionPair> = [];
      for (a in first) {
        for (b in second) {
          pairs.push(materia.collision.CollisionPair(build.objects[a],
            build.objects[b],
            build.bodies[scene.description.objects[a].body],
            build.bodies[scene.description.objects[b].body]));
        }
      }
      var nearest = Math.POSITIVE_INFINITY;
      for (distance in build.world.pairDistances(pairs)) nearest = Math.min(nearest, distance.distance);
      check(Math.abs(nearest - fixture.distance) < 1e-7,
        "the real track welder retains its 9 mm mechanical interface geometry");
      for (a in first) {
        for (b in second) {
          check(scene.description.marginBetweenObjects(a, b) == fixture.margin,
            "the real installed interface retains the welding policy's 3 mm margin");
        }
      }
      println('Track-welder corpus interface: ${fixture.first}/${fixture.second}, $nearest m');
    }
    final clearance = scene.clearance(() -> NativeCollisionWorld());
    final hit = clearance.violation(reference);
    clearance.world.dispose();
    check((hit == null) == interfaces[0].clear,
      'the shipped track-welder ready pose clears under the shared policy: $hit');
  }
}
