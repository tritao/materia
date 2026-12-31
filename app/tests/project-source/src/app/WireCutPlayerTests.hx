package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.process.foam.WireCutEnvironment;
import materia.machine.process.foam.WireCutProgramPlayer;
import materia.machine.process.foam.WireCutSessionProvider;
import materia.machine.process.foam.WireGuideObserver;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.testing.FoamCutterFixture;
import materia.machine.testing.FoamCutterHeatingFixture;
import materia.machine.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.motion.robot.WireAxisKinematics;
import materia.process.foam.WireCutJob;
import materia.process.foam.WireFoamThermalModel;
import materia.process.session.AssemblyRobot;
import materia.process.session.SimulationAssemblyParts;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.world.RobotWorld;
import materia.sim.runtime.ProjectProcessSource;
import materia.sim.runtime.ProjectSessionBuildContext;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.stock.StockAxis;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.SceneWireCutting.SceneWireCuttingCodec;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.motion.CncSessionProvider;
import std.Int64;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.process.Environment;
import std.time.Clock;

class WireCutPlayerTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run(_root:String):Void runInstalled(FoamCutterFixture(), false);
  public static function runHot(_root:String):Void runInstalled(FoamCutterFixture(), false, true);
  public static function runMulti(_root:String):Void runInstalled(FoamCutterFixture([0, 5, 10, 15, 20, 25]), true);

  static function runInstalled(cutter:FoamCutterFixture, skew:Bool, hot:Bool = false):Void {
    final data = AssemblyPreview.scene(cutter, "wire-player");
    final definition = data.assemblyDefinition;
    if (definition == null) throw "Cutter has no assembly";
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(data);
    final previewModel = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition, physical,
      data.assemblyState).model;
    final motors = Map<String, materia.machine.motion.NemaStepper>();
    for (row in cutter.components()) {
      if ((row.component is materia.machine.motion.NemaStepper))
        motors.set(row.id, cast(row.component, materia.machine.motion.NemaStepper));
    }
    materia.cadbridge.StepperJerkAssumptions.apply(definition, previewModel, motors, {
      axes: ["x", "y", "u", "v"],
      volts: FoamCutterFixture.SUPPLY_VOLTS,
      voltageFraction: 0.1,
      metresPerUnit: physical.metresPerUnit,
      provenance: "foam-cutter commissioning; configuration-invariant tower inertia"
    });
    if (skew) {
      // Authored physical placement, including its rack/screw/chain followers.
      // Unequal towers force separate captured edges and a solo second approach.
      final placement = AssemblyState(definition, data.assemblyState);
      placement.setJoint("x", 980);
      placement.setJoint("u", 1020);
      placement.setJoint("y", 290);
      placement.setJoint("v", 310);
      data.assemblyState = placement.record();
    }
    final foam = Part.box(100, 200, 100);
    data.parts.push(AssemblyPreview.part("foam-geometry", "Foam block", foam, "eps", {deflection: 0.01}));
    foam.close();
    definition.definitions.push({id: "foam-geometry", connectors: []});
    definition.occurrences.push({
      id: "foam",
      definition: "foam-geometry",
      initialPose: AssemblyFrames.translation(200, 0, FoamCutterFixture.TABLE_TOP)
    });
    // The stopped board counts can precede mechanical guide settling. This
    // program explicitly waits outside foam before its settled-pose check.
    var hotS = 0.0;
    var preheat = 0.0;
    if (hot) {
      // Choose the output from the declared electrical/heat-loss balance at
      // nominal working temperature, independently of the kerf/removal result.
      final forecast = FoamCutterHeatingFixture.plant(cutter);
      final wire = forecast.wires[0];
      final contact = 0.2 + HotWireMaterial.eps().maxKerf;
      final conductance = wire.loss * (1 - contact / (cutter.wires[0].length / 1000)) + 0.2 * contact;
      final volts = Math.sqrt(wire.ohms(FoamCutterFixture.WORKING_CELSIUS) * conductance
        * (FoamCutterFixture.WORKING_CELSIUS - forecast.ambient));
      check(volts < forecast.maxVolts,
        "the declared transformer can heat the loaded wire to its nominal working temperature");
      hotS = 1000 * volts / forecast.maxVolts;
      preheat = forecast.coldPreheatSeconds(volts / forecast.maxVolts, FoamCutterFixture.WORKING_CELSIUS);
    }
    final program = hot
      ? 'G21 G90 G54\nM3 S$hotS\nG4 P$preheat\nG1 X1100 Y350 Z1100 A350 F6000\nG1 X1100 Y50 Z1100 A50 F6000\nG1 X1400 Y50 Z1400 A50 F300\nG1 X1400 Y350 Z1400 A350 F6000\nG4 P1\nM5\nM2\n'
      : "G21 G90 G54\nM3 S100\nG4 P1\nG1 X900 Y350 Z900 A350 F6000\nG4 P1\nM5\nM2\n";
    final job = FoamCutterHeatingFixture.sceneJob(cutter, program, ["foam"], 0.5,
      WireFoamThermalModel(0.2, 160, true));
    final targetShape = hot ? Part.box(100, 200, 50) : Part.box(80, 180, 80);
    data.parts.push(AssemblyPreview.part("wire-target", "Target", targetShape, "eps", {deflection: 0.01}));
    data.parts[data.parts.length - 1].comparisonTarget = true;
    targetShape.close();
    job.program.target = "wire-target";
    job.supply.heater = "cut-power";
    data.extensions = (data.extensions ?? []).concat([WireCuttingArtifact.wireExtension(job)]);
    final generated =
      MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(SceneArtifact.encode(data));
    final document = ProjectDocumentSession(false);
    document.openGeneratedProject(generated, null);
    check(WireCutJobCapability.of(EditorMachineDocument.of(document)) != null,
      "wire job survives artifact loading and document installation");
    final loaded = WireCutJobCapability.of(EditorMachineDocument.of(document));
    if (loaded == null) throw "Document lost its resolved wire job";
    final target = loaded.target;
    check(target != null && target.positions.length > 0 && loaded.stockSources.length == 1
      && loaded.stockSources[0].mesh.indices.length > 0,
      "wire stock and reference geometry survive artifact preparation");
    check(document.scene.object("project:wire-target") == null, "the reference target is not a physical occurrence");
    final envelope = WireCutEnvironment(job,
      ProjectProcessSource(Present.of(document.extensions.get(SimulationHostServices.PROJECT))));
    check(Math.abs(envelope.stock.bottom - FoamCutterFixture.TABLE_TOP / 1000) < 1e-9,
      "the foam mesh rests on the table top");
    final tables = [for (fixture in envelope.stock.fixtures) if (fixture.name.startsWith("table:")) fixture];
    check(tables.length > 0, "wire preflight retains the real table fixtures");
    var top = Math.NEGATIVE_INFINITY;
    for (table in tables) top = Math.max(top, table.maxZ);
    check(Math.abs(top - FoamCutterFixture.TABLE_TOP / 1000) < 1e-9,
      'Table preflight top $top differs from CAD ${FoamCutterFixture.TABLE_TOP / 1000}');
    if (!skew && !hot) WireCuttingStockTests.run(job);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      document.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(document), document.scene,
      Present.of(document.extensions.get(SimulationHostServices.PROJECT))),
      "wire rebuild: " + simulation.error);
    final player = WireCutSessionProvider.player(simulation);
    if (player == null) throw "Wire player was not installed";
    check(CncSessionProvider.toolpath(simulation) == player, "the program panel sees the wire player");
    final monitored = @:privateAccess player.robot;
    final engine = @:privateAccess simulation.simulation;
    if (engine == null) throw "Wire native simulation disappeared";
    final placed = SimulationAssemblyParts(engine, [monitored], [],
      ProjectSessionBuildContext(Present.of(document.extensions.get(SimulationHostServices.PROJECT))));
    final observer = WireGuideObserver(job, player.configuration.geometry, monitored, engine,
      ProjectProcessSource(Present.of(document.extensions.get(SimulationHostServices.PROJECT))));
    final captured = engine.capturePresentation();
    final capturedGuides = observer.presentation(captured);
    final firstSample = observer.sample(engine.simulationTime());
    final firstX = firstSample[0].positions[0];
    firstSample[0].positions[0] = 999;
    check(observer.sample(engine.simulationTime())[0].positions[0] == firstX,
      "guide observations do not expose their mutable cache");
    var startupSamples = 0;
    var independentApproachSamples = 0;
    var physicalDeflection = 0.0;
    var lowestCutTemperature = Math.POSITIVE_INFINITY;
    var highestContact = 0.0;
    var initialMaterialVolume = 0.0;
    if (hot) {
      for (piece in player.cutting.stocks) initialMaterialVolume += piece.stock.volume();
    }
    var programStartedAt = Math.NaN;
    var programWallStartedAt = Math.NaN;
    var submitWall = 0.0;
    var submitSimulationSeconds = 0.0;
    for (i in 0...30000) {
      final wasStarted = @:privateAccess player.started;
      final beforeStepTime = engine.simulationTime();
      final beforeStepWall = Clock.unixTime();
      simulation.step();
      if (!wasStarted && @:privateAccess player.started) {
        programStartedAt = beforeStepTime;
        programWallStartedAt = beforeStepWall;
        submitWall = Clock.unixTime() - beforeStepWall;
        submitSimulationSeconds = engine.simulationTime() - beforeStepTime;
      }
      if (i == 0) {
        final current = observer.sample(engine.simulationTime());
        final old = observer.presentation(captured);
        for (w in 0...old.length) {
          for (axis in 0...6) {
            check(old[w][axis] == capturedGuides[w][axis],
              "presentation uses its captured physical frame, not later live guides");
          }
        }
        final stable = observer.sample(engine.simulationTime());
        for (axis in 0...6) {
          check(stable[0].velocities[axis] == current[0].velocities[axis],
            "presentation cannot advance or rewind cutting velocity history");
        }
        captured.dispose();
      }
      if (player.failure != null) {
        final failedCapture = Environment.variable("WIRE_STOCK_CAPTURE");
        if (failedCapture != null) captureStock(loaded, player, failedCapture);
        final built = @:privateAccess player.robot;
        final state = built.runtime.snapshot();
        final native = @:privateAccess simulation.simulation;
        final home = @:privateAccess player.homing;
        throw 'Wire playback failed: ${player.failure}; splits=${player.offcuts.splitCount} reconfigurations=${player.offcuts.reconfigurationCount}; safety=${state.safety} fault=${state.faultCode} rejection=${native?.rejection() ?? -999} time=${native?.simulationTime() ?? -1} home=${home?.homingStatus() ?? "none"} plans=${player.certifiedPlanCount} line=${player.currentLine} q=${state.q.toArray()} held=${built.robot.snapshot().setpointPositions.toArray()}';
      }
      if (hot && player.cutting.contactLengths[0] > 0) {
        lowestCutTemperature = Math.min(lowestCutTemperature, player.plant.temperature(0));
        highestContact = Math.max(highestContact, player.cutting.contactLengths[0]);
      }
      final axisKinematics:WireAxisKinematics = cast(@:privateAccess player.solver, WireAxisKinematics);
      final logical = axisKinematics.logical(monitored.robot.snapshot().positions.toArray());
      for (wire in player.configuration.geometry.wires) {
        final problem = wire.springProblem(logical);
        check(problem == null, 'Installed spring exceeds travel during playback/startup at tick $i: $problem');
      }
      final home = @:privateAccess player.homing;
      if (home != null && home.homingStatus() == "Approach") {
        final state = monitored.robot.snapshot();
        final velocities = state.velocities.toArray();
        final rates = [for (axis in axisKinematics.axes) velocities[axis.jointIndices[0]] / axis.jointScale(0)];
        if (Math.abs(rates[0] - rates[2]) > 0.001 || Math.abs(rates[1] - rates[3]) > 0.001)
          independentApproachSamples++;
      }
      if (home != null && home.homingStatus() != "Complete" && i % 10 == 0) {
        startupSamples++;
        final samples = observer.sample(engine.simulationTime());
        for (w in 0...cutter.wireSlots.length) {
          final points:Array<Array<Float>> = [];
          for (side in ["Left", "Right"]) {
            final id = "project:comb" + side;
            points.push(AssemblyRobot.compose(AssemblyRobot.partPose(engine, monitored.part(id)),
              placed.connectorFrame(id, "slot" + cutter.wireSlots[w])).position);
          }
          for (side in 0...2) {
            for (axis in 0...3) {
              check(Math.abs(samples[w].positions[side * 3 + axis] - points[side][axis]) < 1e-12,
                "serialized guide seats resolve to the actual CAD comb slots");
            }
          }
          final nominal = player.configuration.geometry.wires[w].guides(logical);
          for (axis in 0...3) {
            physicalDeflection = Math.max(physicalDeflection,
              Math.abs(samples[w].positions[axis] - nominal.left[axis]));
            physicalDeflection = Math.max(physicalDeflection,
              Math.abs(samples[w].positions[axis + 3] - nominal.right[axis]));
          }
          var length = 0.0;
          for (axis in 0...3) length += Math.pow(points[1][axis] - points[0][axis], 2);
          final wire = player.configuration.geometry.wires[w];
          final extension = Math.sqrt(length) - wire.wireLength;
          check(extension >= 0 && extension <= wire.springStroke,
            'Actual CAD spring ${wire.springId} exceeds installed stroke during startup at tick $i: $extension');
        }
      }
      if (player.passes > 0) break;
    }
    if (player.passes != 1) {
      final home = @:privateAccess player.homing;
      final motion = @:privateAccess player.motion;
      final built = @:privateAccess player.robot;
      final seen = built.robot.snapshot();
      throw 'Wire pass did not complete: home=${home?.homingStatus() ?? "none"} homeSeconds=${player.homingSeconds} certified=${player.certifiedPlanCount} line=${player.currentLine} running=${motion.running} completed=${motion.completed} positions=${seen.positions.toArray()} held=${seen.setpointPositions.toArray()}';
    }

    final executedSeconds = engine.simulationTime() - programStartedAt;
    final programWall = Clock.unixTime() - programWallStartedAt;
    final fixedPlanSeconds = player.plannedMotionSeconds + player.plannedDwellSeconds;
    check(Math.isFinite(executedSeconds) && executedSeconds > 0 && fixedPlanSeconds > 0,
      "Execution timing starts when the submitted pass starts");
    if (hot) {
      // Independent G4 contract: include both explicit dwells, not homing or
      // setup. Sensorless input waits remain visible rather than being
      // silently added to the fixed plan's duration.
      check(Math.abs(player.plannedDwellSeconds - preheat - 1) < 1e-9,
        "Fixed planned time retains the source program's dwells");
      check(Math.abs(executedSeconds - fixedPlanSeconds) / fixedPlanSeconds <= 0.01,
        'Hot playback duration $executedSeconds differs by more than 1% from $fixedPlanSeconds fixed planned seconds (${player.plannedInputWaits} input waits)');
      final speed = executedSeconds / programWall;
      final streamingSpeed = (executedSeconds - submitSimulationSeconds) / (programWall - submitWall);
      println('Wire playback timing: simulated $executedSeconds s, fixed planned $fixedPlanSeconds s, ${player.plannedInputWaits} input waits; pass wall $programWall s including submission $submitWall s, speed $speed x; after-submission speed $streamingSpeed x; ${player.cutting.slabCount} slabs / ${player.cutting.nativeCutBatches} native batches, ${player.cutting.exposureBudgetFlushes} exposure-budget flushes, ${player.offcuts.reconfigurationCount} body updates');
      if (Environment.variable("WIRE_PERFORMANCE_GATE") == "1")
        check(speed > 10, 'Headless hot playback must exceed 10x including plan submission; observed $speed x');
    }

    if (hot) {
      check(player.cutting.removed > 1e-8, "a hot actual-guide traverse removes native foam");
      final pieces = [for (stock in player.cutting.stocks) for (piece in stock.stock.components()) piece];
      final capture = Environment.variable("WIRE_STOCK_CAPTURE");
      if (capture != null) captureStock(loaded, player, capture);
      final supported = [for (piece in pieces) if (piece.volume > 0) piece];
      // Raw interval-graph components include sampled fringes, including
      // positive-Z-volume ones. Physical release uses the proved material
      // aggregates; every raw interval and its represented mass stays owned.
      final physicalVolumes = [for (piece in player.cutting.stocks) piece.stock.volume()];
      check(physicalVolumes.length == 2 && player.offcuts.bodies().length == 2,
        'The heated traverse must release two physical material aggregates: ${physicalVolumes.length} materials, ${player.offcuts.bodies().length} bodies');
      var retainedVolume = 0.0;
      var graphVolume = 0.0;
      for (volume in physicalVolumes) {
        check(volume > 0.0009, "each released physical aggregate retains its macroscopic volume");
        retainedVolume += volume;
      }
      for (piece in pieces) graphVolume += piece.volume;
      final volumeRoundoff = initialMaterialVolume * 1e-9;
      check(Math.abs(graphVolume - retainedVolume) <= volumeRoundoff,
        "all positive-volume sampled fringes remain in their physical aggregates");
      check(Math.abs(retainedVolume + player.cutting.removed - initialMaterialVolume) <= volumeRoundoff,
        "released aggregates plus removed material conserve the original represented volume");
      final spacing = player.cutting.stocks[0].stock.lattice.spacing;
      for (piece in pieces) {
        if (piece.volume == 0) {
          check(Math.max(piece.max.x - piece.min.x, Math.max(piece.max.y - piece.min.y, piece.max.z - piece.min.z))
            <= spacing,
            "zero-Z-volume unmatched fringes stay below lattice resolution; they are retained, never silently discarded as offcuts");
        }
      }
      check(lowestCutTemperature > job.heatTransfer.cuttingOnsetCelsius,
        "the model keeps cutting heat throughout the observed stock crossing");
      println('Heated stock: ${player.cutting.removed * 1e9} mm3 removed, ${physicalVolumes.length} physical aggregates (${physicalVolumes} m3), ${supported.length} positive-Z raw components, ${pieces.length - supported.length} retained transverse fringes; minimum cutting temperature $lowestCutTemperature C, contact $highestContact m, S$hotS, preheat $preheat s');
      check(player.cutting.rapidContacts == 0, "the certified hot program has no rapid stock contacts");
    } else {
      check(player.cutting.removed == 0, "outside-stock native playback leaves the physical foam untouched");
    }
    check(player.cutting.contactLengths[0] == 0, "outside-stock wire has no foam heat load");
    check(player.homingSeconds > 0, "wire playback physically references its switch-equipped axes first");
    check(startupSamples > 10, "spring qualification samples actual native guide positions throughout startup");
    check(physicalDeflection > 1e-6,
      "guide observation retains real motion between encoded drive coordinates and physical combs");
    final badGuide = SceneWireCuttingCodec.decode(SceneWireCuttingCodec.encode(job));
    badGuide.wires[0].left.mount.occurrence = "combRight";
    var badRefused = false;
    try WireGuideObserver(badGuide, player.configuration.geometry, monitored, engine,
      ProjectProcessSource(Present.of(document.extensions.get(SimulationHostServices.PROJECT))))
    catch (_:Exception) badRefused = true;
    check(badRefused, "a physical guide bound to the wrong tower refuses before cutting");
    var clockRefused = false;
    try observer.sample(0) catch (_:Exception) clockRefused = true;
    check(clockRefused, "physical guide observations refuse a backwards source clock");
    if (skew) {
      check(independentApproachSamples > 0,
        "unequal towers physically finish their switch approaches independently");
    }
    final built = @:privateAccess player.robot;
    final observed = built.robot.snapshot();
    final axisIds = ["x", "y", "u", "v"];
    final expected = hot ? [1.4, 0.35, 1.4, 0.35] : [0.9, 0.35, 0.9, 0.35];
    for (i in 0...4) {
      final index = [for (j in 0...built.model.joints.length) if (built.model.joints[j].id == axisIds[i]) j][0];
      final origin = built.jointPlacements.get(axisIds[i]);
      if (origin == null) throw "Wire axis lost its datum";
      check(Math.abs(observed.setpointPositions.get(index) + origin - expected[i]) < 1e-8,
        "wire terminal target uses absolute machine coordinates");
      check(Math.abs(observed.positions.get(index) + origin - expected[i]) <= job.tolerance,
        "wire terminal motion settles inside the requested tolerance");
    }

    final native = @:privateAccess simulation.simulation;
    if (native == null) throw "Wire simulation disappeared";
    final parts = SimulationAssemblyParts(native, [built], [],
      ProjectSessionBuildContext(Present.of(document.extensions.get(SimulationHostServices.PROJECT))));
    final guides = player.configuration.geometry.base.guides(expected);
    for (side in ["Left", "Right"]) {
      final id = "project:comb" + side;
      final pose = AssemblyRobot.compose(AssemblyRobot.partPose(native, built.part(id)),
        parts.connectorFrame(id, "slot0"));
      final wanted = side == "Left" ? guides.left : guides.right;
      for (axis in 0...3) {
        if (Math.abs(pose.position[axis] - wanted[axis]) > job.tolerance) {
          // Preserve the completion failure while distinguishing a persistent
          // datum error from a guide that is still mechanically settling.
          for (_ in 0...100) simulation.step();
          final settled = AssemblyRobot.compose(AssemblyRobot.partPose(native, built.part(id)),
            parts.connectorFrame(id, "slot0"));
          final offsets = [for (name in axisIds) {
            final index = [for (j in 0...built.model.joints.length) if (built.model.joints[j].id == name) j][0];
            built.runtime.referenceOffset(index);
          }];
          throw 'Simulated $side guide axis $axis disagrees with absolute wire geometry at completion: ${pose.position} vs $wanted; after 1 s ${settled.position}; reference offsets $offsets';
        }
      }
    }
    check(player.certifiedPlanCount > 0 && player.plannedMotionSeconds > 0,
      "wire player submitted certified timed plans");
    check(player.plant.temperature(0) > player.plant.ambient, "the virtual output heats the real wire plant");
    for (_ in 0...100) simulation.step();
    check(player.plant.duty == 0, "M5/M2 leave wire power off");
    checkWirePresentation(simulation, player, document);
    final displayedStock = player.stockVisuals.nodeIds();
    check(player.offcuts.bodies().length == player.cutting.stocks.length,
      "every current material piece has its own native body");
    if (hot) {
      check(player.offcuts.splitCount > 0 && player.offcuts.bodies().length >= 2,
        "heated default-link playback releases native physical offcuts");
    }
    if (hot) {
      final bodies = player.offcuts.bodies();
      var separated = false;
      for (i in 0...bodies.length) {
        for (j in i + 1...bodies.length) {
          final a = native.objectPose(bodies[i].body);
          final b = native.objectPose(bodies[j].body);
          if (Math.abs(a.z - b.z) > 2 * job.tolerance) separated = true;
        }
      }
      check(separated, "released native pieces acquire independent vertical motion under gravity");
    }
    check(displayedStock.length > 0,
      "wire owner publishes completed stock chunks independently of the source CAD node");
    player.present();
    check((@:privateAccess player.stockVisuals.installed.exists("project:foam")),
      "the live UI hides the authored stock only after its replacement is ready");
    for (node in displayedStock) {
      check((@:privateAccess document.scene.bridge.idForNode(node)) == "project:foam",
        "independent material chunks still pick as their source occurrence");
    }
    check(document.scene.runtimeNodesForSource("project:foam").length == displayedStock.length,
      "source selection and hover include its independently transformed material chunks");
    var refused = false;
    try player.setSpeedOverride(0.5) catch (_:Exception) refused = true;
    check(refused, "fixed-clock certification refuses unchecked speed overrides");
    final current = WireCutJobCapability.of(EditorMachineDocument.of(document));
    if (current == null) throw "Document lost wire job";
    final base = player.configuration.geometry.base;
    final at = (0.200 - base.left.x0) * 1000;
    current.specification.program.source = 'G21 G90\nG0 X$at Y50 Z$at A50\nM2\n';
    current.specification.tolerance = job.tolerance * 20;
    current.specification.supply.settlingSeconds = job.supply.settlingSeconds + 10;
    check(!simulation.rebuild(SensorConfiguration.of(document), document.scene,
      Present.of(document.extensions.get(SimulationHostServices.PROJECT))),
      "cold rapid into stock must refuse wire rebuild");
    check(WireCutSessionProvider.player(simulation) == player,
      "a refused candidate preserves the previous live session");
    check((@:privateAccess player.stockVisuals.installed.exists("project:foam"))
      && player.stockVisuals.nodeIds().length == displayedStock.length,
      "a refused wire candidate preserves the active material display and authored-geometry override");
    final activeJob = @:privateAccess player.job;
    check(activeJob.tolerance == job.tolerance && activeJob.supply.settlingSeconds == job.supply.settlingSeconds,
      "a refused document edit cannot relax the active motion or heat-readiness contract");
    final error = simulation.error;
    check(error != null && (error.contains("WIRE_RAPID_STOCK") || error.contains("stock")),
      "cold rapid reports stock preflight: " + error);
    println('Wire player (${cutter.wireSlots.length} wires, unequal startup=$skew, hot cut=$hot): pass completed using ${player.certifiedPlanCount} checked plans, ${player.plannedMotionSeconds} s motion');
    check(simulation.reset(), "wire reset restores the accepted live configuration after a rejected document edit");
    if (hot) {
      check(player.cutting.stocks.length == 1 && player.cutting.removed == 0
        && Math.abs(player.cutting.stocks[0].stock.volume() - initialMaterialVolume) <= initialMaterialVolume * 1e-9,
        "hot reset restores the complete original material and represented volume");
    }
    check(player.stockVisuals.nodeIds().length == 0
      && !(@:privateAccess document.scene.ownedRuntimeGeometry.exists("project:foam"))
      && document.scene.runtimeNodesForSource("project:foam").length == 0,
      "reset removes material chunks and restores the authored source geometry");
    final resetGraph = EditorSceneSimulationHost.of(document.scene).runtimeContentScene().snapshot();
    for (node in displayedStock) {
      check(resetGraph.findNode(node) == null
        && (@:privateAccess document.scene.bridge.idForNode(node)) == null,
        "reset removes retired native nodes and their source-picking mappings");
    }
    resetGraph.dispose();
  }

  /**
   * An unsplit capture retains the native replay input. After physical splits,
   * histories alone cannot reconstruct component masks: include exact sampled
   * intervals, normals and source IDs for every independently posed piece.
   */
  static function captureStock(loaded:WireCutJob, player:WireCutProgramPlayer, path:String):Void {
    function floats(values:Array<Float>):JsonValue return JsonValue.List([for (v in values) JsonValue.Number(v)]);
    function ints(values:Array<Int>):JsonValue
      return JsonValue.List([for (v in values) JsonValue.Integer(Int64.ofInt(v))]);
    final stocks = player.cutting.stocks;
    final parts:Array<JsonValue> = [for (piece in stocks) {
      final material = piece.stock;
      final lattice = material.lattice;
      final source = loaded.stockSources[piece.sourceIndex];
      final sweeps:Array<JsonValue> = [for (move in material.history) switch move.motion {
        case Wire(sweep): floats([
          sweep.startA.x, sweep.startA.y, sweep.startA.z, sweep.startB.x, sweep.startB.y, sweep.startB.z,
          sweep.endA.x, sweep.endA.y, sweep.endA.z, sweep.endB.x, sweep.endB.y, sweep.endB.z,
          sweep.radius, sweep.tolerance
        ]);
        case _: throw "wire history contains a non-wire move";
      }];
      final rays:Array<JsonValue> = [for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
        final grid = lattice.grid(axis);
        final rows:Array<JsonValue> = stocks.length == 1 ? [] : [
          for (j in 0...grid.countV) for (i in 0...grid.countU) JsonValue.Object(JsonObject.of([
            JsonField("i", JsonValue.Integer(Int64.ofInt(i))),
            JsonField("j", JsonValue.Integer(Int64.ofInt(j))),
            JsonField("intervals", JsonValue.List([
              for (interval in material.ray(i, j, axis)) JsonValue.Object(JsonObject.of([
                JsonField("lo", JsonValue.Number(interval.lo)),
                JsonField("hi", JsonValue.Number(interval.hi)),
                JsonField("loSource", JsonValue.Integer(Int64.ofInt(interval.loSource))),
                JsonField("hiSource", JsonValue.Integer(Int64.ofInt(interval.hiSource))),
                JsonField("loNormal", floats(interval.loNormal)),
                JsonField("hiNormal", floats(interval.hiNormal))
              ]))
            ]))
          ]))
        ];
        JsonValue.Object(JsonObject.of([
          JsonField("axis", JsonValue.Text('$axis')),
          JsonField("rows", JsonValue.List(rows))
        ]));
      }];
      final pose = piece.bodyPose();
      JsonValue.Object(JsonObject.of([
        JsonField("lattice", floats([
          lattice.originX, lattice.originY, lattice.originZ, lattice.spacing,
          lattice.countX * 1.0, lattice.countY * 1.0, lattice.countZ * 1.0
        ])),
        JsonField("positions", floats([
          for (i in 0...source.mesh.positions.length) source.mesh.positions[i] - source.center[i % 3]
        ])),
        JsonField("indices", ints(source.mesh.indices)),
        JsonField("sweeps", JsonValue.List(sweeps)),
        JsonField("pose", JsonValue.Object(JsonObject.of([
          JsonField("position", floats(pose.position)),
          JsonField("rotation", floats(pose.rotation))
        ]))),
        JsonField("occurrence", JsonValue.Text(piece.occurrence)),
        JsonField("rays", JsonValue.List(rays))
      ]));
    }];
    final payload = parts.length == 1 ? parts[0] : JsonValue.Object(JsonObject.of([
      JsonField("version", JsonValue.Integer(Int64.ofInt(2))),
      JsonField("parts", JsonValue.List(parts))
    ]));
    Files.writeText(path, Json.print(payload)).unwrap();
  }

  static function checkWirePresentation(simulation:ApplicationSimulation, player:WireCutProgramPlayer,
      document:ProjectDocumentSession):Void {
    final revision = document.scene.revision;
    final frame = simulation.capturePresentationSnapshot();
    final ids = player.wireVisuals.nodeIds();
    check(ids.length == player.configuration.geometry.wires.length,
      "owner capture publishes every installed wire display");
    final graph = EditorSceneSimulationHost.of(document.scene).runtimeContentScene().snapshot();
    for (id in ids) {
      final node = graph.findNode(id);
      check(node != null && node.visible() && node.bounds().valid,
        "the native view contains the intact physical wire span");
    }
    graph.dispose();
    // Exercise the real owner/UI split. The UI consumes cached frames and
    // completed meshes; it must not read live poses or snapshot cutting stock.
    simulation.backgroundPacing = true;
    simulation.start();
    #if !wasm
    check((@:privateAccess simulation.playbackActive),
      "wire presentation test actually transfers physics to the background owner");
    #end
    final until = Clock.unixTime() + 10;
    var advanced = false;
    while (Clock.unixTime() < until) {
      simulation.pump();
      final next = simulation.capturePresentationSnapshot();
      if (next.simulationTime > frame.simulationTime + 0.02) advanced = true;
      if (advanced && (@:privateAccess player.stockVisuals.installed.exists("project:foam"))) break;
      Clock.sleep(0.01);
    }
    simulation.stop();
    check(advanced && simulation.error == null,
      "wire presentation runs on the background physics owner: " + simulation.error);
    check(document.scene.revision == revision,
      "background wire/stock presentation does not change document or fixture revisions");
  }
}
