package tests;

import app.Main.ReferenceEditorApp;
import app.ui.EditorPerspectiveViewport;
import app.workbench.EditorHostServices;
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
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import machinekit.recipe.ui.RecipeProject;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import simkit.ui.JointHandles;
import std.fs.Files;
import std.fs.TempDir;
import tests.PrismaticJointTests.check;
import tests.PrismaticJointTests.cylinder;
import tests.PrismaticJointTests.load;
import tests.PrismaticJointTests.rejects;

/** Travel limits, removal and viewport dragging of prismatic and revolute joints. */
@:access(app.ui.EditorPerspectiveViewport)
@:access(simkit.ui.JointHandles) class JointControlTests {
  static function jointed(pair:String, lug:String, prismatic:Bool):RecipeDocument {
    final project = RecipeProject("picks", load(pair, lug));
    defer project.close();
    final constrained = project.current.source.constrainCylinders(cylinder(project, "c2"),
      cylinder(project, "c1")).unwrap();
    final posed = RecipeProject("constrained", constrained);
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
    final project = RecipeProject("limits", bounded);
    defer project.close();
    final view = project.current.assembly ?? throw Exception("Missing view");
    final published = view.definition().joints[0];
    check(Math.abs((published.limits.lower ?? 0) + 20 * scale) < 1e-12
      && Math.abs((published.limits.upper ?? 0) - 500 * scale) < 1e-12, "Published limits");
    final driven = AssemblyState(view.definition(), view.state());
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
    final away = RecipeProject("away", limited(moved, 30, 50));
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
    final project = RecipeProject("removal", moved);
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
    final zero = RecipeProject("zero", JointControls.setValue(source, joint(source), 0).unwrap());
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
    final project = RecipeProject("driven", source);
    defer project.close();
    final block = source.document.roots[0].children.find(block -> block.kind == "placement"
      && block.field("member")?.expression.match(Text("c1")) == true)
      ?? throw Exception("Missing placement of #c1");
    final text = source.document.setField(block, axis, "5mm * 2").unwrap().source;
    final formula = load(text, lug);
    final moved = JointControls.setValue(formula, joint(formula), 7).unwrap();
    final posed = RecipeProject("driven pose", moved);
    defer posed.close();
    final at = posed.current.placementPose("c1");
    rejects(JointControls.remove(moved, joint(moved), at, false), "drives its placement");
    check(JointControls.remove(moved, joint(moved), at, true).unwrap().document.source.contains("5mm * 2"),
      "Reset lost the formula");
  }

  /** `source` with `rows` added, linking a second part document #b2: the lug with a shorter reach. */
  static function linked(source:RecipeDocument, lug:String, rows:String):RecipeDocument {
    final resized = lug.replace("length = 60mm", "length = 40mm");
    check(resized != lug, "The lug was not resized");
    return RecipeDocument.loadRegistered(std.document.Document.parse(source.document.source.replace("version = 1\n",
      'version = 1\n$rows\n')).unwrap(), [
        "b1" => lug,
        "b2" => resized
      ]).unwrap();
  }

  static function world(project:RecipeProject, id:String):AssemblyFrame
    return PlacementFrames.toAssemblyFrame(project.current.placementPose(id));

  /** `child` sits at x = 20mm, yaw = 30deg in the frame of `parent`. */
  static function offset(parent:AssemblyFrame, child:AssemblyFrame, message:String):Void {
    final cos = Math.cos(Math.PI / 6);
    final sin = Math.sin(Math.PI / 6);
    for (point in [[0.0, 0.0, 0.0], [100.0, 0.0, 0.0], [0.0, 100.0, 0.0]]) {
      final p = materia.assembly.AssemblyFrames.transformPoint(child, point[0], point[1], point[2]);
      final q = materia.assembly.AssemblyFrames.transformPoint(parent,
        20 + point[0] * cos - point[1] * sin, point[0] * sin + point[1] * cos, point[2]);
      check(Math.abs(p.x - q.x) < 1e-4 && Math.abs(p.y - q.y) < 1e-4 && Math.abs(p.z - q.z) < 1e-4, message);
    }
  }

  /** A published consumer carries seed-local copies and attached parts exactly as reevaluating the recipe does. */
  static function followers(source:RecipeDocument, lug:String, scale:Float):Void {
    final patterned = linked(source, lug,
      '
      linkedPart "Follower" #c3 { document = "b2" }
      placement #d9 { member = "c3" parent = "c1" x = 20mm yaw = 30deg }
      linkedPart "Tail" #c4 { document = "b1" }
      placement #d10 { member = "c4" parent = "c3" x = 20mm yaw = 30deg }
      linearPattern "Row" #f9 { seed = "c1" space = "seed" count = 2 dx = 5mm }
      circularPattern "Ring" #f8 { seed = "c1" space = "seed" count = 4 angle = 90deg centerX = 20mm suppress = [2] }
      linearPattern "Branch" #f7 { seed = "c3" space = "seed" count = 2 dy = 15mm }');
    check(patterned.placementParent("c3") == "c1" && patterned.placementParent("c4") == "c3"
      && patterned.placementParent("c1") == null, "Placement parents");
    for (id in ["c3", "c4"]) {
      for (axis in ["x", "y", "z", "roll", "pitch", "yaw"])
        check(patterned.placementValue(id, axis) == null, 'Attached #$id has a world $axis');
    }
    final bounded = limited(patterned, -20, 500);
    final control = joint(bounded);
    final project = RecipeProject("followers", bounded);
    defer project.close();
    final view = project.current.assembly ?? throw Exception("Missing view");
    final ids = [for (entry in view.occurrences()) entry.occurrenceId];
    check(ids.contains("f9/1") && ids.contains("f8/1") && ids.contains("f8/3") && !ids.contains("f8/2")
      && ids.contains("f7/1"),
      "Follower identity: " + ids.join(","));
    final driven = AssemblyState(view.definition(), view.state());
    for (value in [125.0, -20.0, 500.0]) {
      driven.setJoint(control.id, value * scale);
      final posed = RecipeProject("followers pose", JointControls.setValue(bounded, control, value).unwrap());
      defer posed.close();
      for (id in ["c1", "c3", "c4", "f9/1", "f8/1", "f8/3", "f7/1"]) {
        same(driven.worldPose(id), world(posed, id),
          'Published #$id at $value');
      }
      offset(world(posed, "c1"), world(posed, "c3"), 'Follower left its parent at $value');
      offset(world(posed, "c3"), world(posed, "c4"), 'Tail left its parent at $value');
      // A copy seeded on an attached follower steps in that follower's frame.
      same(world(posed, "f7/1"), materia.assembly.AssemblyFrames.compose(world(posed, "c3"),
        AssemblyFrame(0, 15, 0, 0, 0, 0, 1)), 'Branch left its seed at $value');
    }
  }

  static function refused(project:RecipeProject, id:String, parent:String):Void {
    final source = project.current.source;
    final count = project.document.history.undoCount;
    if (project.reparentPlacement(source, id, parent) is Ok(_)) throw Exception('Attached #$id to #$parent');
    check(project.current.source == source && project.document.history.undoCount == count,
      "A refused attachment edited the source");
  }

  /** Attaching and detaching keep the current world pose, each as one edit. */
  static function reparenting(source:RecipeDocument, lug:String):Void {
    final free = linked(source, lug,
      '
      linkedPart "Follower" #c3 { document = "b2" }
      placement #d9 { member = "c3" x = 50mm z = 13mm yaw = 30deg }
      linkedPart "Tail" #c4 { document = "b1" }');
    final project = RecipeProject("reparent", free);
    defer project.close();
    final before = world(project, "c3");
    check(project.reparentPlacement(free, "c3", "c1").unwrap(), "Attachment rejected");
    final attached = project.current.source;
    same(world(project, "c3"), before, "Attaching moved the part");
    check(attached.placementParent("c3") == "c1" && attached.placementValue("c3", "x") == null
      && attached.document.source.contains("// authored note"), "Attachment");
    check(project.document.undo() && project.current.source == free && project.document.redo(),
      "Attaching is one edit");

    // Detach away from the pose at which the part was attached.
    final current = project.current.source;
    check(project.apply(current, JointControls.setValue(current, joint(current), 40)).unwrap(), "Move rejected");
    final moved = project.current.source;
    final carried = world(project, "c3");
    check(project.reparentPlacement(moved, "c3", null).unwrap(), "Detachment rejected");
    final detached = project.current.source;
    same(world(project, "c3"), carried, "Detaching moved the part");
    check(detached.placementParent("c3") == null && detached.placementValue("c3", "x") != null, "Detachment");
    check(project.document.undo() && project.current.source == moved, "Detaching is one edit");

    check(project.reparentPlacement(moved, "c4", "c3").unwrap(), "Chain rejected");
    refused(project, "c3", "c3");
    refused(project, "c3", "c4");
    final chain = project.current.source;
    check(machinekit.authoring.LinkedAssemblyEdit.removePart(chain, "c3").isErr()
      && machinekit.authoring.LinkedPartSuppression.set(chain, "c3", true).isErr(),
      "An attachment lost its parent");
    check(chain.constrainFace("c4", "c2", "z", 1, 0).isErr(), "Face mate replaced an attachment");

    final constrained = RecipeProject("face", free.constrainFace("c4", "c2", "z", 1, 0).unwrap());
    defer constrained.close();
    refused(constrained, "c4", "c1");

    final formula = RecipeProject("formula", linked(source, lug,
      '
      linkedPart "Follower" #c3 { document = "b2" }
      placement #d9 { member = "c3" x = 25mm * 2 }'));
    defer formula.close();
    refused(formula, "c3", "c1");
  }

  /** Real pointer and key events through the editor's viewport. */
  static function drag(directory:String, manifest:String, fonts:FontCollection, _prismatic:Bool, patterned:Bool):Void {
    TestEventRuntime.withEvents(events -> {
      final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
      defer editor.dispose();
      final frame = LayoutFrame(1320, 1800);
      editor.documents.requestOpenPath(manifest);
      final session = editor.session;
      final project = session.mechanical ?? throw Exception("Assembly did not open");
      editor.submit(frame);
      session.scene.select("recipe:c1");
      final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
      final viewport = EditorPerspectiveViewport("joint-drag", session.scene,
        UiHostContext.detached(fonts, events, () -> {}), style);
      defer viewport.dispose();
      // The same attachment the editor shell makes for its viewport.
      _ = EditorHostServices.recipeViewportFor(viewport);
      app.core.workbench.DocumentDomain.WorkbenchDomains.active(session.workbenches(), session)
        ?.attachViewportHandles(session, viewport, session.scene);
      final ui = UiContext(null, fonts);
      final viewportFrame = LayoutFrame(800, 600);
      final root = ui.submit(viewport.view(), viewportFrame);
      viewport.frameSelected();
      viewport.setPlacementOptions(false, 0.01, true);
      ui.submit(viewport.view(), viewportFrame);
      final bounds = UiQuery.require(root, "Scene perspective GPU view", AccessibilityRole.Image).globalBounds();
      viewport.viewportWidth = bounds.width;
      viewport.viewportHeight = bounds.height;
      viewport.renderedWidth = bounds.width.toInt();
      viewport.renderedHeight = bounds.height.toInt();
      check(viewport.parameters != null, "No viewport handles");

      final initial = project.current.source;
      final handles = JointHandles(session, _ -> {});
      defer handles.dispose();
      /** Screen point of the handle after moving it by `by` millimetres or degrees from where it is grabbed. */
      function at(by:Float):{x:Float, y:Float} {
        final control = joint(project.current.source);
        final axis = handles.axisOf(control) ?? throw Exception("Missing joint axis");
        final item = session.scene.object("recipe:c1") ?? throw Exception("Missing part");
        final center = [item.x, item.y, item.z];
        final camera = viewport.camera;
        var point:Array<Float>;
        final anchor = JointHandles.onLine(axis, center);
        final scale = JointHandles.pixel(camera, bounds.height, anchor);
        if (control.prismatic) {
          point = JointHandles.onLine(axis, center, 60 * scale + by / 1000);
        }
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
          ?? throw Exception("Handle behind the camera");
        return {x: bounds.x + screen.x, y: bounds.y + screen.y};
      }
      function value():Float return joint(project.current.source).value;
      final moving = patterned ? ["c1", "f9/1", "c4"] : ["c1"];
      function relevant(a:String, b:String):Bool return moving.contains(a) || moving.contains(b);
      function preview(id:String) {
        final poses = viewport.editPoses;
        if (poses == null) throw Exception("Missing joint preview");
        for (pose in poses) {
          if (pose.id == "recipe:" + id) return pose;
        }
        throw Exception("Missing preview of #" + id);
      }
      function previewReport() {
        // Dependents are solved only once the drag pauses.
        if (patterned) std.time.Clock.sleep(0.12);
        viewport.preparePresentationFrame();
        final report = RecipeSessionState.placementReport(session)
          ?? throw Exception("No live joint interference report");
        check(report.complete() && report.checkedPairs == (patterned ? 9 : 2)
          && report.interfering.exists(pair -> pair.a == "c1" && pair.b == "c3"), "Missing joint overlap");
        viewport.preparePresentationFrame();
        check(RecipeSessionState.placementReport(session) == report, "Repeated an unchanged joint check");
        for (id in moving) preview(id);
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
      check(RecipeSessionState.placementReport(session) == null && viewport.editPoses == null && !viewport.dragging()
        && project.current.source == initial
        && session.document.history.undoCount == history, "Cancel left an edit");

      // Compare the displayed motion of an off-axis point to the accepted CAD placement.
      function marker(id:String) {
        final plane = project.current.placementPose(id).location.plane;
        return plane.origin.add(plane.xDirection.scale(10));
      }
      final offsets = [for (id in moving) {
        final point = marker(id);
        final body = session.scene.object("recipe:" + id) ?? throw Exception("Missing joint child #" + id);
        spatialkit.Vec3(point.x / 1000 - body.x, point.y / 1000 - body.y, point.z / 1000 - body.z);
      }];
      // Release: one edit.
      ui.pointerDown(grab.x, grab.y, 0);
      ui.pointerMove(target.x, target.y);
      final live = previewReport();
      final shown = [for (i in 0...moving.length) {
        final visual = preview(moving[i]);
        spatialkit.Transform3.fromArrays(visual.position, visual.rotation).transformPointVec(offsets[i]);
      }];
      ui.pointerUp(target.x, target.y, 0);
      check(RecipeSessionState.placementReport(session) == null, "Commit left preview interference");
      final accepted = session.checkInterference();
      final expected = accepted.interfering.filter(pair -> relevant(pair.a, pair.b));
      check(accepted.complete() && expected.length == live.interfering.length,
        "Joint preview and commit interfere differently");
      for (pair in live.interfering) {
        check(expected.exists(other -> ((other.a == pair.a && other.b == pair.b)
          || (other.a == pair.b && other.b == pair.a))
          && Math.abs(other.volume - pair.volume) < 0.01), "Joint preview volume: " + pair.a + " " + pair.b);
      }
      for (i in 0...moving.length) {
        final committed = marker(moving[i]);
        check(shown[i].scale(1000).sub(spatialkit.Vec3(committed.x, committed.y, committed.z)).length() < 1e-5,
          "Joint preview and commit disagree on #" + moving[i]);
      }
      check(Math.abs(value() - 10) < 0.2 && session.document.history.undoCount == history + 1
        && viewport.editPoses == null && session.placementError == null, "Release: " + value() + " "
        + session.placementError);
      check(session.document.undo() && project.current.source == initial && session.document.redo(), "Undo");

      // Clamp at an authored limit.
      final released = project.current.source;
      final bounded = limited(released, -5, value() + 4);
      check(project.apply(released, Ok(bounded)).unwrap(), "Limits rejected");
      ui.submit(viewport.view(), viewportFrame);
      var from = at(0), to = at(30);
      ui.pointerDown(from.x, from.y, 0);
      ui.pointerMove(to.x, to.y);
      ui.pointerUp(to.x, to.y, 0);
      check(value() == joint(bounded).upper, "Clamp: " + value());

      // An edit under a drag drops it without history.
      ui.submit(viewport.view(), viewportFrame);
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
      ui.submit(viewport.view(), viewportFrame);
      final control = joint(reverted);
      final key = control.prismatic ? "position" : "angle", unit = control.prismatic ? "mm" : "deg";
      final block = reverted.document.byId(control.id) ?? throw Exception("Missing joint block");
      final formula = RecipeDocument.load(reverted.binding,
        reverted.document.setField(block, key, '${control.value}$unit * 1').unwrap().source).unwrap();
      check(project.apply(reverted, Ok(formula)).unwrap(), "Formula");
      ui.submit(viewport.view(), viewportFrame);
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
    final slide = jointed(pair, lug, true);
    final turn = jointed(pair, lug, false);
    limits(slide, lug, 1);
    limits(turn, lug, Math.PI / 180);
    removal(slide, lug);
    removal(turn, lug);
    drivenPlacement(slide, lug);
    followers(slide, lug, 1);
    followers(turn, lug, Math.PI / 180);
    reparenting(slide, lug);
    reparenting(turn, lug);

    // Bounded rotary joints keep accumulated turns.
    final wound = JointControls.setValue(turn, joint(turn), 400).unwrap();
    final bounded = RecipeProject("wound", limited(wound, 0, 720));
    defer bounded.close();
    final view = bounded.current.assembly ?? throw Exception("Missing view");
    check(Math.abs(AssemblyState(view.definition(), view.state()).joint(joint(wound).id)
      - 400 * Math.PI / 180) < 1e-9, "Lost a turn");

    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    for (source in [slide, turn]) {
      for (patterned in [false, true]) {
        scoped var temp = TempDir.create().unwrap();
        final directory = Files.canonical(temp.path).unwrap().toString();
        final manifest = directory + "/pair.project.hxon";
        Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
          .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
          .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
        Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
        // The stationary obstacle overlaps the moving lug at both test coordinates and clears its parent.
        final row = patterned
          ? '
        linkedPart "Tool" #c4 { document = "b1" }
        placement #d4 { member = "c4" parent = "c1" x = 70mm yaw = 45deg }
        linearPattern "Row" #f9 { seed = "c1" space = "seed" count = 2 dx = 5mm }'
          : "";
        final fixture = source.document.source.replace("version = 1",
          'version = 1
        linkedPart "Obstacle" #c3 { document = "b1" }
        placement #d3 { member = "c3" x = 50mm z = 13mm }
        $row');
        Files.writeText(directory + "/pair.hxon", fixture).unwrap();
        drag(directory, manifest, fonts, joint(source).prismatic, patterned);
      }
    }
  }
}
