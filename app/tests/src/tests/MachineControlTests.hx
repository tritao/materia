package tests;

import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.MachineControlPanel.MachineControlHosts;
import materia.machine.sim.ui.SensorConfiguration;
import app.core.testing.UiQuery;
import app.Present;
import app.project.ProjectDocumentSession;
import app.core.ui.AngleControl;
import materia.cad.modeling.AssemblyModel;
import haxeon.ui.widgets.controls.AngleDial;
import haxeon.ui.widgets.controls.AngleDial.AngleDialOptions;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.controls.SliderGestures.SliderGestureHandlers;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.SceneObjectData;
import materia.machine.sim.ui.MachineControlModel;
import materia.machine.sim.ui.MachineControlPanel;

@:access(app.EditorApp) @:access(app.project.ProjectDocumentSession) @:access(app.scene.EditorScene) class MachineControlTests {
  static function panelView(panel:MachineControlPanel,
      editor:app.EditorApp):haxeon.ui.core.View {
    panel.update((MachineControlHosts.of(editor) ?? throw "No machine host"));
    return panel.build((MachineControlHosts.of(editor) ?? throw "No machine host"), editor.ui.buildContext);
  }
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function near(a:Null<Float>, b:Float, message:String):Void {
    if (a == null) throw message + ": missing value";
    check(Math.abs(a - b) < 1e-7, message + ': $a != $b');
  }
  static function refused(fn:() -> Void, message:String):Void {
    var rejected = false;
    try fn() catch (_:Exception) rejected = true;
    check(rejected, message);
  }
  static function topology(session:ProjectDocumentSession):materia.cad.modeling.CompiledAssembly {
    final state = materia.sim.blueprint.ui.AssemblySessionRuntime.of(session).runtime;
    if (state == null) throw "Missing assembly runtime";
    return state.model;
  }
  static function slidePosition(session:ProjectDocumentSession):Float {
    final object = session.scene.object("project:slide");
    if (object == null) throw "Missing slide";
    return object.x;
  }
  static function fixture(unit:String, ?existing:ProjectDocumentSession):ProjectDocumentSession {
    final model = AssemblyModel(unit);
    for (id in ["base", "slide", "screw", "head", "rotor"]) {
      model.add(id);
      model.connector(id, "axis", AssemblyFrames.identity());
    }
    model.mateOnAxis("x",
      "prismatic",
      {occurrence: "base", connector: "axis"},
      {occurrence: "slide", connector: "axis"},
      AssemblyVector(1, 0, 0),
      0,
      {lower: unit == "mm" ? -100 : -0.1, upper: unit == "mm" ? 100 : 0.1, velocity: null, effort: null});
    model.mateOnAxis("screw-turn", "continuous", {occurrence: "base", connector: "axis"},
      {occurrence: "screw", connector: "axis"}, AssemblyVector(0, 0, 1));
    model.mateOnAxis("tilt",
      "revolute",
      {occurrence: "slide", connector: "axis"},
      {occurrence: "head", connector: "axis"},
      AssemblyVector(0, 0, 1),
      0,
      {lower: -Math.PI / 2, upper: Math.PI / 2, velocity: null, effort: null});
    model.mateOnAxis("spindle/rotor-turn", "continuous", {occurrence: "base", connector: "axis"},
      {occurrence: "rotor", connector: "axis"}, AssemblyVector(0, 0, 1));
    model.couple("drive", "x", "screw-turn", unit == "mm" ? Math.PI * 2 / 5 : Math.PI * 2 / 0.005);
    final data:Array<SceneObjectData> = [for (id in ["base", "slide", "screw", "head", "rotor"]) SceneObjectData {
      id = "project:" + id, label = id, type = "rectangle", x = 0.0, y = 0.0, z = 0.0, width = 0.01, height = 0.01,
      depth = 0.01, collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.5, green = 0.5, blue = 0.5,
      visible = true
    }];
    final centers:Map<String, Array<Float>> = [];
    for (id in ["base", "slide", "screw", "head", "rotor"]) centers.set(id, [0, 0, 0]);
    final session = existing ?? ProjectDocumentSession(false);
    session.openGeneratedScene(data, {
      assemblyDefinition: model.definition("machine-controls"),
      localCentersByDefinition: centers,
      metresPerUnit: unit == "mm" ? 0.001 : 1.0
    });
    return session;
  }
  static function gestureChecks(session:ProjectDocumentSession):Void {
    final before = MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].value;
    var history = session.document.history.undoCount;
    final model = topology(session);
    final drag = session.beginAssemblyJointEdit("x");
    for (value in [10.0, 20.0, 35.0]) {
      drag.update(MachineControlModel.nativePosition(EditorMachineDocument.of(session), "x", value, true));
      check(topology(session) == model, "preview reuses compiled assembly topology");
      near(slidePosition(session), value / 1000, "slider follows live preview");
      check(session.document.history.undoCount == history, "pointer moves create no history entries");
    }
    check(drag.commit(), "release commits a drag");
    check(!drag.commit(), "duplicate release is harmless");
    check(session.document.history.undoCount == history + 1, "whole drag records one undo entry");
    session.document.undo();
    near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].value,
      before, "undo restores pre-drag position");
    session.document.redo();
    near(slidePosition(session), 0.035, "redo restores final position");
    check(topology(session) == model, "commit, undo and redo reuse compiled topology");
    history = session.document.history.undoCount;
    final cancelled = session.beginAssemblyJointEdit("x");
    cancelled.update(MachineControlModel.nativePosition(EditorMachineDocument.of(session), "x", -50, true));
    cancelled.cancel();
    near(slidePosition(session), 0.035, "cancel restores starting position");
    check(session.document.history.undoCount == history, "cancel adds no undo entry");
    final noOp = session.beginAssemblyJointEdit("x");
    check(!noOp.commit(), "unchanged click adds no undo entry");
    final returned = session.beginAssemblyJointEdit("x");
    returned.update(MachineControlModel.nativePosition(EditorMachineDocument.of(session), "x", 70, true));
    returned.update(MachineControlModel.nativePosition(EditorMachineDocument.of(session), "x", 35, true));
    check(!returned.commit(), "returning to starting position is a no-op");
    refused(() -> {
      session.beginAssemblyJointEdit("screw-turn");
    }, "coupled target cannot begin a gesture");
  }
  static function sliderRouting():Void {
    final fonts = haxeon.ui.FontCollection.create();
    final ui = haxeon.ui.core.UiContext(null, fonts);
    final session = fixture("mm");
    var edit:Null<app.core.project.AssemblyDocumentSurface.JointEditHandle> = null;
    final frame = haxeon.ui.LayoutFrame(256, 100);
    function slider():Slider {
      final value = MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].value;
      return Slider("X", value, -100, 100, 0.1, next -> {
        final current = edit;
        if (current == null) MachineControlModel.set(EditorMachineDocument.of(session), "x", next, true);
        else current.update(next);
      }, haxeon.ui.LayoutStyle {width = haxeon.ui.LayoutAxis.grow()}, gestures: {onBegin: _ -> {
        edit = session.beginAssemblyJointEdit("x");
      },
        onFinish: commit -> {
        final current = edit;
        edit = null;
        if (current != null) {
          if (commit) current.commit();
          else current.cancel();
        }
      }
      });
    }
    defer {
      ui.dispose();
      fonts.dispose();
      session.dispose();
    }
    var view = slider();
    var root = ui.submit(view, frame);
    final bounds = root.globalBounds();
    final x = bounds.x + 10;
    final y = bounds.y + bounds.height / 2;
    final width = bounds.width - 20;
    final history = session.document.history.undoCount;
    ui.pointerDown(x + width * 0.2, y, 0);
    root = ui.submit(slider(), frame);
    ui.pointerMove(x + width * 0.8, y);
    check(session.document.history.undoCount == history, "routed rebuilt slider does not record moves");
    near(slidePosition(session), 0.06, "rebuilt slider keeps preview gesture");
    ui.pointerUp(x + width * 0.8, y, 0);
    check(session.document.history.undoCount == history + 1, "routed release commits one edit");
    session.document.undo();
    near(slidePosition(session), 0, "routed drag undo restores initial pose");
    ui.submit(slider(), frame);
    ui.pointerDown(x + width * 0.7, y, 0);
    ui.pointerCancel(0, x, y);
    near(slidePosition(session), 0, "pointer cancellation restores pose");
    check(session.document.history.undoCount == history, "pointer cancellation preserves history");
    view = slider();
    root = ui.submit(view, frame);
    ui.focusWidget(root.id);
    ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Right);
    check(session.document.history.undoCount == history + 1, "keyboard slider edits remain immediate");
  }
  static function angleSemantics(node:haxeon.ui.core.RenderNode):haxeon.ui.semantics.Semantics {
    final semantics = node.semantics;
    if (semantics == null) throw "Missing angle semantics";
    return semantics;
  }
  static function angleRouting():Void {
    near(AngleDial.deltaAngle(350, 10), 20, "dial wraps forward across zero");
    near(AngleDial.deltaAngle(10, 350), -20, "dial wraps backward across zero");
    near(AngleDial.deltaAngle(1080, 90), 90, "accumulated turns retain orientation");
    check(MachineControlPanel.rotaryTitle("spindle/rotor-turn") == "Spindle rotation",
      "rotor label is readable");
    check(MachineControlPanel.rotaryTitle("mill/spindle/rotor-turn") == "mill · Spindle rotation",
      "multiple machines retain their scope labels");
    final session = fixture("mm");
    final fonts = haxeon.ui.FontCollection.create();
    final ui = haxeon.ui.core.UiContext(null, fonts);
    final frame = haxeon.ui.LayoutFrame(256, 100);
    var edit:Null<app.core.project.AssemblyDocumentSurface.JointEditHandle> = null;
    final id = "spindle/rotor-turn";
    function value():Float return MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id
      == id)[0].value;
    function control(dial:Bool, enabled:Bool = true, ?minimum:Float,
        ?maximum:Float):haxeon.ui.core.View {
      final turn = (next:Float) -> {
        final current = edit;
        final native = MachineControlModel.nativePosition(EditorMachineDocument.of(session), id, next, true);
        if (current == null) MachineControlModel.set(EditorMachineDocument.of(session), id, next, true);
        else current.update(native);
      };
      final gestures:SliderGestureHandlers = {onBegin: _ -> {
        edit = session.beginAssemblyJointEdit(id);
      },
        onFinish: commit -> {
        final current = edit;
        edit = null;
        if (current != null) {
          if (commit) current.commit();
          else current.cancel();
        }
      }
      };
      final options:AngleDialOptions = {minimum: minimum, maximum: maximum, snap: 0.0, gestures: gestures};
      return dial ? AngleDial("Rotation", value(), turn, options, enabled:)
        : AngleControl("Rotation", value(), turn, options, enabled);
    }
    defer {
      ui.dispose();
      fonts.dispose();
      session.dispose();
    }
    var root = ui.submit(control(false), frame);
    var bounds = root.globalBounds();
    final x = bounds.x + 30;
    final y = bounds.y + bounds.height / 2;
    var history = session.document.history.undoCount;
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 40, y);
    near(value(), 40, "scrubber moves one degree per pixel");
    check(session.document.history.undoCount == history, "scrubber previews without history");
    ui.submit(control(false), frame);
    ui.pointerUp(x + 60, y, 0);
    near(value(), 60, "release uses final pointer position after rebuild");
    check(session.document.history.undoCount == history + 1, "scrubber drag records one edit");
    session.document.undo();
    near(value(), 0, "scrubber undo restores starting angle");
    session.document.redo();
    near(value(), 60, "scrubber redo restores final angle");
    ui.submit(control(false), frame);
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 100, y, haxeon.ui.core.UiEvent.UiModifier.Shift);
    ui.pointerUp(x + 100, y, 0, haxeon.ui.core.UiEvent.UiModifier.Shift);
    near(value(), 70, "Shift scrub gives fine adjustment");
    MachineControlModel.set(EditorMachineDocument.of(session), id, 350, true);
    root = ui.submit(control(true), frame);
    bounds = root.globalBounds();
    final cx = bounds.x + bounds.width / 2;
    final cy = bounds.y + bounds.height / 2;
    function px(a:Float):Float return cx + 24 * Math.sin(a * Math.PI / 180);
    function py(a:Float):Float return cy - 24 * Math.cos(a * Math.PI / 180);
    history = session.document.history.undoCount;
    ui.pointerDown(px(350), py(350), 0);
    ui.pointerMove(px(10), py(10));
    near(value(), 370, "dial crosses zero without jumping a turn");
    root = ui.submit(control(true), frame);
    near(angleSemantics(root).numericValue, 10, "dial exposes wrapped orientation while coordinates keep turns");
    near(angleSemantics(root).numericMinimum, 0, "continuous dial starts at zero degrees");
    near(angleSemantics(root).numericMaximum, 360, "continuous dial exposes a full circle");
    for (a in [90.0, 170.0, 250.0, 330.0, 50.0]) {
      ui.submit(control(true), frame);
      ui.pointerMove(px(a), py(a));
    }
    near(value(), 770, "dial accumulates multiple turns across rebuilds");
    root = ui.submit(control(true), frame);
    near(angleSemantics(root).numericValue, 50, "rebuilt dial preserves wrapped orientation");
    ui.pointerUp(px(50), py(50), 0);
    check(session.document.history.undoCount == history + 1, "multi-turn dial drag records one edit");
    session.document.undo();
    near(value(), 350, "dial undo restores full accumulated angle");
    ui.submit(control(true), frame);
    ui.pointerDown(px(90), py(90), 0);
    ui.pointerCancel(0, px(90), py(90));
    near(value(), 350, "dial cancellation restores angle");
    ui.submit(control(true), frame);
    ui.pointerDown(px(350), py(350), 0, haxeon.ui.core.UiEvent.UiModifier.Shift);
    ui.pointerMove(px(10), py(10), haxeon.ui.core.UiEvent.UiModifier.Shift);
    ui.pointerUp(px(10), py(10), 0, haxeon.ui.core.UiEvent.UiModifier.Shift);
    near(value(), 352, "Shift dial gives fine adjustment");
    MachineControlModel.set(EditorMachineDocument.of(session), id, 0, true);
    ui.submit(control(false, true, -90, 90), frame);
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 1000, y);
    ui.pointerUp(x + 1000, y, 0);
    near(value(), 90, "bounded angular control clamps at travel limit");
    ui.submit(control(false, false), frame);
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 40, y);
    ui.pointerUp(x + 40, y, 0);
    near(value(), 90, "disabled rotary control does not move");
    root = ui.submit(control(false), frame);
    ui.focusWidget(root.id);
    ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Right);
    near(value(), 91, "rotary control supports keyboard adjustment");
    MachineControlModel.set(EditorMachineDocument.of(session), id, 3600000, true);
    ui.submit(control(false), frame);
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 20, y);
    ui.pointerUp(x + 20, y, 0);
    near(value(), 3600020, "scrubber retains large accumulated turn counts without integer overflow");
    root = ui.submit(control(false), frame);
    near(angleSemantics(root).numericValue, 20, "large turn counts display a single orientation");
    MachineControlModel.set(EditorMachineDocument.of(session), id, -1, true);
    root = ui.submit(control(false), frame);
    near(angleSemantics(root).numericValue, 359, "negative coordinates display positive orientation");
    ui.focusWidget(root.id);
    ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Right);
    near(value(), 0, "keyboard crosses zero without adding a reverse revolution");
    root = ui.submit(control(false), frame);
    near(angleSemantics(root).numericValue, 0, "keyboard wraps displayed orientation at zero");
  }
  static function retainedControls():Void {
    final fonts = haxeon.ui.FontCollection.create();
    final frame = haxeon.ui.LayoutFrame(256, 100);
    for (angular in [false, true]) {
      // The owner keeps the value and describes the control again when it changes, as a machine panel does.
      final ui = haxeon.ui.core.UiContext(null, fonts);
      final value = std.reactive.Signal(0.0);
      var calls = 0;
      var begins = 0;
      var finishes = 0;
      final listener = haxeon.ui.core.RootModifier().on(haxeon.ui.core.UiEvent.UiEventKind.KeyDown,
        _ -> calls++);
      function view():haxeon.ui.core.View return DecoratedMachineControl(context -> {
        final gestures:SliderGestureHandlers = {onBegin: _ -> begins++, onFinish: _ -> finishes++};
        final change = (next:Float) -> value.value = next;
        final control:haxeon.ui.core.View = angular
          ? AngleControl("Angle", value.value, change, {gestures: gestures})
          : Slider("Position", value.value, -100, 100, 1, change, gestures:);
        return context.build(control, listener);
      });
      function submit():haxeon.ui.core.RenderNode return ui.submit(KeyedRoot("machine-control", view), frame);
      var root = submit();
      for (i in 0...3) {
        ui.focusWidget(root.id);
        ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Right);
        ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyUp, haxeon.ui.core.UiKey.Right);
        root = submit();
        near(angleSemantics(root).numericValue, i + 1, "a stepped machine control shows its new value");
        check(calls == i + 1, "machine control keeps its caller's listener");
        check(ui.verifyRetention(frame) == null, "a stepped machine control matches a fresh build");
        final mounted = ui.root;
        if (mounted == null) throw "Machine control verification lost its root";
        root = mounted;
      }
      final bounds = root.globalBounds();
      final x = bounds.x + 30;
      final y = bounds.y + bounds.height / 2;
      ui.pointerDown(x, y, 0);
      root = submit();
      ui.pointerMove(x + 10, y);
      root = submit();
      ui.pointerUp(x + 10, y, 0);
      root = submit();
      check(begins == 1 && finishes == 1,
        "machine gesture caller boundaries survive reconciliation exactly once");
      check(ui.verifyRetention(frame) == null, "retained machine gesture matches fresh build");
      ui.dispose();
    }
    fonts.dispose();
  }
  static function orientationEntry():Void {
    final session = fixture("mm");
    final id = "spindle/rotor-turn";
    function axis():materia.machine.sim
      .ui.MachineControlModel.MachineControlAxis return MachineControlModel.axes(EditorMachineDocument.of(session))
      .filter(a -> a.id
      == id)[0];
    defer session.dispose();
    near(MachineControlModel.wrapDegrees(450), 90, "450 degrees displays as 90");
    near(MachineControlModel.wrapDegrees(-30), 330, "negative angles wrap positively");
    near(MachineControlModel.wrapDegrees(360), 0, "a full revolution displays as zero");
    near(MachineControlModel.wrapDegrees(-720), 0, "negative whole revolutions display as zero");
    MachineControlModel.set(EditorMachineDocument.of(session), id, 350, true);
    near(MachineControlModel.enteredPosition(axis(), 10),
      370,
      "numeric entry crosses zero along the shortest rotation");
    MachineControlModel.set(EditorMachineDocument.of(session), id, MachineControlModel.enteredPosition(axis(), 10),
      true);
    MachineControlModel.set(EditorMachineDocument.of(session), id, MachineControlModel.enteredPosition(axis(), 450),
      true);
    near(axis().value, 450, "numeric entry keeps accumulated turns");
    near(MachineControlModel.wrapDegrees(axis().value), 90, "numeric entry displays normalized orientation");
    session.document.undo();
    near(axis().value, 370, "undo restores the continuous coordinate");
    session.document.redo();
    near(axis().value, 450, "redo restores the continuous coordinate");
    final bounded = MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "tilt")[0];
    check(!MachineControlModel.wrapsAngle(bounded), "bounded rotary joints retain authored ranges");
    near(MachineControlModel.enteredPosition(bounded,
      450), 450, "bounded numeric entry does not wrap past its stops");
    refused(() -> {
      MachineControlModel.set(EditorMachineDocument.of(session), "tilt",
        MachineControlModel.enteredPosition(bounded, 450),
        true);
    }, "bounded rotary stops still reject wrapped equivalents");
  }
  static function orientationPanel():Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = app.EditorApp(fonts, null, null, {demo: true});
    final session = fixture("mm",
      editor.session);
    final panel = MachineControlPanel();
    final frame = haxeon.ui.LayoutFrame(360,
      1600);
    defer {
      editor.dispose();
      fonts.dispose();
    }
    editor.documentChanged();
    MachineControlModel.set(EditorMachineDocument.of(session), "spindle/rotor-turn", 350, true);
    var root = editor.ui.submit(panelView(panel, editor), frame);
    var field = findControl(root, "Spindle rotation (deg)");
    if (field == null) throw "Missing spindle angle field";
    check(field.accessibleValue() == "350", "pane shows normalized starting angle");
    check(!applyEnabled(field), "Apply is disabled while the field holds the joint's angle");
    check(editor.ui.accessibilityAction(field.id.value,
      haxeon.ui.semantics.AccessibilityRequest.AccessibilityRequestAction.SetValue, "450", 0, 0, 0),
      "angle field accepts numeric input");
    root = editor.ui.submit(panelView(panel, editor), frame);
    field = findControl(root, "Spindle rotation (deg)");
    if (field == null) throw "Missing edited angle field";
    check(applyEnabled(field), "Apply is enabled once the field holds another angle");
    editor.ui.focusWidget(field.id);
    editor.ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Enter);
    root = editor.ui.submit(panelView(panel, editor), frame);
    field = findControl(root, "Spindle rotation (deg)");
    if (field == null) throw "Missing applied angle field";
    check(field.accessibleValue() == "90", "Enter normalizes 450 degrees to 90 in the visible field");
    check(!applyEnabled(field), "Apply is disabled again once the edit is applied");
    near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "spindle/rotor-turn")[0].value,
      450,
      "pane keeps the nearest continuous coordinate");
    session.document.undo();
    root = editor.ui.submit(panelView(panel, editor), frame);
    field = findControl(root, "Spindle rotation (deg)");
    if (field == null) throw "Missing undo angle field";
    check(field.accessibleValue() == "350", "undo restores the displayed orientation");
    MachineControlModel.set(EditorMachineDocument.of(session), "spindle/rotor-turn", 359.9999, true);
    root = editor.ui.submit(panelView(panel, editor), frame);
    field = findControl(root, "Spindle rotation (deg)");
    if (field == null) throw "Missing rounded angle field";
    check(field.accessibleValue() == "0", "rounding at the wrap never displays 360");
  }
  /** Live readouts follow the simulated joints, and a tab switch asks before it discards that simulation. */
  static function simulatedPanel():Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = app.EditorApp(fonts, null, null, {demo: true});
    final session = fixture("mm", editor.session);
    final panel = materia.machine.sim.ui.MachineSimulationWorkbench.machineControlPanel(editor);
    final frame = haxeon.ui.LayoutFrame(1600, 2400);
    defer {
      editor.dispose();
      fonts.dispose();
    }
    session.projectPhysical = {
      metresPerUnit: 0.001,
      parts: [for (occurrence in Present.of(session.projectAssemblyDefinition).occurrences) {
        id: occurrence.definition,
        materialId: "aluminum",
        volume: 1.0e6,
        density: 2700.0,
        centerOfMass: [0.0, 0.0, 0.0],
        inertia: [1.0e9, 0.0, 0.0, 0.0, 1.0e9, 0.0, 0.0, 0.0, 1.0e9]
      }]
    };
    editor.documentChanged();
    MachineControlModel.set(EditorMachineDocument.of(session), "x", 25, true);
    check(!panel.hasLiveReadings(), "nothing is live before a simulation");
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "machine simulation builds: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
    editor.workspace.activate("machine-control");
    function shows(text:String):Bool return UiQuery.labels(editor.submit(frame)).contains(text);
    check(shows("X · design 25 mm"), "the design position is named as such");
    check(shows("Live · 25 mm"), "a live axis starts at its design position");
    final id = materia.machine.sim.ui.ApplicationSimulation.of(editor).simulatedRobotIds()[0];
    final robot = Present.of(materia.machine.sim.ui.ApplicationSimulation.of(editor).world.robot(id));
    final x = robot.description().joints.indexOf("x");
    robot.submit(materia.robot.core.RobotCommand.JointTargets([materia.robot.core.JointTarget.position(x, 0.01)],
      null));
    for (_ in 0...400) materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
    final moved = robot.snapshot().positions.get(x) * 1000;
    check(Math.abs(moved) > 1, "the simulated axis moves: " + moved);
    editor.submit(frame);
    check(panel.liveReading("x") == '${(25 + moved).roundTo(2)} mm',
      "the readout adds the travel to the design position: " + panel.liveReading("x"));
    check(shows("Live · " + panel.liveReading("x")), "the panel shows the new position in the next frame");
    near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].value, 25,
      "the design pose stays");

    editor.openTabs.push(editor.makeTab(ProjectDocumentSession(false)));
    final button = haxeon.ui.semantics.Semantics.AccessibilityRole.Button;
    function press(label:String):Void
      UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), label, button));
    _ = editor.commands.execute("editor.next-tab");
    check(shows("Stop simulation and switch?") && editor.activeTabIndex == 0
      && materia.machine.sim.ui.ApplicationSimulation.of(editor).isActive(),
      "switching asks first");
    press("Keep running");
    check(!shows("Stop simulation and switch?") && editor.activeTabIndex == 0
      && materia.machine.sim.ui.ApplicationSimulation.of(editor).isActive(),
      "Keep running changes nothing");
    _ = editor.commands.execute("editor.prev-tab");
    press("Stop and switch");
    check(editor.activeTabIndex == 1 && !materia.machine.sim.ui.ApplicationSimulation.of(editor).isActive(),
      "Stop and switch does both");
    _ = editor.commands.execute("editor.next-tab");
    check(editor.activeTabIndex == 0 && !shows("Stop simulation and switch?"), "no simulation, no question");
    check(!panel.hasLiveReadings(), "live readouts end with the simulation");
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the machine simulates again");
    editor.switchTab(1);
    check(editor.activeTabIndex == 1 && !materia.machine.sim.ui.ApplicationSimulation.of(editor).isActive(),
      "a direct switch stays immediate");
  }
  static function responsiveness(path:String):Void {
    final generated = MachineArtifacts.sourceLoader().load(path, SkipExtensions);
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = app.EditorApp(fonts, null, null, {demo: true});
    final session = editor.session;
    final panel = MachineControlPanel();
    final frame = haxeon.ui.LayoutFrame(320,
      1000);
    session.openGeneratedProject(generated, path);
    editor.documentChanged();
    editor.ui.submit(panelView(panel, editor), frame);
    defer {
      editor.dispose();
      fonts.dispose();
    }
    for (axis in MachineControlModel.axes(EditorMachineDocument.of(session))) {
      if (axis.follows == null) {
        final samples:Array<Float> = [];
        final layouts:Array<Float> = [];
        final start = axis.value;
        final span = axis.minimum != null && axis.maximum != null ? (axis.maximum - axis.minimum) * 0.1 : 90.0;
        final low = axis.minimum == null ? start - span / 2 : Math.max(axis.minimum, start - span / 2);
        final high = axis.maximum == null ? start + span / 2 : Math.min(axis.maximum, start + span / 2);
        final edit = session.beginAssemblyJointEdit(axis.id);
        for (i in 0...110) {
          final value = low + (high - low) * (i % 20) / 19;
          final began = std.time.Clock.unixTime();
          edit.update(MachineControlModel.nativePosition(EditorMachineDocument.of(session), axis.id, value, true));
          final updated = std.time.Clock.unixTime();
          editor.ui.submit(panelView(panel, editor), frame);
          if (i >= 10) {
            samples.push((updated - began) * 1000);
            layouts.push((std.time.Clock.unixTime() - began) * 1000);
          }
        }
        edit.cancel();
        samples.sort((a, b) -> std.Comparison.compare(a, b));
        layouts.sort((a, b) -> std.Comparison.compare(a, b));
        final began = std.time.Clock.unixTime();
        MachineControlModel.set(EditorMachineDocument.of(session), axis.id, high, true);
        editor.documentChanged();
        editor.ui.submit(panelView(panel, editor), frame);
        final apply = (std.time.Clock.unixTime() - began) * 1000;
        session.document.undo();
        trace('Machine response ${axis.id}: preview median=${samples[50]}ms p95=${samples[95]}ms max=${samples[99]}ms; including panel layout p95=${layouts[95]}ms; numeric apply and layout=${apply}ms');
      }
    }
  }
  /** Whether the Apply button beside an angle field (the field's row holds the two) can be pressed. */
  static function applyEnabled(field:haxeon.ui.core.RenderNode):Bool {
    final row = field.parent;
    if (row == null || row.children.length != 2) throw "The angle field is not in a row with its Apply button";
    final apply = findControlByPrefix(row.children[1], "Apply");
    if (apply == null || apply.semantics == null) throw "Missing Apply button beside the angle field";
    return !apply.semantics.states.contains(haxeon.ui.semantics.Semantics.AccessibilityState.Disabled);
  }

  static function findControl(node:haxeon.ui.core.RenderNode, label:String):Null<haxeon.ui.core.RenderNode> {
    if (node.semantics != null && node.semantics.label == label) return node;
    for (child in node.children) {
      final found = findControl(child, label);
      if (found != null) return found;
    }
    return null;
  }

  static function findControlByPrefix(node:haxeon.ui.core.RenderNode, prefix:String):Null<haxeon.ui.core.RenderNode> {
    if (node.semantics != null && node.semantics.label != null
      && (node.semantics.label == prefix || node.semantics.label.startsWith(prefix + " "))) {
      return node;
    }
    for (child in node.children) {
      final found = findControlByPrefix(child, prefix);
      if (found != null) return found;
    }
    return null;
  }
  static function nativePose(scene:app.scene.EditorScene, id:String):Array<Float> {
    final node = scene.snapshot.findNode(scene.runtimeFor("project:" + id).node);
    if (node == null) throw "Missing native node: " + id;
    final transform = node.worldTransform();
    return [for (i in 0...16) transform.element(i)];
  }
  static function spindleView(path:String):Void {
    TestEventRuntime.withEvents(events -> spindleViewWithEvents(path, events));
  }

  static function spindleViewWithEvents(path:String, events:haxeon.platform.event.EventPump):Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = app.EditorApp(fonts, null, null, {demo: true});
    final session = editor.session;
    final panel = MachineControlPanel();
    final frame = haxeon.ui.LayoutFrame(360,
      2000);
    try {
      session.openGeneratedProject(MachineArtifacts.sourceLoader().load(path, SkipExtensions), path);
      editor.documentChanged();
      final host = haxeon.ui.host.UiHostContext.detached(fonts, events);
      final viewport = app.viewport.EditorPerspectiveViewport("spindle-section-audit", session.scene, host);
      editor.setPerspectiveViewport(viewport);
      final housing = nativePose(session.scene, "spindle/spindle");
      for (test in [
        {
          id: "spindle/rotor-turn",
          label: "Spindle rotation scrubber",
          parts: ["rotor", "holder", "tool", "motorShaft", "spindlePulley", "motorPulley"]
        },
        {id: "spindle/drawbar-release", label: "spindle/drawbar-release position (mm)", parts: ["drawbar", "gripper"]},
        {
          id: "spindle/pistonRod-release",
          label: "spindle/pistonRod-release position (mm)",
          parts: ["pistonRod", "piston"]
        }
      ]) {
        final sectionRoot = editor.ui.submit(panelView(panel, editor), frame);
        final inspect = findControl(sectionRoot,
          "Inspect " + test.id);
        if (inspect == null) throw "Missing axis inspection button: " + test.id;
        final buttonBounds = inspect.globalBounds();
        final bx = buttonBounds.x + buttonBounds.width / 2;
        final by = buttonBounds.y + buttonBounds.height / 2;
        final inspectionHistory = session.document.history.undoCount;
        editor.ui.pointerDown(bx, by, 0);
        editor.ui.pointerUp(bx, by, 0);
        check(viewport.sectionActive(), "axis Inspect opens a live section: " + test.id);
        check(session.document.history.undoCount == inspectionHistory,
          "Inspect opens a temporary section without editing the document");
        final before = [for (part in test.parts) nativePose(session.scene, "spindle/" + part)];
        final visual = session.scene.visualRevision;
        final history = session.document.history.undoCount;
        final root = editor.ui.submit(panelView(panel, editor), frame);
        final control = findControl(root, test.label);
        if (control == null) throw "Missing machine control: " + test.label;
        final bounds = control.globalBounds();
        var x = bounds.x + 10;
        final y = bounds.y + bounds.height / 2;
        final rotary = test.id == "spindle/rotor-turn";
        if (!rotary) x = bounds.x + 10 + (bounds.width - 20) * 0.2;
        editor.ui.pointerDown(x, y, 0);
        final end = rotary ? x + 47 : bounds.x + 10 + (bounds.width - 20) * 0.8;
        editor.ui.pointerMove(end, y);
        editor.ui.submit(panelView(panel, editor), frame);
        editor.ui.pointerUp(end, y, 0);
        check(session.scene.visualRevision > visual, "spindle gesture invalidates rendered scene: " + test.id);
        check(session.document.history.undoCount == history + 1, "spindle pane gesture records one edit: " + test.id);
        final axis = MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == test.id)[0];
        near(axis.value,
          if (rotary) 47 else if (test.id == "spindle/drawbar-release") 3.6 else 5.2,
          "spindle pane changes its own joint");
        for (i in 0...test.parts.length) {
          final after = nativePose(session.scene, "spindle/" + test.parts[i]);
          var changed = false;
          for (j in 0...16) {
            if (Math.abs(after[j] - before[i][j]) > 1e-8) changed = true;
          }
          check(changed, "native rendered transform moves: " + test.parts[i]);
          if (!rotary) near(after[14] - before[i][14], -axis.value / 1000, "native release travel is in metres");
        }
        final fixed = nativePose(session.scene, "spindle/spindle");
        for (i in 0...16) near(fixed[i], housing[i], "spindle housing remains stationary");
        println('Spindle view: ${test.id}=${axis.value}${axis.unit}; native transforms updated for ${test.parts.join(", ")}');
        session.document.undo();
        for (i in 0...test.parts.length) {
          final restored = nativePose(session.scene, "spindle/" + test.parts[i]);
          for (j in 0...16) near(restored[j], before[i][j], "undo restores native spindle transform");
        }
      }
      final closeRoot = editor.ui.submit(panelView(panel, editor), frame);
      final close = findControl(closeRoot, "Close section");
      if (close == null) throw "Missing close section action";
      final closeBounds = close.globalBounds();
      editor.ui.pointerDown(closeBounds.x + 8, closeBounds.y + 8, 0);
      editor.ui.pointerUp(closeBounds.x + 8, closeBounds.y + 8, 0);
      check(!viewport.sectionActive(), "Machine pane closes inspection");
      editor.dispose();
      fonts.dispose();
      println('Spindle view: $checks checks passed');
    } catch (error:Exception) {
      editor.dispose();
      fonts.dispose();
      throw error;
    }
  }
  static function posePersistenceChecks():Void {
    final document = haxeon.ui.editing.EditorDocument("persistence");
    var value = 0;
    function operation(persistent:Bool,
        from:Int, to:Int):haxeon.ui.editing.EditHistory.EditOperation return haxeon.ui
      .editing.EditHistory.EditOperation("Change",
      () -> value = to,
      () -> value = from,
      null,
      null,
      null,
      256,
      persistent);
    document.apply(operation(false, 0, 1));
    check(!document.isDirty, "session edits preserve clean savepoint");
    document.undo();
    check(!document.isDirty && value == 0, "session undo remains clean");
    document.redo();
    check(!document.isDirty && value == 1, "session redo remains clean");
    document.apply(operation(true, 1, 2));
    check(document.isDirty, "design edit requires save");
    document.apply(operation(false, 2, 3));
    document.undo();
    check(document.isDirty, "session undo cannot hide a design edit");
    document.undo();
    check(!document.isDirty, "undo design edit returns to saved content through session history");
    document.redo();
    document.redo();
    document.markSaved();
    document.undo();
    check(!document.isDirty, "undo session step across a savepoint remains clean");
    document.undo();
    check(document.isDirty, "undo saved design content requires save");
    document.apply(operation(true, 1, 4));
    check(document.isDirty, "branched design history cannot collide with saved token");
    document.markSaved();
    var transaction = document.begin("Session transaction");
    transaction.apply(operation(false, 4, 5));
    transaction.commit();
    check(!document.isDirty, "session-only transaction remains clean");
    transaction = document.begin("Mixed transaction");
    transaction.apply(operation(false, 5, 6));
    transaction.apply(operation(true, 6, 7));
    transaction.commit();
    check(document.isDirty, "mixed transaction affects persistence");
    document.undo();
    check(!document.isDirty, "mixed transaction undo restores savepoint");
    document.markSaved();
    final count = document.history.undoCount;
    transaction = document.begin("Travel drag", "travel");
    transaction.apply(operation(false, 5, 6));
    transaction.commit();
    transaction = document.begin("Travel drag", "travel");
    transaction.apply(operation(false, 6, 7));
    transaction.commit();
    check(document.history.undoCount == count + 1 && !document.isDirty, "coalesced session transactions remain clean");
    document.undo();
    check(value == 5 && !document.isDirty, "coalesced session undo restores its start");
    final session = fixture("mm");
    defer session.dispose();
    session.document.markSaved();
    MachineControlModel.set(EditorMachineDocument.of(session), "x", 25, true);
    check(!session.isDirty(), "travel does not trigger close prompt");
    var closed = false;
    final controller = app.project.SceneDocumentController(session, (_, _, _) -> {
      throw "Unexpected path dialog";
    }, () -> {});
    controller.requestClose(() -> closed = true);
    check(closed && !controller.needsConfirmation(), "native close workflow skips confirmation after travel only");
    final initial = session.initialAssemblyState;
    check(initial != null, "initial assembly pose retained");
    near(session.initialJointCoordinate("x", -1), 0, "preview leaves initial pose unchanged");
    final gesture = session.beginAssemblyJointEdit("x");
    gesture.update(50);
    gesture.commit();
    check(!session.isDirty(), "slider gesture remains session-only");
    session.document.undo();
    check(!session.isDirty(), "slider undo remains clean");
    session.document.redo();
    check(!session.isDirty(), "slider redo remains clean");
    check(session.saveCurrentPoseAsInitial(), "explicit initial pose change applies");
    check(session.isDirty(), "explicit initial pose requires saving");
    closed = false;
    controller.requestClose(() -> closed = true);
    check(!closed && controller.needsConfirmation(), "native close workflow protects an authored initial pose");
    controller.resolve("cancel");
    near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].initial,
      50,
      "Initial button uses authored pose");
    session.document.markSaved();
    MachineControlModel.set(EditorMachineDocument.of(session), "x", 75, true);
    check(!session.isDirty(), "travel after saving initial pose remains clean");
    // Ordinary saves serialize the initial pose, not the live preview.
    session.projectReference = TestPaths.of("app/tests/haxeon.toml");
    session.projectBaseline = session.scene.recordsForSave();
    final saved = session.projectSaveData("/tmp/materia-pose-persistence.materia");
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Missing fixture definition";
    final encoded = saved.record.assemblyState;
    if (encoded == null) throw "Missing saved initial pose";
    final restored = materia.assembly.AssemblyDefinitionCodec.decodeState(definition, encoded);
    for (joint in restored.jointCoordinates) {
      if (joint.joint == "x") {
        near(joint.value,
          50,
          "ordinary save excludes live preview");
      }
    }
    session.document.undo();
    check(!session.isDirty(), "undo travel after save stays clean");
    session.document.undo();
    check(session.isDirty(), "undo saved initial pose is a persistent edit");
    near(session.initialJointCoordinate("x", -1), 0, "undo initial pose restores previous authoring state");
  }
  public static function main():Int {
    final args = std.process.Environment.arguments();
    if (args.length == 2 && args[0] == "--responsiveness") {
      responsiveness(args[1]);
      return 0;
    }
    if (args.length == 2 && args[0] == "--spindle-view") {
      spindleView(args[1]);
      return 0;
    }
    final empty = ProjectDocumentSession(false);
    check(MachineControlModel.axes(EditorMachineDocument.of(empty)).length == 0, "empty documents have no axes");
    empty.dispose();
    for (unit in ["mm", "m"]) {
      final session = fixture(unit);
      defer session.dispose();
      final axes = MachineControlModel.axes(EditorMachineDocument.of(session));
      check(axes.length == 4, "movable joints only");
      final x = axes.filter(a -> a.id == "x")[0];
      final turn = axes.filter(a -> a.id == "screw-turn")[0];
      final tilt = axes.filter(a -> a.id == "tilt")[0];
      near(x.minimum, -100, "linear lower displayed in mm");
      near(x.maximum, 100, "linear upper displayed in mm");
      near(tilt.maximum, 90, "rotary limits displayed in degrees");
      check(turn.follows == "x", "coupled targets are read-only");
      final history = session.document.history.undoCount;
      check(MachineControlModel.set(EditorMachineDocument.of(session), "x", 75, true), "axis change applies");
      near(slidePosition(session), 0.075, "axis moves geometry in metres");
      near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "screw-turn")[0].value,
        15 * 360,
        "screw follows axis");
      check(session.document.history.undoCount == history + 1, "axis changes are undoable");
      check(session.document.undo(), "undo available");
      near(slidePosition(session), 0, "undo restores pose");
      check(session.document.redo(), "redo available");
      near(slidePosition(session), 0.075, "redo restores pose");
      refused(() -> {
        MachineControlModel.set(EditorMachineDocument.of(session), "x", 101, true);
      }, "out-of-range rejected");
      refused(() -> {
        MachineControlModel.set(EditorMachineDocument.of(session), "x", Math.NaN, true);
      }, "NaN rejected");
      refused(() -> {
        MachineControlModel.set(EditorMachineDocument.of(session), "x", 0, false);
      }, "runtime ownership lock respected");
      refused(() -> {
        MachineControlModel.set(EditorMachineDocument.of(session), "screw-turn", 0, true);
      }, "coupling target cannot be driven");
      refused(() -> {
        MachineControlModel.set(EditorMachineDocument.of(session), "missing", 0, true);
      }, "unknown joint rejected");
      near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "x")[0].value,
        75,
        "rejected edits leave coordinate unchanged");
      check(MachineControlModel.set(EditorMachineDocument.of(session), "x", -100, true), "lower stop reachable");
      check(MachineControlModel.set(EditorMachineDocument.of(session), "x", 100, true), "upper stop reachable");
      check(MachineControlModel.set(EditorMachineDocument.of(session), "tilt", 90, true), "rotary stop reachable");
      near(MachineControlModel.axes(EditorMachineDocument.of(session)).filter(a -> a.id == "tilt")[0].value,
        90, "rotary position uses degrees");
      gestureChecks(session);
    }
    posePersistenceChecks();
    sliderRouting();
    angleRouting();
    retainedControls();
    orientationEntry();
    orientationPanel();
    simulatedPanel();
    near(MachineControlModel.parsePosition(" -1.25e2 "), -125, "numeric entry accepts scientific notation");
    for (text in ["", "-", "1abc", "NaN", "Infinity"]) {
      refused(() -> {
        MachineControlModel.parsePosition(text);
      }, "invalid numeric input rejected");
    }
    trace('MachineControlTests passed ($checks checks)');
    return 0;
  }
}

private struct DecoratedMachineControl implements haxeon.ui.core.View {
  final buildControl:(haxeon.ui.core.BuildContext) -> haxeon.ui.core.ViewRoot;
  public function new(buildControl:(haxeon.ui.core.BuildContext) -> haxeon.ui.core.ViewRoot) this.buildControl =
    buildControl;
  public function build(context:haxeon.ui.core.BuildContext):haxeon.ui.core.ViewRoot return buildControl(context);
}
