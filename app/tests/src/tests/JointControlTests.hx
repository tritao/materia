package tests;

import app.EditorPerspectiveViewport;
import app.JointHandles;
import app.Main.ReferenceEditorApp;
import app.RecipeProject;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import machinekit.authoring.JointControls;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.fs.Files;
import std.fs.TempDir;
import tests.PrismaticJointTests.check;
import tests.PrismaticJointTests.cylinder;
import tests.PrismaticJointTests.load;
import tests.PrismaticJointTests.rejects;

/** Travel limits, removal and viewport dragging of prismatic and revolute joints. */
@:access(app.EditorPerspectiveViewport)
@:access(app.JointHandles) @:access(machinekit.authoring.RecipeDocument) class JointControlTests {
  static function jointed(pair:String, lug:String, prismatic:Bool):RecipeDocument {
    final project = new RecipeProject("picks", load(pair, lug));
    defer project.close();
    final constrained = project.current.source.constrainCylinders(cylinder(project, "c2"),
      cylinder(project, "c1")).unwrap();
    final posed = new RecipeProject("constrained", constrained);
    defer posed.close();
    final mate = constrained.coaxialMates()[0];
    final source = prismatic ? constrained.setTwist(mate, 30).unwrap()
      : constrained.setOffset(mate, 3, posed.current.placementPose("c1")).unwrap();
    final made = prismatic ? source.makePrismatic(source.coaxialMates()[0]).unwrap()
      : source.makeRevolute(source.coaxialMates()[0]).unwrap();
    return load(made.document.source.replace("version = 1\n", "version = 1\n  // authored note\n"), lug);
  }

  static function joint(source:RecipeDocument):JointControl return JointControls.all(source)[0];

  static function pose(project:RecipeProject):AssemblyFrame
    return PlacementFrames.toAssemblyFrame(project.current.placementPose("c1"));

  static function same(a:AssemblyFrame, b:AssemblyFrame, message:String):Void {
    for (point in [[0.0, 0.0, 0.0], [100.0, 0.0, 0.0], [0.0, 100.0, 0.0]]) {
      final p = materia.assembly.AssemblyFrames.transformPoint(a, point[0], point[1], point[2]);
      final q = materia.assembly.AssemblyFrames.transformPoint(b, point[0], point[1], point[2]);
      check(Math.abs(p.x - q.x) < 1e-4 && Math.abs(p.y - q.y) < 1e-4 && Math.abs(p.z - q.z) < 1e-4, message);
    }
  }

  static function limited(source:RecipeDocument, lower:Null<Float>, upper:Null<Float>):RecipeDocument {
    final low = JointControls.setLimit(source, joint(source), "lower", lower).unwrap();
    return JointControls.setLimit(low, joint(low), "upper", upper).unwrap();
  }

  static function limits(source:RecipeDocument, lug:String, scale:Float):Void {
    final bounded = limited(source, -20, 500);
    final control = joint(bounded);
    check(control.lower == -20 && control.upper == 500 && bounded.document.source.contains("// authored note"),
      "Limits");
    final project = new RecipeProject("limits", bounded);
    defer project.close();
    final view = project.current.assembly ?? throw new Exception("Missing view");
    final published = view.definition().joints[0];
    check(Math.abs((published.limits.lower ?? 0) + 20 * scale) < 1e-12
      && Math.abs((published.limits.upper ?? 0) - 500 * scale) < 1e-12, "Published limits");
    final driven = new AssemblyState(view.definition(), view.state());
    var refused = false;
    try driven.setJoint(published.id, 501 * scale) catch (_:Exception) refused = true;
    check(refused, "A consumer passed a published limit");

    rejects(JointControls.setValue(bounded, control, 501), "outside its travel limits");
    rejects(JointControls.setLimit(bounded, control, "lower", 1), "never move a part");
    rejects(JointControls.setLimit(bounded, control, "upper", -30), "below the upper limit");
    rejects(JointControls.setLimit(bounded, control, "upper", Math.NaN), "finite");
    final cleared = limited(bounded, null, null);
    check(joint(cleared).lower == null && joint(cleared).upper == null
      && cleared.document.source.contains("// authored note"), "Limit removal");

    // A range which excludes the joint zero still publishes a valid default.
    final moved = JointControls.setValue(source, joint(source), 40).unwrap();
    final away = new RecipeProject("away", limited(moved, 30, 50));
    defer away.close();
    check(away.current.assembly != null, "Range away from zero");

    final formula = load(bounded.document.source.replace(scale == 1 ? "upper = 500mm" : "upper = 500deg",
      scale == 1 ? "upper = 250mm * 2" : "upper = 250deg * 2"), lug);
    check(joint(formula).upper == 500 && !JointControls.editableLimit(formula, joint(formula), "upper"),
      "Formula limit");
    rejects(JointControls.setLimit(formula, joint(formula), "upper", 600), "expression");
    check(JointControls.setLimit(formula, joint(formula), "lower", -10).unwrap().document.source.contains("* 2"),
      "Lost the formula");
  }

  static function removal(source:RecipeDocument, lug:String):Void {
    final mateId = joint(source).mate.id;
    final moved = JointControls.setValue(source, joint(source), 25).unwrap();
    final project = new RecipeProject("removal", moved);
    defer project.close();
    final before = pose(project);
    final placement = project.current.placementPose("c1");

    final kept = JointControls.remove(moved, joint(moved), placement, false).unwrap();
    check(JointControls.all(kept).length == 0 && kept.coaxialMates()[0].id == mateId
      && kept.document.source.contains("// authored note"), "Removal dropped more than the joint");
    check(project.apply(moved, Ok(kept)).unwrap(), "Removal rejected");
    same(pose(project), before, "Removal moved the part");
    check(project.document.undo() && project.current.source == moved, "Removal is one edit");

    final reset = JointControls.remove(moved, joint(moved), placement, true).unwrap();
    final zero = new RecipeProject("zero", JointControls.setValue(source, joint(source), 0).unwrap());
    defer zero.close();
    check(project.apply(moved, Ok(reset)).unwrap(), "Reset rejected");
    same(pose(project), pose(zero), "Reset is not the joint zero");

    final key = joint(source).prismatic ? "position = 25mm" : "angle = 25deg";
    final formula = load(moved.document.source.replace(key, key.replace("25", "5 * 5")), lug);
    rejects(JointControls.remove(formula, joint(formula), placement, false), "driven by an expression");
  }

  /** A prismatic travel coordinate written as a formula cannot absorb the position. */
  static function drivenPlacement(source:RecipeDocument, lug:String):Void {
    final axis = joint(source).mate.axis;
    final project = new RecipeProject("driven", source);
    defer project.close();
    final block = source.document.roots[0].children.find(block -> block.kind == "placement"
      && block.field("member")?.expression.match(Text("c1")) == true)
      ?? throw new Exception("Missing placement of #c1");
    final text = source.document.setField(block, axis, "5mm * 2").unwrap().source;
    final formula = load(text, lug);
    final moved = JointControls.setValue(formula, joint(formula), 7).unwrap();
    final posed = new RecipeProject("driven pose", moved);
    defer posed.close();
    final at = posed.current.placementPose("c1");
    rejects(JointControls.remove(moved, joint(moved), at, false), "drives its placement");
    check(JointControls.remove(moved, joint(moved), at, true).unwrap().document.source.contains("5mm * 2"),
      "Reset lost the formula");
  }

  /** Real pointer and key events through the editor's viewport. */
  static function drag(directory:String, manifest:String, fonts:FontCollection, prismatic:Bool):Void {
    TestEventRuntime.withEvents(events -> {
      final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
      defer editor.dispose();
      final frame = new LayoutFrame(1320, 1800);
      editor.documents.requestOpenPath(manifest);
      final session = editor.session;
      final project = session.mechanical ?? throw new Exception("Assembly did not open");
      editor.submit(frame);
      session.scene.select("recipe:c1");
      final style = new LayoutStyle();
      style.width = LayoutAxis.grow();
      style.height = LayoutAxis.grow();
      final viewport = new EditorPerspectiveViewport("joint-drag", session.scene,
        UiHostContext.detached(fonts, events, () -> {}), style);
      defer viewport.dispose();
      // The same attachment the editor shell makes for its viewport.
      new app.editor.RecipeDomain().attachViewportHandles(session, viewport, session.scene);
      final ui = new UiContext(null, fonts);
      final viewportFrame = new LayoutFrame(800, 600);
      final root = ui.submit(viewport, viewportFrame);
      viewport.frameSelected();
      viewport.setPlacementOptions(false, 0.01, true);
      ui.submit(viewport, viewportFrame);
      final bounds = UiQuery.require(root, "Scene perspective GPU view", AccessibilityRole.Image).globalBounds();
      viewport.viewportWidth = bounds.width;
      viewport.viewportHeight = bounds.height;
      viewport.renderedWidth = bounds.width.toInt();
      viewport.renderedHeight = bounds.height.toInt();
      check(viewport.parameters != null, "No viewport handles");

      final initial = project.current.source;
      final handles = new JointHandles(session, project, _ -> {});
      defer handles.dispose();
      /** Screen point of the handle after moving it by `by` millimetres or degrees from where it is grabbed. */
      function at(by:Float):{x:Float, y:Float} {
        final control = joint(project.current.source);
        final axis = handles.axisOf(control) ?? throw new Exception("Missing joint axis");
        final item = session.scene.object("recipe:c1") ?? throw new Exception("Missing part");
        final center = [item.x, item.y, item.z];
        final camera = viewport.camera;
        var point:Array<Float>;
        final anchor = JointHandles.onLine(axis, center);
        final scale = JointHandles.pixel(camera, bounds.height, anchor);
        if (control.prismatic) point = JointHandles.onLine(axis, center, 60 * scale + by / 1000);
        else {
          final d = axis.direction;
          final side = JointHandles.cross(d, Math.abs(d[2]) < 0.9 ? [0.0, 0.0, 1.0] : [1.0, 0.0, 0.0]);
          final length = Math.sqrt(JointHandles.dot(side, side));
          final u = [for (value in side) value / length], v = JointHandles.cross(d, u);
          final angle = Math.PI / 4 + by * Math.PI / 180;
          point = [for (k in 0...3) anchor[k]
            + 68 * scale * (u[k] * Math.cos(angle) + v[k] * Math.sin(angle))];
        }
        final screen = camera.project(point[0], point[1], point[2], bounds.width, bounds.height)
          ?? throw new Exception("Handle behind the camera");
        return {x: bounds.x + screen.x, y: bounds.y + screen.y};
      }
      function value():Float return joint(project.current.source).value;
      function previewReport() {
        viewport.preparePresentationFrame();
        final report = session.placementReport ?? throw new Exception("No live joint interference report");
        check(report.complete() && report.checkedPairs == 2
          && report.interfering.exists(pair -> pair.a == "c1" && pair.b == "c3"), "Missing joint overlap");
        viewport.preparePresentationFrame();
        check(session.placementReport == report, "Repeated an unchanged joint check");
        return report;
      }
      final history = session.document.history.undoCount;
      final grab = at(0), target = at(10);

      // Preview, then Escape: nothing is written.
      ui.pointerDown(grab.x, grab.y, 0);
      check(viewport.dragging(), "The handle did not capture the pointer");
      ui.pointerMove(target.x, target.y);
      check(viewport.editPoses != null && project.current.source == initial
        && session.document.history.undoCount == history, "Preview wrote the source");
      previewReport();
      ui.key(UiEventKind.KeyDown, UiKey.Escape);
      ui.pointerUp(target.x, target.y, 0);
      check(session.placementReport == null && viewport.editPoses == null && !viewport.dragging()
        && project.current.source == initial
        && session.document.history.undoCount == history, "Cancel left an edit");

      // Compare the displayed motion of an off-axis point to the accepted CAD placement.
      final beforePlane = project.current.placementPose("c1").location.plane;
      final marker = beforePlane.origin.add(beforePlane.xDirection.scale(10));
      final body = session.scene.object("recipe:c1") ?? throw new Exception("Missing joint child");
      final offset = new spatialkit.Vec3(marker.x / 1000 - body.x, marker.y / 1000 - body.y, marker.z / 1000 - body.z);
      // Release: one edit.
      ui.pointerDown(grab.x, grab.y, 0);
      ui.pointerMove(target.x, target.y);
      final live = previewReport();
      final visual = (viewport.editPoses ?? throw new Exception("Missing joint preview"))[0];
      final shown = spatialkit.Transform3.fromArrays(visual.position, visual.rotation).transformPointVec(offset);
      ui.pointerUp(target.x, target.y, 0);
      check(session.placementReport == null, "Commit left preview interference");
      final accepted = session.checkInterference();
      check(accepted.complete() && accepted.interfering.length == live.interfering.length,
        "Joint preview and commit interfere differently");
      for (pair in live.interfering) check(accepted.interfering
        .exists(other -> ((other.a == pair.a && other.b == pair.b) || (other.a == pair.b && other.b == pair.a))
        && Math.abs(other.volume - pair.volume) < 0.01), "Joint preview volume: " + pair.a + " " + pair.b);
      final afterPlane = project.current.placementPose("c1").location.plane;
      final committed = afterPlane.origin.add(afterPlane.xDirection.scale(10));
      check(shown.scale(1000).sub(new spatialkit.Vec3(committed.x, committed.y, committed.z)).length() < 1e-5,
        "Joint preview and commit disagree");
      check(Math.abs(value() - 10) < 0.2 && session.document.history.undoCount == history + 1
        && viewport.editPoses == null && session.placementError == null, "Release: " + value() + " "
        + session.placementError);
      check(session.document.undo() && project.current.source == initial && session.document.redo(), "Undo");

      // Clamp at an authored limit.
      final released = project.current.source;
      final bounded = limited(released, -5, value() + 4);
      check(project.apply(released, Ok(bounded)).unwrap(), "Limits rejected");
      ui.submit(viewport, viewportFrame);
      var from = at(0), to = at(30);
      ui.pointerDown(from.x, from.y, 0);
      ui.pointerMove(to.x, to.y);
      ui.pointerUp(to.x, to.y, 0);
      check(value() == joint(bounded).upper, "Clamp: " + value());

      // An edit under a drag drops it without history.
      ui.submit(viewport, viewportFrame);
      from = at(0);
      to = at(-6);
      ui.pointerDown(from.x, from.y, 0);
      check(viewport.dragging(), "Missing handle after clamp");
      check(session.document.undo(), "Undo under a drag");
      final reverted = project.current.source;
      final count = session.document.history.undoCount;
      ui.pointerMove(to.x, to.y);
      ui.pointerUp(to.x, to.y, 0);
      check(project.current.source == reverted && session.document.history.undoCount == count
        && viewport.editPoses == null, "A stale drag edited the source");

      // Expression-driven coordinates have no handle.
      ui.submit(viewport, viewportFrame);
      final control = joint(reverted);
      final key = control.prismatic ? "position" : "angle", unit = control.prismatic ? "mm" : "deg";
      final block = reverted.document.byId(control.id) ?? throw new Exception("Missing joint block");
      final formula = RecipeDocument.validate(reverted.binding,
        reverted.document.setField(block, key, '${control.value}$unit * 1').unwrap()).unwrap();
      check(project.apply(reverted, Ok(formula)).unwrap(), "Formula");
      ui.submit(viewport, viewportFrame);
      from = at(0);
      ui.pointerDown(from.x, from.y, 0);
      check(!viewport.dragging(), "Captured an expression-driven joint");
      ui.pointerUp(from.x, from.y, 0);

      // Inspector removal keeps the pose.
      check(session.document.undo() && project.current.source == reverted, "Undo formula");
      session.scene.select("recipe:c1");
      final inspector = editor.submit(frame);
      final before = pose(project);
      UiQuery.click(editor.ui, UiQuery.require(inspector, "Remove joint, keep pose"));
      check(JointControls.all(project.current.source).length == 0
        && project.current.source.coaxialMates().length == 1, "Inspector removal: " + session.placementError);
      same(pose(project), before, "Inspector removal moved the part");
      return null;
    });
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final slide = jointed(pair, lug, true), turn = jointed(pair, lug, false);
    limits(slide, lug, 1);
    limits(turn, lug, Math.PI / 180);
    removal(slide, lug);
    removal(turn, lug);
    drivenPlacement(slide, lug);

    // Bounded rotary joints keep accumulated turns.
    final wound = JointControls.setValue(turn, joint(turn), 400).unwrap();
    final bounded = new RecipeProject("wound", limited(wound, 0, 720));
    defer bounded.close();
    final view = bounded.current.assembly ?? throw new Exception("Missing view");
    check(Math.abs(new AssemblyState(view.definition(), view.state()).joint(joint(wound).id)
      - 400 * Math.PI / 180) < 1e-9, "Lost a turn");

    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    for (source in [slide, turn]) {
      scoped var temp = TempDir.create().unwrap();
      final directory = Files.canonical(temp.path).unwrap().toString();
      final manifest = directory + "/pair.project.hxon";
      Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
        .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
        .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
      Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
      // The stationary obstacle overlaps the moving lug at both test coordinates and clears its parent.
      final fixture = source.document.source.replace("version = 1",
        'version = 1
        linkedPart "Obstacle" #c3 { document = "b1" }
        placement #d3 { member = "c3" x = 50mm z = 13mm }');
      Files.writeText(directory + "/pair.hxon", fixture).unwrap();
      drag(directory, manifest, fonts, joint(source).prismatic);
    }
  }
}
