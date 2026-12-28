package app;

import BendingPartPlan;
import RobotKitRuntime;
import app.ProjectSourceTestSupport.check;
import app.project.ProjectDocumentSession;
import app.simulation.ApplicationSimulation;
import cadbridge.AssemblySimulationBridge;
import cadkit.modeling.AssemblyState;
import kinematicskit.AssemblyMateInference.InferredJointKind;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.PressCarrier;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.pressbrake.SimulatedSheetStock.SheetStockCarrier;
import machinekit.process.program.MachineDigitalProgramPlayer;
import materia.assembly.AssemblyDefinition;
import materia.project.SceneArtifact;
import processkit.session.AssemblyRobot;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.session.SimulationAssemblyParts;
import projectkit.authoring.ComponentAssembly;
import projectkit.scene.SceneObjectData;
import robotkit.execution.ProcessEventValue;
import robotkit.world.RobotWorld;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.runtime.ProjectSessionBuildContext;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

@:access(app.project.ProjectDocumentSession)
@:access(processkit.session.MissionPlayer)
@:access(processkit.session.MissionHandling)
@:access(processkit.session.MissionWelding)
@:access(motionkit.robot.ManipulatorMotion)
@:access(motionkit.robot.PlanExecutor)
@:access(processkit.WeldingPlanRunner)
@:access(app.simulation.ApplicationSimulation) @:access(simkit.runtime.SimulationRuntime)
@:access(app.ui.EditorScene)
@:access(processkit.session.SimulatedTools)
@:access(robotkit.control.CellSignalBus)
@:access(app.Main.ReferenceEditorApp)
@:access(processkit.session.CellSignals)
@:access(robotkit.runtime.RuntimeRobotAdapter)
@:access(toolpathkit.motion.ToolpathPlayer)
@:access(toolpathkit.motion.CncProgramPlayer)
class MatesAndPressBrakeProjectTests {
  /**
   * ADR-006 pin-in-plate mates, automatic mate-to-joint inference, live constrained drag, undo/redo,
   * save/reopen, and conflict diagnostics through `BlueprintAssemblySession` and `ComponentAssembly`.
   */
  public static function checkMates(_root:String):Void {
    scoped var temp = TempDir.create("materia-pin-plate-adr006").unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();

    final platePart = 'part "Pin Plate" #pp_plate {\n'
      + '  block "Plate" #b1 { x = 60mm y = 40mm z = 10mm }\n'
      + '  port "top" #p_top { kind = "cadkit.frame" anchor = "datum" x = 30mm y = 20mm z = 10mm }\n'
      + '  port "bore" #p_bore { kind = "cadkit.axis" anchor = "datum" x = 30mm y = 20mm z = 10mm }\n'
      + '}\n';
    final pinPart = 'part "Pin" #pp_pin {\n'
      + '  cylinder "Shaft" #c1 { radius = 5mm from = 0mm to = 30mm }\n'
      + '  port "base" #p_base { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }\n'
      + '  port "side" #p_side { kind = "cadkit.axis" anchor = "datum" x = 0mm y = 0mm z = 0mm }\n'
      + '}\n';
    Files.writeText(Path.of(partsDir).join("plate.part.hxon").toString(), platePart).unwrap();
    Files.writeText(Path.of(partsDir).join("pin.part.hxon").toString(), pinPart).unwrap();

    final asmPath = Path.of(dir).join("pin-plate.assembly.hxon").toString();
    final asmSource = 'assembly "Pin Plate" #pin_plate {\n'
      + '  length_unit = "mm"\n'
      + '  use "plate" { component = "parts/plate" version = "1.0.0" }\n'
      + '  use "pin" { component = "parts/pin" version = "1.0.0" }\n'
      + '  component "Plate" #plate { of = "plate" grounded = true x = 0mm y = 0mm z = 0mm }\n'
      + '  component "Pin" #pin { of = "pin" }\n'
      + '  mate "Seat" #seat { from = "plate.top" to = "pin.base" kind = "planar" align = "face_to_face" }\n'
      + '  mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n'
      + '}\n';
    Files.writeText(asmPath, asmSource).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(asmPath);
    check(session.mechanical == null, "ADR-006 pin-plate opens exclusively as BlueprintAssemblySession");
    final bp = session.blueprintAssembly ?? throw Exception("Missing BlueprintAssemblySession");
    final opened = bp.evaluated() ?? throw Exception("Missing evaluated ADR-006 assembly");

    // 1. Planar + coaxial mates seat the pin in the bore and infer a Revolute joint automatically.
    final pinPose0 = opened.occurrence("pin")?.pose ?? throw Exception("Missing pin pose");
    check(Math.abs(pinPose0.ox - 30.0) < 1e-3 && Math.abs(pinPose0.oy - 20.0) < 1e-3
      && Math.abs(pinPose0.oz - 10.0) < 1e-3,
      'pin stands in the bore at (30, 20, 10), got (${pinPose0.ox}, ${pinPose0.oy}, ${pinPose0.oz})');
    check(opened.inferredJoints.length == 1 && opened.inferredJoints[0].childBody == "pin"
      && opened.inferredJoints[0].kind == InferredJointKind.Revolute,
      "planar + coaxial automatically infer a Revolute joint on pin");

    // 2. Grounded plate cannot be dragged; seated pin rotates live around the bore with 0 OCCT recompiles.
    check(bp.beginConstrainedDrag("plate", 30.0, 20.0, 10.0).isErr(), "grounded plate refuses drag");
    final compilesBefore = bp.compileCount;
    final grab = pinPose0.transformPoint(5.0, 0.0, 15.0);
    check(bp.beginConstrainedDrag("pin", grab.x, grab.y, grab.z).unwrap(), "begin pin constrained drag");
    final dx = grab.x - 30.0;
    final dy = grab.y - 20.0;
    final turn = 0.8;
    for (step in 1...5) {
      final angle = turn * step / 4.0;
      final upd = bp.updateConstrainedDrag(30.0 + dx * Math.cos(angle) - dy * Math.sin(angle),
        20.0 + dx * Math.sin(angle) + dy * Math.cos(angle), grab.z).unwrap();
      check(upd.converged && upd.maxPositionError < 1e-3, "pin constrained drag stays seated in bore");
    }
    check(bp.compileCount == compilesBefore, "live constrained drag performs 0 OCCT recompilations");
    check(bp.commitConstrainedDrag().unwrap(), "pin drag commits as one undoable AST edit");
    final dragged = bp.evaluated()?.occurrence("pin")?.pose ?? throw Exception("Missing dragged pin pose");
    check(Math.abs(dragged.ox - 30.0) < 1e-3 && Math.abs(dragged.oy - 20.0) < 1e-3
      && Math.abs(dragged.oz - 10.0) < 1e-3, "committed pin stays centered in the bore");
    check(dragged.rotationErrorRad(pinPose0) > 0.3, "pin actually rotated around the bore");

    // 3. Save & reopen preserves the committed pose and inferred joint; undo/redo restores exact pose.
    _ = bp.save().unwrap();
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    reopened.open(asmPath);
    final reopenedPin = reopened.blueprintAssembly?.evaluated()?.occurrence("pin")?.pose
      ?? throw Exception("Missing reopened pin pose");
    check(reopenedPin.positionError(dragged) < 1e-3 && reopenedPin.rotationErrorRad(dragged) < 1e-3,
      "reopened ADR-006 pin-plate keeps committed pose");

    check(bp.undo().unwrap(), "pin drag undoes cleanly");
    final undone = bp.evaluated()?.occurrence("pin")?.pose ?? throw Exception("Missing undone pin pose");
    check(undone.rotationErrorRad(pinPose0) < 1e-3, "undo restores pre-drag pin rotation");
    check(bp.redo().unwrap(), "pin drag redoes cleanly");

    // 4. Conflicting mate is diagnosed cleanly by the unified kinematicskit solver.
    final conflictSource =
      asmSource.replace('mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n',
      'mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n'
      + '  mate "Lift" #lift { from = "plate.top" to = "pin.base" kind = "planar" align = "face_to_face" distance = 5mm }\n');
    final registry = BlueprintAssemblySession.discoverRegistry().unwrap();
    _ = BlueprintAssemblySession.registerProjectContext(registry, dir);
    switch ComponentAssembly.open(conflictSource, registry) {
      case Ok(ev):
        final diag = ev.constraintDiagnosis;
        check(diag != null && diag.conflictingOwners().length > 0, "contradicting planar mates report conflict");
      case Err(reason):
        check(reason.contains("conflict") || reason.contains("unsatisfied") || reason.contains("converge")
          || reason.contains("mate"),
          'contradicting planar mates rejected cleanly: $reason');
    }
  }

