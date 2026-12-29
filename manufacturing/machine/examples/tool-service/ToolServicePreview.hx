import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.robotics.ToolServiceModule;
import materia.machine.robotics.ToolServiceSpec;
import materia.project.SceneArtifact;

/** Electrical graph and CAD mounting checks, deliberately separate from an unbuilt robot harness. */
class ToolServicePreview {
  static function assert(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function reject(fn:() -> Void, label:String):Void {
    var caught = false;
    try fn() catch (_:Exception) caught = true;
    assert(caught, 'Expected rejection: $label');
  }
  static function posed(part:Part, f:AssemblyFrame):Part {
    final m = AssemblyFrames.toRotationMatrix(f);
    return Part(Location(Plane(Vector(f.x, f.y, f.z),
      Vector(m[0], m[3], m[6]),
      Vector(m[2], m[5], m[8]))).apply(part.shape));
  }
  static function noOverlap(a:Part, b:Part, label:String):Void {
    final common = a.shape.common(b.shape);
    final volume = common.subshapeCount(CadKit.ShapeKind.Solid) > 0 ? common.volume() : 0;
    common.close();
    assert(volume < 0.001, '$label overlaps by $volume mm3');
  }
  static function moduleScene(module:ToolServiceModule):std.bytes.Bytes {
    final assembly = MachineAssembly();
    assembly.group("Tool services");
    assembly.addComponent("junction", module);
    assembly.exposePort("powerIn", "junction", "powerIn");
    assembly.exposePort("signalIn", "junction", "signalIn");
    return SceneArtifact.encode(AssemblyPreview.scene(assembly, "dual-gripper-junction-reference"));
  }
  static function wristScene(scene:materia.project.SceneArtifact.SceneArtifactData):std.bytes.Bytes {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Wrist scene lost its assembly definition";
    final state = AssemblyState(definition, scene.assemblyState);
    final model = AssemblyModel("mm");
    final anchor = AssemblyFrames.inverse(state.worldPose("toolFlange"));
    final parts:Array<materia.project.SceneArtifact.SceneArtifactPart> = [];
    for (o in definition.occurrences) {
      if (!o.id.startsWith("toolService")
        && o.id != "link6" && o.id != "toolFlange" && o.id != "joint6" && o.id != "wristRotor6") {
        continue;
      }
      for (p in scene.parts) {
        if (p.id == o.definition) {
          final socket = o.id == "toolServiceSocket";
          parts.push({
            id: o.id,
            name: o.id,
            red: socket ? 0.18 : p.red,
            green: socket ? 0.4 : p.green,
            blue: socket ? 0.65 : p.blue,
            physicalMassKg: 0,
            physicalMassDeclared: true,
            vertexCount: p.vertexCount,
            indexCount: p.indexCount,
            vertices: p.vertices,
            normals: p.normals,
            indices: p.indices,
            edgeSegments: p.edgeSegments,
            edgeIds: p.edgeIds,
            faceRanges: p.faceRanges
          });
          model.add(o.id, AssemblyFrames.compose(anchor, state.worldPose(o.id)));
          model.ground(o.id);
        }
      }
    }
    final rawD = model.definition("wrist-service-static-reference");
    final d:materia.assembly.AssemblyDefinition = {
      schemaVersion: rawD.schemaVersion,
      id: rawD.id,
      lengthUnit: rawD.lengthUnit,
      definitions: [for (c in rawD.definitions) {
        id: c.id,
        connectors: c.connectors,
        robotFlangeConnector: c.robotFlangeConnector,
        collisionHulls: []
      }],
      occurrences: rawD.occurrences,
      joints: rawD.joints,
      couplings: rawD.couplings,
      assemblies: rawD.assemblies,
      exposedConnectors: rawD.exposedConnectors,
      mates: rawD.mates,
      actuators: rawD.actuators,
      encoders: rawD.encoders,
      elasticNetworks: rawD.elasticNetworks,
      sensors: rawD.sensors,
      switches: rawD.switches
    };
    return SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: d,
      assemblyState: model.initialState("wrist-service-static-reference").record()
    });
  }
  static function outputDirectory():String {
    var current = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (true) {
      final candidate = current + "/manufacturing/machine/examples/tool-service";
      if (std.fs.Files.metadata(candidate + "/haxeon.toml").isOk()) return candidate + "/build";
      if (current.endsWith("/tool-service") && std.fs.Files.metadata(current + "/haxeon.toml").isOk()) {
        return current
          + "/build";
      }
      final parent = ({final _p = std.fs.Path.of(current).parent();
      _p?.toString() ?? "";
      });
      if (parent == current || parent == "") throw "Cannot find tool-service example directory";
      current = parent;
    }
  }
  public static function electricalChecks():Void {
    final spec = ToolServiceSpec();
    final loads = ToolServiceSpec.pgcPair();
    final junction = ToolServiceModule(spec, 2);
    assert(Math.abs(junction.checkLoads(24, 5, loads) - 2.4) < 1e-9, "PGC pair current budget");
    reject(() -> junction.checkLoads(48, 5, loads), "48 V motor supply");
    reject(() -> junction.checkLoads(24, 2, loads), "insufficient shared source current");
    reject(() -> ToolServiceSpec(24, 2, 2).checkLoads(24, 5, loads), "insufficient shared harness current");
    reject(() -> ToolServiceSpec(24, 5, 1).checkLoads(24, 5, loads), "insufficient branch current");
    final duplicate = ToolServiceSpec.pgcPair();
    final dup1 = duplicate[1];
    duplicate[1] = {
      id: dup1.id,
      voltage: dup1.voltage,
      peakCurrent: dup1.peakCurrent,
      protocol: dup1.protocol,
      address: 1
    };
    reject(() -> junction.checkLoads(24, 5, duplicate), "duplicate Modbus addresses");
    final wrong = ToolServiceSpec.pgcPair();
    final w1 = wrong[1];
    wrong[1] = {
      id: w1.id,
      voltage: w1.voltage,
      peakCurrent: w1.peakCurrent,
      protocol: "Digital I/O",
      address: w1.address
    };
    reject(() -> junction.checkLoads(24, 5, wrong), "wrong protocol");
    final nan = ToolServiceSpec.pgcPair();
    final n1 = nan[1];
    nan[1] = {
      id: n1.id,
      voltage: n1.voltage,
      peakCurrent: Math.NaN,
      protocol: n1.protocol,
      address: n1.address
    };
    reject(() -> junction.checkLoads(24, 5, nan), "nonfinite load");
    reject(() -> ToolServiceModule(spec).checkLoads(24, 5, loads), "outlet count");
    assert(ToolServiceModule(spec).checkPassThrough(24, 5, loads) == 2.4,
      "Wrist outlet must carry the combined junction current");
    final restored = cast(ToolServiceModule.recipeType().create(junction.values()), ToolServiceModule);
    assert(restored.spec.protocol == spec.protocol
      && restored.spec.totalCurrent == 5 && restored.spec.branchCurrent == 2 && restored.spec.pins == spec.pins
      && restored.spec.connectorKey == spec.connectorKey && restored.outlets == 2 && !restored.spec.pinoutVerified,
      "Saved electrical contract changed");
    for (rating in [
      {voltage: 24.0, current: 5.0, harness: 5.0, ok: true},
      {voltage: 48.0, current: 5.0, harness: 5.0, ok: false},
      {voltage: 24.0, current: 2.0, harness: 5.0, ok: false},
      {voltage: 24.0, current: 5.0, harness: 2.0, ok: false}
    ]) {
      final circuit = MachineAssembly();
      final wrist = ToolServiceModule(ToolServiceSpec(24, rating.harness, 2));
      circuit.group("Tool services");
      circuit.addComponent("supply",
        materia.machine.motion.PowerSupply(materia.machine.power.DcVoltage(rating.voltage),
        materia.machine.power.DcCurrent(rating.current)));
      circuit.addComponent("wrist", wrist);
      circuit.addComponent("junction", junction);
      circuit.connectPorts("supply", "supply", "power1", "wrist", "powerIn");
      circuit.connectPorts("power", "wrist", "power1", "junction", "powerIn");
      circuit.connectPorts("signal", "wrist", "signal1", "junction", "signalIn");
      circuit.exposePort("serialMaster", "wrist", "signalIn");
      for (i in 0...2) {
        final id = i == 0 ? "gripper-a" : "gripper-b";
        final channel = i + 1;
        circuit.addComponent(id, GripperServiceEndpoint(spec, loads[i]));
        circuit.connectPorts(id + "-power", "junction", 'power$channel', id, "power");
        circuit.connectPorts(id + "-signal", "junction", 'signal$channel', id, "signal");
        assert(circuit.upstreamChain(id, "power").length >= 5, "Missing wired power route");
        assert(circuit.upstreamChain(id, "signal").length >= 5, "Missing wired data route");
      }
      circuit.validate();
      if (rating.ok) assert(junction.checkWiredLoads(circuit, "junction", loads) == 2.4, "Rated wired circuit failed");
      else reject(() -> junction.checkWiredLoads(circuit, "junction", loads), "actual wired source rating");
    }
    final boundary = MachineAssembly();
    boundary.group("Tool services");
    boundary.addComponent("junction", junction);
    boundary.exposePort("powerIn", "junction", "powerIn");
    boundary.exposePort("signalIn", "junction", "signalIn");
    reject(() -> junction.checkWiredLoads(boundary, "junction", loads), "unrated external power boundary");
    println("Tool service electrical contracts, wired-source rejection, graph tracing and recipe checks passed");
  }
  public static function main():Void {
    final directory = outputDirectory();
    std.fs.Files.createDirectory(directory).unwrap();
    println("Service output: " + directory);
    electricalChecks();
    final spec = ToolServiceSpec();
    final loads = ToolServiceSpec.pgcPair();
    final junction = ToolServiceModule(spec, 2);
    final restored = cast(ToolServiceModule.recipeType().create(junction.values()), ToolServiceModule);
    final j = junction.geometry();
    final r = restored.geometry();
    assert(j.valid() && j.solidCount() == 1 && Math.abs(j.volume() - r.volume()) < 1e-6,
      "Junction CAD or recipe round trip");
    r.close();
    j.exportStep(directory + "/junction.step");
    j.close();
    std.fs.Files.write(directory + "/junction.mtrg", moduleScene(junction)).unwrap();
    final checks:Array<{cls:String, minHousingGapMm:Float, serviceMassKg:Float}> = [];
    for (cls in [Reach500, Reach850, Reach900, Reach1300]) {
      println('Checking wrist service: $cls');
      _ = std.io.Stdio.stdout().flush();
      final arm = CobotArm(cls);
      arm.installToolService(spec);
      reject(() -> arm.installToolService(spec), "duplicate installation");
      assert(arm.hasPort("toolPower") && arm.hasPort("toolServicePowerIn"), "Missing arm electrical boundaries");
      final circuit = MachineAssembly();
      circuit.group("Tool services");
      circuit.include("arm", arm);
      circuit.addComponent("junction", junction, AssemblyFrames.translation(0, -200, 0));
      circuit.connectPorts("tool-power", "arm", "toolPower", "junction", "powerIn");
      circuit.connectPorts("tool-data", "arm", "toolSignal", "junction", "signalIn");
      circuit.exposePort("controllerPower", "arm/toolServiceSocket", "powerIn");
      circuit.exposePort("controllerSerial", "arm/toolServiceSocket", "signalIn");
      for (i in 0...2) {
        final id = i == 0 ? "gripper-a" : "gripper-b";
        final channel = i + 1;
        circuit.addComponent(id, GripperServiceEndpoint(spec, loads[i]));
        circuit.connectPorts(id + "-power", "junction", 'power$channel', id, "power");
        circuit.connectPorts(id + "-data", "junction", 'signal$channel', id, "signal");
      }
      circuit.validate();
      for (id in ["gripper-a", "gripper-b"]) {
        for (port in ["power", "signal"]) {
          assert(circuit.upstreamChain(id,
            port).length >= 5,
            'Disconnected tool service $id/$port');
        }
      }
      final upstream = circuit.upstreamChain("junction", "powerIn");
      assert(upstream.length >= 3, "Junction power does not trace to arm boundary");
      final model = AssemblyModel("mm");
      arm.addTo(model, "");
      final state = model.initialState("service-check");
      final all:Array<{id:String, part:Part}> = [];
      var mass = 0.0;
      for (entry in arm.components()) {
        if (entry.id.startsWith("toolService")) {
          final local = entry.component.geometry();
          assert(local.valid() && local.solidCount() == 1, 'Invalid service CAD ${entry.id}');
          final world = posed(local, state.worldPose(entry.id));
          local.close();
          all.push({id: entry.id, part: world});
          mass += entry.component.massProperties().mass;
        }
      }
      for (i in 0...all.length) {
        for (k in i + 1...all.length) {
          noOverlap(all[i].part,
            all[k].part,
            all[i].id + " / " + all[k].id);
        }
      }
      var minGap = Math.POSITIVE_INFINITY;
      for (id in ["link6", "toolFlange", "joint6", "wristRotor6"]) {
        var component:Null<MachineComponent> = null;
        for (entry in arm.components()) {
          if (entry.id == id) component = entry.component;
        }
        if (component == null) throw 'Missing adjacent robot member $id';
        final local = component.geometry();
        final world = posed(local, state.worldPose(id));
        local.close();
        for (p in all) {
          noOverlap(p.part, world, p.id + " / " + id);
          minGap = Math.min(minGap, p.part.shape.distance(world.shape));
        }
        world.close();
      }
      for (p in all) {
        p.part.exportStep(directory + "/" + '$cls' + "-" + p.id + ".step");
        p.part.close();
      }
      checks.push({cls: '$cls', minHousingGapMm: minGap, serviceMassKg: mass});
      if (cls == Reach1300) {
        var scene:materia.project.SceneArtifact.SceneArtifactData = AssemblyPreview.scene(arm,
          "cobot-tool-service-prototype");
        final definition = scene.assemblyDefinition;
        if (definition == null) throw "Cobot service scene lost its assembly definition";
        final ss = AssemblyState(definition);
        final ready = arm.ready();
        for (i in 0...6) ss.setJoint('j${i+1}', ready[i]);
        // Service study has no simulated harness or commissioned robot motion.
        final updatedDefinition:materia.assembly.AssemblyDefinition = {
          schemaVersion: definition.schemaVersion,
          id: definition.id,
          lengthUnit: definition.lengthUnit,
          definitions: [for (d in definition.definitions) {
            id: d.id,
            connectors: d.connectors,
            robotFlangeConnector: d.robotFlangeConnector,
            collisionHulls: []
          }],
          occurrences: definition.occurrences,
          joints: definition.joints,
          couplings: definition.couplings,
          assemblies: definition.assemblies,
          exposedConnectors: definition.exposedConnectors,
          mates: definition.mates,
          actuators: definition.actuators,
          encoders: definition.encoders,
          elasticNetworks: definition.elasticNetworks,
          sensors: definition.sensors,
          switches: definition.switches
        };
        scene = {
          extensions: scene.extensions,
          lengthUnit: scene.lengthUnit,
          metresPerUnit: scene.metresPerUnit,
          parts: scene.parts,
          assemblyDefinition: updatedDefinition,
          assemblyState: ss.record(),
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
          printing: scene.printing,
          wireCutting: scene.wireCutting
        };
        std.fs.Files.write(directory + "/cobot-service.mtrg", SceneArtifact.encode(scene)).unwrap();
        std.fs.Files.write(directory + "/wrist-service.mtrg", wristScene(scene)).unwrap();
      }
    }
    std.fs.Files.writeText(directory + "/report.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "provisional interface and mounting study; not commissioned",
        supplyVoltageV: 24,
        sharedDesignCurrentA: 5,
        branchDesignCurrentA: 2,
        simultaneousPeakCurrentA: 2.4,
        protocol: spec.protocol,
        loads: loads,
        pinoutVerified: false,
        connectorEnvelope: "Unselected 8-contact planning interface; no vendor pin assignments",
        source: "https://en.dh-robotics.com/product/pgc",
        mountChecks: checks,
        pending: [
          "Exact DH cable option, mating connector and verified pinout",
          "Branch protection, cable sizing, shield/reference and voltage drop",
          "RS485 topology, termination, bias and configured distinct addresses",
          "Clamp liner, preload, fasteners and terminal shell strength",
          "Controller supply and serial master; physical harness across joints and wrist motion limits",
          "Junction installation on actual dual adapter and gripper-lead rerouting; previous return cable clashes with arm"
        ]
      }),
      "  ")).unwrap();
    println("Tool service: circuit/rejection checks, saved module and four-class local CAD mounting checks passed");
  }
}

/** Logical load endpoints only; actual DH geometry remains in the imported gripper example. */
private class GripperServiceEndpoint extends MachineComponent {
  public function new(spec:ToolServiceSpec, load:materia.machine.robotics.ToolServiceSpec.ToolServiceLoad) {
    super("SERVICE-ENDPOINT-" + load.id, "Logical electrical endpoint " + load.id, "aluminium 6061");
    addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Plug(spec.key(), spec.pins), required: true});
    addPort({name: "signal", kind: Signal, role: Consumer, iface: Plug(spec.key(), spec.pins), required: true});
  }
}
