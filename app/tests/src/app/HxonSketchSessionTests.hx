package app;

import app.HxonDocumentSessionTests.check;
import app.HxonDocumentSessionTests.drawProfile;
import app.HxonDocumentSessionTests.near;
import app.HxonDocumentSessionTests.pickTool;
import app.HxonDocumentSessionTests.publishSketch;
import app.HxonDocumentSessionTests.sketchClick;
import app.project.ProjectDocumentSession;
import materia.cad.scene.PartSketch;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.SceneCadAdapter;
import std.fs.Files;

/** Sketch drafting, constraint, pattern, and profile editing tests for `materia.cad.ui.HxonDocumentSession`. */
class HxonSketchSessionTests {
  public static function patternsAndSplit(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("b"), "split shortcut");
    sketchClick(part, -30, -20, 0.05);
    sketchClick(part, 20, 0, 0.05);
    drawProfile(part, "circle", -48, 8, -46, 8, {ctrl: true});
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    pickTool(part, "linear-pattern");
    sketchClick(part, -48, 8, 0.05, true);
    check(SceneCadAdapter.of(scene).sketchKey("4"), "type linear total");
    check(SceneCadAdapter.of(scene).sketchPointer(1, -38, 8, 0.05, false, true), "move linear preview");
    final rowPreview = SceneCadAdapter.of(scene).sketchPreview()?.pattern ?? throw Exception("Missing linear preview");
    check(rowPreview.copies.length == 3 && editor.peek().patterns().length == 0, "preview before creating");
    near(rowPreview.copies[2].x(-48, 8), -18, "last preview position");
    sketchClick(part, -38, 8, 0.05, true);
    check(editor.selection.entities().length == 3, "linear total includes original");
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo(), "one linear undo step");
    drawProfile(part, "circle", 13, 0, 15, 0, {ctrl: true});
    editor.selection.selectEntity("circle4");
    pickTool(part, "circular-pattern");
    sketchClick(part, 0, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("3"), "type circular total");
    final polarPreview = SceneCadAdapter.of(scene).sketchPreview()?.pattern
      ?? throw Exception("Missing circular preview");
    near(polarPreview.copies[0].y(13, 0), 13 * Math.sin(2 * Math.PI / 3), "live circular preview");
    check(SceneCadAdapter.of(scene).sketchKey("Enter") && SceneCadAdapter.of(scene).sketchPreview()?.pattern == null,
      "confirm circular total");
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
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing patterns");
    near(volume(loaded), expected, "reopen patterns");
    check(loaded.beginSketch(), "inspect patterns");
    final sketch = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing sketch");
    final rows = sketch.constraints();
    final rotations = rows.filter(c -> c.kind == "rotated" && c.third == "14");
    final shifts = rows.filter(c -> c.kind == "translated");
    check(shifts.length == 3 && rotations.length == 2, "persist pattern links and pivot");
    check(rows.find(c -> c.kind == "collinear" && c.first == "21") != null
      && rows.find(c -> c.kind == "equal" && c.first == "24") != null, "split halves stay linked");
    final pitch = rows.find(c -> c.kind == "horizontalDistance") ?? throw Exception("Missing pitch");
    check(SceneCadAdapter.of(session.scene).sketchCommand("dimension", pitch.id + "=9"),
      "change reopened pattern spacing");
    final pose = SceneCadAdapter.of(session.scene).sketchDraftSolution() ?? throw Exception("Missing solution");
    for (shift in shifts)
      near(pose.x(shift.first) - pose.x(shift.second ?? throw Exception("Missing original")), 9, "live step");
    near(pose.y(rotations[0].first), 13 * Math.sin(2 * Math.PI / 3), "rotated center");
    publishSketch(loaded);
    near(volume(loaded), expected, "spacing edit preserves holes");
    final linear = sketch.patterns().find(p -> p.first(sketch).kind == "translated")
      ?? throw Exception("Missing linear pattern");
    final circular = sketch.patterns().find(p -> p.first(sketch).kind == "rotated")
      ?? throw Exception("Missing circular pattern");
    check(loaded.beginSketch(), "resize reopened patterns");
    final current = session.scene;
    final revision = SceneCadAdapter.of(current).sketchRevision();
    SceneCadAdapter.of(current).previewPattern(linear.id, "dimension", pitch.id, "7");
    final pitchGhost = SceneCadAdapter.of(current).sketchPreview()?.pattern ?? throw Exception("Missing pitch preview");
    near(pitchGhost.copies[0].x(-48, 8), -41, "preview step edit");
    SceneCadAdapter.of(current).previewPattern(linear.id, "pattern-count", linear.id, "3");
    check(Present.of(SceneCadAdapter.of(current).sketchPreview()?.pattern?.removed).exists(linear.members[3]) == true,
      "mark removed copy");
    SceneCadAdapter.of(current).previewPattern(circular.id, "pattern-angle", circular.id, "90");
    final angleGhost = SceneCadAdapter.of(current).sketchPreview()?.pattern ?? throw Exception("Missing angle preview");
    near(angleGhost.copies[0].y(13, 0), 13, "preview angle");
    SceneCadAdapter.of(current).previewPattern(circular.id, "pattern-angle", circular.id, null);
    check(SceneCadAdapter.of(current).sketchRevision() == revision
      && SceneCadAdapter.of(current).sketchPreview()?.pattern == null
      && SceneCadAdapter.of(current).sketchEditor()?.canUndo() == false,
      "blur drops preview without editing or history");
    check(SceneCadAdapter.of(current).sketchCommand("pattern-count", linear.id + "=3"), "remove one instance");
    check(SceneCadAdapter.of(current).sketchCommand("pattern-count", circular.id + "=4"), "grow circular pattern");
    check(SceneCadAdapter.of(current).sketchUndo() && SceneCadAdapter.of(current).sketchRedo(),
      "resize is one draft history entry");
    publishSketch(loaded);
    near(volume(loaded), expected, "replace one linear hole with one polar hole");
    session.save();
    session.open(path);
    final resized = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing resized part");
    check(resized.beginSketch(), "reopen resized patterns");
    final draft = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing resized sketch");
    final row = draft.patterns().find(p -> p.id == linear.id) ?? throw Exception("Lost linear id");
    final ring = draft.patterns().find(p -> p.id == circular.id) ?? throw Exception("Lost circular id");
    check(row.count == 3 && row.members.join(",") == linear.members.slice(0, 3).join(",")
      && ring.count == 4 && ring.members.slice(0, 3).join(",") == circular.members.join(","),
      "keep surviving member IDs");
    near(ring.first(draft).value, Math.PI / 2, "full turn redistributed", 1e-7);
    check(SceneCadAdapter.of(session.scene).sketchCommand("pattern-angle", ring.id + "=85"), "edit step in degrees");
    check(SceneCadAdapter.of(session.scene).sketchCommand("pattern-count", row.id + "=4"), "grow linear pattern");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "regrown linear hole");
    check(resized.beginSketch(), "inspect changed angle");
    final result = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing edited pattern");
    near(ring.first(result).value, 85 * Math.PI / 180, "persist polar step", 1e-7);
    drawProfile(resized, "guide", 1, 0, 1, 4, {ctrl: true, pixel: 0.05});
    final pick = SceneCadAdapter.of(session.scene).sketchEditor() ?? throw Exception("Missing editor");
    pick.selection.selectPoint("p0");
    check(SceneCadAdapter.of(session.scene).sketchCommand("pattern-center", ring.id),
      "rebind pivot to a guide endpoint");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "pivot edit keeps circular holes");
    check(resized.beginSketch(), "reopen changed pivot");
    final moved = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing pivot edit");
    final anchor = ring.first(moved).third ?? throw Exception("Missing pivot");
    check(anchor != "14" && moved.constraints().count(c -> c.kind == "rotated" && c.third == anchor) == 3,
      "persist a single remapped center for every copy");
    final host = session.scene;
    final active = SceneCadAdapter.of(host).sketchEditor() ?? throw Exception("Missing pattern editor");
    final instance = moved.entities().find(e -> e.id == ring.members[1]) ?? throw Exception("Missing copy");
    final before = SceneCadAdapter.of(host).sketchDraftSolution() ?? throw Exception("Missing pattern solution");
    pickTool(resized, "select");
    sketchClick(resized, before.x(instance.first) + 2, before.y(instance.first), 0.02);
    check(active.selection.entities().length == 1 && active.selection.hasEntity(instance.id),
      "picking a copy keeps the individual selection");
    check(SceneCadAdapter.of(host).sketchOverlay(0.1).count(e -> ring.members.contains(e.entityId)
      && (e.selected || e.hovered))
      == 4,
      "all related curves highlighted");
    check(SceneCadAdapter.of(host).sketchCommand("pattern-select", ring.id) && active.selection.entities().length == 4,
      "select complete ring");
    final radius = moved.constraints().find(c -> c.kind == "radius" && c.first == ring.members[0])
      ?? throw Exception("Missing seed radius");
    check(SceneCadAdapter.of(host).sketchCommand("dimension", radius.id + "=1.5"),
      "resize repeated holes before releasing them");
    final linked = SceneCadAdapter.of(host).sketchDraftSolution() ?? throw Exception("Missing linked solution");
    final previous = resized.current.source;
    check(SceneCadAdapter.of(host).sketchCommand("pattern-dissolve", ring.id) && SceneCadAdapter.of(host).sketchUndo()
      && active.peek().patterns().length == 2 && SceneCadAdapter.of(host).sketchRedo(), "one undoable dissolve");
    check(SceneCadAdapter.of(host).sketchCommand("pattern-delete", row.id) && SceneCadAdapter.of(host).sketchUndo()
      && active.peek().patterns().length == 1 && SceneCadAdapter.of(host).sketchRedo(), "one undoable deletion");
    publishSketch(resized);
    final detached = resized.current.source;
    check(session.document.undo() && resized.current.source == previous && session.document.redo()
      && resized.current.source == detached, "exact history for both pattern operations");
    session.save();
    session.open(path);
    final released = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing released pattern");
    near(volume(released), initial - Math.PI * (4 + 4 * 1.5 * 1.5) * 12, "one seed and four independent holes");
    check(released.beginSketch(), "reopen released copies");
    final free = SceneCadAdapter.of(session.scene).sketchDraftSnapshot()
      ?? throw Exception("Missing independent geometry");
    final freePose = SceneCadAdapter.of(session.scene).sketchDraftSolution()
      ?? throw Exception("Missing independent solution");
    check(free.patterns().length == 0 && free.entities().find(e -> e.id == row.members[0]) != null
      && free.entities().count(e -> e.construction) == 1 && free.points().find(p -> p.id == anchor) != null,
      "keep the seed and separate pivot guide, remove the owned vector");
    for (id in ring.members) {
      final circle = free.entities().find(e -> e.id == id) ?? throw Exception("Lost member");
      near(freePose.x(circle.first), linked.x(circle.first), "preserve solved x", 1e-5);
      near(freePose.y(circle.first), linked.y(circle.first), "preserve solved y", 1e-5);
      near(freePose.radius(id), 1.5, "preserve solved radius", 1e-5);
    }
    check(SceneCadAdapter.of(session.scene).sketchCommand("dimension", radius.id + "=2"), "resize independent seed");
    final changed = SceneCadAdapter.of(session.scene).sketchDraftSolution()
      ?? throw Exception("Missing independent resize");
    near(changed.radius(instance.id), 1.5, "detached hole stays independent");
    released.cancelSketch();
  }

  public static function chamferMirrorOffset(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("offset-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/cad/examples/lug.part.hxon").unwrap();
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
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("k"), "chamfer shortcut");
    sketchClick(part, -60, -20, 0.05);
    drawProfile(part, "circle", -18, 12, -16, 12);
    pickTool(part, "select");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(SceneCadAdapter.of(scene).sketchKey("m"), "mirror shortcut");
    sketchClick(part, -19, 7, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("i"), "offset shortcut");
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -40, 6, 0.05);
    check(editor.selection.entities().length == 8, "offset produces four lines and four corners");
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo(), "undo and redo offset");
    publishSketch(part);
    // 10x10 chamfer, two radius-2 holes and an 8x8 square expanded by 2 with round corners.
    final expected = initial - (50 + 8 * Math.PI + 64 + 64 + 4 * Math.PI) * 12;
    near(volume(part), expected, "offset measures from selected chain despite closer guide");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "one exact edit");
    session.save();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part");
    near(volume(loaded), expected, "reopen chamfer, mirror and offset");
    check(loaded.beginSketch(), "inspect reopened sketch");
    final sketch = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing sketch");
    final constraints = sketch.constraints();
    check(constraints.count(c -> c.kind == "distance") == 3
      && constraints.find(c -> c.kind == "symmetric" && c.third == "84") != null
      && constraints.find(c -> c.kind == "equal") != null, "chamfer distances and live mirror relationships");
    loaded.cancelSketch();
  }

  public static function modifySketch(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("modify-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/cad/examples/lug.part.hxon").unwrap();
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
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing modify fixture");
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("t"), "trim shortcut");
    sketchClick(part, -39, 5, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("e"), "extend shortcut");
    sketchClick(part, -30, 5, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("t"), "trim circle");
    sketchClick(part, 0, 12, 0.05);
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo()
      && part.current.source == source, "modify stays local");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.contains("arc #84") && edited.contains("// keep inside")
      && edited.contains("Repère —") && !edited.contains("point #70") && !edited.contains("point #71"),
      "trim retains IDs and comments, drops obsolete points");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == edited, "one exact modify edit");
    session.save();
    session.open(path);
    final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened sketch");
    check(reopened.beginSketch(), "reopen trim and extend");
    final sketch = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing sketch");
    final pose = SceneCadAdapter.of(session.scene).sketchDraftSolution() ?? throw Exception("Missing pose");
    final edge = sketch.entities().find(e -> e.id == "80") ?? throw Exception("Missing trimmed edge");
    near(pose.x(edge.first), -35, "trim to crossing");
    near(pose.x(edge.second ?? throw Exception("Missing end")), -25, "extend to crossing");
    check(sketch.entities().find(e -> e.id == "84" && e.kind == "arc" && e.construction) != null
      && sketch.constraints().count(c -> c.kind == "pointOn") == 4, "reopen cut bindings");
    reopened.cancelSketch();
    final formula = source.replace("radius = 12mm", "radius = 6mm * 2");
    Files.writeText(path, formula).unwrap();
    session.open(path);
    final guarded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing formula circle");
    pickTool(guarded, "trim");
    sketchClick(guarded, 0, 12, 0.05);
    check(guarded.applySketch().isErr() && guarded.current.source == formula && guarded.editingSketch
      && !session.document.canUndo, "do not replace a computed circle radius");
    guarded.cancelSketch();
  }

  public static function defineAndFillet(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    drawProfile(part, "circle", -35, -5, -33, -5);
    pickTool(part, "select");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(SceneCadAdapter.of(scene).sketchKey("ctrl+c") && SceneCadAdapter.of(scene).sketchKey("ctrl+v"),
      "paste free hole");
    check(editor.diagnostic()?.degreesOfFreedom == 2 && SceneCadAdapter.of(scene).sketchCommand("fully-define")
      && editor.diagnostic()?.degreesOfFreedom == 0, "define free center despite unrelated redundancies");
    check(SceneCadAdapter.of(scene).sketchUndo() && editor.diagnostic()?.degreesOfFreedom == 2
      && SceneCadAdapter.of(scene).sketchRedo(),
      "fully define is one draft edit");
    check(!SceneCadAdapter.of(scene).sketchCommand("fully-define"), "fully defined is a no-op");
    publishSketch(part);
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchEditor()?.diagnostic()?.degreesOfFreedom == 0,
      "reopen fully defined");
    check(SceneCadAdapter.of(scene).sketchKey("f"), "fillet shortcut");
    sketchClick(part, -60, -20, 0.05);
    publishSketch(part);
    final expected = initial - (8 * Math.PI + 100 * (1 - Math.PI / 4)) * 12;
    near(volume(part), expected, "fillet removes corner");
    final edited = part.current.source;
    check(edited.contains('distance "Reach" #41') && edited.contains("point #11"),
      "preserve dimensioned virtual corner");
    check(session.document.undo() && session.document.undo() && part.current.source == original
      && session.document.redo() && session.document.redo(), "history restores source");
    final path =
      std.process.Environment.temporaryDirectory().join("fillet-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing fillet part");
    check(loaded.beginSketch(), "reopen fillet");
    final saved = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing fillet");
    check(saved.constraints().count(c -> c.kind == "tangent") == 2, "both tangencies survive");
    near(volume(loaded), expected, "reopened fillet");
    loaded.cancelSketch();
  }

  public static function drivingDimensions(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final original = part.current.source;
    drawProfile(part, "line", -40, 4, -30, 8);
    pickTool(part, "select");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    editor.selection.selectEntity("line0");
    check(SceneCadAdapter.of(scene).sketchCommand("construction"), "make open line construction");
    pickTool(part, "dimension");
    editor.selection.clear();
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -30, 8, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("m") && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "place horizontal distance");
    final id = editor.selection.constraints()[0];
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit(id) && SceneCadAdapter.of(scene).sketchKey("1")
      && SceneCadAdapter.of(scene).sketchKey("2")
      && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "existing redundancy elsewhere does not turn a driving dimension into a measurement");
    publishSketch(part);
    final after = part.current.source;
    check(after.contains("horizontalDistance") && after.contains("length = 12mm")
      && !after.contains("reference = true"), "persist driving horizontal distance");
    check(session.document.undo() && part.current.source == original && session.document.redo(), "driving history");
    final width = part.current.sceneTree().find(node -> node.kind == "horizontalDistance")
      ?? throw Exception("Missing width");
    check(part.editDimension("a1", width.id, "-12", part.revision).unwrap()
      && part.current.source.contains("length = -12mm") && session.document.undo(), "signed driving distance");
    pickTool(part, "select");
    final select = (SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor")).selection;
    select.selectEntity("d2");
    check(SceneCadAdapter.of(scene).sketchCommand("copy") && SceneCadAdapter.of(scene).sketchCommand("paste"),
      "paste construction with dimension");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction copy");
    final sketch = SceneCadAdapter.of(scene).sketchDraftSnapshot() ?? throw Exception("Missing pasted line");
    check(sketch.entities().count(e -> e.construction) == 2
      && sketch.constraints().count(c -> c.kind == "horizontalDistance" && !c.reference) == 2,
      "copied construction and remapped dimensions");
    part.cancelSketch();
    final before = part.current.source;
    pickTool(part, "select");
    final toggle = (SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor")).selection;
    toggle.selectEntity("d2");
    check(SceneCadAdapter.of(scene).sketchKey("x") && part.applySketch().isErr() && part.current.source == before,
      "reject open contour");
    check(SceneCadAdapter.of(scene).sketchUndo() && !part.applySketch().unwrap(),
      "undo rejected toggle without a project edit");

    pickTool(part, "arc");
    sketchClick(part, -35, -8, 0.05);
    sketchClick(part, -32, -8, 0.05);
    sketchClick(part, -35, -5, 0.05);
    pickTool(part, "select");
    final arcPick = (SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing arc editor")).selection;
    arcPick.selectEntity("arc0");
    check(SceneCadAdapter.of(scene).sketchKey("x") && SceneCadAdapter.of(scene).sketchKey("ctrl+c")
      && SceneCadAdapter.of(scene).sketchKey("ctrl+v"),
      "copy construction arc");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction arcs");
    final arcs = SceneCadAdapter.of(scene).sketchDraftSnapshot() ?? throw Exception("Missing arcs");
    check(arcs.entities().count(e -> e.kind == "arc" && e.construction) == 2,
      "pasted arcs remain construction");
    part.cancelSketch();
  }

  public static function dimensionsAndClipboard(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing lug");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final source = part.current.source;
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("d"), "dimension shortcut");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing dimension editor");
    function measure(kind:String, points:Array<String>, entities:Array<String>, mode:Int):Void {
      editor.selection.clear();
      for (id in points) editor.selection.selectPoint(id, true);
      for (id in entities) editor.selection.selectEntity(id, true);
      for (_ in 0...mode) check(SceneCadAdapter.of(scene).sketchKey("m"), "cycle dimension");
      check(SceneCadAdapter.of(scene).sketchKey("Enter"), "place dimension");
      final id = editor.selection.constraints()[0];
      final item = editor.peek().constraints().find(c -> c.id == id) ?? throw Exception("Missing " + kind);
      check(item.kind == kind && item.reference && !SceneCadAdapter.of(scene).sketchBeginDimensionEdit(id),
        "measured " + kind);
    }
    measure("horizontalDistance", ["11", "13"], [], 1);
    measure("verticalDistance", ["11", "13"], [], 2);
    measure("lineDistance", ["14"], ["22"], 0);
    measure("diameter", [], ["25"], 1);
    measure("arcLength", [], ["24"], 2);
    measure("angle", [], ["21", "22"], 0);
    publishSketch(part);
    final measured = part.current.source;
    check(measured.contains("reference = true") && session.document.undo() && part.current.source == source
      && session.document.redo() && part.current.source == measured, "reference history");
    drawProfile(part, "circle", -30, -5, -28, -5);
    pickTool(part, "select");
    final select = (SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing clipboard editor")).selection;
    select.selectEntity("circle0");
    check(SceneCadAdapter.of(scene).sketchKey("ctrl+c") && SceneCadAdapter.of(scene).sketchKey("ctrl+v"),
      "copy and paste a circle");
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo(), "paste is a local edit");
    select.selectEntity("25");
    check(SceneCadAdapter.of(scene).sketchKey("x"), "toggle existing circle");
    publishSketch(part);
    near(volume(part), initial + Math.PI * (64 - 8) * 12, "construction circle and two holes");
    final edited = part.current.source;
    check(edited.contains("construction = true"), "insert optional construction flag");
    final path = std.process.Environment.temporaryDirectory().join("clipboard-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen clipboard sketch");
    final reopened = session.scene;
    final sketch = SceneCadAdapter.of(reopened).sketchDraftSnapshot() ?? throw Exception("Missing clipboard sketch");
    final refs = sketch.constraints().filter(c -> c.reference);
    check(refs.length == 6 && !SceneCadAdapter.of(reopened).sketchKey("ctrl+v"),
      "reference flags survive and clipboard is draft-local");
    for (c in refs) {
      check(!SceneCadAdapter.of(reopened).sketchBeginDimensionEdit(c.id)
        && !SceneCadAdapter.of(reopened).sketchCommand("dimension", c.id + "=4"),
        "reference remains read-only");
    }
    final copies = sketch.entities().filter(e -> e.kind == "circle" && e.id != "25");
    check(copies.length == 2 && copies[0].first != copies[1].first, "independent circle identities");
    for (circle in copies) {
      check(sketch.constraints().find(c -> c.kind == "radius" && c.first == circle.id) != null,
        "remap each radius");
    }
    final pose = SceneCadAdapter.of(reopened).sketchDraftSolution() ?? throw Exception("Missing pasted pose");
    near(pose.x(copies[1].first), -25, "clipboard offset");
    near(pose.y(copies[1].first), 0, "clipboard offset y");
    check(sketch.constraints().find(c -> c.kind == "fixed" && c.first == copies[1].first) == null,
      "paste omits fixed anchors");
    final current = SceneCadAdapter.of(reopened).sketchEditor() ?? throw Exception("Missing editor");
    current.selection.selectEntity("25");
    check(SceneCadAdapter.of(reopened).sketchCommand("construction"), "restore original contour");
    publishSketch(loaded);
    near(volume(loaded), initial - Math.PI * 8 * 12, "restore pin cut");
    final diameter = refs.find(c -> c.kind == "diameter") ?? throw Exception("Missing diameter");
    check(!SceneCadAdapter.of(reopened).sketchBeginDimensionEdit(diameter.id) && !loaded.editingSketch
      && loaded.editDimension("a1", diameter.id, "18", loaded.revision).isErr(),
      "reject measured edits outside the draft");
    check(loaded.editDimension("a1", "42", "9", loaded.revision).unwrap() && loaded.beginSketch(),
      "change driving radius");
    final updated = SceneCadAdapter.of(reopened).sketchDraftSolution() ?? throw Exception("Missing updated pose");
    near(updated.measured(diameter.id), 18, "diameter follows radius");
    loaded.cancelSketch();
  }

  public static function tangentChain(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    pickTool(part, "line");
    sketchClick(part, -40, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, -30, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("Tab") && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "type horizontal angle");
    check(SceneCadAdapter.of(scene).sketchKey("a") && SceneCadAdapter.of(scene).sketchToolName() == "line",
      "switch to tangent segment within chain");
    sketchClick(part, -25, 5, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("l"), "resume straight segments");
    sketchClick(part, -40, 0, 0.05);
    publishSketch(part);
    final path = std.process.Environment.temporaryDirectory().join("tangent-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing curve");
    check(loaded.beginSketch(), "reopen tangent chain");
    final sketch = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing tangent chain");
    final angle = sketch.constraints().find(c -> c.kind == "angle") ?? throw Exception("Missing angle");
    check(sketch.entities().find(e -> e.id == angle.first && e.construction) != null
      && sketch.constraints().find(c -> c.kind == "tangent" && c.first == angle.second) != null,
      "angle axis and tangent share the correct references");
    loaded.cancelSketch();

    // Off-axis pointer positions trigger horizontal inference. Warm starts used to
    // place this free arc differently from a fresh solve of the same source.
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final free = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing second part");
    drawProfile(free, "line", -38.112, -4.58, -25.16, -4.388, {pixel: 0.3});
    check(SceneCadAdapter.of(session.scene).sketchKey("a"), "tangent shortcut after inference");
    sketchClick(free, -23.043, 7.179, 0.3);
    check(SceneCadAdapter.of(session.scene).sketchKey("l"), "return to straight edge");
    sketchClick(free, -38.112, -4.58, 0.3);
    publishSketch(free);
    check(free.current.source.contains("tangent #"), "persist inferred tangent cut");
  }

  public static function arcDraft(root:String, clockwise:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("arcs-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final sign = clockwise ? -1 : 1;
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("a")
      && SceneCadAdapter.of(scene).sketchToolName() == "arc", "arc shortcut");
    sketchClick(part, -30, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, -24, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("5") && SceneCadAdapter.of(scene).sketchKey("Enter"), "set arc radius");
    SceneCadAdapter.of(scene).sketchPointer(1, -30, sign * 6, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("9") && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter"), "set arc sweep");
    drawProfile(part, "line", -30, sign * 5, -25, 0, {pixel: 0.05});
    publishSketch(part);
    final after = part.current.source;
    check(after.contains("clockwise = " + clockwise) && after.contains("angle = " + sign * 90 + "deg"),
      "direction and signed angular quantity");
    near(volume(part), initial - (Math.PI / 4 - 0.5) * 25 * 12, "circular segment cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "arc history");
    session.save();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing arc part");
    check(loaded.current.source == after && loaded.beginSketch(), "reopened arc");
    final sketch = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing arc draft");
    final arc = sketch.entities().find(e -> e.kind == "arc" && e.id != "24") ?? throw Exception("Missing arc");
    check(arc.clockwise == clockwise, "arc orientation");
    final sweep = sketch.constraints().find(c -> c.kind == "angle") ?? throw Exception("Missing sweep");
    near(sweep.value, sign * Math.PI / 2, "signed radians", 1e-8);
    check(SceneCadAdapter.of(session.scene).sketchBeginDimensionEdit(sweep.id), "open sweep from label");
    if (clockwise) check(SceneCadAdapter.of(session.scene).sketchKey("-"), "negative sweep");
    check(SceneCadAdapter.of(session.scene).sketchKey("6") && SceneCadAdapter.of(session.scene).sketchKey("0")
      && SceneCadAdapter.of(session.scene).sketchKey("Enter"),
      "change sweep");
    publishSketch(loaded);
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "edited sweep");
    check(loaded.editDimension("a1", sweep.id, "" + sign * 90, loaded.revision).unwrap(), "restore sweep in degrees");
    near(volume(loaded), initial - (Math.PI / 4 - 0.5) * 25 * 12, "restored sweep");
    final row = materia.cad.ui.PartInspector.rows(loaded).find(r -> r.id == "part." + sweep.id + ".angle")
      ?? throw Exception("Missing sweep inspector");
    final commit = row.commit ?? throw Exception("Missing edit");
    final context = haxeon.ui.core.Command.CommandContext(session.document);
    check(commit(context, Float(sign * 60), null).isApplied(), "inspector edits degrees");
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "inspector sweep");
    check(session.document.undo(), "undo inspector edit");
    Files.writeText(path, after.replace("angle = " + sign * 90 + "deg", "angle = " + sign * 45 + "deg * 2")).unwrap();
    session.open(path);
    check(!SceneCadAdapter.of(session.scene).sketchBeginDimensionEdit(sweep.id), "protect computed angle");
  }

  public static function geometricConstraints(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing lug");
    drawProfile(part, "guide", -40, 0, -30, 0, {ctrl: true});
    drawProfile(part, "guide", -20, 0, -10, 0, {ctrl: true});
    drawProfile(part, "guide", -30, -10, -30, 10, {ctrl: true});
    pickTool(part, "select");
    final pick = (SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor")).selection;
    function constrain(kind:String, points:Array<String>, entities:Array<String>):Void {
      pick.clear();
      for (id in points) pick.selectPoint(id, true);
      for (id in entities) pick.selectEntity(id, true);
      check(SceneCadAdapter.of(scene).sketchCommand("constrain", kind),
        kind + " " + SceneCadAdapter.of(scene).sketchMessage());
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
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing guide part");
    check(loaded.beginSketch(), "reopen relations");
    final relations = (SceneCadAdapter.of(session.scene).sketchDraftSnapshot()
      ?? throw Exception("Missing guides")).constraints();
    check(relations.find(c -> c.kind == "collinear" && c.first == "d6" && c.second == "d7") != null
      && relations.find(c -> c.kind == "concentric" && c.first == "24" && c.second == "25") != null
      && relations.find(c -> c.kind == "symmetric" && c.third == "d8") != null
      && relations.find(c -> c.kind == "pointSymmetric" && c.third == "d1") != null, "preserve all relation targets");
    loaded.cancelSketch();
  }

  public static function lineChain(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("chain-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && SceneCadAdapter.of(scene).sketchKey("l"), "line shortcut");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    check(!SceneCadAdapter.of(scene).sketchKey("z") && !SceneCadAdapter.of(scene).sketchKey("ctrl+v")
      && !SceneCadAdapter.of(scene).sketchSetTool("tool:nonexistent")
      && !SceneCadAdapter.of(scene).sketchSupportsCommand("constrain",
      "unknown") && !SceneCadAdapter.of(scene).sketchCommand("construction")
      && SceneCadAdapter.of(scene).sketchToolName() == "line", "unsupported inputs leave the line active");
    sketchClick(part, -40, -5, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, -32, -5, 0.05);
    check(editor.hud.fields().length == 2 && SceneCadAdapter.of(scene).sketchKey("1")
      && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter"),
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
    check(SceneCadAdapter.of(scene).sketchCommand("constrain", "parallel"), "parallel opposite edges");
    final free = editor.diagnostic()?.degreesOfFreedom ?? 0;
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line3", true);
    check(SceneCadAdapter.of(scene).sketchCommand("constrain", "perpendicular"),
      "perpendicular closing edge " + SceneCadAdapter.of(scene).sketchMessage());
    check((editor.diagnostic()?.degreesOfFreedom ?? free) < free, "constraint removes freedom");
    check(SceneCadAdapter.of(scene).sketchAnnotations(0.1).find(a -> a.constraintId == "perpendicular0") != null,
      "perpendicular symbol");
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo(), "local constraint history");
    editor.selection.clear();
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line1", true);
    check(SceneCadAdapter.of(scene).sketchCommand("constrain", "equal"), "equal sides");
    publishSketch(part);
    final result = part.current.source;
    check(result.contains('length = 10mm') && result.contains('parallel #')
      && result.contains('perpendicular #') && result.contains('equal #')
      && result.contains('start = "d3" end = "d0"'), "mapped closing edge and relationships");
    near(volume(part), initial - 1200, "square cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "chain project history");
    session.save();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened chain");
    check(loaded.current.source == result && loaded.beginSketch(), "reopened chain source");
    near(volume(loaded), initial - 1200, "reopened square");
    final restored = SceneCadAdapter.of(session.scene).sketchDraftSnapshot() ?? throw Exception("Missing chain");
    check(restored.constraints().find(c -> c.kind == "perpendicular" && c.first == "d4" && c.second == "d7") != null
      && restored.constraints().find(c -> c.kind == "equal" && c.first == "d4" && c.second == "d5") != null,
      "reopened constraints reference the same lines");
    loaded.cancelSketch();

    // Coincident points retain distinct identities. A tangent guide does not cut the solid.
    drawProfile(loaded, "guide", -8, 8, 8, 8, {ctrl: true});
    drawProfile(loaded, "guide", 8, 8, 12, 12, {ctrl: true});
    pickTool(loaded, "select");
    final selected = (SceneCadAdapter.of(session.scene).sketchEditor()
      ?? throw Exception("Missing guide editor")).selection;
    selected.selectPoint("p1");
    selected.selectPoint("p2", true);
    check(SceneCadAdapter.of(session.scene).sketchCommand("constrain", "coincident"),
      "join independent guide endpoints");
    selected.selectEntity("line0");
    selected.selectEntity("25", true);
    check(SceneCadAdapter.of(session.scene).sketchCommand("constrain", "tangent"), "tangent guide");
    publishSketch(loaded);
    session.save();
    session.open(path);
    final guides = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing guides");
    check(guides.beginSketch(), "reopen guides");
    final relations = (SceneCadAdapter.of(session.scene).sketchDraftSnapshot()
      ?? throw Exception("Missing guide draft")).constraints();
    check(relations.find(c -> c.kind == "coincident" && c.first != c.second) != null
      && relations.find(c -> c.kind == "tangent" && c.second == "25") != null, "reopened guide relationships");
    near(volume(guides), initial - 1200, "guides preserve volume");
    guides.cancelSketch();
  }

  public static function mixedSketch(root:String, cm:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("mixed-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final fixture = Files.readText(root + "/cad/examples/two-sketch-lug.part.hxon").unwrap();
    final source = cm ? fixture.replace("#aa03 {", '#aa03 { length_unit = "cm"') : fixture;
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final k = cm ? 0.1 : 1.0;
    final pixel = k * 0.1;
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume() / (k * k * k);
    final expected = volume(part) + (400 - Math.PI * 9) * 12;
    drawProfile(part, "circle", -25 * k, 0, -22 * k, 0, {pixel: pixel});
    pickTool(part, "contour");
    sketchClick(part, -25 * k, 3 * k, pixel);
    check(part.applySketch().isErr() && SceneCadAdapter.of(scene).sketchKey("Enter"), "require removal confirmation");
    check(!part.applySketch().unwrap() && part.current.source == source && !session.document.canUndo, "net zero draft");

    drawProfile(part, "guide", -40 * k, -8 * k, -30 * k, 0, {pixel: pixel});
    drawProfile(part, "circle", -30 * k, 0, -26 * k, 0, {pixel: pixel});
    pickTool(part, "move");
    SceneCadAdapter.of(scene).sketchPointer(0, -35 * k, -4 * k, pixel, true);
    SceneCadAdapter.of(scene).sketchPointer(1, -32 * k, 0, pixel);
    SceneCadAdapter.of(scene).sketchPointer(2, -32 * k, 0, pixel);
    function type(id:String, keys:Array<String>):Void {
      check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit(id), "open " + id);
      for (key in keys) check(SceneCadAdapter.of(scene).sketchKey(key), "type " + key);
    }
    type("41", cm ? ["7", "Enter"] : ["7", "0", "Enter"]);
    type("radius0", cm ? ["0", ".", "3", "Enter"] : ["3", "Enter"]);
    check(part.current.source == source && !session.document.canUndo, "mixed draft isolated");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.contains('center = "d1"') && edited.contains("length = 70mm"), "mapped reference and reach");
    near(volume(part), expected, "mixed volume");
    check(session.document.undo() && part.current.source == source && !session.document.canUndo, "one exact undo");
    check(session.document.redo() && part.current.source == edited, "exact redo");
    session.save();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen mixed draft");
    final pose = SceneCadAdapter.of(session.scene).sketchDraftSolution() ?? throw Exception("Missing pose");
    near(pose.x("d1"), -27 * k, "attached center x");
    near(pose.y("d1"), 4 * k, "attached center y");
    near(pose.x("11"), -70 * k, "reach");
    near(volume(loaded), expected, "reopened volume");
    loaded.cancelSketch();
  }

  public static function sketchMoves(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part host");
    function pose():materia.cad.sketch.SolvedSketch return SceneCadAdapter.of(scene).sketchDraftSolution()
      ?? throw Exception("Missing pose");
    function start(x:Float, y:Float, shift:Bool):Void {
      pickTool(part, "move");
      SceneCadAdapter.of(scene).sketchPointer(0, x, y, 0.1, shift);
    }
    final original = part.current.source;
    start(-60, -20, false);
    SceneCadAdapter.of(scene).sketchPointer(2, -54, -16, 0.1);
    check(!part.applySketch().unwrap() && part.current.source == original && !session.document.canUndo,
      "driving reach remains locked");
    drawProfile(part, "guide", -40, -8, -30, 0);
    publishSketch(part);
    drawProfile(part, "circle", -30, 0, -26, 0);
    publishSketch(part);
    final before = part.current.source;
    start(-30, 0, false);
    check(SceneCadAdapter.of(scene).sketchMessage().contains("Shift"), "fixed anchor requires explicit gesture");
    start(-30, 0, true);
    SceneCadAdapter.of(scene).sketchPointer(1, -27, 4, 0.1);
    near(pose().x("d1"), -27, "shared center previews");
    check(part.current.source == before, "preview leaves source intact");
    SceneCadAdapter.of(scene).sketchKey("Escape");
    near(pose().x("d1"), -30, "cancel restores solution");
    start(-35, -4, true);
    SceneCadAdapter.of(scene).sketchPointer(1, -33, -2, 0.1);
    SceneCadAdapter.of(scene).sketchPointer(2, -32, 0, 0.1);
    near(pose().x("d0"), -37, "first guide endpoint");
    near(pose().y("d1"), 4, "circle center follows guide");
    publishSketch(part);
    final after = part.current.source;
    check(after.contains("x = -56mm") && after.contains('center = "d1"'), "untouched seeds and identity");
    check(session.document.undo() && part.current.source == before, "one undo for full drag");
    check(session.document.redo() && part.current.source == after, "redo exact drag");
    check(session.document.undo() && session.document.undo() && session.document.undo(), "reset moves");
    drawProfile(part, "guide", -40, -20, -35, 0);
    publishSketch(part);
    start(-40, -20, false);
    SceneCadAdapter.of(scene).sketchPointer(1, -35, -15, 0.1);
    near(pose().y("d0"), -20, "on-curve target stays constrained");
    near(pose().x("d0"), -35, "slide along line");
    SceneCadAdapter.of(scene).sketchPointer(2, -35, -15, 0.1);
    publishSketch(part);
    check(part.current.source.contains("pointOn #"), "persist slide");
    final path =
      std.process.Environment.temporaryDirectory().join("drag-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final protectedSource = original.replace("    point #10", '    point #d1 { x = -30mm - 5mm y = 0mm }\n'
      + '    line #d2 { start = "11" end = "d1" construction = true }\n'
      + '    fixed #d3 { point = "d1" }\n    point #10');
    Files.writeText(path, protectedSource).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing formula part");
    check(loaded.current.inspectorRow("d1", "x")?.isFormula == true, "fixture has a formula coordinate");
    pickTool(loaded, "move");
    final loadedScene = ((loaded.scene as? SceneCadAdapter)?.host as? app.scene.EditorScene)
      ?? throw Exception("Expected EditorScene");
    SceneCadAdapter.of(loadedScene).sketchPointer(0, -35, 0, 0.1, true);
    SceneCadAdapter.of(loadedScene).sketchPointer(2, -32, 4, 0.1);
    check(loaded.applySketch().isErr() && loaded.sketchMessage.contains("expression")
      && loaded.current.source == protectedSource && !session.document.canUndo, "formula move stays atomic");
    loaded.cancelSketch();
    check(!session.isDirty(), "discard blocked move");
  }

  public static function sketchRelationships(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/lug.part.hxon");
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part host");
    final scene = session.scene;
    function volume():Float return (part.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    function draw(tool:String, x:Float, y:Float, u:Float, v:Float, ctrl:Bool = false):Void {
      drawProfile(part, tool, x, y, u, v, {ctrl: ctrl});
      publishSketch(part);
    }
    function pick(x:Float, y:Float):Void {
      pickTool(part, "contour");
      sketchClick(part, x, y, 0.1);
    }
    function confirm():Void {
      check(SceneCadAdapter.of(scene).sketchKey("Enter"),
        "confirm removal: " + SceneCadAdapter.of(scene).sketchMessage());
      publishSketch(part);
    }
    final initial = volume();
    final original = part.current.source;
    draw("guide", -59.9, -20, -35, 0);
    final guided = part.current.source;
    check(guided.contains('start = "11" end = "d0" construction = true'), "reuse solved endpoint");
    near(volume(), initial, "construction does not change solid");
    draw("circle", -35.02, 0.01, -31, 0);
    final drilled = part.current.source;
    check(drilled.contains('center = "d0"'), "share guide point");
    near(volume(), initial - Math.PI * 16 * 12, "snapped drill");
    pick(-35, 4);
    check(SceneCadAdapter.of(scene).sketchRemoval()?.points?.length == 0
      && SceneCadAdapter.of(scene).sketchRemoval()?.constraints?.length == 1
      && part.current.source == drilled, "preview protects shared point: " + SceneCadAdapter.of(scene).sketchMessage());
    confirm();
    near(volume(), initial, "delete circle");
    check(part.current.source == guided && session.document.undo() && part.current.source == drilled, "undo deletion");
    pick(-47.5, -10);
    confirm();
    check(!part.current.source.contains("construction = true") && part.current.source.contains("point #d0"),
      "keep circle center");
    near(volume(), initial - Math.PI * 16 * 12, "guide removed");
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && part.current.source == original, "restore original");
    draw("guide", -30.1, -20, -40, 20);
    check(part.current.source.contains("midpoint #") && part.current.source.contains("pointOn #"),
      "persist both snap constraints");
    check(part.editDimension("a1", "41", "70", part.revision).unwrap(), "move guide reference");
    check(part.beginSketch(), "inspect moved guide");
    final moved = SceneCadAdapter.of(scene).sketchDraftSolution() ?? throw Exception("Missing guide pose");
    near(moved.x("d0"), -35, "midpoint follows changed reach");
    near(moved.y("d1"), 20, "opposite point remains on edge");
    part.cancelSketch();
    check(session.document.undo(), "restore guide references");
    draw("guide", -35, 0, -21, 3);
    final paired = part.current.source;
    pick(-32.5, -10);
    check(SceneCadAdapter.of(scene).sketchRemoval() == null
      && SceneCadAdapter.of(scene).sketchMessage().contains("midpoint")
      && part.current.source == paired,
      "refuse dependent deletion: " + SceneCadAdapter.of(scene).sketchMessage());
    part.cancelSketch();
    check(session.document.undo() && session.document.undo() && part.current.source == original, "no rejected history");
    draw("guide", -59.9, -20, -35, 0, true);
    check(part.current.source.contains('start = "d0"'), "Ctrl bypasses snapping");
    check(session.document.undo(), "undo free guide");
    draw("guide", -39, 6, -29, 13);
    final diagonal = part.current.source;
    draw("rectangle", -39.1, 6, -29, 13);
    check(!part.current.source.contains("Width ") && !part.current.source.contains("Height "),
      "opposite anchors drive rectangle");
    near(volume(), initial - 70 * 12, "guide drives corners");
    pick(-34, 6);
    check(SceneCadAdapter.of(scene).sketchRemoval()?.points?.length == 2, "keep diagonal guide points");
    confirm();
    check(part.current.source == diagonal, "delete anchored box");
    pick(-34, 9.5);
    confirm();
    check(part.current.source == original, "delete diagonal");
    draw("rectangle", -39, 6, -29, 13);
    pick(-34, 6);
    check(SceneCadAdapter.of(scene).sketchRemoval()?.edges?.length == 4
      && SceneCadAdapter.of(scene).sketchRemoval()?.points?.length == 4,
      "pick complete rectangle: " + SceneCadAdapter.of(scene).sketchMessage());
    confirm();
    check(part.current.source == original, "delete rectangle and dimensions");
    pick(8, 0);
    confirm();
    pick(-30, -20);
    check(SceneCadAdapter.of(scene).sketchMessage().contains("at least one"), "protect last profile");
  }

  public static function sketchProfiles(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part host");
    function active():PartSketch return part.activeSketch ?? throw Exception("No selected sketch");
    function volume():Float return (part.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final source = part.current.source;
    final initial = volume();
    final outline = active();
    check(part.sketches().length == 2 && outline.id == "a1", "list constrained sketches");
    final scene = session.scene;
    pickTool(part, "rectangle");
    final paint = std.reactive.Derived(() -> SceneCadAdapter.of(scene).sketchOverlay(0.02).length);
    defer paint.dispose();
    check(paint.value == 5, "solved outline can be cached during tracked paint");
    sketchClick(part, -38, -7, 0.1);
    SceneCadAdapter.of(scene).sketchPointer(1, -31, 4, 0.1);
    check((SceneCadAdapter.of(scene).sketchPreview()?.lines?.length ?? 0) > 0 && part.current.source == source,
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
    check(drilled.contains("// Keep the drill pattern")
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
      ?? throw Exception("Missing width dimension");
    check(part.editDimension("a1", width.id, "12", part.revision).unwrap(), "edit new driving dimension");
    near(volume(), initial - (Math.PI * 9 + 84) * 12, "regenerated rectangle");
    check(session.document.undo() && part.current.source == both, "restore rectangle");
    pickTool(part, "circle");
    sketchClick(part, -20, 0, 0.1);
    check(SceneCadAdapter.of(scene).sketchKey("Escape") && part.current.source == both, "cancel drawing");
    drawProfile(part, "rectangle", -20, 0, -20, 8);
    check(!part.applySketch().unwrap() && part.current.source == both && session.document.canRedo, "reject zero width");
    final path = std.process.Environment.temporaryDirectory().join("profiles-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = SceneCadAdapter.of(session.scene).part ?? throw Exception("Failed to reopen");
    check(loaded.current.source == both && loaded.selectSketch("a2")
      && loaded.activeSketch?.annotations(0.1)?.length == 2, "reopen multi-sketch part");
    Files.writeText(path, source.replace("#aa03 {", '#aa03 { length_unit = "cm"')).unwrap();
    session.open(path);
    final cm = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing cm part");
    drawProfile(cm, "circle", -3, 0, -2.7, 0, {pixel: 0.01});
    publishSketch(cm);
    check(cm.revision == 1, "centimetre profile");
    final model = cm.current.partDocument ?? throw Exception("Missing cm CAD");
    near(model.result().volume() * 1000, initial - Math.PI * 9 * 12, "circle respects part units");
  }
}
