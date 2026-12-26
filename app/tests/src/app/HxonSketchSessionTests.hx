package app;

import app.HxonDocumentSessionTests.check;
import app.HxonDocumentSessionTests.drawProfile;
import app.HxonDocumentSessionTests.near;
import app.HxonDocumentSessionTests.pickTool;
import app.HxonDocumentSessionTests.publishSketch;
import app.HxonDocumentSessionTests.sketchClick;
import std.fs.Files;

/** Sketch drafting, constraint, pattern, and profile editing tests for `app.HxonDocumentSession`. */
class HxonSketchSessionTests {
  public static function patternsAndSplit(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    check(part.beginSketch() && scene.sketchKey("b"), "split shortcut");
    sketchClick(part, -30, -20, 0.05);
    sketchClick(part, 20, 0, 0.05);
    drawProfile(part, "circle", -48, 8, -46, 8, true);
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    pickTool(part, "linear-pattern");
    sketchClick(part, -48, 8, 0.05, true);
    check(scene.sketchKey("4"), "type linear total");
    check(scene.sketchPointer(1, -38, 8, 0.05, false, true), "move linear preview");
    final rowPreview = scene.sketchPreview()?.pattern ?? throw new Exception("Missing linear preview");
    check(rowPreview.copies.length == 3 && editor.peek().patterns().length == 0, "preview before creating");
    near(rowPreview.copies[2].x(-48, 8), -18, "last preview position");
    sketchClick(part, -38, 8, 0.05, true);
    check(editor.selection.entities().length == 3, "linear total includes original");
    check(scene.sketchUndo() && scene.sketchRedo(), "one linear undo step");
    drawProfile(part, "circle", 13, 0, 15, 0, true);
    editor.selection.selectEntity("circle4");
    pickTool(part, "circular-pattern");
    sketchClick(part, 0, 0, 0.05);
    check(scene.sketchKey("3"), "type circular total");
    final polarPreview = scene.sketchPreview()?.pattern ?? throw new Exception("Missing circular preview");
    near(polarPreview.copies[0].y(13, 0), 13 * Math.sin(2 * Math.PI / 3), "live circular preview");
    check(scene.sketchKey("Enter") && scene.sketchPreview()?.pattern == null, "confirm circular total");
    check(editor.selection.entities().length == 2, "circular total includes original");
    publishSketch(part);
    final expected = initial - 7 * Math.PI * 4 * 12;
    near(volume(part), expected, "seven patterned holes and unchanged split outline");
    check(session.document.undo() && part.current.source == original && session.document.redo(),
      "one pattern transaction");
    final path = std.process.Environment.temporaryDirectory().join("patterns-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing patterns");
    near(volume(loaded), expected, "reopen patterns");
    check(loaded.beginSketch(), "inspect patterns");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final rows = sketch.constraints();
    final rotations = rows.filter(c -> c.kind == "rotated" && c.third == "14");
    final shifts = rows.filter(c -> c.kind == "translated");
    check(shifts.length == 3 && rotations.length == 2, "persist pattern links and pivot");
    check(rows.find(c -> c.kind == "collinear" && c.first == "21") != null
      && rows.find(c -> c.kind == "equal" && c.first == "24") != null, "split halves stay linked");
    final pitch = rows.find(c -> c.kind == "horizontalDistance") ?? throw new Exception("Missing pitch");
    check(session.scene.sketchCommand("dimension", pitch.id + "=9"), "change reopened pattern spacing");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing solution");
    for (shift in shifts)
      near(pose.x(shift.first) - pose.x(shift.second ?? throw new Exception("Missing original")), 9, "live step");
    near(pose.y(rotations[0].first), 13 * Math.sin(2 * Math.PI / 3), "rotated center");
    publishSketch(loaded);
    near(volume(loaded), expected, "spacing edit preserves holes");
    final linear = sketch.patterns().find(p -> p.first(sketch).kind == "translated")
      ?? throw new Exception("Missing linear pattern");
    final circular = sketch.patterns().find(p -> p.first(sketch).kind == "rotated")
      ?? throw new Exception("Missing circular pattern");
    check(loaded.beginSketch(), "resize reopened patterns");
    final current = session.scene;
    final revision = current.sketchRevision();
    current.previewPattern(linear.id, "dimension", pitch.id, "7");
    final pitchGhost = current.sketchPreview()?.pattern ?? throw new Exception("Missing pitch preview");
    near(pitchGhost.copies[0].x(-48, 8), -41, "preview step edit");
    current.previewPattern(linear.id, "pattern-count", linear.id, "3");
    check(Present.of(current.sketchPreview()?.pattern?.removed).exists(linear.members[3]) == true, "mark removed copy");
    current.previewPattern(circular.id, "pattern-angle", circular.id, "90");
    final angleGhost = current.sketchPreview()?.pattern ?? throw new Exception("Missing angle preview");
    near(angleGhost.copies[0].y(13, 0), 13, "preview angle");
    current.previewPattern(circular.id, "pattern-angle", circular.id, null);
    check(current.sketchRevision() == revision && current.sketchPreview()?.pattern == null
      && current.sketchEditor()?.canUndo() == false, "blur drops preview without editing or history");
    check(current.sketchCommand("pattern-count", linear.id + "=3"), "remove one instance");
    check(current.sketchCommand("pattern-count", circular.id + "=4"), "grow circular pattern");
    check(current.sketchUndo() && current.sketchRedo(), "resize is one draft history entry");
    publishSketch(loaded);
    near(volume(loaded), expected, "replace one linear hole with one polar hole");
    session.save();
    session.open(path);
    final resized = session.scene.part ?? throw new Exception("Missing resized part");
    check(resized.beginSketch(), "reopen resized patterns");
    final draft = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing resized sketch");
    final row = draft.patterns().find(p -> p.id == linear.id) ?? throw new Exception("Lost linear id");
    final ring = draft.patterns().find(p -> p.id == circular.id) ?? throw new Exception("Lost circular id");
    check(row.count == 3 && row.members.join(",") == linear.members.slice(0, 3).join(",")
      && ring.count == 4 && ring.members.slice(0, 3).join(",") == circular.members.join(","),
      "keep surviving member IDs");
    near(ring.first(draft).value, Math.PI / 2, "full turn redistributed", 1e-7);
    check(session.scene.sketchCommand("pattern-angle", ring.id + "=85"), "edit step in degrees");
    check(session.scene.sketchCommand("pattern-count", row.id + "=4"), "grow linear pattern");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "regrown linear hole");
    check(resized.beginSketch(), "inspect changed angle");
    final result = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing edited pattern");
    near(ring.first(result).value, 85 * Math.PI / 180, "persist polar step", 1e-7);
    drawProfile(resized, "guide", 1, 0, 1, 4, true, 0.05);
    final pick = session.scene.sketchEditor() ?? throw new Exception("Missing editor");
    pick.selection.selectPoint("p0");
    check(session.scene.sketchCommand("pattern-center", ring.id), "rebind pivot to a guide endpoint");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "pivot edit keeps circular holes");
    check(resized.beginSketch(), "reopen changed pivot");
    final moved = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing pivot edit");
    final anchor = ring.first(moved).third ?? throw new Exception("Missing pivot");
    check(anchor != "14" && moved.constraints().filter(c -> c.kind == "rotated" && c.third == anchor).length == 3,
      "persist a single remapped center for every copy");
    final host = session.scene;
    final active = host.sketchEditor() ?? throw new Exception("Missing pattern editor");
    final instance = moved.entities().find(e -> e.id == ring.members[1]) ?? throw new Exception("Missing copy");
    final before = host.sketchDraftSolution() ?? throw new Exception("Missing pattern solution");
    pickTool(resized, "select");
    sketchClick(resized, before.x(instance.first) + 2, before.y(instance.first), 0.02);
    check(active.selection.entities().length == 1 && active.selection.hasEntity(instance.id),
      "picking a copy keeps the individual selection");
    check(host.sketchOverlay(0.1).filter(e -> ring.members.contains(e.entityId) && (e.selected || e.hovered)).length
      == 4,
      "all related curves highlighted");
    check(host.sketchCommand("pattern-select", ring.id) && active.selection.entities().length == 4,
      "select complete ring");
    final radius = moved.constraints().find(c -> c.kind == "radius" && c.first == ring.members[0])
      ?? throw new Exception("Missing seed radius");
    check(host.sketchCommand("dimension", radius.id + "=1.5"), "resize repeated holes before releasing them");
    final linked = host.sketchDraftSolution() ?? throw new Exception("Missing linked solution");
    final previous = resized.current.source;
    check(host.sketchCommand("pattern-dissolve", ring.id) && host.sketchUndo()
      && active.peek().patterns().length == 2 && host.sketchRedo(), "one undoable dissolve");
    check(host.sketchCommand("pattern-delete", row.id) && host.sketchUndo()
      && active.peek().patterns().length == 1 && host.sketchRedo(), "one undoable deletion");
    publishSketch(resized);
    final detached = resized.current.source;
    check(session.document.undo() && resized.current.source == previous && session.document.redo()
      && resized.current.source == detached, "exact history for both pattern operations");
    session.save();
    session.open(path);
    final released = session.scene.part ?? throw new Exception("Missing released pattern");
    near(volume(released), initial - Math.PI * (4 + 4 * 1.5 * 1.5) * 12, "one seed and four independent holes");
    check(released.beginSketch(), "reopen released copies");
    final free = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing independent geometry");
    final freePose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing independent solution");
    check(free.patterns().length == 0 && free.entities().find(e -> e.id == row.members[0]) != null
      && free.entities().filter(e -> e.construction).length == 1 && free.points().find(p -> p.id == anchor) != null,
      "keep the seed and separate pivot guide, remove the owned vector");
    for (id in ring.members) {
      final circle = free.entities().find(e -> e.id == id) ?? throw new Exception("Lost member");
      near(freePose.x(circle.first), linked.x(circle.first), "preserve solved x", 1e-5);
      near(freePose.y(circle.first), linked.y(circle.first), "preserve solved y", 1e-5);
      near(freePose.radius(id), 1.5, "preserve solved radius", 1e-5);
    }
    check(session.scene.sketchCommand("dimension", radius.id + "=2"), "resize independent seed");
    final changed = session.scene.sketchDraftSolution() ?? throw new Exception("Missing independent resize");
    near(changed.radius(instance.id), 1.5, "detached hole stays independent");
    released.cancelSketch();
  }

  public static function chamferMirrorOffset(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("offset-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    final guides =
      '
    point #70 { x = -44mm y = -4mm }
    point #71 { x = -36mm y = -4mm }
    point #72 { x = -36mm y = 4mm }
    point #73 { x = -44mm y = 4mm }
    line #80 { start = "70" end = "71" construction = true }
    line #81 { start = "71" end = "72" construction = true }
    line #82 { start = "72" end = "73" construction = true }
    line #83 { start = "73" end = "70" construction = true }
    point #74 { x = -50mm y = 7mm }
    point #75 { x = -12mm y = 7mm }
    line #84 { start = "74" end = "75" construction = true }
    fixed #85 { point = "74" }
    fixed #86 { point = "75" }
    ';
    final source = lug.replace("circle #25", guides + "circle #25");
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && scene.sketchKey("k"), "chamfer shortcut");
    sketchClick(part, -60, -20, 0.05);
    drawProfile(part, "circle", -18, 12, -16, 12);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(scene.sketchKey("m"), "mirror shortcut");
    sketchClick(part, -19, 7, 0.05);
    check(scene.sketchKey("i"), "offset shortcut");
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -40, 6, 0.05);
    check(editor.selection.entities().length == 8, "offset produces four lines and four corners");
    check(scene.sketchUndo() && scene.sketchRedo(), "undo and redo offset");
    publishSketch(part);
    // 10x10 chamfer, two radius-2 holes and an 8x8 square expanded by 2 with round corners.
    final expected = initial - (50 + 8 * Math.PI + 64 + 64 + 4 * Math.PI) * 12;
    near(volume(part), expected, "offset measures from selected chain despite closer guide");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "one exact edit");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    near(volume(loaded), expected, "reopen chamfer, mirror and offset");
    check(loaded.beginSketch(), "inspect reopened sketch");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final constraints = sketch.constraints();
    check(constraints.filter(c -> c.kind == "distance").length == 3
      && constraints.find(c -> c.kind == "symmetric" && c.third == "84") != null
      && constraints.find(c -> c.kind == "equal") != null, "chamfer distances and live mirror relationships");
    loaded.cancelSketch();
  }

  public static function modifySketch(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("modify-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    final extra =
      '
    // Repère — these IDs and comments must survive
    point #70 { x = -40mm y = 5mm }
    point #71 { x = -30mm y = 5mm }
    point #72 { x = -35mm y = -5mm }
    point #73 { x = -35mm y = 10mm }
    point #74 { x = -25mm y = -5mm }
    point #75 { x = -25mm y = 10mm }
    point #76 { x = -15mm y = 0mm }
    point #77 { x = 15mm y = 0mm }
    line #80 { start = "70" end = "71" construction = true }
    line #81 { start = "72" end = "73" construction = true }
    line #82 { start = "74" end = "75" construction = true }
    line #83 { start = "76" end = "77" construction = true }
    circle #84 { center = "14" radius = 12mm // keep inside
      construction = true }';
    final source = lug.replace('circle #25', extra + '\n    circle #25');
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing modify fixture");
    check(part.beginSketch() && scene.sketchKey("t"), "trim shortcut");
    sketchClick(part, -39, 5, 0.05);
    check(scene.sketchKey("e"), "extend shortcut");
    sketchClick(part, -30, 5, 0.05);
    check(scene.sketchKey("t"), "trim circle");
    sketchClick(part, 0, 12, 0.05);
    check(scene.sketchUndo() && scene.sketchRedo() && part.current.source == source, "modify stays local");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.indexOf("arc #84") >= 0 && edited.indexOf("// keep inside") >= 0
      && edited.indexOf("Repère —") >= 0 && edited.indexOf("point #70") < 0 && edited.indexOf("point #71") < 0,
      "trim retains IDs and comments, drops obsolete points");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == edited, "one exact modify edit");
    session.save();
    session.open(path);
    final reopened = session.scene.part ?? throw new Exception("Missing reopened sketch");
    check(reopened.beginSketch(), "reopen trim and extend");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing pose");
    final edge = sketch.entities().find(e -> e.id == "80") ?? throw new Exception("Missing trimmed edge");
    near(pose.x(edge.first), -35, "trim to crossing");
    near(pose.x(edge.second ?? throw new Exception("Missing end")), -25, "extend to crossing");
    check(sketch.entities().find(e -> e.id == "84" && e.kind == "arc" && e.construction) != null
      && sketch.constraints().filter(c -> c.kind == "pointOn").length == 4, "reopen cut bindings");
    reopened.cancelSketch();
    final formula = source.replace("radius = 12mm", "radius = 6mm * 2");
    Files.writeText(path, formula).unwrap();
    session.open(path);
    final guarded = session.scene.part ?? throw new Exception("Missing formula circle");
    pickTool(guarded, "trim");
    sketchClick(guarded, 0, 12, 0.05);
    check(guarded.applySketch().isErr() && guarded.current.source == formula && guarded.editingSketch
      && !session.document.canUndo, "do not replace a computed circle radius");
    guarded.cancelSketch();
  }

  public static function defineAndFillet(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    drawProfile(part, "circle", -35, -5, -33, -5);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "paste free hole");
    check(editor.diagnostic()?.degreesOfFreedom == 2 && scene.sketchCommand("fully-define")
      && editor.diagnostic()?.degreesOfFreedom == 0, "define free center despite unrelated redundancies");
    check(scene.sketchUndo() && editor.diagnostic()?.degreesOfFreedom == 2 && scene.sketchRedo(),
      "fully define is one draft edit");
    check(!scene.sketchCommand("fully-define"), "fully defined is a no-op");
    publishSketch(part);
    check(part.beginSketch() && scene.sketchEditor()?.diagnostic()?.degreesOfFreedom == 0, "reopen fully defined");
    check(scene.sketchKey("f"), "fillet shortcut");
    sketchClick(part, -60, -20, 0.05);
    publishSketch(part);
    final expected = initial - (8 * Math.PI + 100 * (1 - Math.PI / 4)) * 12;
    near(volume(part), expected, "fillet removes corner");
    final edited = part.current.source;
    check(edited.indexOf('distance "Reach" #41') >= 0 && edited.indexOf("point #11") >= 0,
      "preserve dimensioned virtual corner");
    check(session.document.undo() && session.document.undo() && part.current.source == original
      && session.document.redo() && session.document.redo(), "history restores source");
    final path =
      std.process.Environment.temporaryDirectory().join("fillet-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing fillet part");
    check(loaded.beginSketch(), "reopen fillet");
    final saved = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing fillet");
    check(saved.constraints().filter(c -> c.kind == "tangent").length == 2, "both tangencies survive");
    near(volume(loaded), expected, "reopened fillet");
    loaded.cancelSketch();
  }

  public static function drivingDimensions(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final original = part.current.source;
    drawProfile(part, "line", -40, 4, -30, 8);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("line0");
    check(scene.sketchCommand("construction"), "make open line construction");
    pickTool(part, "dimension");
    editor.selection.clear();
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -30, 8, 0.05);
    check(scene.sketchKey("m") && scene.sketchKey("Enter"), "place horizontal distance");
    final id = editor.selection.constraints()[0];
    check(scene.sketchBeginDimensionEdit(id) && scene.sketchKey("1") && scene.sketchKey("2")
      && scene.sketchKey("Enter"),
      "existing redundancy elsewhere does not turn a driving dimension into a measurement");
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("horizontalDistance") >= 0 && after.indexOf("length = 12mm") >= 0
      && after.indexOf("reference = true") < 0, "persist driving horizontal distance");
    check(session.document.undo() && part.current.source == original && session.document.redo(), "driving history");
    final width = part.current.sceneTree().find(node -> node.kind == "horizontalDistance")
      ?? throw new Exception("Missing width");
    check(part.editDimension("a1", width.id, "-12", part.revision).unwrap()
      && part.current.source.indexOf("length = -12mm") >= 0 && session.document.undo(), "signed driving distance");
    pickTool(part, "select");
    final select = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    select.selectEntity("d2");
    check(scene.sketchCommand("copy") && scene.sketchCommand("paste"), "paste construction with dimension");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction copy");
    final sketch = scene.sketchDraftSnapshot() ?? throw new Exception("Missing pasted line");
    check(sketch.entities().filter(e -> e.construction).length == 2
      && sketch.constraints().filter(c -> c.kind == "horizontalDistance" && !c.reference).length == 2,
      "copied construction and remapped dimensions");
    part.cancelSketch();
    final before = part.current.source;
    pickTool(part, "select");
    final toggle = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    toggle.selectEntity("d2");
    check(scene.sketchKey("x") && part.applySketch().isErr() && part.current.source == before, "reject open contour");
    check(scene.sketchUndo() && !part.applySketch().unwrap(), "undo rejected toggle without a project edit");

    pickTool(part, "arc");
    sketchClick(part, -35, -8, 0.05);
    sketchClick(part, -32, -8, 0.05);
    sketchClick(part, -35, -5, 0.05);
    pickTool(part, "select");
    final arcPick = (scene.sketchEditor() ?? throw new Exception("Missing arc editor")).selection;
    arcPick.selectEntity("arc0");
    check(scene.sketchKey("x") && scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "copy construction arc");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction arcs");
    final arcs = scene.sketchDraftSnapshot() ?? throw new Exception("Missing arcs");
    check(arcs.entities().filter(e -> e.kind == "arc" && e.construction).length == 2,
      "pasted arcs remain construction");
    part.cancelSketch();
  }

  public static function dimensionsAndClipboard(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing lug");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final source = part.current.source;
    check(part.beginSketch() && scene.sketchKey("d"), "dimension shortcut");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing dimension editor");
    function measure(kind:String, points:Array<String>, entities:Array<String>, mode:Int):Void {
      editor.selection.clear();
      for (id in points) editor.selection.selectPoint(id, true);
      for (id in entities) editor.selection.selectEntity(id, true);
      for (_ in 0...mode) check(scene.sketchKey("m"), "cycle dimension");
      check(scene.sketchKey("Enter"), "place dimension");
      final id = editor.selection.constraints()[0];
      final item = editor.peek().constraints().find(c -> c.id == id) ?? throw new Exception("Missing " + kind);
      check(item.kind == kind && item.reference && !scene.sketchBeginDimensionEdit(id), "measured " + kind);
    }
    measure("horizontalDistance", ["11", "13"], [], 1);
    measure("verticalDistance", ["11", "13"], [], 2);
    measure("lineDistance", ["14"], ["22"], 0);
    measure("diameter", [], ["25"], 1);
    measure("arcLength", [], ["24"], 2);
    measure("angle", [], ["21", "22"], 0);
    publishSketch(part);
    final measured = part.current.source;
    check(measured.indexOf("reference = true") >= 0 && session.document.undo() && part.current.source == source
      && session.document.redo() && part.current.source == measured, "reference history");
    drawProfile(part, "circle", -30, -5, -28, -5);
    pickTool(part, "select");
    final select = (scene.sketchEditor() ?? throw new Exception("Missing clipboard editor")).selection;
    select.selectEntity("circle0");
    check(scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "copy and paste a circle");
    check(scene.sketchUndo() && scene.sketchRedo(), "paste is a local edit");
    select.selectEntity("25");
    check(scene.sketchKey("x"), "toggle existing circle");
    publishSketch(part);
    near(volume(part), initial + Math.PI * (64 - 8) * 12, "construction circle and two holes");
    final edited = part.current.source;
    check(edited.indexOf("construction = true") >= 0, "insert optional construction flag");
    final path = std.process.Environment.temporaryDirectory().join("clipboard-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen clipboard sketch");
    final reopened = session.scene;
    final sketch = reopened.sketchDraftSnapshot() ?? throw new Exception("Missing clipboard sketch");
    final refs = sketch.constraints().filter(c -> c.reference);
    check(refs.length == 6 && !reopened.sketchKey("ctrl+v"), "reference flags survive and clipboard is draft-local");
    for (c in refs) check(!reopened.sketchBeginDimensionEdit(c.id) && !reopened.sketchCommand("dimension", c.id + "=4"),
      "reference remains read-only");
    final copies = sketch.entities().filter(e -> e.kind == "circle" && e.id != "25");
    check(copies.length == 2 && copies[0].first != copies[1].first, "independent circle identities");
    for (circle in copies) check(sketch.constraints().find(c -> c.kind == "radius" && c.first == circle.id) != null,
      "remap each radius");
    final pose = reopened.sketchDraftSolution() ?? throw new Exception("Missing pasted pose");
    near(pose.x(copies[1].first), -25, "clipboard offset");
    near(pose.y(copies[1].first), 0, "clipboard offset y");
    check(sketch.constraints().find(c -> c.kind == "fixed" && c.first == copies[1].first) == null,
      "paste omits fixed anchors");
    final current = reopened.sketchEditor() ?? throw new Exception("Missing editor");
    current.selection.selectEntity("25");
    check(reopened.sketchCommand("construction"), "restore original contour");
    publishSketch(loaded);
    near(volume(loaded), initial - Math.PI * 8 * 12, "restore pin cut");
    final diameter = refs.find(c -> c.kind == "diameter") ?? throw new Exception("Missing diameter");
    check(!reopened.sketchBeginDimensionEdit(diameter.id) && !loaded.editingSketch
      && loaded.editDimension("a1", diameter.id, "18", loaded.revision).isErr(),
      "reject measured edits outside the draft");
    check(loaded.editDimension("a1", "42", "9", loaded.revision).unwrap() && loaded.beginSketch(),
      "change driving radius");
    final updated = reopened.sketchDraftSolution() ?? throw new Exception("Missing updated pose");
    near(updated.measured(diameter.id), 18, "diameter follows radius");
    loaded.cancelSketch();
  }

  public static function tangentChain(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    pickTool(part, "line");
    sketchClick(part, -40, 0, 0.05);
    scene.sketchPointer(1, -30, 0, 0.05);
    check(scene.sketchKey("Tab") && scene.sketchKey("0") && scene.sketchKey("Enter"), "type horizontal angle");
    check(scene.sketchKey("a") && scene.sketchToolName() == "line", "switch to tangent segment within chain");
    sketchClick(part, -25, 5, 0.05);
    check(scene.sketchKey("l"), "resume straight segments");
    sketchClick(part, -40, 0, 0.05);
    publishSketch(part);
    final path = std.process.Environment.temporaryDirectory().join("tangent-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing curve");
    check(loaded.beginSketch(), "reopen tangent chain");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing tangent chain");
    final angle = sketch.constraints().find(c -> c.kind == "angle") ?? throw new Exception("Missing angle");
    check(sketch.entities().find(e -> e.id == angle.first && e.construction) != null
      && sketch.constraints().find(c -> c.kind == "tangent" && c.first == angle.second) != null,
      "angle axis and tangent share the correct references");
    loaded.cancelSketch();

    // Off-axis pointer positions trigger horizontal inference. Warm starts used to
    // place this free arc differently from a fresh solve of the same source.
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final free = session.scene.part ?? throw new Exception("Missing second part");
    drawProfile(free, "line", -38.112, -4.58, -25.16, -4.388, false, 0.3);
    check(session.scene.sketchKey("a"), "tangent shortcut after inference");
    sketchClick(free, -23.043, 7.179, 0.3);
    check(session.scene.sketchKey("l"), "return to straight edge");
    sketchClick(free, -38.112, -4.58, 0.3);
    publishSketch(free);
    check(free.current.source.indexOf("tangent #") >= 0, "persist inferred tangent cut");
  }

  public static function arcDraft(root:String, clockwise:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("arcs-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final sign = clockwise ? -1 : 1;
    check(part.beginSketch() && scene.sketchKey("a") && scene.sketchToolName() == "arc", "arc shortcut");
    sketchClick(part, -30, 0, 0.05);
    scene.sketchPointer(1, -24, 0, 0.05);
    check(scene.sketchKey("5") && scene.sketchKey("Enter"), "set arc radius");
    scene.sketchPointer(1, -30, sign * 6, 0.05);
    check(scene.sketchKey("9") && scene.sketchKey("0") && scene.sketchKey("Enter"), "set arc sweep");
    drawProfile(part, "line", -30, sign * 5, -25, 0, false, 0.05);
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("clockwise = " + clockwise) >= 0 && after.indexOf("angle = " + sign * 90 + "deg") >= 0,
      "direction and signed angular quantity");
    near(volume(part), initial - (Math.PI / 4 - 0.5) * 25 * 12, "circular segment cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "arc history");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing arc part");
    check(loaded.current.source == after && loaded.beginSketch(), "reopened arc");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing arc draft");
    final arc = sketch.entities().find(e -> e.kind == "arc" && e.id != "24") ?? throw new Exception("Missing arc");
    check(arc.clockwise == clockwise, "arc orientation");
    final sweep = sketch.constraints().find(c -> c.kind == "angle") ?? throw new Exception("Missing sweep");
    near(sweep.value, sign * Math.PI / 2, "signed radians", 1e-8);
    check(session.scene.sketchBeginDimensionEdit(sweep.id), "open sweep from label");
    if (clockwise) check(session.scene.sketchKey("-"), "negative sweep");
    check(session.scene.sketchKey("6") && session.scene.sketchKey("0") && session.scene.sketchKey("Enter"),
      "change sweep");
    publishSketch(loaded);
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "edited sweep");
    check(loaded.editDimension("a1", sweep.id, "" + sign * 90, loaded.revision).unwrap(), "restore sweep in degrees");
    near(volume(loaded), initial - (Math.PI / 4 - 0.5) * 25 * 12, "restored sweep");
    final row = app.editor.PartInspector.rows(loaded).find(r -> r.id == "part." + sweep.id + ".angle")
      ?? throw new Exception("Missing sweep inspector");
    final commit = row.commit ?? throw new Exception("Missing edit");
    final context = new haxeon.ui.core.Command.CommandContext(session.document);
    check(commit(context, Float(sign * 60), null).isApplied(), "inspector edits degrees");
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "inspector sweep");
    check(session.document.undo(), "undo inspector edit");
    Files.writeText(path, after.replace("angle = " + sign * 90 + "deg", "angle = " + sign * 45 + "deg * 2")).unwrap();
    session.open(path);
    check(!session.scene.sketchBeginDimensionEdit(sweep.id), "protect computed angle");
  }

  public static function geometricConstraints(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing lug");
    drawProfile(part, "guide", -40, 0, -30, 0, true);
    drawProfile(part, "guide", -20, 0, -10, 0, true);
    drawProfile(part, "guide", -30, -10, -30, 10, true);
    pickTool(part, "select");
    final pick = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    function constrain(kind:String, points:Array<String>, entities:Array<String>):Void {
      pick.clear();
      for (id in points) pick.selectPoint(id, true);
      for (id in entities) pick.selectEntity(id, true);
      check(scene.sketchCommand("constrain", kind), kind + " " + scene.sketchMessage());
    }
    constrain("collinear", [], ["line0", "line1"]);
    constrain("concentric", [], ["24", "25"]);
    constrain("symmetric", ["p0", "p2"], ["line2"]);
    constrain("symmetric", ["p0", "p2", "p1"], []);
    publishSketch(part);
    final path = std.process.Environment.temporaryDirectory().join("relations-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing guide part");
    check(loaded.beginSketch(), "reopen relations");
    final relations = (session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing guides")).constraints();
    check(relations.find(c -> c.kind == "collinear" && c.first == "d6" && c.second == "d7") != null
      && relations.find(c -> c.kind == "concentric" && c.first == "24" && c.second == "25") != null
      && relations.find(c -> c.kind == "symmetric" && c.third == "d8") != null
      && relations.find(c -> c.kind == "pointSymmetric" && c.third == "d1") != null, "preserve all relation targets");
    loaded.cancelSketch();
  }

  public static function lineChain(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("chain-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && scene.sketchKey("l"), "line shortcut");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    check(!scene.sketchKey("u") && !scene.sketchKey("ctrl+v") && !scene.sketchSetTool("tool:spline")
      && !scene.sketchSupportsCommand("constrain", "unknown") && !scene.sketchCommand("construction")
      && scene.sketchToolName() == "line", "unsupported inputs leave the line active");
    sketchClick(part, -40, -5, 0.05);
    scene.sketchPointer(1, -32, -5, 0.05);
    check(editor.hud.fields().length == 2 && scene.sketchKey("1") && scene.sketchKey("0") && scene.sketchKey("Enter"),
      "type the first edge length");
    sketchClick(part, -30, 5, 0.05);
    check(part.applySketch().isErr() && part.sketchMessage != "" && part.editingSketch && part.current.source == source
      && !session.document.canUndo, "open chain cannot publish");
    sketchClick(part, -40, 5, 0.05);
    check(part.sketchMessage == "", "changing the chain clears the previous failure");
    sketchClick(part, -40, -5, 0.05);
    pickTool(part, "select");
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line2", true);
    check(scene.sketchCommand("constrain", "parallel"), "parallel opposite edges");
    final free = editor.diagnostic()?.degreesOfFreedom ?? 0;
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line3", true);
    check(scene.sketchCommand("constrain", "perpendicular"), "perpendicular closing edge " + scene.sketchMessage());
    check((editor.diagnostic()?.degreesOfFreedom ?? free) < free, "constraint removes freedom");
    check(scene.sketchAnnotations(0.1).find(a -> a.constraintId == "perpendicular0") != null, "perpendicular symbol");
    check(scene.sketchUndo() && scene.sketchRedo(), "local constraint history");
    editor.selection.clear();
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line1", true);
    check(scene.sketchCommand("constrain", "equal"), "equal sides");
    publishSketch(part);
    final result = part.current.source;
    check(result.indexOf('length = 10mm') >= 0 && result.indexOf('parallel #') >= 0
      && result.indexOf('perpendicular #') >= 0 && result.indexOf('equal #') >= 0
      && result.indexOf('start = "d3" end = "d0"') >= 0, "mapped closing edge and relationships");
    near(volume(part), initial - 1200, "square cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "chain project history");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened chain");
    check(loaded.current.source == result && loaded.beginSketch(), "reopened chain source");
    near(volume(loaded), initial - 1200, "reopened square");
    final restored = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing chain");
    check(restored.constraints().find(c -> c.kind == "perpendicular" && c.first == "d4" && c.second == "d7") != null
      && restored.constraints().find(c -> c.kind == "equal" && c.first == "d4" && c.second == "d5") != null,
      "reopened constraints reference the same lines");
    loaded.cancelSketch();

    // Coincident points retain distinct identities. A tangent guide does not cut the solid.
    drawProfile(loaded, "guide", -8, 8, 8, 8, true);
    drawProfile(loaded, "guide", 8, 8, 12, 12, true);
    pickTool(loaded, "select");
    final selected = (session.scene.sketchEditor() ?? throw new Exception("Missing guide editor")).selection;
    selected.selectPoint("p1");
    selected.selectPoint("p2", true);
    check(session.scene.sketchCommand("constrain", "coincident"), "join independent guide endpoints");
    selected.selectEntity("line0");
    selected.selectEntity("25", true);
    check(session.scene.sketchCommand("constrain", "tangent"), "tangent guide");
    publishSketch(loaded);
    session.save();
    session.open(path);
    final guides = session.scene.part ?? throw new Exception("Missing guides");
    check(guides.beginSketch(), "reopen guides");
    final relations = (session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing guide draft")).constraints();
    check(relations.find(c -> c.kind == "coincident" && c.first != c.second) != null
      && relations.find(c -> c.kind == "tangent" && c.second == "25") != null, "reopened guide relationships");
    near(volume(guides), initial - 1200, "guides preserve volume");
    guides.cancelSketch();
  }

  public static function mixedSketch(root:String, cm:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("mixed-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final fixture = Files.readText(root + "/core/cadkit/examples/two-sketch-lug.part.hxon").unwrap();
    final source = cm ? fixture.replace("#aa03 {", '#aa03 { length_unit = "cm"') : fixture;
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final k = cm ? 0.1 : 1.0;
    final pixel = k * 0.1;
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume() / (k * k * k);
    final expected = volume(part) + (400 - Math.PI * 9) * 12;
    drawProfile(part, "circle", -25 * k, 0, -22 * k, 0, false, pixel);
    pickTool(part, "contour");
    sketchClick(part, -25 * k, 3 * k, pixel);
    check(part.applySketch().isErr() && scene.sketchKey("Enter"), "require removal confirmation");
    check(!part.applySketch().unwrap() && part.current.source == source && !session.document.canUndo, "net zero draft");

    drawProfile(part, "guide", -40 * k, -8 * k, -30 * k, 0, false, pixel);
    drawProfile(part, "circle", -30 * k, 0, -26 * k, 0, false, pixel);
    pickTool(part, "move");
    scene.sketchPointer(0, -35 * k, -4 * k, pixel, true);
    scene.sketchPointer(1, -32 * k, 0, pixel);
    scene.sketchPointer(2, -32 * k, 0, pixel);
    function type(id:String, keys:Array<String>):Void {
      check(scene.sketchBeginDimensionEdit(id), "open " + id);
      for (key in keys) check(scene.sketchKey(key), "type " + key);
    }
    type("41", cm ? ["7", "Enter"] : ["7", "0", "Enter"]);
    type("radius0", cm ? ["0", ".", "3", "Enter"] : ["3", "Enter"]);
    check(part.current.source == source && !session.document.canUndo, "mixed draft isolated");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.indexOf('center = "d1"') >= 0 && edited.indexOf("length = 70mm") >= 0, "mapped reference and reach");
    near(volume(part), expected, "mixed volume");
    check(session.document.undo() && part.current.source == source && !session.document.canUndo, "one exact undo");
    check(session.document.redo() && part.current.source == edited, "exact redo");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen mixed draft");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing pose");
    near(pose.x("d1"), -27 * k, "attached center x");
    near(pose.y("d1"), 4 * k, "attached center y");
    near(pose.x("11"), -70 * k, "reach");
    near(volume(loaded), expected, "reopened volume");
    loaded.cancelSketch();
  }

  public static function sketchMoves(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part host");
    function pose():cadkit.sketch.SolvedSketch return scene.sketchDraftSolution()
      ?? throw new Exception("Missing pose");
    function start(x:Float, y:Float, shift:Bool):Void {
      pickTool(part, "move");
      scene.sketchPointer(0, x, y, 0.1, shift);
    }
    final original = part.current.source;
    start(-60, -20, false);
    scene.sketchPointer(2, -54, -16, 0.1);
    check(!part.applySketch().unwrap() && part.current.source == original && !session.document.canUndo,
      "driving reach remains locked");
    drawProfile(part, "guide", -40, -8, -30, 0);
    publishSketch(part);
    drawProfile(part, "circle", -30, 0, -26, 0);
    publishSketch(part);
    final before = part.current.source;
    start(-30, 0, false);
    check(scene.sketchMessage().indexOf("Shift") >= 0, "fixed anchor requires explicit gesture");
    start(-30, 0, true);
    scene.sketchPointer(1, -27, 4, 0.1);
    near(pose().x("d1"), -27, "shared center previews");
    check(part.current.source == before, "preview leaves source intact");
    scene.sketchKey("Escape");
    near(pose().x("d1"), -30, "cancel restores solution");
    start(-35, -4, true);
    scene.sketchPointer(1, -33, -2, 0.1);
    scene.sketchPointer(2, -32, 0, 0.1);
    near(pose().x("d0"), -37, "first guide endpoint");
    near(pose().y("d1"), 4, "circle center follows guide");
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("x = -56mm") >= 0 && after.indexOf('center = "d1"') >= 0, "untouched seeds and identity");
    check(session.document.undo() && part.current.source == before, "one undo for full drag");
    check(session.document.redo() && part.current.source == after, "redo exact drag");
    check(session.document.undo() && session.document.undo() && session.document.undo(), "reset moves");
    drawProfile(part, "guide", -40, -20, -35, 0);
    publishSketch(part);
    start(-40, -20, false);
    scene.sketchPointer(1, -35, -15, 0.1);
    near(pose().y("d0"), -20, "on-curve target stays constrained");
    near(pose().x("d0"), -35, "slide along line");
    scene.sketchPointer(2, -35, -15, 0.1);
    publishSketch(part);
    check(part.current.source.indexOf("pointOn #") >= 0, "persist slide");
    final path =
      std.process.Environment.temporaryDirectory().join("drag-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final protectedSource = original.replace("    point #10", '    point #d1 { x = -30mm - 5mm y = 0mm }\n'
      + '    line #d2 { start = "11" end = "d1" construction = true }\n'
      + '    fixed #d3 { point = "d1" }\n    point #10');
    Files.writeText(path, protectedSource).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing formula part");
    check(loaded.current.inspectorRow("d1", "x")?.isFormula == true, "fixture has a formula coordinate");
    pickTool(loaded, "move");
    loaded.scene.sketchPointer(0, -35, 0, 0.1, true);
    loaded.scene.sketchPointer(2, -32, 4, 0.1);
    check(loaded.applySketch().isErr() && loaded.sketchMessage.indexOf("expression") >= 0
      && loaded.current.source == protectedSource && !session.document.canUndo, "formula move stays atomic");
    loaded.cancelSketch();
    check(!session.isDirty(), "discard blocked move");
  }

  public static function sketchRelationships(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part host");
    final scene = session.scene;
    function volume():Float return (part.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    function draw(tool:String, x:Float, y:Float, u:Float, v:Float, ctrl:Bool = false):Void {
      drawProfile(part, tool, x, y, u, v, ctrl);
      publishSketch(part);
    }
    function pick(x:Float, y:Float):Void {
      pickTool(part, "contour");
      sketchClick(part, x, y, 0.1);
    }
    function confirm():Void {
      check(scene.sketchKey("Enter"), "confirm removal: " + scene.sketchMessage());
      publishSketch(part);
    }
    final initial = volume();
    final original = part.current.source;
    draw("guide", -59.9, -20, -35, 0);
    final guided = part.current.source;
    check(guided.indexOf('start = "11" end = "d0" construction = true') >= 0, "reuse solved endpoint");
    near(volume(), initial, "construction does not change solid");
    draw("circle", -35.02, 0.01, -31, 0);
    final drilled = part.current.source;
    check(drilled.indexOf('center = "d0"') >= 0, "share guide point");
    near(volume(), initial - Math.PI * 16 * 12, "snapped drill");
    pick(-35, 4);
    check(scene.sketchRemoval()?.points?.length == 0 && scene.sketchRemoval()?.constraints?.length == 1
      && part.current.source == drilled, "preview protects shared point: " + scene.sketchMessage());
    confirm();
    near(volume(), initial, "delete circle");
    check(part.current.source == guided && session.document.undo() && part.current.source == drilled, "undo deletion");
    pick(-47.5, -10);
    confirm();
    check(part.current.source.indexOf("construction = true") < 0 && part.current.source.indexOf("point #d0") >= 0,
      "keep circle center");
    near(volume(), initial - Math.PI * 16 * 12, "guide removed");
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && part.current.source == original, "restore original");
    draw("guide", -30.1, -20, -40, 20);
    check(part.current.source.indexOf("midpoint #") >= 0 && part.current.source.indexOf("pointOn #") >= 0,
      "persist both snap constraints");
    check(part.editDimension("a1", "41", "70", part.revision).unwrap(), "move guide reference");
    check(part.beginSketch(), "inspect moved guide");
    final moved = scene.sketchDraftSolution() ?? throw new Exception("Missing guide pose");
    near(moved.x("d0"), -35, "midpoint follows changed reach");
    near(moved.y("d1"), 20, "opposite point remains on edge");
    part.cancelSketch();
    check(session.document.undo(), "restore guide references");
    draw("guide", -35, 0, -21, 3);
    final paired = part.current.source;
    pick(-32.5, -10);
    check(scene.sketchRemoval() == null && scene.sketchMessage().indexOf("midpoint") >= 0
      && part.current.source == paired,
      "refuse dependent deletion: " + scene.sketchMessage());
    part.cancelSketch();
    check(session.document.undo() && session.document.undo() && part.current.source == original, "no rejected history");
    draw("guide", -59.9, -20, -35, 0, true);
    check(part.current.source.indexOf('start = "d0"') >= 0, "Ctrl bypasses snapping");
    check(session.document.undo(), "undo free guide");
    draw("guide", -39, 6, -29, 13);
    final diagonal = part.current.source;
    draw("rectangle", -39.1, 6, -29, 13);
    check(part.current.source.indexOf("Width ") < 0 && part.current.source.indexOf("Height ") < 0,
      "opposite anchors drive rectangle");
    near(volume(), initial - 70 * 12, "guide drives corners");
    pick(-34, 6);
    check(scene.sketchRemoval()?.points?.length == 2, "keep diagonal guide points");
    confirm();
    check(part.current.source == diagonal, "delete anchored box");
    pick(-34, 9.5);
    confirm();
    check(part.current.source == original, "delete diagonal");
    draw("rectangle", -39, 6, -29, 13);
    pick(-34, 6);
    check(scene.sketchRemoval()?.edges?.length == 4 && scene.sketchRemoval()?.points?.length == 4,
      "pick complete rectangle: " + scene.sketchMessage());
    confirm();
    check(part.current.source == original, "delete rectangle and dimensions");
    pick(8, 0);
    confirm();
    pick(-30, -20);
    check(scene.sketchMessage().indexOf("at least one") >= 0, "protect last profile");
  }

  public static function sketchProfiles(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part host");
    function active():PartSketch return part.activeSketch ?? throw new Exception("No selected sketch");
    function volume():Float return (part.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final source = part.current.source;
    final initial = volume();
    final outline = active();
    check(part.sketches().length == 2 && outline.id == "a1", "list constrained sketches");
    final scene = session.scene;
    pickTool(part, "rectangle");
    final paint = new std.reactive.Derived(() -> scene.sketchOverlay(0.02).length);
    defer paint.dispose();
    check(paint.value == 5, "solved outline can be cached during tracked paint");
    sketchClick(part, -38, -7, 0.1);
    scene.sketchPointer(1, -31, 4, 0.1);
    check((scene.sketchPreview()?.lines?.length ?? 0) > 0 && part.current.source == source,
      "preview without publishing");
    check(!part.selectSketch("a2"), "protect unfinished draft");
    part.cancelSketch();
    check(part.selectSketch("a2") && !part.selectSketch("b1") && active().id == "a2", "select drill sketch");
    check(!session.isDirty() && !session.document.canUndo, "cancel discards partial gesture");
    drawProfile(part, "circle", -30, 0, -27, 0);
    publishSketch(part);
    check(part.revision == 1 && active().id == "a2", "circle submission");
    near(volume(), initial - Math.PI * 9 * 12, "second profile cuts the body");
    final drilled = part.current.source;
    check(drilled.indexOf("// Keep the drill pattern") >= 0
      && part.current.sceneNode("a2")?.childIds?.length == 8, "one independent dimensioned circle");
    check(session.document.undo() && part.current.source == source && !session.isDirty(), "undo full circle");
    check(session.document.redo() && part.current.source == drilled && active().id == "a2", "stable IDs on replay");
    check(part.selectSketch("a1"), "return to outline");
    drawProfile(part, "rectangle", -39, 6, -29, 13);
    publishSketch(part);
    check(part.revision == 4 && active().id == "a1", "rectangle submission");
    near(volume(), initial - (Math.PI * 9 + 70) * 12, "rectangle cut");
    final both = part.current.source;
    final width = part.current.sceneTree().find(node -> node.label.startsWith("Width "))
      ?? throw new Exception("Missing width dimension");
    check(part.editDimension("a1", width.id, "12", part.revision).unwrap(), "edit new driving dimension");
    near(volume(), initial - (Math.PI * 9 + 84) * 12, "regenerated rectangle");
    check(session.document.undo() && part.current.source == both, "restore rectangle");
    pickTool(part, "circle");
    sketchClick(part, -20, 0, 0.1);
    check(scene.sketchKey("Escape") && part.current.source == both, "cancel drawing");
    drawProfile(part, "rectangle", -20, 0, -20, 8);
    check(!part.applySketch().unwrap() && part.current.source == both && session.document.canRedo, "reject zero width");
    final path = std.process.Environment.temporaryDirectory().join("profiles-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Failed to reopen");
    check(loaded.current.source == both && loaded.selectSketch("a2")
      && loaded.activeSketch?.annotations(0.1)?.length == 2, "reopen multi-sketch part");
    Files.writeText(path, source.replace("#aa03 {", '#aa03 { length_unit = "cm"')).unwrap();
    session.open(path);
    final cm = session.scene.part ?? throw new Exception("Missing cm part");
    drawProfile(cm, "circle", -3, 0, -2.7, 0, false, 0.01);
    publishSketch(cm);
    check(cm.revision == 1, "centimetre profile");
    final model = cm.current.partDocument ?? throw new Exception("Missing cm CAD");
    near(model.result().volume() * 1000, initial - Math.PI * 9 * 12, "circle respects part units");
  }
}