  /** Unloaded flow reference with the backend's declared finite velocity response. */
  public static function checkPressController(root:String):Void {
    PressBrakeSimulationChecks.run(root, false);
  }

  /** The press preview is a mechanical assembly whose coupled ram and gauges remain editable. */
  public static function checkPressBrake(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadPressBrake();
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "Press preview lost its assembly definition";
    check(generated.objects.length == definition.occurrences.length, "press preview includes every physical member");
    for (part in generated.objects) check(part.mass > 0, 'press part ${part.id} has material-derived mass');
    final session = ProjectDocumentSession(false);
    {
      defer session.dispose();
      session.openGeneratedScene(generated.objects, {
        geometryBySnapshot: generated.geometryBySnapshot,
        assemblyDefinition: definition,
        assemblyState: generated.assemblyState,
        localCentersByDefinition: generated.localCentersByDefinition,
        metresPerUnit: generated.metresPerUnit,
        physical: generated.physical,
        recipeText: generated.recipeDocument
      });
      final initial = AssemblyState(definition, session.projectAssemblyState);
      final ramZ = initial.worldConnector("ram", "tool-mount").z;
      check(session.setAssemblyJointCoordinate("Y1", 25), "press ram can move through the editor");
      check(session.setAssemblyJointCoordinate("X", 125), "press X backgauge can move through the editor");
      check(session.setAssemblyJointCoordinate("R", 20), "press R backgauge can move through the editor");
      check(session.setAssemblyJointCoordinate("depth", 30), "press depth stop can move independently");
      final moved = AssemblyState(definition, session.projectAssemblyState);
      check(Math.abs(moved.worldConnector("ram", "tool-mount").z - (ramZ - 25)) < 1e-6,
        "editor ram coordinate moves its installed tool stack");
      check(Math.abs(moved.worldPose("guideLeft").z - moved.worldPose("guideRight").z) < 1e-6,
        "editor keeps the torsion-bar ram guides together");
      final finger = moved.worldConnector("fingerLeft", "contact");
      check(Math.abs(finger.y - 125) < 1e-6 && Math.abs(finger.z - 850) < 1e-6,
        "editor X/R coordinates move the physical finger contact");
    }
    println("press brake project: coupled ram, independent depth stop and X/R editor axes passed");
    checkPressBrakePhysics(generated);
  }

