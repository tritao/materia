import app.core.ui.PerspectiveCamera;
import cadkit.parametric.FaceTopologyQuery;
import componentkit.ComponentRegistry;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import projectkit.authoring.PurePartComponent;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintContextBar;
import simkit.blueprint.ui.BlueprintInContextEdit;
import simkit.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import simkit.blueprint.ui.BlueprintScene;
import simkit.blueprint.ui.BlueprintViewportHandles;
import spatialkit.SpatialInference3D.InferenceKind;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Vec3;

/** Size and volume (mm) of an occurrence's compiled solid. */
private typedef Measured = {
  final height:Float;
  final top:Float;
  final volume:Float;
}

/** Editing a part inside its assembly, through the real session, kernel and viewport handles. */
class InContextEditTests {
  static inline final W = 1000.0;
  static inline final H = 800.0;
  static inline final BLOCK = "t.block";

  static final blockSource =
    'part "Block" #p0 {
  length_unit = "mm"
  block "Body" #b1 { x = 60mm y = 60mm z = 20mm }
}
';
  static final towerSource =
    'part "Tower" #p0 {
  length_unit = "mm"
  block "Body" #b1 { x = 40mm y = 40mm z = 50mm }
  hole "Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 16mm }
  port "mount" { kind = "cadkit.frame" anchor = "datum" x = 15mm y = 0mm z = 50mm }
}
';
  // `t1` is `p1` moved by (0, 80, 10) and turned with it; `t2` lies on its side.
  static final assemblySource =
    'assembly "Cell" #cell {
  length_unit = "mm"
  use "block" { component = "t.block" version = "1.0.0" }
  use "tower" { component = "t.tower" version = "1.0.0" }
  use "post" { component = "t.post" version = "1.0.0" }
  component "Block" #p1 { of = "block" grounded = true x = 100mm y = 0mm z = 5mm yaw = 90deg }
  component "Tower" #t1 { of = "tower" grounded = true x = 100mm y = 80mm z = 15mm yaw = 120deg }
  component "Lying" #t2 { of = "tower" grounded = true x = 130mm y = -120mm z = 5mm roll = 90deg }
  component "Post" #c1 { of = "post" grounded = true x = -100mm y = 0mm z = 0mm }
  pattern "Grid" #g1 { kind = "linear" source = "p1" count = 3 spacing = 100mm axis = [1, 0, 0] }
}
';

  static function value<T>(result:Result<T, String>, what:String):T return switch result {
    case Ok(found): found;
    case Err(reason): throw '$what: $reason';
  };

  static function open():BlueprintAssemblySession {
    final registry = ComponentRegistry();
    for (id => source in [BLOCK => blockSource, "t.tower" => towerSource])
      _ = value(registry.register(value(PurePartComponent.describe(id, source), id)).mapErr(e -> '$e'), id);
    _ = value(registry.register(MoveCopyGestureTests.box("t.post", 40.0)).mapErr(e -> '$e'), "post");
    final session = BlueprintAssemblySession();
    _ = value(session.open(assemblySource, registry).mapErr(e -> '$e'), "open");
    return session;
  }

  static function measure(session:BlueprintAssemblySession, id:String):Measured {
    final shape = (session.compiled(id) ?? throw 'no solid for $id').part.shape;
    final bounds = shape.bounds();
    return {
      height: bounds.get_max().get_z() - bounds.get_min().get_z(),
      top: bounds.get_max().get_z(),
      volume: shape.volume()
    };
  }

  static function close(a:Float, b:Float, tolerance:Float = 1e-3):Bool return Math.abs(a - b) <= tolerance;

  static function at(a:Vec3, b:Vec3):Bool return a.distanceTo(b) < 1e-3;

  static function blocks(session:BlueprintAssemblySession):Array<String>
    return [
      for (occ in (session.evaluated() ?? throw "no assembly").resolved) if (occ.componentId == BLOCK) occ.id
    ];

  /** The persistent name of the block's top face. */
  static function topFace(session:BlueprintAssemblySession):String {
    final document = value(session.openPartDocument(blockSource), "part");
    defer document.dispose();
    final shape = (document.partDocument ?? throw "no part").result();
    for (index in 0...6) {
      final face = value(FaceTopologyQuery.extractFaceProfile(shape, ByIndex(index)), "face");
      if (face.normal.z > 0.99) return face.elementName ?? throw "unnamed top";
    }
    throw "no top face";
  }

  public static function run(check:(Bool, String) -> Void):Void {
    entering(check);
    neighbours(check);
    committing(check);
    cancelling(check);
    refusing(check);
    pointer(check);
  }

  static function entering(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final edit = session.inContextEdit;
    check(blocks(session).length == 3, 'three blocks: ${blocks(session)}');
    _ = value(edit.enter("p1", scene), "enter");
    check(edit.active && edit.occurrenceId == "p1" && edit.componentId == BLOCK, "p1 is edited");
    check(!edit.dirty && edit.workingPartSource == blockSource && edit.originalPartSource == blockSource,
      "the part's own source is opened");
    check(at(edit.worldPose.transformPointVec(Vec3(10.0, 0.0, 0.0)), Vec3(100.0, 10.0, 5.0)), "world pose");
    final marks = scene.diagnosticHighlights ?? throw "no highlights";
    for (occ in (session.evaluated() ?? throw "no assembly").resolved) {
      final kind = marks.get(BlueprintScene.objectId(occ.id));
      check(kind == (occ.id == "p1" ? null : "ghost"), '${occ.id} is $kind');
    }
    final banner = BlueprintContextBar.describe(session, scene)?.inContextBanner ?? "";
    check(banner.startsWith("Editing ") && banner.contains(BLOCK) && banner.contains("3 shared instances")
      && banner.contains('${edit.neighbourSnapTargets().length} neighbour snap targets'),
      'banner: $banner');
    check(edit.enter("t1", scene).isErr() && edit.occurrenceId == "p1", "one part at a time");
  }

  static function neighbours(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final edit = session.inContextEdit;
    _ = value(edit.enter("p1"), "enter");
    final targets = edit.neighbourSnapTargets();
    function plane(origin:Vec3, normal:Vec3):Bool
      return targets.exists(t -> switch t {
        case FacePlane(o, n, _): at(n, normal) && close(o.sub(origin).dot(normal), 0.0);
        default: false;
      });
    function vertex(p:Vec3):Bool return targets.exists(t -> switch t {
      case Vertex(v): at(v, p);
      default: false;
    });
    // p1 is turned a quarter: local = (dy, -dx, dz) of the world offset from (100, 0, 5).
    final base = Vec3(80.0, 0.0, 10.0);
    final tower = (session.compiled("t1") ?? throw "t1").part.shape.bounds();
    final low = tower.get_min();
    final high = tower.get_max();
    final rise = high.get_z();
    check(plane(base.add(Vec3(0.0, 0.0, rise)), Vec3.unitZ()), "tower top is a local plane");
    // t1 is turned 30 degrees further than p1.
    final c = Math.cos(Math.PI / 6.0);
    final s = Math.sin(Math.PI / 6.0);
    final x = Vec3(c, s, 0.0);
    final y = Vec3(-s, c, 0.0);
    check(plane(base.add(x.scale(high.get_x())), x), "tower side is a turned local plane");
    for (px in [low.get_x(), high.get_x()]) {
      for (py in [low.get_y(), high.get_y()]) {
        for (pz in [low.get_z(), high.get_z()])
          check(vertex(base.add(x.scale(px)).add(y.scale(py)).add(Vec3(0.0, 0.0, pz))), 'corner $px $py $pz');
      }
    }
    // t2 is rolled about world X, so that its bore runs along world Y, which is local X.
    check(targets.exists(t -> switch t {
      case ArcCenter(o, n, r): close(r, 8.0) && close(Math.abs(n.x), 1.0) && close(o.y, -30.0) && close(o.z, 0.0);
      default: false;
    }), "the lying bore runs along local X");
    final port = base.add(x.scale(15.0)).add(Vec3(0.0, 0.0, 50.0));
    check(targets.exists(t -> switch t {
      case ArcCenter(o, n, r): r == 0.0 && at(o, port) && at(n, Vec3.unitZ());
      default: false;
    }), "port axis");

    final top = measure(session, "p1").top;
    final face = Vec3(0.0, 0.0, top);
    final flush = edit.snapFlushHeightMm(face, Vec3.unitZ(), Vec3(80.0, 0.0, 10.0 + rise + 1.5));
    check(flush != null && flush.kind == FlushHeight && close(flush.value, 10.0 + rise - top),
      'flush with the tower: ${flush?.value}');
    check(edit.snapFlushHeightMm(face, Vec3.unitZ(), Vec3(0.0, 0.0, 500.0)) == null, "nothing that high");
    final coaxial = edit.snapCoaxialAxisMm(Vec3(81.0, 0.5, 0.0));
    check(coaxial != null && coaxial.occurrenceId == "t1" && close(coaxial.radiusMm, 8.0)
      && close(Math.abs(coaxial.axisDirection.z), 1.0) && at(coaxial.inference.point, Vec3(80.0, 0.0, 0.0)),
      'coaxial with ${coaxial?.occurrenceId}');
    check(edit.snapCoaxialAxisMm(Vec3(30.0, 30.0, 0.0)) == null, "no axis there");
    // Look down on a corner of the tower, aslant so that the corner below it is not on the same ray.
    final corner = base.add(x.scale(high.get_x())).add(y.scale(high.get_y())).add(Vec3(0.0, 0.0, rise));
    final look = Vec3(-0.4, -0.3, -1.0).normalized();
    final from = corner.sub(look.scale(100.0)).add(Vec3(0.3, 0.0, 0.0));
    final seen = edit.resolveInferencePoint(MoveCopyRay(from, look, 1.0), null, None);
    check(seen.kind == InferenceKind.Vertex && at(seen.point, corner), 'corner snap: ${seen.kind} ${seen.point}');
  }

  static function committing(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final edit = session.inContextEdit;
    final before = measure(session, "p1");
    final revision = session.revision;
    final source = session.source;
    _ = value(edit.enter("p1", scene), "enter");
    final rise = (session.compiled("t1") ?? throw "t1").part.shape.bounds().get_max().get_z();
    final flush = edit.snapFlushHeightMm(Vec3(0.0, 0.0, before.top), Vec3.unitZ(), Vec3(80.0, 0.0, 10.0 + rise));
    final delta = flush?.value ?? throw "no flush height";
    _ = value(edit.applyPushPull(topFace(session), delta), "pull");
    check(edit.dirty && edit.editCount == 1 && session.revision == revision, "a pull only previews");
    check(edit.undoInContext() && !edit.dirty && edit.redoInContext() && edit.dirty, "in-context history");
    _ = value(edit.applyPartSource(edit.workingPartSource.replace("x = 60mm", "x = 50mm"), "Width"), "dimension");
    check(edit.editCount == 2, "two in-context edits");
    check(edit.applyPartSource("part {", "Broken").isErr() && edit.editCount == 2, "a broken part changes nothing");
    check(value(edit.exit(), "exit"), "something was committed");
    check(!edit.active && scene.diagnosticHighlights == null, "ghosts are gone");
    check(session.source == source, "the assembly text is untouched");
    final height = before.height + delta;
    for (id in blocks(session)) {
      final now = measure(session, id);
      check(close(now.height, height), '$id is ${now.height} high, not $height');
      check(close(now.volume, 50.0 * 60.0 * height, 0.5), '$id has volume ${now.volume}');
    }
    check(session.synthesizedPartSource(BLOCK)?.contains("x = 50mm") == true, "the session holds the part");
    check(session.undo().isOk(), "undo");
    for (id in blocks(session)) {
      final now = measure(session, id);
      check(close(now.height, before.height) && close(now.volume, before.volume, 0.5), '$id is restored by one undo');
    }
    check(session.synthesizedPartSource(BLOCK) == null && !session.canUndo, "nothing else to undo");
    check(session.redo().isOk() && close(measure(session, "p1").height, height), "redo");
    // A second visit starts from the committed part.
    _ = value(edit.enter("p1", scene), "enter again");
    check(edit.originalPartSource.contains("x = 50mm"), "committed source is reopened");
    check(session.undo().isOk() && !edit.dirty && close(measure(session, "p1").height, before.height),
      "assembly undo reaches an open edit");
  }

  static function cancelling(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final edit = session.inContextEdit;
    final before = measure(session, "p1");
    final revision = session.revision;
    _ = value(edit.enter("p1", scene), "enter");
    _ = value(edit.applyPushPull(topFace(session), 12.0), "pull");
    check(!value(edit.exit(false), "cancel"), "nothing was committed");
    check(!edit.active && !edit.dirty && scene.diagnosticHighlights == null, "cancelled and un-ghosted");
    check(session.revision == revision && !session.canUndo && session.synthesizedPartSource(BLOCK) == null,
      "no revision was made");
    for (id in blocks(session))
      check(close(measure(session, id).volume, before.volume), '$id is unchanged');
  }

  static function refusing(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final edit:BlueprintInContextEdit = session.inContextEdit;
    final revision = session.revision;
    check(edit.enter("c1", scene).isErr() && edit.message.contains("has no editable .part.hxon source"),
      'refused: ${edit.message}');
    check(edit.enter("nobody", scene).isErr(), "unknown occurrence");
    check(!edit.active && edit.occurrenceId == null && edit.workingPartSource == "" && !edit.canEdit("c1"),
      "no partial state");
    check(scene.diagnosticHighlights == null && scene.selected == "scene" && session.revision == revision,
      "scene and session are untouched");
    check(edit.applyPushPull("top", 1.0).isErr() && !value(edit.exit(), "exit"), "nothing to edit or exit");
  }

  /** Double-click, drag the top face flush with the tower and press the keys, as a user does. */
  static function pointer(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    var now = 10.0;
    final h = BlueprintViewportHandles(session, scene, () -> true, () -> now);
    defer h.dispose();
    final edit = session.inContextEdit;
    final camera = PerspectiveCamera();
    camera.setTarget(0.1, 0.04, 0.02, 0.8);
    camera.setAngle(-Math.PI * 0.4, 0.7);
    final before = measure(session, "p1");
    final top = (before.top + 5.0) * 0.001;
    final a = camera.project(0.1, 0.0, top, W, H) ?? throw "p";
    scene.selected = BlueprintScene.objectId("p1");
    function click(after:Float):Void {
      now += after;
      if (h.begin(camera, W, H, a.x, a.y)) h.finish(false);
    }
    click(0.0);
    click(1.0);
    check(!edit.active, "two slow clicks are not a double-click");
    click(0.2);
    check(edit.active && edit.occurrenceId == "p1", 'double-click enters: ${edit.message}');
    check(edit.summary().startsWith("Editing p1"), "status");

    // Straight up by 30 mm, away from every neighbour.
    final b = camera.project(0.1, 0.0, top + 0.03, W, H) ?? throw "p";
    check(h.begin(camera, W, H, a.x, a.y) && edit.isPulling(), "grabs the top face");
    h.snapTo(0.001, false);
    h.move(b.x - a.x, b.y - a.y);
    check(edit.pullText() != null, "readout");
    for (id in blocks(session)) {
      final shown = session.previewMesh(id)?.bounds?.get_max()?.get_z() ?? 0.0;
      check(close(shown, before.top + 30.0, 1.0), '$id previews the pull: $shown');
    }
    h.finish(true);
    check(edit.editCount == 1 && !edit.isPulling(), 'one edit: ${edit.message}');
    check(h.inContextKey(UiKey.Z, UiModifier.Control) && !edit.dirty, "Ctrl+Z undoes in context");
    check(h.inContextKey(UiKey.Z, UiModifier.Control | UiModifier.Shift) && edit.dirty, "Ctrl+Shift+Z redoes");
    check(!h.cancelDraft() && edit.active, "Esc is left to the in-context keys");
    check(h.inContextKey(UiKey.Escape, UiModifier.Shift) && !edit.active, "Shift+Esc leaves");
    check(close(measure(session, "p1").height, before.height) && !session.canUndo, "and drops the edit");
    check(!h.inContextKey(UiKey.Escape, UiModifier.empty()), "Esc is free outside an edit");

    // Onto a corner of the tower: flush, and kept by Esc.
    _ = value(edit.enter("p1", scene), "enter");
    final rise = (session.compiled("t1") ?? throw "t1").part.shape.bounds().get_max();
    final placed = session.evaluated()?.occurrence("t1");
    final target = placed ?? throw "t1";
    final corner = target.pose.transformPoint(rise.get_x(), rise.get_y(), rise.get_z());
    final to = camera.project(corner.x * 0.001, corner.y * 0.001, corner.z * 0.001, W, H) ?? throw "p";
    check(h.begin(camera, W, H, a.x, a.y), "grabs again");
    h.snapTo(0.001, false);
    h.move(to.x - a.x, to.y - a.y);
    check(edit.pullInference()?.kind == FlushHeight, 'flush cue: ${edit.pullInference()?.kind}');
    h.finish(true);
    check(h.inContextKey(UiKey.Escape, UiModifier.empty()) && !edit.active, "Esc keeps the edit");
    for (id in blocks(session)) {
      final height = measure(session, id).height;
      check(close(height, before.height + corner.z - 5.0 - before.top), '$id is flush with the tower: $height');
    }
    check(session.undo().isOk() && !session.canUndo, "one undo step");
  }
}
