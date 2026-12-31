package app;

import app.project.ProjectDocumentSession;
import materia.cad.modeling.AssemblyState;
import materia.cnc.CncCompiler;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.testing.FoamCutterFixture;
import materia.machine.testing.FoamCutterHeatingFixture;
import materia.machine.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.process.foam.WireFoamThermalModel;
import materia.robot.simulation.SimulationSpace;
import materia.toolpath.foam.SceneWireCutting.SceneWireCuttingCodec;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.motion.WireCutConfiguration;

/** Portable configuration checked against CAD seats and the machine's own electrical plant. */
class WireCutConfigurationTests {
  static var checks:Int = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(a:Float, b:Float, message:String, tolerance:Float = 1e-10):Void
    check(Math.abs(a - b) <= tolerance, '$message: $a vs $b');

  public static function run(_root:String):Void {
    checks = 0;
    var refusedNegative = false;
    try {
      final bad = SimulationSpace.create(SimulationSpace.MUJOCO, 0.01, 1, {arenaMemoryBytes: -1});
      bad.dispose();
    } catch (_:Exception) refusedNegative = true;
    check(refusedNegative, "space refuses a negative arena memory budget");
    final sized = SimulationSpace.create(SimulationSpace.MUJOCO, 0.01, 1, {arenaMemoryBytes: 16 * 1024 * 1024});
    sized.dispose();
    final cutter = FoamCutterFixture([0, 3]);
    // Synthetic independent heat-transfer measurements for this adapter test.
    final description = FoamCutterHeatingFixture.sceneJob(cutter, "M2", ["foam"], 2.5,
      WireFoamThermalModel.calibrate(200, 20, 0.5, 18, 160));
    description.channelScope = "cutter/process";
    description.supply.heater = "cut-power";
    description.mach3.workOffsets[0] = [0.01, 0.02, 0.03, 0.04];
    final restored = SceneWireCuttingCodec.decode(SceneWireCuttingCodec.encode(description));
    final config = WireCutConfiguration(restored);
    final state = AssemblyState(cutter.definition());
    check(!config.heatTransfer.assumed && config.material.assumed,
      "heat-transfer and kerf calibrations retain independent provenance");
    final axisIds = ["x", "y", "u", "v"];
    for (q in [[0.0, 0.0, 0.0, 0.0], [0.8, 0.3, 0.9, 0.35], [1.1, 0.6, 1.0, 0.55]]) {
      for (i in 0...4) state.setJoint(axisIds[i], q[i] * 1000);
      state.forwardKinematics();
      for (i in 0...cutter.wireSlots.length) {
        final slot = cutter.wireSlots[i];
        final guides = config.geometry.wires[i].guides(q);
        final left = state.worldConnector("combLeft", 'slot$slot');
        final right = state.worldConnector("combRight", 'slot$slot');
        for (axis in 0...3) {
          near(guides.left[axis], [left.x, left.y, left.z][axis] / 1000, 'portable slot $slot left CAD seat');
          near(guides.right[axis], [right.x, right.y, right.z][axis] / 1000, 'portable slot $slot right CAD seat');
        }
        final native = cutter.wireKinematics(slot, FoamCutterFixture.WORKING_CELSIUS, left.y, right.y);
        near(config.geometry.wires[i].springExtension(q), native.springExtension(q),
          'portable slot $slot spring extension');
      }
    }
    final source = "G21 G90 G54\nG1 X800 Y300 Z900 A350 F100\nM2\n";
    final controller = config.newController();
    final imported = CncCompiler.compileHotWire(source, controller, [0.0, 0.0, 0.0, 0.0]);
    check(imported.diagnostics.length == 0, "portable Mach3 mapping imports cleanly");
    final moves = [for (op in imported.program.ops) switch op {
      case Move(_, geometry, _, _, _): geometry;
      case _: null;
    }];
    final geometry = [for (value in moves) if (value != null) value];
    check(geometry.length == 1, "the Mach3 program has its single commanded span");
    final path = geometry[0];
    final endpoints = config.frame.pointsAt(path, GeometryTools.length(path));
    final expected = config.geometry.base.guides([0.81, 0.32, 0.93, 0.39]);
    for (axis in 0...3) {
      near([endpoints.a.x, endpoints.a.y, endpoints.a.z][axis], expected.left[axis], "G54 left guide coordinates");
      near([endpoints.b.x, endpoints.b.y, endpoints.b.z][axis], expected.right[axis], "G54 right guide coordinates");
    }
    final settings = controller.hotwire;
    if (settings == null) throw "wire controller lost its settings";
    settings.setWorkOffset(54, [0.0, 0.0, 0.0, 0.0]);
    final next = config.newController().hotwire;
    if (next == null) throw "wire controller lost its settings";
    near(next.workOffset(54)[0], 0.01, "controller offsets are private to each execution");
    // Mutating the decoded document later cannot rewrite the active runtime configuration.
    restored.mach3.workOffsets[0][0] = 4.0;
    restored.wires[0].left.x0 = 5.0;
    restored.heatTransfer.conductancePerLength = 10;
    restored.heatTransfer.cuttingOnsetCelsius = 1000;
    near(config.heatTransfer.conductancePerLength, 0.2, "heat transfer snapshots the decoded job");
    near(config.heatTransfer.cuttingOnsetCelsius, 160, "cutting onset snapshots the decoded job");
    near(config.geometry.base.left.x0, description.wires[0].left.x0, "guide geometry snapshots the decoded job");
    near(next.workOffset(54)[0], 0.01, "active controller does not borrow document arrays");
    final nativePlant = FoamCutterHeatingFixture.plant(cutter);
    final portablePlant = config.newPlant();
    for (_ in 0...300) {
      nativePlant.step(0.01, 0.4);
      portablePlant.step(0.01, 0.4);
    }
    near(portablePlant.amps, nativePlant.amps, "portable supply current");
    for (i in 0...cutter.wires.length) {
      near(portablePlant.temperature(i), nativePlant.temperature(i), "portable wire temperature");
      near(portablePlant.power(i), nativePlant.power(i), "portable wire Joule power");
    }
    portablePlant.setConnected(1, false);
    check(portablePlant.brokenWires().join(",") == "wire-slot-3", "broken-wire identity survives the portable job");
    final cold = config.newPlant();
    near(cold.temperature(0), cold.ambient, "new executions start with a cold independent plant");
    check(cold.cuttingPowerPerLength(0) == 0 && !cold.canCut(0),
      "new executions bind the explicit boundary and cannot cut cold");
    near(portablePlant.cuttingPowerPerLength(0),
      config.heatTransfer.cuttingPowerPerLength(portablePlant.temperature(0)),
      "portable cutting flux comes from the snapshotted boundary");
    check(cold.brokenWires().length == 0, "wire failures are local to an execution");
    final setup = config.newHeaterSetup();
    check(setup.openLoopFullScale == cold.maxVolts
      && setup.targetChannel == "cutter/process/heater.cut-power.target" && setup.fanChannel == null,
      "wire heating remains a scoped sensorless output");
    near(config.heater.command(Power(20)), FoamCutterHeatingFixture.binding(cutter).command(Power(20)),
      "portable power-to-voltage binding");
    final resistance = config.heater.resistance;
    if (resistance == null) throw "wire heater lost its resistance";
    final allowed = Math.min(cold.maxVolts * cold.maxVolts / resistance,
      Math.pow(cold.ratedCurrent / cutter.wires.length, 2) * resistance);
    var refused = false;
    try config.heater.command(Power(allowed * 1.01)) catch (_:Exception) refused = true;
    check(refused, "aggregate installed-wire current and voltage ratings are enforced");
    final first = config.newWireBinding();
    final second = config.newWireBinding();
    first.setTravel([0.0, 0.0, 0.0, 0.0], [1.0, 1.0, 1.0, 1.0]);
    check(second.lower == null && second.upper == null, "travel calibration is private to each execution binding");
    retainedGeometry(cutter);
    println('Wire configuration: $checks assertions passed');
  }