  /** The generated CAD hulls, hydraulic circuit and passive contacts run at the normal app tick. */
  static function checkPressBrakePhysics(generated:app.headless.GeneratedAssemblyScene):Void {
    final definition = generated.assemblyDefinition;
    final physical = generated.physical;
    if (definition == null || physical == null) throw "Press simulation lost its assembly or physical data";
    final initial = AssemblyState(definition, generated.assemblyState);
    final nominalContact = initial.worldConnector("fingerLeft", "contact");
    final stockHeight = nominalContact.z * generated.metresPerUnit;
    final gaugeFace = nominalContact.y * generated.metresPerUnit;
    var punchTip = Math.POSITIVE_INFINITY;
    var dieTop = Math.NEGATIVE_INFINITY;
    for (occurrence in definition.occurrences) {
      if (occurrence.id.contains("-punch-")
        && !occurrence.id.endsWith("-clamp")) {
        punchTip = Math.min(punchTip,
          initial.worldConnector(occurrence.id, "contact").z);
      }
      if (occurrence.id.contains("-die-")) {
        dieTop = Math.max(dieTop,
          initial.worldConnector(occurrence.id, "contact").z);
      }
    }
    final toolGap = (punchTip - dieTop) * generated.metresPerUnit;
    check(Math.isFinite(toolGap) && toolGap > 0, "press test has installed tool contact datums");
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, generated.assemblyState).model;
    final indices = Map<String, Int>();
    for (i in 0...model.joints.length) indices.set(model.joints[i].id, i);
    final ram = indices.get("Y1");
    final follower = indices.get("Y2");
    final left = indices.get("fingerLeft-hinge");
    final right = indices.get("fingerRight-hinge");
    final gaugeX = indices.get("X");
    final gaugeR = indices.get("R");
    if (ram == null
      || follower == null || left == null || right == null) {
      throw "Press simulation lost a ram or contact hinge";
    }
    if (gaugeX == null || gaugeR == null) throw "Press simulation lost a backgauge axis";
    final sheet = SceneObjectData {
      id = "contact-sheet",
      label = "Contact test stock",
      type = "rectangle",
      x = 0,
      y = gaugeFace - 0.052,
      z = stockHeight + 0.00075,
      width = 0.7,
      height = 0.1,
      depth = 0.0015,
      collisionEnabled = true,
      dynamicBody = false,
      mass = 0.7 * 0.1 * 0.0015 * 7850,
      red = 0.3,
      green = 0.5,
      blue = 0.6,
      visible = true
    };
    generated.objects.push(sheet);
    final session = ProjectDocumentSession(false);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world);
    defer {
      simulation.dispose();
      session.dispose();
      generated.objects.pop();
    }
    session.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(session.sensors,
      session.scene, session), 'press simulation builds: ${simulation.error}');
    final player = machinekit.process.program.MachineDigitalProgramSessionProvider.player(simulation);
    if (player == null) throw "Press simulation lost its timed hydraulic program";
    final robot:AssemblyRobot = @:privateAccess player.robot;
    final unknown:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "absent", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(unknown, robot);
    }, "unknown output channel");
    final unsafe:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "ramValve/coilA", value: true}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(unsafe, robot);
    }, "unsafe terminal coil output");
    robot.blueprint.channels.push(robotkit.execution.ProcessChannelDeclaration("test-analog",
      ProcessEventValue.Analog(0)));
    final analog:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "test-analog", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(analog, robot);
    }, "non-digital output channel");
    robot.blueprint.channels.pop();
    robot.blueprint.channels.push(robotkit.execution.ProcessChannelDeclaration("test-held",
      ProcessEventValue.Digital(false),
      true));
    final held:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "test-held", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(held, robot);
    }, "output retained on stop");
    robot.blueprint.channels.pop();
    final stock = simulation.environmentObject("contact-sheet");
    if (stock == null) throw "Press simulation lost its test stock";
    var peak = 0.0;
    var changed = false;
    for (_ in 0...100) {
      simulation.step();
      final observed = world.snapshot().robots()[0];
      peak = Math.max(peak, observed.positions.get(ram));
      if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
    }
    final resting = world.snapshot().robots()[0];
    check(resting.positions.get(left) < -0.006 && resting.positions.get(right) < -0.006 && pressSignal(resting,
      "fingerLeft-contact") == 0 && pressSignal(resting,
      "fingerRight-contact") == 0,
      "both CAD gauge fingers drop under gravity and open their measured switches");
    for (advance in 0...20) {
      final measured = world.snapshot().robots()[0];
      // Place stock against the measured carrier; the passive finger's angle is never prescribed.
      final tip = gaugeFace + measured.positions.get(gaugeX) - 0.002 + 0.002 * (advance + 1) / 20;
      simulation.stop();
      stock.teleport(Transform3(0,
        tip - 0.050, stockHeight + measured.positions.get(gaugeR) + 0.00075));
      for (_ in 0...2) {
        simulation.step();
        final observed = world.snapshot().robots()[0];
        peak = Math.max(peak, observed.positions.get(ram));
        if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
      }
    }
    for (_ in 0...100) {
      final measured = world.snapshot().robots()[0];
      simulation.stop();
      stock.teleport(Transform3(0,
        gaugeFace + measured.positions.get(gaugeX) - 0.050,
        stockHeight + measured.positions.get(gaugeR) + 0.00075));
      simulation.step();
    }
    check(player.failure == null, 'press program remains healthy while stock settles: ${player.failure}');
    final touching = world.snapshot().robots()[0];
    final leftContact = pressSignal(touching, "fingerLeft-contact");
    final rightContact = pressSignal(touching,
      "fingerRight-contact");
    final contactDatum = initial.worldConnector("fingerLeft", "contact");
    check(touching.positions.get(left) > -0.001
      && touching.positions.get(right) > -0.001 && leftContact == 1 && rightContact == 1,
      'stock contact closes both measured CAD finger switches: q=${touching.positions.get(left)}, ${touching.positions.get(right)}; signals=$leftContact, $rightContact; X=${touching.positions.get(gaugeX)} R=${touching.positions.get(gaugeR)}; initial contact=${contactDatum.x}, ${contactDatum.y}, ${contactDatum.z}');
    simulation.stop();
    stock.teleport(Transform3(0, -1, stockHeight + 0.00075));
    for (_ in 0...100) simulation.step();
    final released = world.snapshot().robots()[0];
    check(released.positions.get(left) < -0.006 && released.positions.get(right) < -0.006 && pressSignal(released,
      "fingerLeft-contact") == 0 && pressSignal(released,
      "fingerRight-contact") == 0,
      "removing stock lets both CAD contact fingers reset by gravity");
    check(simulation.reset(), "press resets after independent stock contact checks");
    peak = 0;
    changed = false;
    var ticks = 0;
    while (player.passes == 0 && player.failure == null && ticks++ < 1000) {
      simulation.step();
      final observed = world.snapshot().robots()[0];
      peak = Math.max(peak, observed.positions.get(ram));
      if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
      check(Math.abs(observed.positions.get(ram) - observed.positions.get(follower)) < 0.0005,
        "both hydraulic ram guides remain coupled");
      check(pressSignal(observed, "ram-bottom") == 0,
        "empty tooling stroke stays away from nominal mechanical bottom");
    }
    check(player.failure == null && player.passes == 1,
      'press completes its native timed valve plan: ${player.failure}');
    check(peak > 0 && peak < toolGap && changed,
      'press crosses its speed-change switch with installed tooling still clear: peak=$peak gap=$toolGap');
    final returned = world.snapshot().robots()[0];
    check(Math.abs(returned.positions.get(ram)) < 0.0002 && pressSignal(returned, "ram-top") == 1,
      'ram returns to its measured top switch: q=${returned.positions.get(ram)} m, switch=${pressSignal(returned, "ram-top")}');
    final homeDeflection = Math.abs(returned.positions.get(ram));
    check(homeDeflection <= PressBrake.RAM_STOP_DEFLECTION_MM * 0.001,
      'settled ram home is within its declared cap deflection allowance: $homeDeflection m');
    println('press ram home: $homeDeflection m cap deflection');
    check(simulation.reset() && player.passes == 0, "press reset clears its timed program completion");
    for (_ in 0...25) simulation.step();
    check(player.failure == null && world.snapshot().robots()[0].trajectoryActive,
      "press timed valve program restarts after reset");
    robot.robot.stop(robotkit.core.StopMode.Emergency);
    simulation.step();
    simulation.step();
    check(player.failure != null, "press timed program reports native emergency-stop failure");
    check(simulation.reset() && player.failure == null, "press reset clears its native fault diagnosis");
    println('press brake simulation: contacts, hydraulic stroke, home and lifecycle passed (peak=$peak m)');
  }

  static function rejectDigital(action:() -> Void, label:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, 'Machine digital program rejects $label');
  }

  static function pressSignal(snapshot:robotkit.core.RobotSnapshot, id:String):Float {
    if (snapshot.faultCode != 0 || snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
      throw 'Press runtime failed while observing "$id": fault ${snapshot.faultCode}, safety ${snapshot.safety}';
    for (index in 0...snapshot.sensors.length) {
      final sensor = snapshot.sensors.get(index);
      if (sensor.sensorId == id) return sensor.values.get(0);
    }
    final observed = [for (index in 0...snapshot.sensors.length) snapshot.sensors.get(index).sensorId];
    throw 'Press simulation lost measured switch "$id"; observed ${observed.join(", ")}; fault ${snapshot.faultCode}, safety ${snapshot.safety}, positions ${snapshot.positions.toArray()}';
  }

  /** Actual source stock uses native wall bodies, live clearance and a stable root across reset. */
  public static function checkBendingStock(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadStock();
    check(generated.sheets != null && generated.sheets.length == 1,
      "The source project retains one authored sheet graph");
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld());
    defer {
      simulation.dispose();
      project.dispose();
    }
    project.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(project.sensors, project.scene, project),
      'Physical stock builds: ${simulation.error}');
    final stock = SheetStockSessionProvider.stock(simulation, "project:blank");
    if (stock == null) throw "The generated stock lost its physical sheet adapter";
    final graph = cadkit.sheetmetal.SheetDefinitionCodec.restore(project.sheets[0].graph);
    final bend = graph.bends()[0];
    final rootObject = stock.sheet.root;
    final originalWalls = stock.sheet.wallBodies();
    final start = stock.sheet.wallFrame(bend.wallA);
    check(originalWalls.length == graph.walls().length && stock.sheet.physicalParts().length > originalWalls.length,
      "Actual sheet walls and bend patches replace the generic one-hull stock body");
    // Developed on material A's K = 0.38 neutral axis at the tooling radius (SM13R R1).
    check(Math.abs(stock.sheet.mass - 0.11432510247889845) < 1e-10,
      'Source stock preserves reference P1 steel mass: ${stock.sheet.mass} kg');
    check(Math.abs(start.translation().x + 1) < 1e-7 && Math.abs(start.translation().y + 1) < 1e-7
      && Math.abs(start.translation().z - 0.8015) < 1e-7,
      'Authored wall placement is applied once in metres: ${start.translation().x},${start.translation().y},${start.translation().z}');
    final active = simulation.simulation;
    final space = simulation.space;
    if (active == null || space == null) throw "Physical stock lost its shared native world";
    final carriers = Map<String, processkit.session.SimulationAssemblyParts.SimulationPartCarrier>();
    carriers.set(stock.id, SheetStockCarrier(active, stock));
    final resolver = SimulationAssemblyParts(active, [], [{id: stock.id, object: rootObject}],
      ProjectSessionBuildContext(project), carriers);
    final part = resolver.get(stock.id);
    final initialPieces = part.pieces;
    for (_ in 0...300) simulation.step();
    final rest = stock.sheet.wallFrame(bend.wallA);
    check(Math.abs(rest.translation().z - start.translation().z) < 0.0001,
      "The free sheet rests on its authored table with ordinary native contacts");
    final visuals = project.scene.runtimeParts;
    final visual = visuals.get(stock.id);
    check(visual != null && visual.count == stock.sheet.physicalParts().length,
      "The stock scene renders every actual physical patch");
    final geometry = machinekit.pressbrake.planning.PressGeometry.of(BendingPartPlan(1).press);
    final station = geometry.station("V12");
    final tooling = geometry.installedTools.stations()[0].processTooling();
    final orientation = machinekit.pressbrake.planning.BendOrientation(true, false, 0);
    final frame = Transform3.from(Vec3(-3, -3, 2), Quat.identity());
    space.session.stop();
    final carrier = space.session.createObject(nativekit.sim.MotionType.Static,
      nativekit.sim.SimShape.box(0.01, 0.01, 0.01), Transform3(-3, -3, 0));
    final process = cadkit.sheetmetal.process.AirBending().predict(graph.material, tooling, bend.angle,
      bend.edgeA.span.length());
    stock.sheet.beginStroke(bend.id, tooling, station, orientation, frame,
      PressCarrier.ofObject(space.session, carrier));
    for (i in 0...21) {
      final state = graph.flat().set(bend.id, process.loadedAngle * i / 20);
      final pose = machinekit.pressbrake.planning.PressSheetPose.manufactured(graph, state, bend.id, tooling, station,
        orientation);
      stock.sheet.driveAtDepth(pose.depth);
      simulation.step();
    }
    final released = stock.sheet.release();
    simulation.step();
    stock.present();
    check(Math.abs(stock.sheet.measuredAngle(bend.id) - released) < Math.PI / 1800,
      "Source stock carries the measured manufactured angle after rebuilding its physical children");
    final pieces = part.pieces;
    var difference = 0.0;
    final commonPieces = pieces.length < initialPieces.length ? pieces.length : initialPieces.length;
    for (i in 0...commonPieces) {
      final commonCoords = pieces[i].length < initialPieces[i].length ? pieces[i].length : initialPieces[i].length;
      for (j in 0...commonCoords)
        difference = Math.max(difference, Math.abs(pieces[i][j] - initialPieces[i][j]));
    }
    check(difference > 0.01, "Mission clearance reads actual bent geometry instead of the flat preview");
    space.session.stop();
    carrier.dispose();
    check(simulation.reset(), "The complete application stock session resets");
    check(stock.sheet.root == rootObject && stock.sheet.wallBodies()[0] == originalWalls[0]
      && stock.sheet.wallBodies()[1] != originalWalls[1],
      "Reset preserves the root and refreshes physical child handles");
    check(Math.abs(stock.sheet.state().angle(bend.id)) < 1e-12
      && Math.abs(stock.sheet.measuredAngle(bend.id)) < 1e-6,
      "Reset restores actual flat angles and native wall creation frames");
    check(stock.sheet.wallFrame(bend.wallA).translation().sub(start.translation()).norm() < 1e-7,
      "Reset returns the root to the source stock placement");
    println('Physical bending stock loading, display, clearance and reset passed: mass=${stock.sheet.mass}, released=$released, patches=${stock.sheet.physicalParts().length}');
  }

  /** The actual source-picked sheet is carried by the grouped tool, with measured seal feedback. */
  public static function checkBendingHandling(root:String):Void BendingHandlingTests.run(root, check);

  public static function checkPressBrakeCell(root:String):Void {
    BendingCellServoTests.run(root);
    BendingCellTests.run(root);
    BendingRegripTests.run(root);
    BendingRegripTests.run(root, {occurrence: "centringTable/top", connector: "seat"});
  }

  /** Both real controller runtimes receive their own channels and safe startup image. */
  public static function checkBendingControllers(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadControllers();
    final session = ProjectDocumentSession(false);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world);
    defer {
      simulation.dispose();
      session.dispose();
    }
    session.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(session.sensors, session.scene, session),
      'Bending controller probe builds both native runtimes: ${simulation.error}');
    check(simulation.simulatedRobotIds().length == 2 && PressBrakeSessionProvider.player(simulation) != null,
      "The press and robot run independently with the measured press controller");
    final tools = SimulatedToolsSessionProvider.tools(simulation);
    if (tools == null || tools.tools.length != 1) throw "The robot lost its grouped suction tool";
    final vacuum = tools.tools[0];
    final channel = vacuum.channel;
    if (channel == null) throw "The vacuum tool lost its wired output";
    for (_ in 0...20) simulation.step();
    check(switch vacuum.runtime.channelValue(processkit.pressbrake.PressBrakeChannels.SAFETY_READY) {
      case Digital(value): !value;
      case _: false;
    }, "Native startup keeps the robot's press safety request unarmed");
    final description = session.robotTools;
    if (description == null || description.length != 1 || description[0].sensor == null
      || description[0].suction == null) {
      throw "Bending controller source lost its pressure sensor or ideal seal assumptions";
    }
    final sensor = description[0].sensor;
    final suction = description[0].suction;
    if (sensor == null
      || suction == null) {
      throw "Bending controller source lost its pressure sensor or suction model";
    }
    check(suction.sealedVacuumKpa == 60.0 && suction.pickupPressDepthMetres == 0.0011,
      "The mounted bending tool uses its explicit installed-source ideal vacuum and grasp clearance");
    var pressure:Null<Float> = null;
    final measured = vacuum.runtime.snapshot();
    for (index in 0...measured.sensors.length) {
      final frame = measured.sensors.get(index);
      if (frame.sensorId == sensor && frame.values.length == 1) pressure = frame.values.get(0);
    }
    if (pressure == null) throw 'The robot snapshot has no vacuum frame "$sensor"';
    check(Math.abs(pressure) < 1e-9,
      "The physical vacuum sensor reports zero pressure without a sealed stock contact");
    vacuum.runtime.writeDigitalOutput(channel, true);
    vacuum.runtime.submitStop(1, false);
    for (_ in 0...5) simulation.step();
    check(switch vacuum.runtime.channelValue(channel) {
      case Digital(value): value;
      case _: false;
    }, "A commanded stop retains the physically wired vacuum output");
    vacuum.runtime.submitStop(2, true);
    for (_ in 0...5) simulation.step();
    check(switch vacuum.runtime.channelValue(channel) {
      case Digital(value): !value;
      case _: false;
    }, "An emergency stop applies the vacuum tool's safe output");
    println("Bending controller native startup and vacuum stop policies passed");
  }
}
