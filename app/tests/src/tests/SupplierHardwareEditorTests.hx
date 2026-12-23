package tests;

import app.EditorScene;
import app.Main.ReferenceEditorApp;
import app.Present;
import app.SceneCodec;
import app.editor.ExtrusionBrowser;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import machinekit.extrusion.SupplierHardware;
import materia.assembly.AssemblyFrames;
import std.fs.Files;

/** Explicit source-dependent gate; fetch pinned source CAD before running. */
@:access(app.Main.ReferenceEditorApp) @:access(tests.ExtrusionLibraryTests) class SupplierHardwareEditorTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
    checks++;
  }

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6, message);

  /** The pinned supplier STEP for `id`, which is fetched and never committed. */
  static function source(id:String):String {
    var path = TestPaths.of("build/extrusion-supplier-research/" + SupplierHardware.info(id).cacheName + ".stp");
    if (!Files.metadata(path).isOk()) throw "Supplier STEP is missing at " + path
      + "; run python3 manufacturing/machinekit/tools/extrusion/fetch_supplier_hardware.py --download";
    return path;
  }

  static function reject(fn:Void->Void):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, "Invalid supplier source or mount rejected");
  }

  public static function main():Int {
    try {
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
    var scene = new EditorScene([]), browser = new ExtrusionBrowser();
    try {
      var path = source(SupplierHardware.BRACKET);
      check(scene.insertExtrusion("profile:MOTEDIS-20x20-I5", 300), "Create supplier stock");
      var parent = scene.selectedId;
      check(scene.importSupplierHardware(path, SupplierHardware.BRACKET),
        "Import checksum-verified original supplier solid");
      var child = scene.selectedId;
      var model = scene.extrusionPlacement.model(child);
      if (model == null) throw "Missing supplier model";
      check(model.supplierHardware() != null && model.length() == null,
        "Source hardware owns a fixed imported solid, not a cut-length recipe");
      check(model.component().bom.partNumber == SupplierHardware.BRACKET,
        "Hardware BOM uses the actual supplier identity");
      var snapshot = model.encode();
      reject(() -> {
        app.CadExtrusionModel.open(snapshot.replace('S5IBR2020', 'S5IBR2021'));
      });
      var changed = new app.CadExtrusionModel(cadkit.parametric.DocumentCodec.decode(snapshot));
      changed.document.add(new cadkit.parametric.features.BlockFeature(1, 1, 1));
      reject(() -> changed.component());
      changed.close();
      browser.useExisting(scene, child);
      browser.useTarget(scene, parent);
      browser.mountDistance = "100";
      var revision = scene.document.revision, preview = browser.preview(scene);
      check(preview != null && scene.document.revision == revision,
        "Actual supplier solid previews without a scene edit");
      check(browser.insert(scene), "Existing source hardware mounts without inserting a duplicate");
      check(scene.items().length == 2 && scene.extrusionPlacement.isMounted(child),
        "One bracket, one persistent fixed mate");
      var pose = scene.extrusionPlacement.objectPose(child);
      var seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
      var target = scene.extrusionPlacement.target(parent);
      var expected = AssemblyFrames.compose(target.pose, target.member.section.slotFrame(0, 0, 100));
      near(seated.x, expected.x, "Source origin maps mounting plane to the stock face");
      near(seated.z, expected.z, "Source screw window maps to the slot station");
      check(scene.document.undo() && !scene.extrusionPlacement.isMounted(child),
        "Undo removes the mate and retains the source solid");
      check(scene.document.redo() && scene.extrusionPlacement.isMounted(child),
        "Redo restores the source mounting reference");
      scene.setPositionXY(parent, 0.2, 0.3);
      scene.setExtrusionSlotDistance(child, 150);
      pose = scene.extrusionPlacement.objectPose(child);
      seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
      near(seated.x, 210, "Source bracket follows parent translation");
      near(seated.z, 150, "Source bracket follows slot station edits");
      reject(() -> scene.setExtrusionLength(parent, 150));
      var reopened = new EditorScene(SceneCodec.decode(SceneCodec.encode(scene)));
      check(reopened.extrusionPlacement.isMounted(child), "Save/reopen restores the source mate");
      var restored = reopened.extrusionPlacement.model(child);
      if (restored == null) throw "Missing restored model";
      var product = restored.supplierProduct();
      check(restored.supplierHardware() != null && product != null && product.sku == "732",
        "Save/reopen rechecks geometry and preserves SKU");
      check(reopened.extrusionPlacement.diagnostics.length == 0, "Reopened supplier mate solves without diagnostics");
      check(reopened.detachExtrusion(child), "Source hardware can detach");
      reopened.dispose();
      var schedule = new machinekit.extrusion.ExtrusionSchedule();
      schedule.add(model.component(), model.supplierProduct());
      check(schedule.bomCsv().indexOf('"732"') >= 0 && schedule.bomCsv().indexOf('"S5IBR2020"') >= 0,
        "BOM carries SKU and actual article number");
      scene.dispose();
    } catch (failure:Exception) {
      scene.dispose();
      throw failure;
    }
  }

  static function additionalModels():Void {
    for (id in [SupplierHardware.NUT, SupplierHardware.CAP20, SupplierHardware.CAP2040]) {
      var scene = new EditorScene([]), browser = new ExtrusionBrowser(), info = SupplierHardware.info(id);
      try {
        var profile = info.kind == "cap" ? info.profile : "MOTEDIS-20x20-I5";
        scene.insertExtrusion("profile:" + profile, 300);
        var parent = scene.selectedId;
        scene.importSupplierHardware(source(id), id);
        var child = scene.selectedId;
        var model = scene.extrusionPlacement.model(child);
        if (model == null) throw "Missing source hardware";
        check(model.supplierProduct() != null && model.component().bom.partNumber == id,
          "Supplier identity survives native geometry adaptation");
        reject(() -> SupplierHardware.verify(SupplierHardware.BRACKET,
          Files.readText(source(id)).unwrap()));
        browser.useExisting(scene, child);
        browser.useTarget(scene, parent);
        browser.mountDistance = "100";
        if (info.kind == "cap") browser.mountEnd = 1;
        check(browser.preview(scene) != null, "Source nut/cap has a fit preview");
        check(browser.insert(scene) && scene.items().length == 2, "Existing nut/cap mounts without duplication");
        var mate = scene.extrusionPlacement.mate(child);
        check(mate != null && (info.kind != "cap" || mate.end == 1),
          "Source attachment retains its slot/end mode");
        if (info.kind == "cap") {
          scene.setExtrusionLength(parent, 350);
          var pose = scene.extrusionPlacement.objectPose(child);
          var seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
          near(seated.z, 350, "Supplier finish cap follows cut-length edits");
          var hardware = model.supplierHardware();
          if (hardware == null) throw "Missing cap interface";
          reject(() -> machinekit.extrusion.ExtrusionMount.placement(new machinekit.extrusion.ExtrusionMember(profile,
            4), Present.of(hardware),
            {parent: parent, face: 0, slot: 0, distance: 0, end: 0}));
          reject(() -> machinekit.extrusion.ExtrusionMount
            .placement(new machinekit.extrusion.ExtrusionMember(id == SupplierHardware.CAP20 ? "MOTEDIS-20x40-I5"
            : "MOTEDIS-20x20-I5", 100), Present.of(hardware), {
              parent: parent,
              face: 0,
              slot: 0,
              distance: 0,
              end: 0
            }));
        } else {
          scene.setExtrusionSlotDistance(child, 150);
          var pose = scene.extrusionPlacement.objectPose(child);
          var seated = AssemblyFrames.compose(pose, model.component().connector("mount").frame);
          near(seated.z, 150, "Supplier nut retains its source screw axis while moving along a slot");
        }
        check(scene.document.undo() && scene.document.redo(), "Source nut/cap edits share scene history");
        var reopened = new EditorScene(SceneCodec.decode(SceneCodec.encode(scene)));
        check(reopened.extrusionPlacement.isMounted(child) && reopened.extrusionPlacement.diagnostics.length == 0,
          "Nut/cap mate persists and solves on reopen");
        var restored = reopened.extrusionPlacement.model(child);
        if (restored == null) throw "Missing reopened source";
        check(restored.supplierHardware() != null && restored.component().bom.partNumber == id,
          "Reopened source is reverified against its own product checksum");
        check(reopened.detachExtrusion(child), "Supplier nut/cap can detach");
        if (info.kind == "cap") {
          var state = new ExtrusionBrowser();
          state.useExisting(reopened, child);
          state.useTarget(reopened, parent);
          state.mountEnd = 0;
          check(state.insert(reopened), "Source cap can remount on the start end");
          var hardware = restored.supplierHardware();
          if (hardware == null) throw "Missing remounted source";
          var seated = AssemblyFrames.compose(reopened.extrusionPlacement.objectPose(child),
            hardware.connector("mount").frame);
          near(seated.z, 0, "Source start cap seats on the cut plane");
        }
        reopened.dispose();
        scene.dispose();
      } catch (failure:Exception) {
        scene.dispose();
        throw failure;
      }
    }
  }

  static function controls():Void {
    var fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    Files.createDirectory(TestPaths.of("build/supplier-hardware-test")).unwrap();
    var editor = new ReferenceEditorApp(fonts, TestPaths.of("build/supplier-hardware-test/workspace.json"));
    try {
      editor.scene.insertExtrusion("profile:MOTEDIS-20x20-I5", 300);
      var parent = editor.scene.selectedId;
      editor.scene.importSupplierHardware(source(SupplierHardware.BRACKET),
        SupplierHardware.BRACKET);
      var child = editor.scene.selectedId;
      editor.documentChanged();
      editor.commands.execute("extrusion.mount-selected");
      check(editor.extrusionBrowser.mountExistingId == child, "Mount command uses the selected source component");
      editor.scene.select(parent);
      var frame = new LayoutFrame(1600, 1000);
      ExtrusionLibraryTests.clickButton(editor, frame, "Use selected profile");
      ExtrusionLibraryTests.clickButton(editor, frame, "Confirm fixed slot mate");
      check(editor.scene.extrusionPlacement.isMounted(child) && editor.scene.items().length == 2,
        "UI confirm mounts the source solid without duplicate geometry");
      editor.commands.execute("editor.undo");
      check(!editor.scene.extrusionPlacement.isMounted(child), "UI mount uses one shared undo entry");
      editor.commands.execute("editor.redo");
      editor.session.save(TestPaths.of("build/supplier-hardware-test/mounted.materia"));
      var restored = new app.ProjectDocumentSession(null, false);
      restored.open(TestPaths.of("build/supplier-hardware-test/mounted.materia"));
      check(restored.scene.items().length == 2 && restored.scene.extrusionPlacement.isMounted(child),
        "Full saved-document API reopens source geometry and mate");
      var source = restored.scene.extrusionPlacement.model(child);
      if (source == null) throw "Missing document source";
      check(source.supplierHardware() != null && source.component().bom.partNumber == SupplierHardware.BRACKET,
        "Full document reopen rechecks source identity");
      restored.dispose();
      editor.scene.select(child);
      editor.commands.execute("extrusion.mount-selected");
      check(editor.extrusionBrowser.mountExistingId == child,
        "Source mount context exists before changing documents");
      editor.session.newDocument();
      editor.documentChanged();
      check(editor.extrusionBrowser.mountExistingId == "" && !editor.extrusionBrowser.mountEnabled
        && editor.extrusionBrowser.mountTarget == "",
        "New document clears source mount context and target");
      editor.dispose();
      fonts.dispose();
    } catch (failure:Exception) {
      editor.dispose();
      fonts.dispose();
      throw failure;
    }
  }
}
