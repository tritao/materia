package tests;

import app.EditorApp;
import app.Present;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.docking.DockNode;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.machine.sim.ui.MachineArtifactState;
import materia.machine.sim.ui.MissionPanel;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import tests.HeadlessEditorProfile.Target;

/** A grounded box and a digital wire between two controllers exercise real mission execution without CAD or motion planning. */
@:access(app.EditorApp)
@:access(app.project.ProjectDocumentSession)
@:access(materia.machine.sim.ui.MissionPanel)
@:access(tests.HeadlessEditorProfile) class MissionRetention {
  static function work(?controller:String, fail:Bool = false):SceneArtifactMission {
    var steps:Array<materia.project.SceneArtifact.SceneArtifactMissionStep> =
      [for (index in 0...24) {kind: "signal", signal: {name: "pulse", value: index % 2 == 0}}];
    if (fail) steps = [{kind: "waitFor", waitFor: {name: "unwired", value: true, timeout: 0.002}}];
    return {controllerId: controller, steps: steps};
  }

  static function install(editor:EditorApp):Void {
    final model = materia.cad.modeling.AssemblyModel("m");
    model.add("base");
    model.ground("base");
    final centers:Map<String, Array<Float>> = ["base" => [0, 0, 0]];
    final data:Array<materia.project.scene.SceneObjectData> = [materia.project.scene.SceneObjectData {
      id = "project:base", label = "Mission fixture", type = "rectangle", x = 0.0, y = 0.0, z = 0.0,
      width = 0.01, height = 0.01, depth = 0.01, collisionEnabled = false, dynamicBody = false,
      mass = 0.001, red = 0.5, green = 0.5, blue = 0.5, visible = true
    }];
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 1,
      parts: [{
        id: "base", materialId: "steel", volume: 0.000001, centerOfMass: [0, 0, 0],
        inertia: [0.0000000000167, 0, 0, 0, 0.0000000000167, 0, 0, 0, 0.0000000000167], density: 1000
      }]
    };
    editor.session.openGeneratedScene(data, {
      assemblyDefinition: model.definition("mission-retention"),
      localCentersByDefinition: centers,
      metresPerUnit: 1,
      physical: physical
    });
    final artifacts = MachineArtifactState.of(editor.session);
    artifacts.missions = [work("alpha")];
    artifacts.controllers = [
      {
        id: "alpha",
        kind: "robot",
        joints: [],
        sensors: [],
        channels: ["pulse"],
        analogChannels: []
      },
      {
        id: "receiver",
        kind: "robot",
        joints: [],
        sensors: [],
        channels: ["pulse"],
        analogChannels: []
      }
    ];
    editor.session.signals = [{
      name: "pulse",
      from: {controller: "alpha", port: "pulse"},
      to: {controller: "receiver", port: "feedback"},
      analog: false
    }];
    editor.documentChanged();
  }

  public static function run(fonts:haxeon.ui.FontCollection, output:String, cycles:Int, frames:Array<String>):Void {
    final editor = EditorApp(fonts, output + "/mission-workspace.json", null, {demo: true});
    final frame = LayoutFrame(900, 620);
    function step(action:String, cycle:Int):Void {
      editor.invalidateView();
      try HeadlessEditorProfile.submit(editor, frame, frames, action, cycle)
      catch (error:Exception) throw "Mission retention " + action + "/" + cycle + ": " + '$error';
    }
    function text(value:String):Null<RenderNode> {
      final root = editor.ui.root;
      var found:Null<RenderNode> = null;
      if (root != null) {
        root.walk(node -> {
          if (node.text == value) found = node;
        });
      }
      return found;
    }
    function select(index:Int):Void {
      final root = editor.ui.root;
      var found:Null<RenderNode> = null;
      if (root != null) {
        root.walk(node -> {
          final semantics = node.semantics;
          if (semantics != null && semantics.role == AccessibilityRole.CollectionItem
            && semantics.positionInSet == index + 1) {
            found = node;
          }
        });
      }
      final row = found;
      if (row == null) throw "Mission row is not visible: " + index;
      final bounds = row.globalBounds();
      final x = bounds.x + bounds.width / 2;
      final y = bounds.y + bounds.height / 2;
      var hit = false;
      for (node in editor.ui.events.hitTestPath(x, y)) {
        if (node == row) hit = true;
      }
      if (!hit) throw "Mission row hit-test is wrong";
      editor.ui.pointerDown(x, y, 0);
      editor.ui.pointerUp(x, y, 0);
    }
    defer editor.dispose();
    // A new caller-provided card updates optional actions even when execution state has not changed.
    var called = 0;
    final tokens = editor.appearance.theme.tokens;
    function card(?action:() -> Void):Void editor.ui
      .submit(materia.machine.sim.ui.MissionStatusView
      .build(Present.of(editor.missionController as? materia.machine.sim.ui.MissionController), tokens, action), frame);
    card();
    card(() -> called = 1);
    HeadlessEditorProfile.click(editor, Target.button(["Show mission", "Show steps"]));
    if (called != 1) throw "Mission card did not add its caller action";
    card(() -> called = 2);
    HeadlessEditorProfile.click(editor, Target.button(["Show mission", "Show steps"]));
    if (called != 2) throw "Mission card retained an old caller callback";
    card();
    final cardRoot = editor.ui.root;
    if (cardRoot != null && Target.button(["Show mission", "Show steps"]).find(cardRoot) != null)
      throw "Mission card did not remove its caller action";
    editor.workspace.setRoot(DockNode.Panel("mission"));
    step("mission-empty", 0);
    if (text("This project has no mission.") == null) throw "Missing empty mission message";
    for (cycle in 0...cycles) {
      MachineArtifactState.of(editor.session).missions = [work("alpha"), work("beta")];
      step("mission-authored", cycle);
      final before = text("MISSION");
      step("mission-unchanged", cycle);
      if (before == null || (editor.ui.verifyRetentionEvery == 0 && text("MISSION") != before))
        throw "Unchanged mission panel rebuilt";
      HeadlessEditorProfile.click(editor, Target.button(["beta"]));
      step("mission-program", cycle);
      if (Present.of(editor.missionController as? materia.machine.sim.ui.MissionController).snapshot().selectedProgram
        != "beta") {
        throw "Mission program selection did not change";
      }
      select(1);
      step("mission-select", cycle);
      if (!HeadlessEditorProfile.showsText(editor, "Selected step 2")) throw "Mission selected detail is stale";
      install(editor);
      editor.workspace.setRoot(DockNode.Panel("mission"));
      step("mission-replaced", cycle);
      if (HeadlessEditorProfile.showsText(editor, "Selected step")) throw "Replacement mission kept old selection";
      if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene,
        Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw "Mission fixture simulation failed: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error;
      }
      step("mission-prepared", cycle);
      final player =
        materia.process.session.MissionSessionProvider.player(materia.machine.sim.ui.ApplicationSimulation.of(editor),
        "alpha");
      if (player == null) throw "Mission fixture player was not created";
      var ticks = 0;
      while (player.stepIndex < 14 && !player.finished && player.failure == null && ticks++ < 200) {
        materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
        step("mission-progress", cycle);
      }
      if (player.failure != null || player.stepIndex < 14) {
        throw "Mission fixture failed to advance: "
          + player.failure;
      }
      if (MissionPanel.of(editor).scroll.offsetY <= 0) throw "Mission did not follow the current step";
      final root = editor.ui.root;
      var row:Null<RenderNode> = null;
      if (root != null) {
        root.walk(node -> {
          final resolved = node.resolved;
          if (row == null && node.semantics != null && node.semantics.role == AccessibilityRole.CollectionItem
            && resolved != null) {
            final clipped = resolved.clippedViewportBounds();
            if (clipped.width > 0 && clipped.height > 4) row = node;
          }
        });
      }
      final scrollRow = row;
      if (scrollRow == null) throw "Mission has no visible scroll row";
      final resolved = scrollRow.resolved;
      if (resolved == null) throw "Mission scroll row has no geometry";
      final bounds = resolved.clippedViewportBounds();
      editor.ui.scroll(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0, -60);
      step("mission-manual-scroll", cycle);
      if (text("Follow current step") == null) throw "Mission manual scroll did not pause following";
      HeadlessEditorProfile.click(editor, Target.button(["Follow current step"]));
      step("mission-follow", cycle);
      if (text("Follow current step") != null
        || !MissionPanel.of(editor).following) {
        throw "Mission did not resume following";
      }
      while (!player.finished && player.failure == null && ticks++ < 300) {
        materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
        step("mission-progress", cycle);
      }
      if (!player.finished || player.failure != null || !HeadlessEditorProfile.showsText(editor, "Mission complete"))
        throw "Mission completion is stale: " + player.failure;
      materia.machine.sim.ui.ApplicationSimulation.of(editor).reset();
      step("mission-reset", cycle);
      if (HeadlessEditorProfile.showsText(editor, "Mission complete")) throw "Reset mission kept completion status";
      materia.machine.sim.ui.ApplicationSimulation.of(editor).clear();
      MachineArtifactState.of(editor.session).missions = [work("alpha", true)];
      if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene,
        Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw "Mission failure fixture did not prepare: "
          + materia.machine.sim.ui.ApplicationSimulation.of(editor).error;
      }
      final failing =
        materia.process.session.MissionSessionProvider.player(materia.machine.sim.ui.ApplicationSimulation.of(editor),
        "alpha");
      if (failing == null) throw "Mission failure fixture has no player";
      ticks = 0;
      while (failing.failure == null && ticks++ < 20) {
        materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
        step("mission-timeout", cycle);
      }
      if (failing.failure == null || !HeadlessEditorProfile.showsText(editor, "Mission failed"))
        throw "Mission timeout failure is stale";
      materia.machine.sim.ui.ApplicationSimulation.of(editor).reset();
      step("mission-failure-reset", cycle);
      if (HeadlessEditorProfile.showsText(editor, "Mission failed")) throw "Reset mission kept its failure status";
      materia.machine.sim.ui.ApplicationSimulation.of(editor).clear();
      MachineArtifactState.of(editor.session).missions = null;
      step("mission-cleared", cycle);
      if (text("This project has no mission.") == null) throw "Cleared mission kept old content";
    }
  }
}