  static function retainedGeometry(cutter:FoamCutterFixture):Void {
    final data = materia.machine.assembly.AssemblyPreview.scene(cutter, "wire-retained-geometry");
    final definition = data.assemblyDefinition;
    if (definition == null) throw "Wire fixture has no assembly";
    final foam = materia.cad.modeling.Part.box(100, 200, 100);
    data.parts.push(materia.machine.assembly.AssemblyPreview.part("foam-geometry", "Foam", foam, "eps",
      {deflection: 0.01}));
    foam.close();
    definition.definitions.push({id: "foam-geometry", connectors: []});
    definition.occurrences.push({
      id: "foam",
      definition: "foam-geometry",
      initialPose: materia.assembly.AssemblyFrames.translation(200, 0, FoamCutterFixture.TABLE_TOP)
    });
    final reference = materia.cad.modeling.Part.box(80, 180, 80);
    data.parts.push(materia.machine.assembly.AssemblyPreview.part("wire-target", "Target", reference, "eps",
      {deflection: 0.01}));
    reference.close();
    data.parts[data.parts.length - 1].comparisonTarget = true;
    final job = FoamCutterHeatingFixture.sceneJob(cutter, "M2", ["foam"], 0.5, WireFoamThermalModel(0.2, 160, true));
    job.program.target = "wire-target";
    data.extensions = (data.extensions ?? []).concat([WireCuttingArtifact.wireExtension(job)]);
    final generated =
      MachineArtifacts.artifactLoader(SceneArtifactValidators.validation())
      .load(materia.project.SceneArtifact.encode(data));
    final document = ProjectDocumentSession(false);
    defer document.dispose();
    document.openGeneratedProject(generated, null);
    final resolved = WireCutJobCapability.of(EditorMachineDocument.of(document));
    if (resolved == null) throw "Document lost its resolved wire job";
    check(resolved.stockSources.length == 1 && resolved.stockSources[0].occurrence == "foam",
      "wire stock occurrence survives document installation");
    final stock = resolved.stockSources[0];
    check(stock.mesh.positions.length > 0 && stock.mesh.indices.length > 0,
      "wire stock retains its original indexed mesh");
    near(stock.minimum[0], -0.05, "retained wire stock bounds stay in their occurrence frame");
    near(stock.maximum[0], 0.05, "retained wire stock geometry uses metres");
    final target = resolved.target;
    check(target != null && target.positions.length > 0 && target.indices.length > 0,
      "wire reference retains its original indexed mesh");
    check(document.scene.object("project:wire-target") == null,
      "wire reference is excluded from physical occurrences");
    final physical = document.projectPhysical;
    check(physical != null && [for (part in physical.parts) if (part.id == "wire-target") part].length == 0,
      "wire reference is excluded from prepared physical parts");
  }
}
