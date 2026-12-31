package tests;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** One installed machine, measured guard feedback, real stock, three restartable scenarios. */
class UnifiedHobberTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Int {
    try {
      final args = std.process.Environment.arguments();
      run(args);
      final selection = args.length > 2 ? " cutting" : "";
      println('Unified hobber$selection: $checks checks passed');
      return 0;
    } catch (e:Exception) {
      println('Unified hobber failed: $e');
      return 1;
    }
  }
  public static function run(?cliArgs:Array<String>):Void {
    checks = 0;
    // An artifact produced by the app can be replayed without regenerating unchanged CAD. With no argument this
    // test still builds the machine from source, so both paths exercise the same typed scene and runtime.
    final args = cliArgs ?? [];
    if (args.length == 0 && !OptionalAssets.requireVallder("UnifiedHobberTests")) return;
    if (args.length > 2 && args[2] != "cutting") throw "Expected optional scenario selection: cutting";
    final cuttingOnly = args.length > 2;

    final data = args.length > 0 ? SceneArtifact.decode(std.fs.Files.read(args[0]).unwrap()) : {final machine =
      FlexsplineHobber(materia.gear.GearSpec(1, 40, 4, materia.gear.Involute(20 * Math.PI / 180)), 4);
    final fit = HobberCell.build(machine);
    HobberScenePresentation.build(fit.assembly, machine, fit.shell.layout.stroke, true);
    };
    final definition = data.assemblyDefinition;
    final motion = data.machineMotion;
    if (definition == null || motion == null || motion.enclosureGuard == null) throw "Guarded hobber scene required";
    final enclosure = motion.enclosureGuard;
    final initial = materia.cad.modeling.AssemblyState(definition);
    initial.setJoint(enclosure.doorJoint, enclosure.stroke * 1000);
    data.assemblyState = initial.record();
    final loader = MachineArtifacts.artifactLoader(SkipExtensions);
    final loaded = loader.load(SceneArtifact.encode(data));
    final project = ProjectDocumentSession(false);
    project.openGeneratedProject(loaded, "unified-hobber");
    check(hobber.ui.HobbingScenarioState.existing(project)?.scenario == "cutting", "Default scenario is Cutting");
    if (args.length > 1) writeTree(project, args[1]);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    defer {
      simulation.dispose();
      project.dispose();
    }
    check(simulation.rebuild(SensorConfiguration.of(project), project.scene,
      Present.of(project.extensions.get(SimulationHostServices.PROJECT))),
      "Build unified scene: " + simulation.error);
    final player = hobber.session.HobbingSessionProvider.player(simulation);
    final guard = materia.machine.process.guard.EnclosureGuardSessionProvider.player(simulation);
    if (player == null || guard == null) throw "Missing shared process/guard";
    final robot = @:privateAccess player.robot;
    final hobJoint = (@:privateAccess player.indices)[4];
    final spindle = materia.toolpath.motion.SpindleDriveBinding.resolve(robot.blueprint, hobJoint);
    check(spindle.drive.joint != hobJoint,
      "Playback regression uses a belt-coupled spindle, with no velocity drive on B");
    println("HOBBER_SPINDLE_BINDING " + CanonicalJson.write({
      spindle: robot.model.joints[hobJoint].id,
      drive: robot.model.joints[spindle.drive.joint].id,
      radiansPerSpeedUnit: spindle.radiansPerSpeedUnit
    }));
    _ = std.io.Stdio.stdout().flush();
    if (std.process.Environment.variable("HOBBER_TRACE") == "1") {
      for (index in [
        hobJoint,
        spindle.drive.joint,
        (@:privateAccess player.indices)[5]
      ]) {
        final joint = robot.blueprint.joints[index];
        println("HOBBER_DRIVE " + CanonicalJson.write({
          id: robot.model.joints[index].id, passive: joint.passive, maxEffort: joint.maxEffort, maxRate: joint.maxRate,
          stiffness: joint.servoStiffness, damping: joint.servoDamping, inertia: joint.reflectedInertia,
          positionLoopHz: joint.positionLoopRate
        }));
      }
    }
    final stages:Map<String, Bool> = [];
    function complete(label:String):Void {
      var ticks = 0;
      while (!Present.of(player).completed && Present.of(player).failure == null && !Present.of(guard).status().fault
        && ticks++ < 500000) {
        simulation.step();
        stages.set(Present.of(player).scenarioStage, true);
        if (std.process.Environment.variable("HOBBER_TRACE") == "1" && ticks % 10000 == 0) {
          final observation = robot.robot.snapshot();
          final status = Present.of(guard).status();
          println("HOBBER_SCENARIO " + CanonicalJson.write({
            ticks: ticks, stage: Present.of(player).scenarioStage, initialized: status.initialized,
            phase: status.phase, axesStill: status.axesStandstill, spindleStill: status.spindleStandstill,
            positions: [for (i in (@: privateAccess Present.of(player).indices)) observation.positions.get(i)],
            velocities: [for (i in (@: privateAccess Present.of(player).indices)) observation.velocities.get(i)],
            motorPosition: observation.positions.get(spindle.drive.joint),
            motorVelocity: observation.velocities.get(spindle.drive.joint),
            motorEffort: observation.efforts.get(spindle.drive.joint)
          }));
          _ = std.io.Stdio.stdout().flush();
        }
        final s = Present.of(guard).status();
        if (Present.of(player).cutStarted && !Present.of(player).cutCompleted) {
          check(s.closed && s.locked,
            "Cutting always requires measured closed/locked feedback");
        }
        if (Present.of(player).scenarioStage == "loading"
          || Present.of(player).scenarioStage == "unloading") {
          check(s.open && !s.locked
            && s.axesStandstill && s.spindleStandstill,
            "Transfer requires measured open/unlocked and standstill");
        }
      }
      println(label + " " + CanonicalJson.write({
        stage: Present.of(player).scenarioStage,
        completed: Present.of(player).completed,
        failure: Present.of(player).failure,
        guard: Present.of(guard).status().message,
        ticks: ticks,
        windows: Present.of(player).stock.stream.passes,
        seconds: Present.of(player).elapsed,
        syncArcsec: Present.of(player).syncError * 648000 / Math.PI,
        tangentialForce: Present.of(player).stock.forces.maxTangential,
        linearAxesMm: [for (axis in 0...3)
          (robot.robot.snapshot().positions.get((@: privateAccess Present.of(player).indices)[axis])
          + (@: privateAccess Present.of(player).offsets)[axis]) * 1000],
        spindlePosition: robot.robot.snapshot().positions.get(hobJoint),
        spindleVelocity: robot.robot.snapshot().velocities.get(hobJoint)
      }));
      _ = std.io.Stdio.stdout().flush();
      check(Present.of(player).failure == null && !Present.of(guard).status().fault, label + " must not fault");
      check(Present.of(player).completed, label + " completes within 125 simulated seconds");
      check(Present.of(player).stock.forces.maxTangential > 0, label + " removes real stock");
      final tableJoint = robot.model.joints[(@:privateAccess Present.of(player).indices)[5]].id;
      final tableEncoders = [for (encoder in robot.model.encoders) if (encoder.joint == tableJoint) encoder];
      check(tableEncoders.length > 0 && Math.isFinite(Present.of(player).syncError)
        && Present.of(player).syncError <= 2 * tableEncoders[0].resolution(),
        label + " stays within two table encoder quanta");
    }
    complete("Cutting from initially open doors");
    check(stages.exists("securing") && stages.exists("cutting"),
      "Automatic cut closes the initial open door before cutting");
    if (!cuttingOnly) {
      hobber.ui.HobbingScenarioControl.select(simulation, EditorMachineDocument.of(project), project, "idle");
      for (_ in 0...3000) simulation.step();
      check(!player.cutStarted && player.stock.stream.passes == 0, "Idle never executes the cutting program");
      check(!guard.status().canStart, "Idle disables manual cutting");
      hobber.ui.HobbingScenarioControl.select(simulation, EditorMachineDocument.of(project), project, "loading");
      stages.clear();
      complete("Load, cut and unload");
      for (stage in ["parking", "loading", "cutting", "unloading"]) {
        check(stages.exists(stage),
          "Full cycle includes " + stage);
      }
      check(player.headRetracted && player.cutCompleted && guard.status().open,
        "Full cycle retracts and opens before unloading");
      check(player.sleeveMeshUploads == 1, "Both scenarios share one cached sleeve mesh");
      hobber.ui.HobbingScenarioControl.select(simulation, EditorMachineDocument.of(project), project, "cutting");
      guard.setBoundaryClear(false);
      for (_ in 0...2000) simulation.step();
      check(guard.status().fault && !player.cutStarted, "Scenario cannot bypass a guard boundary fault");
    }
  }

  /** Inventory the actual editor hierarchy and view choices without invoking PNG/layout capture. */
  static function writeTree(project:ProjectDocumentSession, directory:String):Void {
    final tree = app.scene.EditorSceneTree(project.scene, project.projectAssemblyDefinition);
    final rows:Array<{key:String, parent:String, label:String, group:Bool}> = [];
    final groups:Array<{key:String, label:String, path:String, count:Int, shown:Int}> = [];
    function visit(key:String, parent:String):Void {
      rows.push({key: key, parent: parent, label: tree.visibilityLabel(key), group: tree.isGroup(key)});
      final group = tree.groupInfo(key);
      if (group != null) {
        groups.push({
          key: key,
          label: group.label,
          path: group.path,
          count: group.count,
          shown: group.shown
        });
      }
      for (i in 0...tree.childCount(key)) visit(tree.childKeyAt(key, i), key);
    }
    visit("scene", "");
    final presentation = project.presentation;
    final views = presentation == null ? [] : [for (view in presentation.views) {id: view.id, label: view.label}];
    std.fs.Files.createDirectory(directory).unwrap();
    std.fs.Files.writeText(directory + "/hobber-ui-tree.json",
      std.json.Json.print(CanonicalJson.toJsonValue({
        tree: rows,
        groups: groups,
        views: views
      }), "  ")).unwrap();
    println('HOBBER_UI_TREE ${rows.length} rows, ${groups.length} groups, ${views.length} views: $directory/hobber-ui-tree.json');
  }
}
