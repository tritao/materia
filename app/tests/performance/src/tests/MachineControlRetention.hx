package tests;

import app.EditorApp;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.MachineControlModel;
import tests.HeadlessEditorProfile.Target;

/** Small kinematic fixture: no source generator, CAD build or simulation worker. */
@:access(app.EditorApp)
@:access(tests.HeadlessEditorProfile) class MachineControlRetention {
  static function install(editor:EditorApp):Void {
    final model = AssemblyModel("mm");
    final centers:Map<String, Array<Float>> = [];
    final ids = ["base", "slide", "rotor"];
    for (id in ids) {
      model.add(id);
      model.connector(id, "axis", AssemblyFrames.identity());
      centers.set(id, [0, 0, 0]);
    }
    model.mateOnAxis("x", "prismatic", {occurrence: "base", connector: "axis"},
      {occurrence: "slide", connector: "axis"}, AssemblyVector(1, 0, 0), 0,
      {lower: -100, upper: 100, velocity: null, effort: null});
    model.mateOnAxis("spindle/rotor-turn", "continuous", {occurrence: "base", connector: "axis"},
      {occurrence: "rotor", connector: "axis"}, AssemblyVector(0, 0, 1),
      0,
      {lower: null, upper: null, velocity: null, effort: null, detents: [0, Math.PI / 2, Math.PI]});
    final data:Array<materia.project.scene.SceneObjectData> = [for (id in ids) materia.project.scene.SceneObjectData {
      id = "project:" + id, label = id, type = "rectangle", x = 0.0, y = 0.0, z = 0.0, width = 0.01, height = 0.01,
      depth = 0.01, collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.5, green = 0.5, blue = 0.5,
      visible = true
    }];
    editor.session.openGeneratedScene(data, {
      assemblyDefinition: model.definition("retained-machine"),
      localCentersByDefinition: centers,
      metresPerUnit: 0.001
    });
    editor.documentChanged();
  }

  public static function run(fonts:haxeon.ui.FontCollection, output:String, cycles:Int, frames:Array<String>):Void {
    final editor = EditorApp(fonts, output + "/machine-workspace.json", null, {demo: true});
    final frame = LayoutFrame(900, 1100);
    function step(action:String, cycle:Int):Void {
      editor.invalidateView();
      try HeadlessEditorProfile.submit(editor, frame, frames, action, cycle)
      catch (error:Exception) throw "Machine retention " + action + "/" + cycle + ": " + '$error';
    }
    function target(control:Target):RenderNode {
      final root = editor.ui.root;
      final found = root == null ? null : control.find(root);
      if (found == null) throw "Missing machine target: " + control.name;
      return found;
    }
    function unit(id:String):String {
      for (axis in MachineControlModel.axes(EditorMachineDocument.of(editor.session))) {
        if (axis.id == id) return axis.unit;
      }
      throw "Missing machine axis " + id;
    }
    function positionField():RenderNode
      return target(Target.labelled("X target (" + unit("x") + ")", AccessibilityRole.TextField));
    function positionSlider():RenderNode
      return target(Target.labelled("x position (" + unit("x") + ")", AccessibilityRole.Slider));
    function savePose():RenderNode
      return target(Target.button(["Save current pose as initial"]));
    function angle():RenderNode {
      var found:Null<RenderNode> = null;
      final root = editor.ui.root;
      if (root != null) {
        root.walk(node -> {
          if (node.semantics != null && node.semantics.label == "Spindle rotation scrubber") found = node;
        });
      }
      if (found == null) throw "Missing machine scrubber";
      return found;
    }
    function position(id:String):Float {
      for (axis in MachineControlModel.axes(EditorMachineDocument.of(editor.session))) {
        if (axis.id == id) return axis.value;
      }
      throw "Missing machine axis " + id;
    }
    function near(actual:Float, expected:Float, message:String):Void {
      if (!Math.isFinite(actual) || Math.abs(actual - expected) > 0.01) {
        throw message + ": " + actual + " != "
          + expected;
      }
    }
    function fieldValue():Float {
      final value = positionField().accessibleValue();
      if (value == null) throw "Missing machine position field value";
      return Float.parse(value.trim()).unwrapOr(Math.NaN);
    }
    function enter(value:String, cycle:Int):Void {
      final field = positionField();
      if (!editor.ui.accessibilityAction(field.id.value,
        haxeon.ui.semantics.AccessibilityRequest.AccessibilityRequestAction.SetValue, value, 0, 0, 0)) {
        throw "Machine field rejected SetValue";
      }
      step("machine-draft", cycle);
      editor.ui.focusWidget(positionField().id);
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      editor.ui.key(UiEventKind.KeyUp, UiKey.Enter);
      step("machine-enter", cycle);
    }
    defer editor.dispose();
    install(editor);
    editor.workspace.setRoot(DockNode.Panel("machine-control"));
    step("machine-initial", 0);
    for (cycle in 0...cycles) {
      final before = savePose();
      step("machine-unchanged", cycle);
      if (editor.ui.verifyRetentionEvery == 0 && savePose() != before)
        throw "Unchanged machine controls rebuilt";
      enter("not-a-number", cycle);
      if (!HeadlessEditorProfile.showsText(editor, "Enter a numeric axis position"))
        throw "Machine entry error is missing";
      enter('${10 + cycle}', cycle);
      near(position("x"), 10 + cycle, "Machine numeric edit did not apply");
      near(fieldValue(), 10 + cycle, "Machine numeric field is stale");
      if (HeadlessEditorProfile.showsText(editor, "Enter a numeric axis position"))
        throw "Machine error did not clear";
      final history = editor.session.document.history.undoCount;
      final start = position("x");
      final external = editor.session.beginAssemblyJointEdit("x");
      external.update(25);
      step("machine-external-preview", cycle);
      near(fieldValue(), 25, "External joint preview did not reach retained controls");
      external.cancel();
      step("machine-external-cancel", cycle);
      near(fieldValue(), start, "External preview cancellation is stale");
      var slider = positionSlider();
      var bounds = slider.globalBounds();
      var x = bounds.x + 10;
      var y = bounds.y + bounds.height / 2;
      final width = bounds.width - 20;
      editor.ui.pointerDown(x + width * 0.65, y, 0);
      step("machine-slider-down", cycle);
      editor.ui.pointerMove(x + width * 0.75, y);
      step("machine-slider-move", cycle);
      if (editor.session.document.history.undoCount != history) throw "Machine slider preview added history";
      near(position("x"), 50, "Machine slider stopped following its retained listener");
      editor.ui.pointerUp(x + width * 0.75, y, 0);
      step("machine-slider-up", cycle);
      if (editor.session.document.history.undoCount != history + 1)
        throw "Machine slider did not commit exactly once";
      editor.session.document.undo();
      step("machine-undo", cycle);
      near(fieldValue(), start, "Machine undo field is stale");
      editor.session.document.redo();
      step("machine-redo", cycle);
      near(fieldValue(), 50, "Machine redo field is stale");
      HeadlessEditorProfile.click(editor, Target.labelled("Turn freely", AccessibilityRole.Checkbox));
      step("machine-free", cycle);
      final rotary = angle();
      final r = rotary.globalBounds();
      final initialAngle = position("spindle/rotor-turn");
      final rx = r.x + r.width / 3;
      final ry = r.y + r.height / 2;
      editor.ui.pointerDown(rx, ry, 0);
      step("machine-angle-down", cycle);
      editor.ui.pointerMove(rx + 20, ry);
      step("machine-angle-move", cycle);
      editor.ui.pointerUp(rx + 20, ry, 0);
      step("machine-angle-up", cycle);
      near(position("spindle/rotor-turn"), initialAngle + 20, "Retained angle gesture did not turn freely");
      editor.ui.focusWidget(angle().id);
      editor.ui.key(UiEventKind.KeyDown, UiKey.Right);
      editor.ui.key(UiEventKind.KeyUp, UiKey.Right);
      step("machine-angle-key", cycle);
      near(position("spindle/rotor-turn"), initialAngle + 21, "Retained angle keyboard edit is stale");
      HeadlessEditorProfile.click(editor, Target.labelled("Turn freely", AccessibilityRole.Checkbox));
      step("machine-detents", cycle);
      HeadlessEditorProfile.click(editor, Target.button(["Save current pose as initial"]));
      step("machine-save-pose", cycle);
      near(editor.session.initialJointCoordinate("x", 0), 50, "Initial pose did not update");
      // Locking a document cancels an active gesture before deciding whether the panel can be reused.
      slider = positionSlider();
      bounds = slider.globalBounds();
      x = bounds.x + bounds.width * 0.6;
      y = bounds.y + bounds.height / 2;
      editor.ui.pointerDown(x, y, 0);
      step("machine-gesture-before-lock", cycle);
      final busy = editor.documents.busy;
      editor.documents.busy = () -> true;
      step("machine-locked", cycle);
      if (materia.machine.sim.ui.MachineSimulationWorkbench.existingMachineControlPanel(editor)?.dragging() == true
        || positionSlider().enabled) {
        throw "Locked machine kept its gesture or enabled controls";
      }
      near(position("x"), 50, "Locking a machine did not cancel its preview");
      editor.documents.busy = busy;
      step("machine-unlocked", cycle);
      if (!positionSlider().enabled) throw "Unlocked machine did not enable its controls";
      install(editor);
      editor.workspace.setRoot(DockNode.Panel("machine-control"));
      step("machine-replaced", cycle);
      near(fieldValue(), 0, "Machine document replacement retained its old draft or pose");
    }
  }
}
