import materia.cad.authoring.CadPartFormatProvider;
import app.core.editor.viewport.ActiveViewportTool;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.ModelessFaceSketchController;
import materia.cad.ui.ModelessFaceSketchController.FacePointer;
import materia.component.ComponentRegistry;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.editing.EditorDocument;
import materia.project.authoring.ComponentProjectDiscovery;
import materia.cad.authoring.PurePartComponent;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintInContextEdit;
import materia.sim.blueprint.ui.BlueprintMateTool;
import materia.sim.blueprint.ui.BlueprintMaterialDropper;
import materia.sim.blueprint.ui.BlueprintMaterialDropper.BlueprintPaintMode;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.BlueprintCopyMode;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import materia.sim.blueprint.ui.BlueprintPatternDraft;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;
import std.fs.Files;
import std.fs.TempDir;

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

  public static function open():BlueprintAssemblySession {
    final registry = ComponentRegistry(CadPartFormatProvider());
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
    saving(check);
    sketchSnaps(check);
    sketching(check);
    painting(check);
    paintingPanels(check);
    switching(check);
  }

  static final cellSource =
    'assembly "Cell" #cell {
  length_unit = "mm"
  use "block" { component = "parts/block" version = "1.0.0" }
  component "Block" #p1 { of = "block" grounded = true }
  component "Block" #p2 { of = "block" grounded = true x = 100mm }
}
';

  static function readRegistry(root:String):ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    _ = value(ComponentProjectDiscovery.registerProjectContext(registry, root), "discovery");
    return registry;
  }

  static function resize(session:BlueprintAssemblySession, from:String, to:String):Void {
    _ = value(session.inContextEdit.enter("p1"), "enter");
    final edited = session.inContextEdit.workingPartSource.replace(from, to);
    _ = value(session.inContextEdit.applyPartSource(edited, "Resize"), "resize");
    _ = value(session.inContextEdit.exit(), "exit");
  }

  /** An edited part is unsaved until it is back in its own file. */
  static function saving(check:(Bool, String) -> Void):Void {
    final dir = value(TempDir.create("in-context-").mapErr(e -> e.describe()), "temp dir");
    defer dir.dispose();
    final root = dir.path.toString();
    final partPath = dir.path.join("parts").join("block.part.hxon").toString();
    final cellPath = dir.path.join("cell.assembly.hxon").toString();
    _ = value(Files.createDirectory(dir.path.join("parts")).mapErr(e -> e.describe()), "parts");
    _ = value(Files.writeText(partPath, blockSource).mapErr(e -> e.describe()), "part file");
    _ = value(Files.writeText(cellPath, cellSource).mapErr(e -> e.describe()), "assembly file");
    function onDisk():String return value(Files.readText(partPath).mapErr(e -> e.describe()), "read part");

    final session = BlueprintAssemblySession();
    defer session.dispose();
    _ = value(session.openFile(cellPath, readRegistry(root)), "open");
    check(!session.isDirty && session.pendingPartSaves().length == 0, "opens clean");
    resize(session, "z = 20mm", "z = 35mm");
    final pending = session.pendingPartSaves();
    check(session.isDirty && pending.length == 1 && pending[0].componentId == "parts/block"
      && pending[0].path == partPath && pending[0].source.contains("z = 35mm"), "the edited part is unsaved");
    check(session.undo().isOk() && !session.isDirty, "undo is clean again");
    check(session.redo().isOk() && session.isDirty, "redo is not");
    check(session.undo().isOk(), "undo");
    resize(session, "z = 20mm", "z = 45mm");

    // Another file changing must not lose the edit.
    _ = value(session.retryWithRegistry(readRegistry(root)), "retry");
    check(session.isDirty && close(measure(session, "p2").height, 45.0),
      "an unsaved edit survives a reload of the parts");
    check(onDisk() == blockSource, "nothing is written before saving");
    _ = value(session.save(), "save");
    check(!session.isDirty && session.lastError == null && session.pendingPartSaves().length == 0, "saved is clean");
    check(onDisk().contains("z = 45mm"), "the part file has the edit");
    check(value(Files.readText(cellPath).mapErr(e -> e.describe()), "read") == cellSource, "the assembly text is kept");

    final reopened = BlueprintAssemblySession();
    defer reopened.dispose();
    _ = value(reopened.openFile(cellPath, readRegistry(root)), "reopen");
    check(!reopened.isDirty && close(measure(reopened, "p1").height, 45.0) && close(measure(reopened, "p2").height,
      45.0),
      "the reopened assembly has the edited part");

    // Undoing past the save leaves the older part unsaved, also once the saved file was read back.
    _ = value(session.retryWithRegistry(readRegistry(root)), "read back");
    check(!session.isDirty, "reading the saved file back changes nothing");
    check(session.undo().isOk() && session.isDirty && close(measure(session, "p1").height, 20.0), "undo past the save");
    check(session.redo().isOk() && !session.isDirty && close(measure(session, "p1").height, 45.0), "redo to the save");

    // A part changed by someone else is not overwritten.
    resize(session, "z = 45mm", "z = 50mm");
    final theirs = blockSource.replace("z = 20mm", "z = 5mm");
    _ = value(Files.writeText(partPath, theirs).mapErr(e -> e.describe()), "outside edit");
    check(session.save().isErr() && session.isDirty && onDisk() == theirs, "an outside change is kept");
    check(close(measure(session, "p1").height, 50.0), "and so is the edit in memory");
    _ = value(Files.remove(partPath).mapErr(e -> e.describe()), "remove");
    check(session.save().isErr() && session.isDirty, "a missing file is reported");

    // A part that came from no file cannot be saved, and stays unsaved.
    final loose = open();
    defer loose.dispose();
    resize(loose, "z = 20mm", "z = 30mm");
    check(loose.isDirty && loose.pendingPartSaves()[0].path == null, "no file to save to");
    _ = value(loose.save(dir.path.join("loose.assembly.hxon").toString()), "save the assembly");
    check(loose.isDirty && loose.lastError?.contains(BLOCK) == true, 'still unsaved: ${loose.lastError}');
  }

  /** Drawing on a face of the edited part lines up with the neighbours. */
  static function sketchSnaps(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final edit = session.inContextEdit;
    check(edit.exportNeighbourSnapPointsForSketch().length == 0, "no neighbours without an edit");
    _ = value(edit.enter("p1"), "enter");
    // Wide enough that the tower's bore, at (80, 0) in the part's frame, stands over the top face.
    _ = value(edit.applyPartSource(blockSource.replace("x = 60mm y = 60mm", "x = 200mm y = 60mm"), "Widen"), "widen");
    final points = edit.exportNeighbourSnapPointsForSketch();
    check(points.exists(p -> p.label == "t1 centre" && at(Vec3(p.x, p.y, 0.0), Vec3(80.0, 0.0, 0.0))), "tower bore");
    check(points.exists(p -> p.label == "t1 corner") && points.exists(p -> p.label == "t1 port"), "corners and ports");

    final opened = HxonPartProject.openWith(edit.workingPartSource, EditorDocument("snap"),
      (item, _, _) -> StubScene(item));
    final part = opened.part;
    defer part.close();
    opened.scene.attachPart(part);
    final sketch = ModelessFaceSketchController.of(opened.scene) ?? throw "no controller";
    final top = measure(session, "p1").top;
    final camera = PerspectiveCamera();
    camera.setTarget(0.05, 0.0, 0.0, 0.4);
    camera.setAngle(-Math.PI * 0.4, 0.9);
    // Where a point of the top face (mm) is on screen, `off` pixels to the side. The grid is one no snap point lies on.
    function pointer(x:Float, y:Float, off:Float = 0.0):FacePointer {
      final p:PerspectiveScreenPoint = camera.project(x * 0.001, y * 0.001, top * 0.001, W, H) ?? throw "p";
      return FacePointer(camera:, x: p.x + off, y: p.y, width: W, height: H, shift: false, ctrl: false,
        grid: 0.007);
    }
    check(sketch.begin("circle"), "circle");
    _ = sketch.pointerMove(pointer(80.0, 0.0, 3.0));
    check(sketch.inference?.label != "t1 centre", "nothing outside is known yet");
    sketch.externalSnapPoints = points;
    _ = sketch.pointerMove(pointer(80.0, 0.0, 3.0));
    final cue = sketch.inference ?? throw "no cue";
    check(cue.label == "t1 centre" && at(cue.point.scale(1000.0), Vec3(80.0, 0.0, top)),
      'coaxial cue: ${cue.label} ${cue.point}');
    _ = sketch.pointerDown(pointer(80.0, 0.0, 3.0));
    _ = sketch.pointerDown(pointer(88.0, 0.0));
    final bore = sketch.regions.find(region -> region.contains(80.0, 0.0)) ?? throw 'no region: ${sketch.message}';
    var low = Vec3(1e9, 1e9, 0.0);
    var high = Vec3(-1e9, -1e9, 0.0);
    final outline = bore.loops[0];
    for (i in 0...(outline.length / 2).toInt()) {
      low = Vec3(Math.min(low.x, outline[2 * i]), Math.min(low.y, outline[2 * i + 1]), 0.0);
      high = Vec3(Math.max(high.x, outline[2 * i]), Math.max(high.y, outline[2 * i + 1]), 0.0);
    }
    check(at(low.lerp(high, 0.5), Vec3(80.0, 0.0, 0.0)), 'the circle is coaxial with the bore: ${low.lerp(high, 0.5)}');
    sketch.end();

    // A corner of the tower, projected down onto the face, holds a rectangle. It is drawn clockwise, and still cuts.
    final corner = points.find(p -> p.label == "t1 corner" && p.x < 75.0 && Math.abs(p.y) < 25.0) ?? throw "no corner";
    final volume = (part.current.partDocument ?? throw "no part").result().volume();
    check(sketch.begin("rectangle"), "rectangle");
    _ = sketch.pointerDown(pointer(corner.x, corner.y, 3.0));
    check(sketch.inference?.label == "t1 corner", 'corner cue: ${sketch.inference?.label}');
    _ = sketch.pointerDown(pointer(corner.x - 28.0, corner.y + 7.0));
    final index = sketch.regions.findIndex(region -> region.contains(corner.x - 1.0, corner.y + 1.0));
    final box = sketch.regions[index].loops[0];
    check([for (i in 0...4) Vec3(box[2 * i], box[2 * i + 1], 0.0)].exists(p -> at(p, Vec3(corner.x, corner.y, 0.0))),
      "the rectangle starts under the corner");
    var area = 0.0;
    for (i in 0...4) {
      final j = (i + 1) % 4;
      area += (box[2 * i] * box[2 * j + 1] - box[2 * j] * box[2 * i + 1]) * 0.5;
    }
    _ = value(sketch.commitRegionExtrude(index, -5.0), "pocket");
    final left = (part.current.partDocument ?? throw "no part").result().volume();
    check(close(volume - left, Math.abs(area) * 5.0, 0.1),
      'the pocket removes ${volume - left}, not ${Math.abs(area) * 5.0}');
  }

  /** Sketch on a face of the part while it is edited in the assembly. */
  static function sketching(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    final edit = session.inContextEdit;
    check(edit.beginSketch("circle").isErr() && !h.inContextKey(UiKey.C, UiModifier.empty()), "nothing to draw on");
    _ = value(edit.enter("p1", scene), "enter");
    final wide = blockSource.replace("x = 60mm y = 60mm", "x = 200mm y = 60mm");
    _ = value(edit.applyPartSource(wide, "Widen"), "widen");

    check(h.inContextKey(UiKey.C, UiModifier.empty()) && edit.sketch?.controller?.tool == "circle", "C draws");
    check(h.inContextKey(UiKey.R, UiModifier.empty()) && edit.sketch?.controller?.tool == "rectangle", "R switches");
    check(h.inContextKey(UiKey.Escape, UiModifier.empty()) && edit.active && edit.sketch == null,
      "Esc returns to the part edit");
    check(edit.dirty && edit.editCount == 1, "and keeps it");

    check(h.inContextKey(UiKey.C, UiModifier.empty()), "draw again");
    final drawing = edit.sketch ?? throw "no sketch";
    check(drawing.controller.externalSnapPoints.exists(p -> p.label == "t1 centre"), "neighbours are fed in");
    final top = measure(session, "p1").top;
    final camera = PerspectiveCamera();
    final bore = edit.worldMetres(Vec3(80.0, 0.0, top));
    camera.setTarget(bore.x, bore.y, bore.z, 0.4);
    camera.setAngle(-Math.PI * 0.4, 0.9);
    // Where a point of the part (mm) shows in the assembly, `off` pixels to the side.
    function pointer(x:Float, y:Float, off:Float = 0.0):FacePointer {
      final world = edit.worldMetres(Vec3(x, y, top));
      final p:PerspectiveScreenPoint = camera.project(world.x, world.y, world.z, W, H) ?? throw "p";
      return FacePointer(camera:, x: p.x + off, y: p.y, width: W, height: H, shift: false, ctrl: false,
        grid: 0.007);
    }
    check(!h.begin(camera, W, H, 10.0, 10.0) && !edit.isPulling(), "no Push/Pull while drawing");
    _ = drawing.pointerMove(pointer(80.0, 0.0, 3.0));
    _ = drawing.pointerDown(pointer(80.0, 0.0, 3.0));
    check(drawing.controller.inference?.label == "t1 centre", 'centre cue: ${drawing.controller.inference?.label}');
    drawing.pointerUp(pointer(80.0, 0.0, 3.0));
    _ = drawing.pointerDown(pointer(88.0, 0.0));
    drawing.pointerUp(pointer(88.0, 0.0));
    final index = drawing.controller.regions.findIndex(region -> region.contains(80.0, 0.0));
    check(index >= 0, 'a circle over the bore: ${drawing.controller.message}');
    // Through the controller, as a drag or a typed depth does; the next input settles it.
    _ = value(drawing.controller.commitRegionExtrude(index, -5.0), "pocket");
    _ = drawing.pointerMove(pointer(0.0, 0.0));
    check(edit.sketch == null && edit.editCount == 2, 'one edit: ${edit.editCount} ${edit.message}');
    final pocketed = edit.workingPartSource;
    check(pocketed.contains('operation = "pocket"'), "the pocket is in the part");
    for (id in blocks(session)) check(session.previewMesh(id) != null, '$id previews the pocket');
    check(edit.undoInContext() && edit.workingPartSource == wide, "undone in context");
    check(edit.redoInContext() && edit.workingPartSource == pocketed, "redone");

    check(h.inContextKey(UiKey.L, UiModifier.empty()) && edit.sketch != null, "L draws");
    check(value(edit.exit(), "exit") && edit.sketch == null, "leaving ends the drawing");
    check(session.synthesizedPartSource(BLOCK) == pocketed, "committed");
    // The wide block less what the circle cut out of it, on every instance.
    final removed = 200.0 * 60.0 * 20.0 - measure(session, "p1").volume;
    check(close(removed, Math.PI * 8.0 * 8.0 * 5.0, 100.0), 'an 8 mm circle 5 mm deep removes $removed');
    for (id in blocks(session))
      check(close(measure(session, id).volume, measure(session, "p1").volume, 0.5), '$id is pocketed');
  }

  static final paintedSource =
    'part "Panel" #p0 {
  length_unit = "mm"
  param "material" #m { value = "abs-black" export = true }
  block "Body" #b1 { x = 60mm y = 60mm z = 20mm }
}
';

  static final panelSource =
    'assembly "Panels" #cell {
  length_unit = "mm"
  use "panel" { component = "t.panel" version = "1.0.0" }
  component "Panel" #a1 { of = "panel" grounded = true }
  component "Panel" #a2 { of = "panel" grounded = true x = 100mm }
}
';

  /** Clicks with the bucket paint one component; `Alt` picks a material up. */
  static function paintingPanels(check:(Bool, String) -> Void):Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    _ = value(registry.register(value(PurePartComponent.describe("t.panel", paintedSource), "panel")).mapErr(e -> '$e'),
      "register");
    final session = BlueprintAssemblySession();
    defer session.dispose();
    _ = value(session.open(panelSource, registry).mapErr(e -> '$e'), "open");
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    function on(id:String):Null<String> return BlueprintMaterialDropper.sampleMaterialFromOccurrence(session, id);
    check(BlueprintPaintMode.enable(scene, session), "the bucket is out");
    final paint = BlueprintPaintMode.active(scene) ?? throw "no bucket";
    final before = on("a1");
    check(before != null && before != paint.materialId, 'the panel starts out as $before');
    final aluminium = paint.materialId;
    check(h.paintObject(BlueprintScene.objectId("a1"), false) && !paint.failed, 'painted: ${paint.message}');
    check(on("a1") == aluminium && on("a2") == before, "only the clicked panel is painted");
    check(h.paintObject(BlueprintScene.objectId("a2"), true) && paint.materialId == before && on("a2") == before,
      "Alt picks up and paints nothing");
    check(session.undo().isOk() && on("a1") == before && session.source == panelSource, "one undo takes it back");
    check(session.redo().isOk() && on("a1") == aluminium, "and redo paints it again");
  }

  static function painting(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    function shown():Bool return BlueprintContextBar.describe(session, scene)?.paintMode == true;
    check(!shown() && !h.painting() && !h.paintObject(BlueprintScene.objectId("p1"), false), "the bucket is away");
    check(BlueprintPaintMode.toggle(scene, session) && shown() && h.painting(), "the bucket is out");
    final paint = BlueprintPaintMode.active(scene) ?? throw "no bucket";
    check(!h.paintObject(null, false) && paint.failed, "a click beside every component is refused");
    check(!h.paintObject(BlueprintScene.objectId("p1"), false) && paint.message.contains("no material input"),
      'a part without the input says so: ${paint.message}');
    check(h.cancelDraft() && !shown(), "Esc puts it away");
    check(BlueprintPaintMode.enable(scene, session) && session.inContextEdit.enter("p1", scene).isOk() && !shown(),
      "editing a part puts it away");
    check(!BlueprintPaintMode.enable(scene, session), "and keeps it away");
  }

  /** One modal tool at a time, whichever way the next one starts. */
  static function switching(check:(Bool, String) -> Void):Void {
    final session = open();
    defer session.dispose();
    final scene = StubScene();
    final h = BlueprintViewportHandles(session, scene, () -> true);
    defer h.dispose();
    final tools = ActiveViewportTool.of(scene);
    function pattern():Bool return BlueprintPatternDraft.active(scene, session) != null;
    function copying():Bool return BlueprintCopyMode.active(scene) != null;
    check(tools.activeId() == null && !h.cancelDraft(), "no tool is out at first");
    check(BlueprintPaintMode.enable(scene, session) && session.toggleMateMode(), "mate over the bucket");
    check(tools.activeId() == BlueprintMateTool.ID && !h.painting(), "the bucket is put away");
    check((tools.activeStatus() ?? "").contains("Pick source"), "the status is the mate tool's");
    _ = value(BlueprintPatternDraft.begin(scene, session, "c1"), "pattern");
    check(tools.activeId() == BlueprintPatternDraft.ID && !session.mateTool.active, "a pattern ends the mate");
    BlueprintCopyMode.enable(scene);
    check(tools.activeId() == BlueprintCopyMode.ID && !pattern(), "Copy ends the pattern");
    _ = value(BlueprintPatternDraft.begin(scene, session, "c1", BlueprintCopyMode.active(scene)), "copy draft");
    check(copying() && pattern() && tools.activeId() == BlueprintCopyMode.ID, "its own draft leaves Copy out");
    check(h.cancelDraft() && copying() && !pattern(), "Esc drops the draft first");
    _ = value(BlueprintPatternDraft.begin(scene, session, "c1", BlueprintCopyMode.active(scene)), "copy draft");
    session.mateTool.activate(true);
    check(!copying() && !pattern(), "another tool ends Copy and its draft together");
    _ = value(session.inContextEdit.enter("p1", scene), "enter");
    check(tools.activeId() == BlueprintInContextEdit.ID && !session.mateTool.active, "editing a part ends the mate");
    check(!h.cancelDraft() && session.inContextEdit.active, "Esc is left to the part edit's own keys");
    check(tools.cancelActive(true) && !session.inContextEdit.active && tools.activeId() == null, "all put away");
    check(session.source == assemblySource, "switching writes nothing");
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
