import materia.cad.authoring.CadPartFormatProvider;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.ui.DraftInput;
import app.core.ui.PerspectiveCamera;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartHandles;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import haxeon.ui.core.UiKey;
import haxeon.ui.editing.EditorDocument;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.BlueprintCopyMode;
import materia.sim.blueprint.ui.BlueprintPatternDraft;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;

/** Move-Copy driven through the real viewport handles, sessions and kernel, as a pointer and keyboard would. */
class MoveCopyGestureTests {
  public static function box(id:String, height:Float):ComponentDescriptor
    return ComponentDescriptor({id: id, label: id, version: "1.0.0", sourceKind: Code}, [], [],
      (_, _) -> Ok(Blueprint(id, "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Value.Number(20.0, "length"),
          "y" => Value.Number(20.0, "length"),
          "z" => Value.Number(height, "length")
        ])
      ]), [
        BlueprintPort.datum("bottom", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 180.0, 0.0)),
        BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, height, 0.0, 0.0, 0.0))
      ], [], [])));

  static final W = 1000.0;
  static final H = 800.0;

  public static function run(check:(Bool, String) -> Void):Void {
    assembly(check);
    slidingComponent(check);
    part(check);
  }

  static function assembly(check:(Bool, String) -> Void):Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    if (registry.register(box("t.post", 40.0)).isErr()) throw "register";
    final session = BlueprintAssemblySession();
    defer session.dispose();
    final opening =
      session.open('assembly "Cell" #cell {
  length_unit = "mm"
  use "post" { component = "t.post" version = "1.0.0" }
  component "Post" #p1 { of = "post" x = 100mm y = 10mm z = 0mm }
  component "Base" #g1 { of = "post" grounded = true x = -100mm y = 10mm z = 0mm }
}',
      registry);
    if (opening is Err(e)) throw 'open $e';
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    final camera = PerspectiveCamera();
    camera.setTarget(0.0, 0.0, 0.0, 1.0);
    camera.setAngle(-Math.PI * 0.4, 0.7);
    final source = session.source;
    // Grab the middle of the top face, wherever the box puts its own origin.
    final bounds = (session.compiled("p1") ?? throw "compiled").part.shape.bounds();
    final midX = (bounds.get_min().get_x() + bounds.get_max().get_x()) * 0.0005;
    final midY = 0.01 + (bounds.get_min().get_y() + bounds.get_max().get_y()) * 0.0005;
    final top = bounds.get_max().get_z() * 0.001;
    final a = camera.project(0.1 + midX, midY, top, W, H) ?? throw "p";
    final b = camera.project(0.14 + midX, midY, top, W, H) ?? throw "p";
    check(!h.begin(camera, W, H, a.x, a.y), "an unselected component the solver holds leaves the drag to the view");
    scene.selected = BlueprintScene.objectId("p1");
    function drag():Void {
      check(h.begin(camera, W, H, a.x, a.y), "begin");
      h.snapTo(0.001, true);
      h.move(b.x - a.x, b.y - a.y);
    }
    drag();
    final d = BlueprintPatternDraft.active(scene, session);
    check(d != null && Math.abs(d.spacingMm - 40.0) < 0.6 && d.count == 2, 'live copy ${d?.spacingMm} ${d?.summary()}');
    check(!session.constrainedDragActive && session.source == source, "slide replaced, source clean");
    final info = BlueprintContextBar.describe(session, scene);
    check(info?.copyCue == "Copy 40.0 mm · Type distance, *N (repeat), or /N (divide)", "bar cue: " + info?.copyCue);
    for (k in [UiKey.LeftShift, UiKey.Value8, UiKey.Value5]) _ = h.typeValue(k);
    check(h.patternGhosts().length == 4, "five instances live");
    h.finish(true);
    check(session.source.contains("count = 5") && session.source.contains("spacing = 40mm"),
      "*5 commits\n" + session.source);
    check((session.evaluated() ?? throw "eval").resolved.length == 6, "six components");
    check(session.undo().isOk() && session.source == source, "one undo");

    // Divide after the drop, by inline typing; first an exact distance.
    drag();
    h.finish(true);
    check(h.isEditingInline() && session.source == source, "stays open for typing");
    for (k in [UiKey.Value2, UiKey.Value0, UiKey.Value0, UiKey.M, UiKey.M]) check(h.typeInlineKey(k), "key");
    check(h.commitInline() && h.isEditingInline(), "Enter keeps the distance");
    _ = h.typeInlineKey(UiKey.Value0);
    check(h.isEditingInline() && !h.commitInline(), "a zero neither closes nor commits");
    _ = h.typeInlineKey(UiKey.Backspace);
    check(!h.typeInlineKey(UiKey.R) && h.typeInlineKey(UiKey.Left) && h.isEditingInline(),
      "an arrow turns the open copy");
    check(BlueprintPatternDraft.active(scene, session)?.linearAxis == "Y", "along Y");
    for (k in [UiKey.KpMultiply, UiKey.Value9, UiKey.Value0, UiKey.Value0]) _ = h.typeInlineKey(k);
    check(!h.commitInline() && BlueprintPatternDraft.active(scene, session)?.message != "",
      "too many copies are refused aloud");
    for (_ in 0...4) h.typeInlineKey(UiKey.Backspace);
    for (k in [UiKey.Slash, UiKey.Value5]) _ = h.typeInlineKey(k);
    check(h.commitInline() && !h.isEditingInline(), "Enter commits");
    check(session.source.contains("count = 5") && session.source.contains("spacing = 50mm"),
      "/5 commits\n" + session.source);
    _ = session.undo();

    // Rotate, by copy mode, on a grounded component.
    BlueprintCopyMode.enable(scene, true);
    final g = camera.project(-0.1 + midX, midY, top, W, H) ?? throw "p";
    final gx = -0.1 + midX;
    final r = Math.sqrt(gx * gx + midY * midY);
    final a0 = Math.atan2(midY, gx);
    for (divide in [false, true]) {
      check(h.begin(camera, W, H, g.x, g.y), "begin grounded");
      h.snapTo(0.01, false);
      final t = a0 + Math.PI / 6;
      final q = camera.project(r * Math.cos(t), r * Math.sin(t), top, W, H) ?? throw "p";
      h.move(q.x - g.x, q.y - g.y);
      for (k in [divide ? UiKey.Slash : UiKey.KpMultiply, UiKey.Value4]) _ = h.typeValue(k);
      final ghosts = h.patternGhosts();
      h.finish(true);
      check(session.source.contains(divide ? "total_angle = 30deg" : "angle_step = 30deg"),
        "circular\n" + session.source);
      final eval = session.evaluated() ?? throw "eval";
      for (ghost in ghosts) {
        final pose = eval.occurrence(ghost.id)?.pose ?? throw "no " + ghost.id;
        check(Math.abs(pose.ox - ghost.pose.ox) + Math.abs(pose.oy - ghost.pose.oy) < 1e-6, "ghost " + ghost.id);
      }
      _ = session.undo();
    }
    _ = BlueprintCopyMode.disable(scene);
    // Cancel
    drag();
    h.finish(false);
    check(BlueprintPatternDraft.active(scene, session) == null && session.source == source, "cancel is clean");
    // Without Ctrl the same press copies nothing.
    check(h.begin(camera, W, H, a.x, a.y), "plain begin");
    h.snapTo(0.001, false);
    h.move(b.x - a.x, b.y - a.y);
    check(BlueprintPatternDraft.active(scene, session) == null, "no copy without Ctrl");
    h.finish(true);
    check(!h.typeInlineKey(UiKey.Value5) && session.source == source, "idle keys pass");
  }

  /** A jointed component moves on a plain drag, and Ctrl turns that live move into a copy. */
  static function slidingComponent(check:(Bool, String) -> Void):Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    if (registry.register(box("t.post", 40.0)).isErr() || registry.register(box("t.tall", 200.0)).isErr()) {
      throw "register";
    }
    final session = BlueprintAssemblySession();
    defer session.dispose();
    final opening =
      session.open('assembly "Slide" #slide {
  length_unit = "mm"
  use "post" { component = "t.post" version = "1.0.0" }
  use "tall" { component = "t.tall" version = "1.0.0" }
  component "Base" #base { of = "post" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Car" #car { of = "tall" }
  mate "Slide" #j1 {
    from = "base.top"
    to = "car.bottom"
    kind = "prismatic"
    axis = "x"
    align = "face_to_face"
    min = -100mm
    max = 100mm
    value = 0mm
  }
}',
      registry);
    if (opening is Err(e)) throw 'open $e';
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    final camera = PerspectiveCamera();
    camera.setTarget(0.0, 0.0, 0.1, 1.0);
    camera.setAngle(-Math.PI * 0.4, 0.5);
    final source = session.source;
    final a = camera.project(0.0, 0.0, 0.24, W, H) ?? throw "p";
    final b = camera.project(0.04, 0.0, 0.24, W, H) ?? throw "p";
    final homeX = session.occurrence("car")?.pose?.ox ?? throw "car";

    check(h.begin(camera, W, H, a.x, a.y), "slide begin");
    h.snapTo(0.001, false);
    h.move(b.x - a.x, b.y - a.y);
    check(h.isDraggingConstrained(), "a plain drag moves");
    check(Math.abs((session.occurrence("car")?.pose?.ox ?? homeX) - homeX) > 5.0, "the car follows");
    h.snapTo(0.001, true);
    h.move(b.x - a.x, b.y - a.y);
    check(!h.isDraggingConstrained() && !session.constrainedDragActive, "Ctrl ends the move");
    check(Math.abs((session.occurrence("car")?.pose?.ox ?? 999.0) - homeX) < 1e-6, "the original goes home");
    final spacing = BlueprintPatternDraft.active(scene, session)?.spacingMm ?? 0.0;
    check(Math.abs(spacing - 40.0) < 0.6, 'the copy is at $spacing');
    h.finish(false);
    check(BlueprintPatternDraft.active(scene, session) == null && session.source == source, "nothing written");
  }

  static function part(check:(Bool, String) -> Void):Void {
    final owner = EditorDocument("s4");
    final opened =
      HxonPartProject.openWith('part "Block" #pp01 {
  length_unit = "mm"
  output = "b1"
  block "Body" #b1 { x = 20mm y = 10mm z = 8mm }
}',
      owner, (item, _, _) -> StubScene(item));
    final part = opened.part;
    final scene = opened.scene;
    final h = PartHandles(part, scene);
    scene.select(part.objectId);
    final specs = h.copyHandles();
    check(specs.length == 3 && h.activeHandles().length == 0, 'copy handles ${specs.length}');
    if (specs.length == 0) return;
    final camera = PerspectiveCamera();
    camera.setAngle(-Math.PI / 4, 0.6);
    camera.setTarget(0.0, 0.0, 0.0, 0.18);
    final source = part.current.source;
    final proj = ViewportHandleGizmo.projectScreenArrow(specs[0].origin, specs[0].axis, 58.0, camera, 900.0, 650.0)
      ?? throw "proj";
    // Dragged backwards, a typed distance goes backwards too.
    check(h.begin(camera, 900.0, 650.0, proj.tx, proj.ty), "part begin back");
    h.move(-proj.dx * 60.0, -proj.dy * 60.0);
    for (k in [UiKey.Value3, UiKey.Value0]) _ = h.typeValue(k);
    h.finish(true);
    final back = part.featureDraft?.validSource ?? "";
    check(back.contains("direction = [-1, 0, 0]") && back.contains("count = 2") && back.contains("spacing = 30mm"),
      "typed backwards\n" + back);
    part.cancelFeature();
    // An untyped copy lands at the dragged distance.
    check(h.begin(camera, 900.0, 650.0, proj.tx, proj.ty), "part begin plain");
    h.move(proj.dx * 60.0, proj.dy * 60.0);
    h.finish(true);
    final dragged = spacingText(part.featureDraft?.validSource ?? "");
    check(dragged != "" && dragged != "3mm", "dragged spacing " + dragged);
    part.cancelFeature();

    check(h.begin(camera, 900.0, 650.0, proj.tx, proj.ty), "part begin");
    h.move(proj.dx * 60.0, proj.dy * 60.0);
    check(part.featureDraft == null && part.current.source == source, "nothing compiled in the drag");
    for (k in [UiKey.Value3, UiKey.Value0]) _ = h.typeValue(k);
    for (k in [UiKey.Backspace, UiKey.Backspace, UiKey.KpMultiply, UiKey.Value5]) _ = h.typeValue(k);
    check(h.canAccept(), "accept *5");
    h.finish(true);
    check(part.featureDraft?.validSource != null, "pattern open: " + part.sketchMessage);
    final emitted = part.featureDraft?.validSource ?? "";
    check(emitted.contains("linearPattern") && emitted.contains("count = 5") && emitted.contains("output = \"b2\""),
      "the block is emitted\n" + emitted);
    check(spacingText(emitted) == dragged, "deleted text returns to the dragged distance, not " + spacingText(emitted));
    // /5 on the open spacing handle
    check(h.beginInlineEdit(), "inline exact");
    for (_ in 0...12) _ = h.typeInlineKey(UiKey.Backspace);
    for (k in [UiKey.Value3, UiKey.Value0]) _ = h.typeInlineKey(k);
    check(h.commitInline() && h.beginInlineEdit(), "inline");
    for (_ in 0...12) _ = h.typeInlineKey(UiKey.Backspace);
    for (k in [UiKey.Slash, UiKey.Value4]) _ = h.typeInlineKey(k);
    check(h.commitInline(), "inline /4");
    check(part.applyFeature().isOk(), "apply: " + part.sketchMessage);
    check(part.current.source.contains("count = 4") && part.current.source.contains("spacing = 10mm"),
      "applied\n" + part.current.source);
    // circular span
    check(part.beginSolid("circularPattern"), "circular");
    final span = h.activeHandles().find(s -> s.id.endsWith(":span")) ?? throw "span handle";
    final repeat = span.repeat ?? throw "repeat";
    check(repeat(DraftInput.parseVcb("*5"), 30.0).isOk(), "span *5");
    check(part.featureDraft?.validSource?.contains("span = 120deg") == true, "span *5 covers four steps");
    check(repeat(DraftInput.parseVcb("/5"), 180.0).isOk() && part.applyFeature().isOk(), "span /5");
    check(part.current.source.contains("span = 180deg"), "span kept");
    h.dispose();
    part.close();
  }

  /** The authored value of the first `spacing` field, such as `30mm`. */
  static function spacingText(source:String):String {
    final parts = source.split("spacing = ");
    return parts.length < 2 ? "" : parts[1].split(" ")[0];
  }
}
