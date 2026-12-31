package tests;

import app.EditorApp;
import app.Present;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.docking.DockNode;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.SensorConfiguration;
import materia.machine.ui.CncWorkbench;
import materia.machine.ui.ProcessJobCapabilities.CncJobCapability;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.toolpath.motion.CncSessionProvider;
import tests.HeadlessEditorProfile.Target;

/** Three small Cartesian slides run a finite program without CAD, stock or a project generator. */
@:access(app.EditorApp)
@:access(app.project.ProjectDocumentSession)
@:access(materia.machine.ui.CncPanel)
@:access(tests.HeadlessEditorProfile) class CncRetention {
  static function install(editor:EditorApp):Void {
    final model = AssemblyModel("m");
    final ids = ["base", "x", "y", "z"];
    final centers:Map<String, Array<Float>> = [];
    for (id in ids) {
      model.add(id);
      model.connector(id, "axis", AssemblyFrames.identity());
      centers.set(id, [0, 0, 0]);
    }
    model.ground("base");
    for (index in 0...3) {
      model.mateOnAxis(ids[index + 1], "prismatic", {occurrence: ids[index], connector: "axis"},
        {occurrence: ids[index + 1], connector: "axis"},
        AssemblyVector(index == 0 ? 1 : 0, index == 1 ? 1 : 0, index == 2 ? 1 : 0), 0,
        {
          lower: -0.1,
          upper: 0.1,
          velocity: 0.1,
          effort: 100,
          acceleration: 1,
          jerk: {maximum: 100, source: "retention fixture assumption"}
        });
    }
    final data:Array<materia.project.scene.SceneObjectData> = [for (id in ids) materia.project.scene.SceneObjectData {
      id = "project:" + id, label = id, type = "rectangle", x = 0.0, y = 0.0, z = 0.0,
      width = 0.01, height = 0.01, depth = 0.01, collisionEnabled = false, dynamicBody = false,
      mass = 0.001, red = 0.5, green = 0.5, blue = 0.5, visible = true
    }];
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 1,
      parts: [for (id in ids) {
        id: id, materialId: "steel", volume: 0.000001, centerOfMass: [0, 0, 0],
        inertia: [0.0000000000167, 0, 0, 0, 0.0000000000167, 0, 0, 0, 0.0000000000167], density: 1000,
        collisionHull: [
          -0.005,
          -0.005,
          -0.005,
          -0.005,
          -0.005,
          0.005,
          -0.005,
          0.005,
          -0.005,
          -0.005,
          0.005,
          0.005,
          0.005,
          -0.005,
          -0.005,
          0.005,
          -0.005,
          0.005,
          0.005,
          0.005,
          -0.005,
          0.005,
          0.005,
          0.005
        ]
      }]
    };
    editor.session.openGeneratedScene(data, {
      assemblyDefinition: model.definition("cnc-retention"),
      localCentersByDefinition: centers,
      metresPerUnit: 1,
      physical: physical
    });
    _ = SessionContributors(editor.session).attachCapability(CncJobCapability.KIND, CncJobCapability({
      source: "G21 G90\n" + [for (index in 0...32) 'G53 G0 X${index % 2}\nG4 P0.01'].join("\n") + "\nM2",
      axes: ["x", "y", "z"], spindle: "z", channelScope: "fixture", workOffset: [0, 0, 0],
      tools: [], loop: false, stocks: [], stockSources: [], kinematicPreview: true
    }));
    editor.documentChanged();
  }

  public static function run(fonts:haxeon.ui.FontCollection, output:String, cycles:Int, frames:Array<String>):Void {
    final editor = EditorApp(fonts, output + "/cnc-workspace.json", null, {demo: true});
    HeadlessEditorProfile.registerCensusEditor(editor);
    final frame = LayoutFrame(900, 620);
    function step(action:String, cycle:Int):Void {
      editor.invalidateView();
      try HeadlessEditorProfile.submit(editor, frame, frames, action, cycle)
      catch (error:Exception) throw "CNC retention " + action + "/" + cycle + ": " + '$error';
    }
    function text(value:String):Null<RenderNode> {
      var found:Null<RenderNode> = null;
      final root = editor.ui.root;
      if (root != null) {
        root.walk(node -> {
          if (node.text == value) found = node;
        });
      }
      return found;
    }
    function select(index:Int):Void {
      var found:Null<RenderNode> = null;
      final root = editor.ui.root;
      if (root != null) {
        root.walk(node -> {
          if (node.semantics != null && node.semantics.role == AccessibilityRole.CollectionItem
            && node.semantics.positionInSet == index + 1) {
            found = node;
          }
        });
      }
      final row = found;
      final resolved = row?.resolved;
      if (row == null || resolved == null) throw "Missing visible CNC row " + index;
      final bounds = resolved.clippedViewportBounds();
      editor.ui.pointerDown(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
      editor.ui.pointerUp(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
    }
    try {
      editor.workspace.setRoot(DockNode.Panel("cnc"));
      step("cnc-empty", 0);
      HeadlessEditorProfile.drainCensusWorkspaces();
      if (text("This project has no machining or print program.") == null) throw "Missing empty CNC message";
      for (cycle in 0...cycles) {
        install(editor);
        editor.workspace.setRoot(DockNode.Panel("cnc"));
        step("cnc-preview", cycle);
        final before = text("CNC PROGRAM");
        HeadlessEditorProfile.beginActionCensus("cnc-unchanged");
        step("cnc-unchanged", cycle);
        if (before == null || (editor.ui.verifyRetentionEvery == 0 && text("CNC PROGRAM") != before))
          throw "Unchanged CNC preview rebuilt";
        HeadlessEditorProfile.beginActionCensus("cnc-select");
        select(2);
        step("cnc-select", cycle);
        if (CncWorkbench.panelFor(editor).selectedLine != 3) throw "CNC preview selection did not change";
        final job = CncJobCapability.of(EditorMachineDocument.of(editor.session));
        if (job == null) throw "Missing CNC fixture job";
        HeadlessEditorProfile.beginActionCensus("cnc-source");
        job.source = "; replacement\n" + job.source;
        step("cnc-source", cycle);
        if (CncWorkbench.panelFor(editor).selectedLine != 0 || text("    1  ; replacement") == null)
          throw "CNC source replacement kept old rows or selection";
        if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
          editor.scene,
          Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
          throw "CNC simulation failed: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error;
        }
        step("cnc-prepared", cycle);
        final player = CncSessionProvider.toolpath(materia.machine.sim.ui.ApplicationSimulation.of(editor));
        if (player == null) throw "Missing CNC fixture player";
        if (text("Ready · Play to start") != null) throw "Live CNC kept preview controls";
        var ticks = 0;
        while (player.currentLine < 22 && !player.finished() && player.failure == null && ticks++ < 1500) {
          final priorLine = player.currentLine;
          HeadlessEditorProfile.beginCncProgressCensus();
          materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
          HeadlessEditorProfile.qualifyCncProgressCensus(player.currentLine != priorLine);
          step(player.currentLine != priorLine ? "cnc-progress" : "cnc-progress-idle", cycle);
        }
        if (player.failure != null || player.currentLine < 22) throw "CNC fixture did not advance: " + player.failure;
        if (CncWorkbench.panelFor(editor).scroll.offsetY <= 0) throw "CNC did not follow its executing line";
        HeadlessEditorProfile.beginActionCensus("cnc-hold");
        HeadlessEditorProfile.click(editor, Target.button(["Hold"]));
        step("cnc-hold", cycle);
        var stopping = 0;
        while (!player.held() && player.failure == null && stopping++ < 200) {
          materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
          step("cnc-stopping", cycle);
        }
        if (!player.held() || player.failure != null) throw "CNC feed hold did not settle: " + player.failure;
        HeadlessEditorProfile.beginActionCensus("cnc-resume");
        HeadlessEditorProfile.click(editor, Target.button(["Resume"]));
        step("cnc-resume", cycle);
        // The planner restarts the held path from a plan it certifies as the simulation runs; until then the machine stays held.
        var resuming = 0;
        while (player.held() && player.failure == null && resuming++ < 200) {
          materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
          step("cnc-resuming", cycle);
        }
        if (player.held() || player.failure != null) throw "CNC did not resume: " + player.failure;
        final root = editor.ui.root;
        final speed = root == null ? null : Target.labelled("Speed override", AccessibilityRole.Slider).find(root);
        if (speed == null || !editor.ui.accessibilityAction(speed.id.value,
          haxeon.ui.semantics.AccessibilityRequest.AccessibilityRequestAction.SetValue, "0.5", 0, 0, 0)) {
          throw "CNC speed override rejected SetValue";
        }
        step("cnc-speed", cycle);
        if (player.speedOverride != 0.5) throw "CNC speed override is stale";
        editor.workspace.setRoot(DockNode.Panel("hierarchy"));
        step("cnc-hidden", cycle);
        for (_ in 0...10) materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
        editor.workspace.setRoot(DockNode.Panel("cnc"));
        step("cnc-returned", cycle);
        if (text("CNC PROGRAM") == null) throw "CNC failed to remount";
        while (!player.finished() && player.failure == null && ticks++ < 3000) {
          final priorLine = player.currentLine;
          materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
          step(player.currentLine != priorLine ? "cnc-progress" : "cnc-progress-idle", cycle);
        }
        if (!player.finished() || player.failure != null || !HeadlessEditorProfile.showsText(editor, "Completed"))
          throw "CNC completion is stale: " + player.failure;
        materia.machine.sim.ui.ApplicationSimulation.of(editor).reset();
        step("cnc-reset", cycle);
        materia.machine.sim.ui.ApplicationSimulation.of(editor).clear();
        _ = SessionContributors(editor.session).detachCapabilitiesOfKind(CncJobCapability.KIND);
        step("cnc-cleared", cycle);
        if (text("This project has no machining or print program.") == null) throw "Cleared CNC kept old source";
      }
    } catch (error:Exception) {
      HeadlessEditorProfile.unregisterCensusEditor(editor);
      editor.dispose();
      throw error;
    }
    HeadlessEditorProfile.unregisterCensusEditor(editor);
    editor.dispose();
  }
}
