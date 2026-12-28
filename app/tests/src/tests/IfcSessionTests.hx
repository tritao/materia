package tests;

import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.core.project.FileDocumentOpener;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.workbench.DocumentDomain.WorkbenchDomains;
import app.core.workbench.EditorPluginBundle;
import app.project.ProjectDocumentSession;
import app.scene.EditorSceneTree;
import app.workbench.BuiltinWorkbenches;
import bimkit.IfcExporter;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.ui.IfcDocumentDomain.IfcFileOpener;
import bimkit.ui.IfcHierarchyProvider;
import bimkit.ui.IfcInspectorPanel;
import bimkit.ui.IfcSession;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.theme.Theme;
import materialkit.MaterialLibrary;
import std.fs.Files;
import std.fs.TempDir;

/** Opening `.ifc` files through `EditorPluginBundle`, and the session, hierarchy and inspector they get. */
class IfcSessionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("IfcSessionTests failed: " + message);
  }

  static function building():Building {
    final shell = Assembly("ext", "Exterior Wall", 200, [Layer("block", "Concrete Block", 200)]);
    final floor = Assembly("slab-asm", "Concrete Floor", 200, [Layer("conc", "Concrete", 200)]);
    final lobby = Space("lobby", "Lobby", "entry", {x: 0, y: 0, width: 6000, depth: 5000});
    final office = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 5000});
    final window = Opening("win-1", "North Window", "window", 900, 1200, 1400, 900, 80);
    final door = Opening("door-1", "Main Door", "door", 900, 900, 2100, 0, 55);
    final north = Wall("g-north", "North Wall", "lobby", "north", "", shell, 0, 4800, false, 6000, [window], 0, 0);
    final south = Wall("g-south", "South Wall", "lobby", "south", "", shell, 0, 0, false, 6000, [door], 0, 0);
    final upperNorth = Wall("u-north", "Upper Wall", "office", "north", "", shell, 0, 4800, false, 6000, [], 0, 0);
    final ground = Storey("ground", "Ground Storey", 0, 3200, 3000, [lobby], [],
      [Slab("g-slab", lobby, 200, null, floor)], [north, south]);
    final upper = Storey("upper", "Upper Storey", 3200, 3000, 3000, [office], [],
      [Slab("u-slab", office, 200, null, floor)], [upperNorth]);
    return Building.create("ifc-session", "Studio Building", [ground, upper]).unwrap();
  }

  static function registry():Void {
    final stub = StubFileOpener();
    final defaults = BuiltinWorkbenches.defaultBundle();
    final session = ProjectDocumentSession(false, defaults);
    defer session.dispose();
    check(!defaults.matchesFile("/tmp/a.stub"), "an unknown file type has no opener");
    final withStub = defaults.withFileOpener(stub);
    check(withStub.matchesFile("/tmp/a.stub"), "a registered opener matches");
    withStub.openFile(FileOpenContext(session, "/tmp/a.stub", std.bytes.Bytes.ofString("héllo")));
    check(stub.opened == "héllo", "the opener receives the file's text: " + stub.opened);
    check(!defaults.matchesFile("/tmp/a.stub"), "adding a custom opener must not mutate the base bundle");

    final withDefaultStub = EditorPluginBundle.empty()
      .withDefaultFileOpener(stub)
      .withDefaultFileOpener(StubFileOpener());
    check(withDefaultStub.fileOpeners().count(opener -> opener.id() == "stub") == 1,
      "default openers are registered once by id");
    check(defaults.fileOpeners().exists(opener -> opener.id() == IfcFileOpener.ID),
      "the default bundle registers the IFC opener");
    check(defaults.matchesFile("/tmp/Model.IFC"), "the extension's case does not matter");
  }

  static function parsing(source:String):Void {
    final ifc = IfcSession.fromSource(source, "/tmp/studio.ifc").unwrap();
    check(ifc.path == "/tmp/studio.ifc" && ifc.fileSizeBytes == source.byteLength(), "path and size are kept");
    check(ifc.summary().startsWith("IFC4 · 2 storeys · "), "summary: " + ifc.summary());
    check(ifc.errorCount == 0, 'an exported model has no errors, got ${ifc.errorCount}');
    check(IfcSession.fromSource("{}").isErr(), "text that is not STEP is an error");

    final wall = ifc.document.walls()[0];
    check(ifc.selectEntity(wall.entityId) && ifc.selectedStorey == wall.storeyName, "selecting a wall sets its storey");
    check(!ifc.selectEntity(-1) && ifc.selectedEntityId == wall.entityId, "an unknown id keeps the selection");
    final slab = ifc.document.slabs()[0];
    ifc.followSelection(IfcSession.keyOf(slab.entityId));
    check(ifc.selectedEntityId == slab.entityId, "the scene's selection is followed");
    _ = ifc.selectEntity(wall.entityId);
    ifc.followSelection(IfcSession.keyOf(slab.entityId));
    check(ifc.selectedEntityId == wall.entityId, "an unchanged scene selection keeps the inspector's");
  }

  static function geometry(source:String):Void {
    final ifc = IfcSession.fromSource(source).unwrap();
    final scene = ifc.prepareScene();
    final byId = [for (record in scene.records) record.id => record];
    check(byId.size() == scene.records.length
      && scene.records.length == ifc.spatialNodes().length + ifc.document.elements.length,
      "every entity has one scene object");
    final solid = ifc.document.walls().concat(ifc.document.slabs()).concat(ifc.document.doors())
      .concat(ifc.document.windows());
    check(solid.length == 7, 'the building has 7 solid elements, got ${solid.length}');
    for (element in solid) {
      final record = byId.get(IfcSession.keyOf(element.entityId));
      final mesh = record?.meshSnapshot == null ? null : scene.meshes.get(record?.meshSnapshot ?? "");
      check(record != null && record.visible && record.type == "cad-preview", element.name + " is a visible mesh");
      check(mesh != null && mesh.triangleCount() >= 12, element.name + " has triangles");
      if (record != null) check(Math.max(record.width, record.height) > 0.5, element.name + " is in metres");
    }

    final wall = byId.get(IfcSession.keyOf(ifc.document.walls()[0].entityId));
    if (wall == null) return;
    check(Math.abs(wall.width - 6) < 1e-6 && Math.abs(wall.height - 0.2) < 1e-6 && Math.abs(wall.depth - 3) < 1e-6,
      'the wall is 6 x 0.2 x 3 m, got ${wall.width} x ${wall.height} x ${wall.depth}');
    check(Math.abs(wall.x - 3) < 1e-6 && Math.abs(wall.z - 1.5) < 1e-6, "the wall is placed by its centre");
    final window = byId.get(IfcSession.keyOf(ifc.document.windows()[0].entityId));
    check(window != null && (MaterialLibrary.get(window.appearance?.finish ?? "neutral")?.visual?.alpha ?? 1.0) < 1,
      "windows are translucent");
    final slabs = [for (slab in ifc.document.slabs()) byId.get(IfcSession.keyOf(slab.entityId))?.meshSnapshot];
    check(slabs[0] == slabs[1], "equal shapes share a mesh");

    // Spaces and openings are not solids, and storeys have no shape.
    for (id in [
      ifc.document.storeys[0].entityId,
      ifc.document.spaces()[0].entityId,
      ifc.document.openings()[0].entityId
    ]) {
      final record = byId.get(IfcSession.keyOf(id));
      check(record != null && !record.visible && record.meshSnapshot == null, '#$id is only for selection');
    }
  }

  static function hierarchy(source:String):Void {
    final ifc = IfcSession.fromSource(source).unwrap();
    final provider = IfcHierarchyProvider(() -> ifc);
    final keys = [for (record in ifc.prepareScene().records) record.id];
    for (objects in [keys, []]) {
      final tree = provider.build(objects, id -> id);
      check(tree != null, "an open document has a tree");
      if (tree != null) checkTree(ifc, tree, keys);
    }
    check(IfcHierarchyProvider(() -> null).build([], id -> id) == null, "no document has no tree");
  }

  static function checkTree(ifc:IfcSession, tree:SceneHierarchySnapshot, keys:Array<String>):Void {
    final project = ifc.document.project;
    check(project != null && tree.rootOrder.join(",") == IfcSession.keyOf(project.entityId),
      "the project is the only root: " + tree.rootOrder.join(","));
    for (key in keys)
      check(tree.parents.exists(key) || tree.rootOrder.contains(key), key + " is missing from the tree");

    final wall = ifc.document.walls()[0];
    final path:Array<String> = [];
    var cursor = tree.parents.get(IfcSession.keyOf(wall.entityId));
    while (cursor != null) {
      final id = IfcSession.entityIdOf(cursor);
      path.push(id == null ? tree.groups.get(cursor)?.label ?? "" : ifc.spatialNode(id)?.entityType ?? "");
      cursor = tree.parents.get(cursor);
    }
    check(path.join(">") == "IfcWall>IFCBUILDINGSTOREY>IFCBUILDING>IFCSITE>IFCPROJECT",
      "wall ancestry: " + path.join(">"));

    final opening = ifc.document.openings()[0];
    final host = opening.hostElementId;
    check(host != null && tree.parents.get(IfcSession.keyOf(opening.entityId)) == IfcSession.keyOf(host),
      "an opening is under its wall");
  }

  static function inspector(source:String):Void {
    final ui = UiContext(null, TestPaths.hostFonts());
    defer ui.dispose();
    final frame = LayoutFrame(420, 3000);
    final tokens = Theme.light().tokens;
    final ifc = IfcSession.fromSource(source).unwrap();
    final overview = ui.submit(IfcInspectorPanel.build(ifc, tokens), frame);
    for (label in ["Schema", "IFC4", "STEP Header", "Validation", "Selected Entity"])
      check(UiQuery.find(overview, label) != null, 'the overview shows "$label"');

    final wall = ifc.document.walls()[0];
    _ = ifc.selectEntity(wall.entityId);
    final detail = ui.submit(IfcInspectorPanel.build(ifc, tokens), frame);
    check(UiQuery.find(detail, wall.globalId) != null && UiQuery.find(detail, "IfcWall") != null,
      "the detail card shows the wall's identity");
    for (set in wall.propertySets) check(UiQuery.find(detail, set.name) != null, "missing property set " + set.name);
    for (set in wall.quantities) check(UiQuery.find(detail, set.name) != null, "missing quantities " + set.name);

    // A reference to an entity that the file does not have is an error on the entity that makes it.
    final broken = IfcSession.fromSource("ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION((''),'2;1');\n"
      + "FILE_NAME('broken.ifc','',(''),(''),'','','');\nFILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n"
      + "#7=IFCRELAGGREGATES('guid',$,$,$,#98,(#99));\nENDSEC;\nEND-ISO-10303-21;\n").unwrap();
    check(broken.errorCount > 0, "a dangling reference is an error");
    final failed = ui.submit(IfcInspectorPanel.build(broken, tokens), frame);
    check(UiQuery.find(failed, "Validation Failed") != null, "errors fail validation");
    UiQuery.click(ui, UiQuery.require(failed, "#7", AccessibilityRole.Button));
    check(broken.selectedEntityId == 7, "a diagnostic selects its entity");
  }

  static function opening(source:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final file = temp.path.join("studio.ifc").toString();
    final malformed = temp.path.join("bad.ifc").toString();
    Files.writeText(file, source).unwrap();
    Files.writeText(malformed, "not STEP").unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(file);
    final ifc = session.extensions.get(IfcSession.DOC_KEY);
    final domain = WorkbenchDomains.active(session.workbenches(), session);
    check(ifc != null && domain != null && session.path == file, "opening an IFC file activates its domain");
    if (ifc == null || domain == null) return;
    check(!session.isDirty() && !domain.canSave(session) && !domain.canSaveAs(session)
      && !domain.allowsGenericObjectEdits(session) && !domain.supportsSimulation(), "the document is read-only");
    check(domain.statusSummary(session) == ifc.summary(), "the status bar shows the summary");

    // Selecting a row must reach the session through the scene, as it does in the editor.
    final tree = EditorSceneTree(session.scene, null, domain.hierarchyProvider(session));
    final door = ifc.document.doors()[0];
    tree.selectKey(IfcSession.keyOf(door.entityId));
    domain.onSelectionChanged(session, session.scene.treeSelectionKey());
    check(ifc.selectedEntityId == door.entityId, "selecting a hierarchy row selects its entity");

    // A click on the model selects through the same key. The upper slab's top is open to the sky away from its wall.
    final slab = ifc.document.slabs()[1];
    check(session.scene.pick(3, 2) == IfcSession.keyOf(slab.entityId),
      "a pick from above hits the upper slab: " + session.scene.pick(3, 2));

    var refused = false;
    try session.open(malformed) catch (_:Exception) refused = true;
    check(refused && session.path == file && session.extensions.get(IfcSession.DOC_KEY) == ifc,
      "a malformed file keeps the open document");
    check(session.tryOpenDesign(file), "a launch path can be an IFC file");
  }

  public static function run():Void {
    final source = IfcExporter.exportBuilding(building()).unwrap();
    registry();
    parsing(source);
    geometry(source);
    hierarchy(source);
    inspector(source);
    opening(source);
  }
}

private class StubFileOpener implements FileDocumentOpener {
  public var opened:String = "";

  public function new() {}
  public function id():String return "stub";
  public function matches(path:String):Bool return path.endsWith(".stub");
  public function open(context:FileOpenContext):Void opened = context.text();
}
