package tests;

import app.BenchMillSceneFixture;
import app.Present;
import app.core.testing.UiQuery;
import app.project.ProjectDocumentSession;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.MissionController;
import materia.machine.sim.ui.MissionPanel;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.ui.ProcessJobCapabilities.CncJobCapability;
import materia.machine.ui.ProcessJobDecoder;
import materia.project.scene.RepositoryFiles;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.toolpath.motion.CncSessionProvider;

/** Execute the shared setup on both actual machine configurations, not a substitute axis fixture. */
class MillMissionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function find(node:haxeon.ui.core.RenderNode, label:String):Bool {
    if (node.semantics != null && node.semantics.label == label) return true;
    for (child in node.children) {
      if (find(child, label)) return true;
    }
    return false;
  }
  static function programView(panel:materia.machine.ui.CncPanel, simulation:ApplicationSimulation,
      tokens:haxeon.ui.theme.ThemeTokens, printer:Null<String>, session:ProjectDocumentSession):haxeon.ui.core.View {
    panel.update(simulation, EditorMachineDocument.of(session));
    return panel.build(simulation, tokens, printer);
  }
  static function checkSpeedSlider(simulation:ApplicationSimulation,
      session:ProjectDocumentSession,
      fonts:haxeon.ui.FontCollection,
      id:String):Void {
    final editor = app.EditorApp(fonts,
      RepositoryFiles.resolve("build/mill-speed-ui-" + std.random.Random.fromEntropy().int(100000000) + ".json"),
      null, {demo: true});
    final panel = materia.machine.ui.CncPanel();
    final frame = haxeon.ui.LayoutFrame(800, 600);
    final player = CncSessionProvider.player(simulation);
    if (player == null) throw "Missing CNC player";
    function select(scale:Float):Void {
      final tree = editor.ui.submit(programView(panel, simulation, editor.appearance.theme.tokens, null, session),
        frame);
      final slider = UiQuery.find(tree, "Speed override", AccessibilityRole.Slider);
      if (slider == null) throw "Missing speed slider";
      final resolved = slider.resolved;
      if (resolved == null) throw "Speed slider has no layout";
      final bounds = resolved.clippedViewportBounds();
      check(bounds.width > 20 && bounds.height > 0, "speed slider is visible");
      final x = bounds.x + 10 + (scale - 0.05) / 0.95 * (bounds.width - 20);
      final y = bounds.y + bounds.height / 2;
      editor.ui.pointerDown(x, y, 0);
      editor.ui.pointerUp(x, y, 0);
      final refreshed = editor.ui.submit(programView(panel, simulation, editor.appearance.theme.tokens, null, session),
        frame);
      check(Math.abs(Present.of(player).speedOverride - scale) < 1e-9,
        id + " slider reaches " + scale + ", observed " + Present.of(player).speedOverride);
      final updated = UiQuery.find(refreshed, "Speed override", AccessibilityRole.Slider);
      check(updated != null && updated.semantics != null && Math.abs(updated.semantics.numericValue - scale) < 1e-9,
        "slider thumb agrees with player");
    }
    defer editor.dispose();
    final diagnostic = "Motion program op 4: path.timing.stream.step failed with MotionKit error -6";
    @:privateAccess player.fail(diagnostic);
    final failed = editor.ui.submit(programView(panel, simulation, editor.appearance.theme.tokens, null, session),
      frame);
    check(find(failed, "Could not plan the next move") && !find(failed, diagnostic),
      "failure is explained with diagnostics initially hidden");
    final detailButton = UiQuery.find(failed, "Technical details", AccessibilityRole.Button);
    if (detailButton == null || detailButton.resolved == null) throw "Missing error details action";
    final detailBounds = Present.of(detailButton.resolved).clippedViewportBounds();
    editor.ui.pointerDown(detailBounds.x + detailBounds.width / 2, detailBounds.y + detailBounds.height / 2, 0);
    editor.ui.pointerUp(detailBounds.x + detailBounds.width / 2, detailBounds.y + detailBounds.height / 2, 0);
    final expanded = editor.ui.submit(programView(panel, simulation, editor.appearance.theme.tokens, null, session),
      frame);
    check(find(expanded, diagnostic), "technical details disclose the exact diagnostic");
    check(simulation.reset(), "failed program can be reset");
    final recovered = editor.ui.submit(programView(panel, simulation, editor.appearance.theme.tokens, null, session),
      frame);
    check(!find(recovered, diagnostic) && !find(recovered, "Could not plan the next move"),
      "reset clears the error presentation");
    for (scale in [0.05, 0.5, 1.0]) select(scale);
    final timings:Array<Int> = [];
    for (scale in [0.5, 1.0, 2.0]) {
      check(simulation.reset(), "speed benchmark resets the real machine");
      select(1.0);
      for (_ in 0...600) simulation.step();
      if (scale <= 1) {
        select(scale);
      }
      else {
        player.setSpeedOverride(scale);
        check(player.speedOverride == 1, id + " caps API requests above 100 percent");
      }
      var steps = 600;
      final deadline = std.time.Clock.unixTime() + 180;
      while (player.passes == 0 && player.failure == null && steps < 100000 && std.time.Clock.unixTime() < deadline) {
        simulation.step();
        steps++;
      }
      check(player.failure == null && player.passes == 1,
        id + " completes at speed " + scale + ": " + player.failure);
      timings.push(steps);
      println(id + " speed " + Math.round(scale * 100) + "% completed in " + steps + " simulation steps");
      _ = std.io.Stdio.stdout().flush();
    }
    check(timings[0] > timings[1] * 1.2, id + " 50% slider slows actual execution: " + timings);
    check(Math.abs(timings[2] - timings[1]) <= timings[1] * 0.05,
      id + " capped 200% request matches 100% execution: " + timings);
    println(id + " requested feed 50/100/200% (200% capped at 100%): " + timings + " simulation steps");
    _ = std.io.Stdio.stdout().flush();
  }
  public static function main():Int {
    try {
      run();
      println("Mill missions: both configurations completed their CNC mission");
      return 0;
    } catch (error:Exception) {
      println("Mill missions failed: " + error);
      return 1;
    }
  }
  static function run():Void {
    if (!OptionalAssets.requireVallder("MillMissionTests")) return;
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(RepositoryFiles.resolve("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf"));
    ProcessJobDecoder.register();
    for (id in ["small", "compact-vmc"]) {
      final scene = id == "small" ? BenchMillSceneFixture.loadSmall() : BenchMillSceneFixture.loadCompactVmc();
      println(id + " source loaded");
      _ = std.io.Stdio.stdout().flush();
      final cncJob = ProcessJobDecoder.cncJob(scene);
      check(cncJob != null && cncJob.mission != null, "machining mission survives artifact loading");
      final session = ProjectDocumentSession(false);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      // This test exercises CNC motion and stock removal, not physical contact qualification.
      // Keep actual machine joints/masses/geometry; the CNC kernel checks cutter/holder contacts.
      for (object in scene.objects) object.collisionEnabled = false;
      simulation.setBackend(std.process.Environment.variable("MILL_MISSION_BACKEND")
        == "mujoco" ? ApplicationSimulation.MUJOCO : ApplicationSimulation.DETERMINISTIC);
      session.openGeneratedProject(scene, null);
      final controller = MissionController(EditorMachineDocument.of(session), simulation, () -> {}, _ -> {},
        CncJobCapability.of);
      final ready = controller.snapshot();
      final mission = ready.machining;
      if (mission == null) throw "Missing machining mission";
      check(ready.hasWork && ready.machiningPreview
        && ready.mission == null && mission.id == "bearing-block" && ready.machiningStatus == "Ready · Play to start",
        id + " CNC mission ready without a robot mission");
      final uiEditor = app.EditorApp(fonts,
        RepositoryFiles.resolve("build/mill-mission-ui-" + std.random.Random.fromEntropy().int(100000000) + ".json"),
        null, {demo: true});
      final panel = uiEditor.ui.submit(MissionPanel().build(controller, uiEditor.appearance.theme.tokens),
        haxeon.ui.LayoutFrame(800, 600));
      check(find(panel, "Machine bearing block") && !find(panel, "This project has no mission."),
        id + " Mission panel displays the CNC mission");
      final cncPanel = materia.machine.ui.CncPanel();
      final preview = uiEditor.ui.submit(programView(cncPanel, simulation, uiEditor.appearance.theme.tokens, null,
        session),
        haxeon.ui.LayoutFrame(800, 600));
      final job = CncJobCapability.of(EditorMachineDocument.of(session));
      if (job == null) throw "Missing CNC source";
      final originalSource = job.source;
      check(find(preview, "Ready · Play to start") && find(preview, "    1  " + originalSource.split("\n")[0]),
        id + " program is readable before Play");
      check(!find(preview, "Hold"), id + " preview has no live execution controls");
      final replacement = originalSource.split("\n");
      replacement[0] = "; Changed preview";
      job.source = replacement.join("\n");
      final changed = uiEditor.ui.submit(programView(cncPanel, simulation, uiEditor.appearance.theme.tokens, null,
        session),
        haxeon.ui.LayoutFrame(800, 600));
      check(find(changed, "    1  ; Changed preview"),
        id + " same-length program replacements refresh the displayed source");
      job.source = originalSource;
      final empty = uiEditor.ui.submit(programView(cncPanel, simulation, uiEditor.appearance.theme.tokens, null,
        uiEditor.session),
        haxeon.ui.LayoutFrame(800, 600));
      check(find(empty, "This project has no machining or print program.") && !find(empty, "Ready · Play to start"),
        id + " empty document clears prior source");
      uiEditor.dispose();
      check(simulation.rebuild(SensorConfiguration.of(session),
        session.scene, Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        id + " simulation builds: " + simulation.error);
      println(id + " simulation ready");
      _ = std.io.Stdio.stdout().flush();
      final player = CncSessionProvider.player(simulation);
      if (player == null) throw "Missing CNC player";
      final conditions = job.setupJoints;
      check(conditions != null && conditions.length == 1, id + " retains vise setup condition");
      final expected = Present.of(conditions)[0].position;
      Present.of(conditions)[0].position = expected + 0.01;
      simulation.step();
      check(player.failure != null && player.failure.contains("Workholding setup changed"),
        id + " rejects an unclamped setup");
      Present.of(conditions)[0].position = expected;
      check(simulation.reset(), id + " recovers after restoring workholding");
      for (_ in 0...20) simulation.step();
      Present.of(conditions)[0].position = expected + 0.01;
      simulation.step();
      check(player.failure != null && player.failure.contains("Workholding setup changed"),
        id + " detects setup changes during execution");
      Present.of(conditions)[0].position = expected;
      check(simulation.reset(), id + " resets after setup change during execution");
      for (_ in 0...20) simulation.step();
      player.hold();
      var heldSteps = 0;
      while (!player.held() && player.failure == null && heldSteps < 2000) {
        simulation.step();
        heldSteps++;
      }
      simulation.start();
      check(player.held() && controller.snapshot().machiningStatus == "Held",
        id + " mission follows actual feed hold: "
        + player.failure + " / held=" + player.held() + " / " + controller.snapshot().machiningStatus);
      simulation.stop();
      player.resume();
      check(controller.snapshot().machiningStatus == "Paused", id + " mission follows transport pause");
      println(id + " hold and pause checks passed; executing the cut");
      _ = std.io.Stdio.stdout().flush();
      final deadline = std.time.Clock.unixTime() + 180;
      var steps = 0;
      while (player.passes == 0 && player.failure == null && std.time.Clock.unixTime() < deadline && steps < 100000) {
        simulation.step();
        steps++;
      }
      check(player.failure == null, id + " CNC failure: " + player.failure);
      check(player.passes == 1, id + " mission completes within bounded simulation: " + steps + " steps");
      final cut = player.stock;
      check(cut != null && cut.removed > 0, id + " mission actually cuts stock");
      check(controller.snapshot().machiningStatus == "Completed", id + " mission reports actual completion");
      for (_ in 0...10) simulation.step();
      check(player.passes == 1, id + " completed mission does not restart automatically");
      check(simulation.reset() && controller.snapshot().machiningStatus == "Ready · Play to start",
        id + " reset makes mission ready again");
      checkSpeedSlider(simulation, session, fonts, id);
      simulation.stop();
      simulation.dispose();
      session.dispose();
      println(id + " CNC mission completed in " + steps + " steps");
    }
    fonts.dispose();
  }
}
