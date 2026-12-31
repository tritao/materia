package tests;

import app.EditorApp;
import app.Present;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import materia.assembly.AssemblyFrames;
import materia.machine.catalog.SupplierLibraries;
import materia.machine.extrusion.SupplierHardware;
import materia.machine.extrusion.ui.EditorExtrusionScene;
import materia.machine.extrusion.ui.ExtrusionBrowser;
import materia.machine.extrusion.ui.ExtrusionEditing;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;
import std.fs.Files;

/** Explicit source-dependent gate; fetch pinned source CAD before running. */
@:access(app.EditorApp) @:access(tests.ExtrusionLibraryTests) class SupplierHardwareEditorTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
    checks++;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6, message);

  /** The pinned supplier STEP for `id`, which is fetched and never committed. */
  static function source(id:String):String {
    final path = SupplierLibraries.extrusionHardware() + "/" + SupplierHardware.info(id).cacheName + ".stp";
    if (!Files.metadata(path).isOk()) {
      throw "Supplier STEP is missing at " + path
        + "; run python3 manufacturing/machine/tools/extrusion/fetch_supplier_hardware.py --download";
    }
    return path;
  }

  static function reject(fn:() -> Void):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, "Invalid supplier source or mount rejected");
  }

  public static function main():Int {
    try {
      final bracketPath = SupplierLibraries.extrusionHardware() + "/"
        + SupplierHardware.info(SupplierHardware.BRACKET).cacheName + ".stp";
      if (!OptionalAssets.requireAbsoluteFile("SupplierHardwareEditorTests", bracketPath,
        "run python3 manufacturing/machine/tools/extrusion/fetch_supplier_hardware.py --download")) {
        return 0;
      }
      models();
      additionalModels();
      controls();
      println('Supplier hardware editor: $checks checks passed');
      return 0;
    } catch (failure:Exception) {
      println('Supplier hardware editor failed: $failure');
      return 1;
    }
  }

  static function models():Void {
    final scene = EditorScene([]);
    final browser = ExtrusionBrowser();
    defer scene.dispose();
    final path = source(SupplierHardware.BRACKET);
    check(ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(scene), "profile:MOTEDIS-20x20-I5", 300),
      "Create supplier stock");
    final parent = scene.selectedId;
    check(EditorExtrusionScene.of(scene).importSupplierHardware(path, SupplierHardware.BRACKET),
      "Import checksum-verified original supplier solid");
    final child = scene.selectedId;
    final model = EditorExtrusionScene.of(scene).extrusionPlacement.model(child);
    if (model == null) throw "Missing supplier model";
    check(model.supplierHardware() != null && model.length() == null,
      "Source hardware owns a fixed imported solid, not a cut-length recipe");
    check(model.component().bom.partNumber == SupplierHardware.BRACKET,
      "Hardware BOM uses the actual supplier identity");
    final snapshot = model.encode();
    reject(() -> {
      materia.machine.extrusion.ui.CadExtrusionModel.open(snapshot.replace('S5IBR2020', 'S5IBR2021'));
    });
    final changed =
      materia.machine.extrusion.ui.CadExtrusionModel(materia.cad.parametric.DocumentCodec.decode(snapshot));
    changed.document.add(materia.cad.parametric.features.BlockFeature(1, 1, 1));
    reject(() -> changed.component());
    changed.close();
    browser.useExisting(EditorExtrusionScene.of(scene), child);
    browser.useTarget(EditorExtrusionScene.of(scene), parent);
    browser.mountDistance = "100";
    final revision = scene.document.revision;
    final preview = browser.preview(EditorExtrusionScene.of(scene));
    check(preview != null && scene.document.revision == revision,
      "Actual supplier solid previews without a scene edit");
    check(browser.insert(EditorExtrusionScene.of(scene)),
      "Existing source hardware mounts without inserting a duplicate");
    check(scene.items().length == 2 && EditorExtrusionScene.of(scene).extrusionPlacement.isMounted(child),
      "One bracket, one persistent fixed mate");
    var pose = EditorExtrusionScene.of(scene).extrusionPlacement.objectPose(child);
    var seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
    final target = EditorExtrusionScene.of(scene).extrusionPlacement.target(parent);
    final expected = AssemblyFrames.compose(target.pose, target.member.section.slotFrame(0, 0, 100));
    near(seated.x, expected.x, "Source origin maps mounting plane to the stock face");
    near(seated.z, expected.z, "Source screw window maps to the slot station");
    check(scene.document.undo() && !EditorExtrusionScene.of(scene).extrusionPlacement.isMounted(child),
      "Undo removes the mate and retains the source solid");
    check(scene.document.redo() && EditorExtrusionScene.of(scene).extrusionPlacement.isMounted(child),
      "Redo restores the source mounting reference");
    scene.setPositionXY(parent, 0.2, 0.3);
    EditorExtrusionScene.of(scene).setExtrusionSlotDistance(child, 150);
    pose = EditorExtrusionScene.of(scene).extrusionPlacement.objectPose(child);
    seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
    near(seated.x, 210, "Source bracket follows parent translation");
    near(seated.z, 150, "Source bracket follows slot station edits");
    reject(() -> EditorExtrusionScene.of(scene).setExtrusionLength(parent, 150));
    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    check(EditorExtrusionScene.of(reopened).extrusionPlacement.isMounted(child),
      "Save/reopen restores the source mate");
    final restored = EditorExtrusionScene.of(reopened).extrusionPlacement.model(child);
    if (restored == null) throw "Missing restored model";
    final product = restored.supplierProduct();
    check(restored.supplierHardware() != null && product != null && product.sku == "732",
      "Save/reopen rechecks geometry and preserves SKU");
    check(EditorExtrusionScene.of(reopened).extrusionPlacement.diagnostics.length == 0,
      "Reopened supplier mate solves without diagnostics");
    check(EditorExtrusionScene.of(reopened).detachExtrusion(child), "Source hardware can detach");
    reopened.dispose();
    final schedule = materia.machine.extrusion.ExtrusionSchedule();
    schedule.add(model.component(), model.supplierProduct());
    check(schedule.bomCsv().contains('"732"') && schedule.bomCsv().contains('"S5IBR2020"'),
      "BOM carries SKU and actual article number");
  }

  static function additionalModels():Void {
    for (id in [SupplierHardware.NUT, SupplierHardware.CAP20, SupplierHardware.CAP2040]) {
      final scene = EditorScene([]);
      final browser = ExtrusionBrowser();
      final info = SupplierHardware.info(id);
      defer scene.dispose();
      final profile = info.kind == "cap" ? info.profile : "MOTEDIS-20x20-I5";
      ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(scene), "profile:" + profile, 300);
      final parent = scene.selectedId;
      EditorExtrusionScene.of(scene).importSupplierHardware(source(id), id);
      final child = scene.selectedId;
      final model = EditorExtrusionScene.of(scene).extrusionPlacement.model(child);
      if (model == null) throw "Missing source hardware";
      check(model.supplierProduct() != null && model.component().bom.partNumber == id,
        "Supplier identity survives native geometry adaptation");
      reject(() -> SupplierHardware.verify(SupplierHardware.BRACKET,
        Files.readText(source(id)).unwrap()));
      browser.useExisting(EditorExtrusionScene.of(scene), child);
      browser.useTarget(EditorExtrusionScene.of(scene), parent);
      browser.mountDistance = "100";
      if (info.kind == "cap") browser.mountEnd = 1;
      check(browser.preview(EditorExtrusionScene.of(scene)) != null, "Source nut/cap has a fit preview");
      check(browser.insert(EditorExtrusionScene.of(scene)) && scene.items().length == 2,
        "Existing nut/cap mounts without duplication");
      final mate = EditorExtrusionScene.of(scene).extrusionPlacement.mate(child);
      check(mate != null && (info.kind != "cap" || mate.end == 1),
        "Source attachment retains its slot/end mode");
      if (info.kind == "cap") {
        EditorExtrusionScene.of(scene).setExtrusionLength(parent, 350);
        final pose = EditorExtrusionScene.of(scene).extrusionPlacement.objectPose(child);
        final seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
        near(seated.z, 350, "Supplier finish cap follows cut-length edits");
        final hardware = model.supplierHardware();
        if (hardware == null) throw "Missing cap interface";
        reject(() -> materia.machine.extrusion.ExtrusionMount
          .placement(materia.machine.extrusion.ExtrusionMember(profile,
          4), Present.of(hardware),
          {parent: parent, face: 0, slot: 0, distance: 0, end: 0}));
        reject(() -> materia.machine.extrusion.ExtrusionMount
          .placement(materia.machine.extrusion.ExtrusionMember(id == SupplierHardware.CAP20 ? "MOTEDIS-20x40-I5"
          : "MOTEDIS-20x20-I5", 100), Present.of(hardware), {
            parent: parent,
            face: 0,
            slot: 0,
            distance: 0,
            end: 0
          }));
      } else {
        EditorExtrusionScene.of(scene).setExtrusionSlotDistance(child, 150);
        final pose = EditorExtrusionScene.of(scene).extrusionPlacement.objectPose(child);
        final seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
        near(seated.z, 150, "Supplier nut retains its source screw axis while moving along a slot");
      }
      check(scene.document.undo() && scene.document.redo(), "Source nut/cap edits share scene history");
      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      check(EditorExtrusionScene.of(reopened).extrusionPlacement.isMounted(child)
        && EditorExtrusionScene.of(reopened).extrusionPlacement.diagnostics.length == 0,
        "Nut/cap mate persists and solves on reopen");
      final restored = EditorExtrusionScene.of(reopened).extrusionPlacement.model(child);
      if (restored == null) throw "Missing reopened source";
      check(restored.supplierHardware() != null && restored.component().bom.partNumber == id,
        "Reopened source is reverified against its own product checksum");
      check(EditorExtrusionScene.of(reopened).detachExtrusion(child), "Supplier nut/cap can detach");
      if (info.kind == "cap") {
        final state = ExtrusionBrowser();
        state.useExisting(EditorExtrusionScene.of(reopened), child);
        state.useTarget(EditorExtrusionScene.of(reopened), parent);
        state.mountEnd = 0;
        check(state.insert(EditorExtrusionScene.of(reopened)), "Source cap can remount on the start end");
        final hardware = restored.supplierHardware();
        if (hardware == null) throw "Missing remounted source";
        final seated = AssemblyFrames.compose(EditorExtrusionScene.of(reopened).extrusionPlacement.objectPose(child),
          hardware.connector("mount").frame);
        near(seated.z, 0, "Source start cap seats on the cut plane");
      }
      reopened.dispose();
    }
  }

  static function controls():Void {
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    Files.createDirectory(TestPaths.of("build/supplier-hardware-test")).unwrap();
    final editor = EditorApp(fonts, TestPaths.of("build/supplier-hardware-test/workspace.json"));
    defer {
      editor.dispose();
      fonts.dispose();
    }
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(editor.scene), "profile:MOTEDIS-20x20-I5", 300);
    final parent = editor.scene.selectedId;
    EditorExtrusionScene.of(editor.scene).importSupplierHardware(source(SupplierHardware.BRACKET),
      SupplierHardware.BRACKET);
    final child = editor.scene.selectedId;
    editor.documentChanged();
    editor.commands.execute("extrusion.mount-selected");
    check((ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host").extrusionBrowser.mountExistingId == child,
      "Mount command uses the selected source component");
    editor.scene.select(parent);
    final frame = LayoutFrame(1600, 1000);
    ExtrusionLibraryTests.clickButton(editor, frame, "Use selected profile");
    ExtrusionLibraryTests.clickButton(editor, frame, "Confirm fixed slot mate");
    check(EditorExtrusionScene.of(editor.scene).extrusionPlacement.isMounted(child) && editor.scene.items().length == 2,
      "UI confirm mounts the source solid without duplicate geometry");
    editor.commands.execute("editor.undo");
    check(!EditorExtrusionScene.of(editor.scene).extrusionPlacement.isMounted(child),
      "UI mount uses one shared undo entry");
    editor.commands.execute("editor.redo");
    editor.session.save(TestPaths.of("build/supplier-hardware-test/mounted.materia"));
    final restored = app.project.ProjectDocumentSession(false);
    restored.open(TestPaths.of("build/supplier-hardware-test/mounted.materia"));
    check(restored.scene.items().length == 2
      && EditorExtrusionScene.of(restored.scene).extrusionPlacement.isMounted(child),
      "Full saved-document API reopens source geometry and mate");
    final source = EditorExtrusionScene.of(restored.scene).extrusionPlacement.model(child);
    if (source == null) throw "Missing document source";
    check(source.supplierHardware() != null && source.component().bom.partNumber == SupplierHardware.BRACKET,
      "Full document reopen rechecks source identity");
    restored.dispose();
    editor.scene.select(child);
    editor.commands.execute("extrusion.mount-selected");
    check((ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host").extrusionBrowser.mountExistingId == child,
      "Source mount context exists before changing documents");
    editor.session.newDocument();
    editor.documentChanged();
    check((ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host").extrusionBrowser.mountExistingId == ""
      && !(ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host").extrusionBrowser.mountEnabled
      && (ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host").extrusionBrowser.mountTarget == "",
      "New document clears source mount context and target");
  }
}
