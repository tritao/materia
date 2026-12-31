package tests;

import materia.machine.extrusion.ui.EditorExtrusionScene;
import materia.machine.extrusion.ui.RecipeDocuments;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;
import app.EditorApp;
import app.Present;
import app.core.testing.UiQuery;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.bim.ui.ArchitectureSession;
import materia.machine.extrusion.ui.CadExtrusionModel;
import materia.machine.extrusion.ui.ExtrusionBrowser;
import materia.machine.extrusion.ui.ExtrusionEditing;
import materia.machine.extrusion.ui.ExtrusionFrameEditing;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel;
import materia.machine.extrusion.ui.ExtrusionObjectKind;
import materia.machine.extrusion.ui.ExtrusionProjectSchedule;
import materia.machine.extrusion.ui.MotedisCatalogPanel.MotedisCatalogSource;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import std.fs.Files;

@:access(app.EditorApp) @:access(app.scene.EditorScene) @:access(app.viewport.EditorPerspectiveViewport)
@:access(app.project.ProjectDocumentSession)
class ExtrusionLibraryTests {
  static var checks = 0;

  static function extrusionHost(editor:EditorApp):ExtrusionPanelHost
    return ExtrusionPanelHosts.of(editor) ?? throw "No extrusion host";

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
    checks++;
  }

  static function length(scene:EditorScene, id:String):Float {
    final model = cast(SceneCadAdapter.of(scene).cadSession(id).model, CadExtrusionModel);
    final result = model.length();
    if (result == null) throw "Missing cut length";
    return result;
  }

  static function reject(fn:() -> Void):Void {
    var rejected = false;
    try fn() catch (_:Exception) rejected = true;
    check(rejected, "Invalid input is rejected");
  }

  public static function main():Int {
    try {
      stockPlans();
      editableFrames();
      editableFrameControls();
      motedisProducts();
      supplierProfiles();
      scheduleExports();
      frameBuilder();
      sceneEdits();
      slotMates();
      endMates();
      generatedSlotMates();
      typedInput();
      locksAndNewFrame();
      controls();
      println('Extrusion editor: $checks checks passed');
      return 0;
    } catch (failure:Exception) {
      println('Extrusion editor failed: $failure');
      return 1;
    }
  }

  static function stockPlans():Void {
    function line(profile:String, length:Float,
        quantity:Int):materia.machine.extrusion.ExtrusionSchedule.ExtrusionCutLine
      return {profile: profile, length: length, quantity: quantity, totalLength: length * quantity};
    final input = [line("I5-1x1", 400, 1), line("I5-1x1", 300, 1)];
    final plan = materia.machine.extrusion.ExtrusionStockPlan(input, [1000, 750], 3, 100);
    check(plan.bars.length == 1 && plan.purchases()[0].length == 750,
      "Stock plan selects the better filled available size");
    near(plan.cutLength, 700, "Plan retains finished cut lengths");
    near(plan.kerfLoss, 6, "Each separated piece consumes kerf");
    near(plan.scrapLength, 44, "Short remainder is scrap");
    near(plan.reusableLength, 0, "Scrap is not counted as reusable stock");
    final exact = materia.machine.extrusion.ExtrusionStockPlan([line("A", 1000, 1)], [1000], 3);
    near(exact.kerfLoss, 0, "An exact full bar needs no separating cut");
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan([line("A", 999, 1)], [1000], 3);
    });
    final reuse = materia.machine.extrusion.ExtrusionStockPlan(input, [1000], 3, 100,
      [{profile: "I5-1x1", length: 403, quantity: 1}, {profile: "B8-1x1", length: 1000, quantity: 1}]);
    check(reuse.bars.length == 2 && reuse.bars[0].reused && !reuse.bars[1].reused,
      "Matching offcut used before purchased stock");
    near(reuse.purchasedLength, 1000, "Unused inventory and consumed offcuts are excluded from purchasing");
    near(reuse.reusableLength, 697, "Reusable tail retains its actual remaining length");
    check(reuse.csv().contains('"400"') && reuse.csv().contains("offcut"),
      "CSV includes actual cutting sequence and source");
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan(input, [], 3);
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan(input, [Math.NaN], 3);
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan(input, [1000], -1);
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan([line("A", 10, 0)], [1000]);
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionStockPlan([line("A", Math.POSITIVE_INFINITY, 1)], [1000]);
    });
    final empty = materia.machine.extrusion.ExtrusionStockPlan([], [1000]);
    check(empty.bars.length == 0 && empty.purchases().length == 0, "Empty scene buys no bars");
    // Deterministic varied cases: verify conservation and exact demand, independently of packing strategy.
    for (trial in 0...40) {
      final lines = [for (i in 0...12) line(i % 2 == 0 ? "A" : "B", 80 + ((trial * 37 + i * 83) % 700), 1 + i % 3)];
      final result = materia.machine.extrusion.ExtrusionStockPlan(lines, [1000, 2000], trial % 5, 100,
        [{profile: "A", length: 800, quantity: 2}]);
      final requested:Map<String, Int> = [];
      final actual:Map<String, Int> = [];
      for (entry in lines) {
        final key = entry.profile + ":" + entry.length;
        requested.set(key, (requested.exists(key) ? requested.get(key) : 0) + entry.quantity);
      }
      var purchased:Float = 0;
      for (bar in result.bars) {
        var used:Float = 0;
        for (cut in bar.cuts) {
          final key = bar.profile + ":" + cut;
          actual.set(key, (actual.exists(key) ? actual.get(key) : 0) + 1);
          used += cut;
        }
        near(used + bar.kerfLoss + bar.remaining, bar.length, "Every bar conserves material");
        check(bar.remaining >= 0, "No bar is overfilled");
        if (!bar.reused) purchased += bar.length;
      }
      for (key => value in requested) {
        check(actual.get(key) == value,
          "Every requested cut appears exactly once");
      }
      for (key in actual.keys()) check(requested.exists(key), "Plan invents no pieces or profile substitutions");
      near(purchased, result.purchasedLength, "Purchasing total agrees with purchased bars");
      check(result.csv() == materia.machine.extrusion.ExtrusionStockPlan(lines, [2000, 1000], trial % 5, 100,
        [{profile: "A", length: 800, quantity: 2}]).csv(),
        "Stock input order does not affect deterministic plan");
    }
    final browser = ExtrusionBrowser();
    final schedule = materia.machine.extrusion.ExtrusionSchedule();
    schedule.add(materia.machine.extrusion.ExtrusionMember("I5-1x1", 400));
    browser.stockLengths = "750, 1000";
    browser.stockOffcuts = "I5-1x1:403:1";
    check(browser.stockPlan(schedule).purchasedLength == 0, "Browser parses matching offcut inventory");
    browser.stockOffcuts = "B8-1x1:800:1";
    reject(() -> {
      browser.stockPlan(schedule);
    });
    browser.stockOffcuts = "I5-1x1:800:1.5";
    reject(() -> {
      browser.stockPlan(schedule);
    });
    browser.stockOffcuts = "I5-1x1:800:4294967297";
    reject(() -> {
      browser.stockPlan(schedule);
    });
  }

  static function editableFrames():Void {
    Files.createDirectory(TestPaths.of("build/editable-frame-test")).unwrap();
    final original = materia.machine.extrusion.ExtrusionFrameBuilder();
    final bytes = materia.project.SceneArtifact.encode(original.artifact());
    final source = TestPaths.of("build/editable-frame-test/frame.mtrg");
    Files.write(source, bytes).unwrap();
    final session = app.project.ProjectDocumentSession(false);
    try {
      session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(bytes), source);
      var settings = ExtrusionFrameEditing.require(session).extrusionFrameSettings();
      check(settings != null && settings.width == 400 && settings.depth == 300,
        "Frame carries whole-design settings");
      session.scene.setName("project:rail-0-0-0", "Named rail");
      final mount:materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate = {
        parent: "project:post-1-1",
        face: 0,
        slot: 0,
        distance: 150
      };
      ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "nut:I5:M4", 100, mount);
      final child = session.scene.selectedId;
      final capMount:materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate = {
        parent: "project:post-1-1",
        face: 0,
        slot: 0,
        distance: 0,
        end: 1
      };
      ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "cap:I5-1x1", 100, capMount);
      final cap = session.scene.selectedId;
      final proposed = materia.machine.extrusion.ExtrusionFrameBuilder("I5-1x1", 500, 400, 350);
      check(ExtrusionFrameEditing.require(session).extrusionFrameProblems(proposed).length == 0,
        "Resize preview validates preserved accessories");
      check(ExtrusionFrameEditing.require(session).resizeExtrusionFrame(proposed),
        "Frame dimensions change as one project edit");
      settings = ExtrusionFrameEditing.require(session).extrusionFrameSettings();
      check(settings != null && settings.width == 500 && settings.height == 350,
        "Resize installs the new parameter set");
      check(session.scene.items().length == 102, "Resize preserves authored accessories");
      final target = EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:post-1-1");
      near(target.pose.x, 490, "Post follows the new outside width");
      near(target.pose.y, 390, "Post follows the new outside depth");
      final attached = session.scene.object(child);
      if (attached == null) throw "Missing resized accessory";
      near(attached.x, 0.5, "Accessory follows the new parent pose");
      near(attached.z, 0.15, "Absolute station is preserved");
      final end = session.scene.object(cap);
      if (end == null) throw "Missing resized end cap";
      near(end.z, 0.35, "Finish cap follows resized height");
      final namedRail = session.scene.object("project:rail-0-0-0");
      check(namedRail != null && namedRail.label == "Named rail",
        "Resize preserves generated naming overrides");
      check(session.document.undo(), "Whole-frame resize supports undo");
      settings = ExtrusionFrameEditing.require(session).extrusionFrameSettings();
      check(settings != null && settings.width == 400, "Undo restores design parameters");
      near(EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:post-1-1").pose.x, 390,
        "Undo restores geometry and assembly");
      check(session.document.redo(), "Whole-frame resize supports redo");
      final file = TestPaths.of("build/editable-frame-test/resized.materia");
      session.save(file);
      final restored = app.project.ProjectDocumentSession(false);
      restored.open(file);
      settings = ExtrusionFrameEditing.require(restored).extrusionFrameSettings();
      check(settings != null && settings.width == 500 && settings.height == 350,
        "Save/reopen regenerates the resized frame rather than the original artifact");
      near(EditorExtrusionScene.of(restored.scene).extrusionPlacement.target("project:post-1-1").pose.x, 490,
        "Reopened frame keeps resized poses");
      check(EditorExtrusionScene.of(restored.scene).extrusionPlacement.diagnostics.length == 0,
        "Reopened attachments resolve to the resized frame");
      restored.dispose();
      final revision = session.document.revision;
      final tooShort = materia.machine.extrusion.ExtrusionFrameBuilder("I5-1x1", 500, 400, 120);
      check(ExtrusionFrameEditing.require(session).extrusionFrameProblems(tooShort).length == 1,
        "Preview identifies an accessory stranded by a shorter post");
      reject(() -> {
        ExtrusionFrameEditing.require(session).resizeExtrusionFrame(tooShort);
      });
      check(session.document.revision == revision, "Invalid resize leaves history untouched");
      final wrongSeries = materia.machine.extrusion.ExtrusionFrameBuilder("I6-1x1", 500, 400, 350);
      check(ExtrusionFrameEditing.require(session).extrusionFrameProblems(wrongSeries).length == 2,
        "Profile change previews incompatible nuts and caps");
      check(ExtrusionFrameEditing.require(session)
        .extrusionFrameProblems(materia.machine.extrusion.ExtrusionFrameBuilder("MOTEDIS-20x20-I5", 500,
        400, 350)).length == 0, "Equivalent supplier sections preserve compatible generic nuts and caps");
      EditorExtrusionScene.of(session.scene).detachExtrusion(child);
      EditorExtrusionScene.of(session.scene).detachExtrusion(cap);
      final runtime = materia.sim.blueprint.ui.AssemblySessionRuntime.of(session).runtime;
      if (runtime == null) throw "Missing frame state";
      final tilted = runtime.record();
      for (root in tilted.rootPoses) {
        if (root.occurrence == "post-0-0") {
          root.pose = AssemblyFrame(100, 200, 300,
            Math.sin(Math.PI / 8), 0, 0, Math.cos(Math.PI / 8));
        }
      }
      materia.sim.blueprint.ui.BlueprintAssemblyKinematics.applyAssemblyStateRecord(session, tilted);
      final oldRoot = EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:post-0-0").pose;
      final origin = materia.assembly.AssemblyFrames.transformPoint(oldRoot, -10, -10, 0);
      check(ExtrusionFrameEditing.require(session).resizeExtrusionFrame(wrongSeries),
        "Profile change rebuilds matching hardware after incompatible accessories detach");
      final newRoot = EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:post-0-0").pose;
      final movedOrigin = materia.assembly.AssemblyFrames.transformPoint(newRoot, -15, -15, 0);
      near(movedOrigin.x, origin.x, "Profile change preserves the rotated frame origin X");
      near(movedOrigin.y, origin.y, "Profile change preserves the rotated frame origin Y");
      near(movedOrigin.z, origin.z, "Profile change preserves the rotated frame origin Z");
      check(session.document.undo() && session.document.undo() && session.document.undo() && session.document.undo(),
        "Undo traverses multiple resize operations and attachment edits");
      settings = ExtrusionFrameEditing.require(session).extrusionFrameSettings();
      check(settings != null && settings.width == 400,
        "Earlier frame recipe remains usable through project history");
      check(session.document.redo(), "An earlier frame resize can redo after later resizes are undone");
      session.dispose();
      // Legacy artifacts did not include a settings object.
      final artifact = materia.project.SceneArtifact.decode(bytes);
      final recipeText = artifact.recipeDocument;
      if (recipeText == null) throw "Missing fixture recipe";
      final legacy = materia.cad.parametric.DocumentCodec.decode(recipeText);
      for (element in legacy.allElements()) {
        if (element.property(materia.machine.extrusion.ExtrusionFrameSettings.KEY)
          != null) {
          legacy.removeElement(element.id);
        }
      }
      final inferred = materia.machine.extrusion.ExtrusionFrameSettings.read(legacy, true);
      check(inferred != null && inferred.width == 400 && inferred.height == 300,
        "Legacy rectangular frames infer their whole-design parameters");
      materia.machine.document.MachineKitRecipes.forget(legacy);
      legacy.close();
    } catch (failure:Exception) {
      session.dispose();
      throw failure;
    }
  }

  static function editableFrameControls():Void {
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = EditorApp(fonts, TestPaths.of("build/editable-frame-test/workspace.json"));
    defer {
      editor.dispose();
      fonts.dispose();
    }
    final source = TestPaths.of("build/editable-frame-test/frame.mtrg");
    editor.session
      .openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(Files.read(source).unwrap()),
      source);
    editor.documentChanged();
    editor.commands.execute("extrusion.browse");
    extrusionHost(editor).extrusionBrowser.frameEnabled = true;
    editor.invalidateView();
    final frame = LayoutFrame(1600, 1000);
    clickButton(editor, frame, "Load current frame dimensions");
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(editor.scene), "nut:I5:M4", 100,
      {parent: "project:post-0-0", face: 0, slot: 0, distance: 250});
    extrusionHost(editor).extrusionBrowser.frameHeight = "120";
    editor.invalidateView();
    final apply = UiQuery.find(editor.submit(frame), "Apply to current frame", AccessibilityRole.Button);
    check(apply != null && !apply.enabled, "Resize UI blocks an incompatible attachment before changing the scene");
    extrusionHost(editor).extrusionBrowser.frameHeight = "350";
    extrusionHost(editor).extrusionBrowser.frameWidth = "500";
    editor.invalidateView();
    clickButton(editor, frame, "Apply to current frame");
    var settings = ExtrusionFrameEditing.require(editor.session).extrusionFrameSettings();
    check(settings != null && settings.width == 500, "Apply button resizes the current frame");
    editor.commands.execute("editor.undo");
    settings = ExtrusionFrameEditing.require(editor.session).extrusionFrameSettings();
    check(settings != null && settings.width == 400 && settings.height == 300,
      "Toolbar undo restores whole-frame dimensions");
    editor.scene.select("project:post-0-0");
    final widthProperty =
      [for (property in editor.scene.properties()) if (property.label == "Frame width") property][0];
    check(PropertyBinding(widthProperty, editor.scene.context()).apply(PropertyValue.Float(550))
      == PropertyEditResult.Applied, "Inspector dimensions resize the whole frame through project history");
    settings = ExtrusionFrameEditing.require(editor.session).extrusionFrameSettings();
    check(settings != null && settings.width == 550, "Inspector edit changes design parameters");
    editor.commands.execute("editor.undo");
    settings = ExtrusionFrameEditing.require(editor.session).extrusionFrameSettings();
    check(settings != null && settings.width == 400, "Inspector resize uses one undo step");
  }

  static function motedisProducts():Void {
    reject(() -> materia.machine.extrusion.SupplierHardware.verify("motedis:732", "wrong source"));
    reject(() -> materia.machine.extrusion.SupplierHardware.verify("motedis:4225", "wrong source"));
    final catalog = materia.machine.catalog.MotedisCatalog.all();
    check(catalog.length > 500, "Real product catalog covers hundreds of machinery parts");
    final identities:Map<String, Bool> = [];
    for (entry in catalog) {
      check(entry.id == "motedis:" + entry.sku && !identities.exists(entry.id),
        "Catalog identities are supplier SKUs and unique");
      identities.set(entry.id, true);
      check(entry.name != "" && entry.productUrl.startsWith("https://www.motedis.com/en/")
        && entry.downloads.length > 0, "Real product retains official source and technical downloads");
    }
    final product = materia.machine.catalog.MotedisCatalog.product("1076");
    check(product.sku == "1076" && product.articleNumber == "20x20 I-Typ Nut 5",
      "Product preserves actual Motedis SKU and article number");
    check(materia.machine.catalog.MotedisCatalog.search("1076").length > 0, "Supplier SKU search");
    check(materia.machine.catalog.MotedisCatalog.search("bearing").length > 0
      && materia.machine.catalog.MotedisCatalog.search("motor").length > 0,
      "Catalog extends to machine dynamics and mechanical parts");
    check(materia.machine.extrusion.SupplierExtrusions.geometryPartId(product) == "profile:MOTEDIS-20x20-I5",
      "Verified geometry maps to the exact real product");
    final fixture = materia.cad.modeling.Part.box(10, 20, 30);
    Files.createDirectory(TestPaths.of("build/motedis-product-test")).unwrap();
    final step = TestPaths.of("build/motedis-product-test/user-selected.step");
    fixture.shape.exportStep(step);
    fixture.close();
    final session = app.project.ProjectDocumentSession(false);
    defer session.dispose();
    check(SceneCadAdapter.of(session.scene).importStep(step, product.id),
      "User-selected STEP imports with explicit supplier identity");
    final id = session.scene.selectedId;
    check([for (p in session.scene.properties()) if (p.label == "Motedis SKU"
      || p.label == "CAD correspondence") p].length == 2,
      "Inspector exposes supplier identity and unverified STEP correspondence");
    final saved = EditorScene(SceneCodec.decode(SceneCodec.encode(session.scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    final model = cast(SceneCadAdapter.of(saved).cadSession(id).model, materia.cad.ui.CadImportedModel);
    final retained = CadExtrusionModel.readSupplierProduct(model);
    check(retained != null && retained.sku == "1076", "STEP and product snapshot survive save/reopen");
    saved.dispose();
    final report = ExtrusionProjectSchedule(EditorExtrusionScene.of(session.scene), RecipeDocuments.of(session));
    check(report.schedule.componentCount == 1 && report.unitemized == 0,
      "Supplier STEP is itemized in the project BOM");
    check(report.schedule.bomCsv().contains('"Motedis","1076","20x20 I-Typ Nut 5"'),
      "Export includes real purchasing identity");
    check(session.document.undo() && session.scene.object(id) == null, "Supplier import is one undoable edit");
    check(session.document.redo() && session.scene.object(id) != null,
      "Supplier import redo restores geometry and identity");
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "profile:MOTEDIS-20x20-I5", 100);
    final nativeModel = cast(SceneCadAdapter.of(session.scene).cadSession(session.scene.selectedId).model,
      CadExtrusionModel);
    final nativeProduct = nativeModel.supplierProduct();
    check(nativeProduct != null && nativeProduct.sku == "1076",
      "Native supplier profile also carries real SKU metadata");
  }

  static function supplierProfiles():Void {
    final scene = EditorScene([]);
    final browser = ExtrusionBrowser();
    try {
      browser.query = "motedis";
      browser.kind = "profile";
      check(browser.filtered().length == 2, "Browser finds both supplier CAD profiles");
      browser.select("profile:MOTEDIS-20x40-I5");
      browser.lengthText = "175";
      final preview = browser.preview();
      check(preview != null && preview.vertexCount > 0, "Supplier section previews in the browser");
      check(browser.insert(EditorExtrusionScene.of(scene)), "Supplier section inserts as an editable recipe");
      final id = scene.selectedId;
      check([for (p in scene.properties()) if (p.label == "Geometry source" || p.label == "Verification") p].length
        == 2,
        "Supplier Inspector exposes provenance and verification limits");
      EditorExtrusionScene.of(scene).setExtrusionLength(id, 250);
      near(length(scene, id), 250, "Supplier cut length stays editable");
      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      final model = EditorExtrusionScene.of(reopened).extrusionPlacement.model(id);
      if (model == null) throw "Missing supplier model";
      final member = cast(model.component(), materia.machine.extrusion.ExtrusionMember);
      check(member.section.spec.designation == "MOTEDIS-20x40-I5", "Save/reopen keeps supplier identity");
      final shape = member.geometry();
      check(Math.abs(shape.volume() / member.length
        - materia.machine.extrusion.SupplierSectionData.info(member.section.spec.designation).area) < 1e-5,
        "Supplier recipe retains its actual section area");
      shape.close();
      reopened.dispose();
      scene.dispose();
      final frame = materia.machine.extrusion.ExtrusionFrameBuilder("MOTEDIS-20x20-I5").build();
      check(frame.components().length == 100, "Frame builder accepts the supplier section");
    } catch (failure:Exception) {
      scene.dispose();
      throw failure;
    }
  }

  static function scheduleExports():Void {
    final schedule = materia.machine.extrusion.ExtrusionSchedule();
    for (entry in materia.machine.extrusion.ExtrusionFrameBuilder().build().components()) schedule.add(entry.component);
    check(schedule.memberCount == 12 && schedule.componentCount == 100, "Schedule counts every frame occurrence");
    near(schedule.totalLength, 3680, "Cut total sums actual stock lengths");
    check(schedule.cutList().length == 3 && schedule.bom.lines().length == 7,
      "Equal profiles and hardware aggregate");
    check(schedule.cutCsv().contains('"I5-1x1",300,4,1200\r\n')
      && schedule.cutCsv().endsWith("TOTAL,,12,3680\r\n"),
      "Cut CSV contains lengths, quantities and totals");
    check(schedule.bomCsv().endsWith("TOTAL,,100,,,,,\r\n"),
      "BOM CSV includes the total physical part count");
    final quoted = materia.machine.extrusion.ExtrusionSchedule();
    quoted.add(QuotedTestComponent('A,"B', 'Quoted "part", two\nlines', "steel"));
    check(quoted.bomCsv().contains('"A,""B","Quoted ""part"", two\nlines",1,"steel"'),
      "CSV quotes commas, quotes and embedded newlines");
    final session = app.project.ProjectDocumentSession(false);
    defer session.dispose();
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "profile:I5-1x1", 123.5);
    final id = session.scene.selectedId;
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "nut:I5:M4", 100);
    session.scene.createRectangle();
    final live = ExtrusionProjectSchedule(EditorExtrusionScene.of(session.scene), RecipeDocuments.of(session));
    check(live.schedule.componentCount == 2 && live.unitemized == 1, "Export reports objects without recipes");
    near(live.schedule.totalLength, 123.5, "Fractional cut length is preserved");
    EditorExtrusionScene.of(session.scene).setExtrusionLength(id, 200);
    near(ExtrusionProjectSchedule(EditorExtrusionScene.of(session.scene),
      RecipeDocuments.of(session)).schedule.totalLength, 200,
      "Export reads current edited recipes");
    session.scene.document.undo();
    near(ExtrusionProjectSchedule(EditorExtrusionScene.of(session.scene),
      RecipeDocuments.of(session)).schedule.totalLength, 123.5,
      "Export follows recipe undo");
  }

  static function frameBuilder():Void {
    for (series in materia.machine.extrusion.ExtrusionCatalog.seriesIds()) {
      final g = materia.machine.extrusion.ExtrusionCatalog.series(series).grid;
      final builder = materia.machine.extrusion.ExtrusionFrameBuilder(series + "-1x1", 12 * g, 10 * g, 9 * g);
      final assembly = builder.build();
      final model = materia.cad.modeling.AssemblyModel("mm");
      assembly.addTo(model, "");
      check(assembly.components().length == 100, "Frame includes every physical hardware item: " + series);
      check(assembly.definition().joints.length == 99, "One connected fixed-joint frame: " + series);
      final counts:Map<String, Int> = [];
      final minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
      final maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
      for (entry in assembly.components()) {
        final kind = if (entry.component is materia.machine.extrusion.ExtrusionMember) "member"
          else if (entry.component is materia.machine.extrusion.ExtrusionAccessory) entry.component.kind else "screw";
        counts.set(kind, (counts.exists(kind) ? counts.get(kind) : 0) + 1);
        if (kind != "member") continue;
        final member = cast(entry.component, materia.machine.extrusion.ExtrusionMember);
        final pose = model.pose(entry.id);
        for (x in [-g / 2, g / 2]) {
          for (y in [-g / 2, g / 2]) {
            for (z in [0.0, member.length]) {
              final point = materia.assembly.AssemblyFrames.transformPoint(pose, x, y, z);
              final coordinates = [point.x, point.y, point.z];
              for (axis in 0...3) {
                minimum[axis] = Math.min(minimum[axis], coordinates[axis]);
                maximum[axis] = Math.max(maximum[axis], coordinates[axis]);
              }
            }
          }
        }
      }
      check(counts.get("member") == 12 && counts.get("bracket") == 16 && counts.get("nut") == 32
        && counts.get("screw") == 32 && counts.get("cap") == 8, "Hardware schedule matches geometry: " + series);
      for (axis in 0...3) {
        near(minimum[axis], 0, "Stock minimum");
        near(maximum[axis], [12 * g, 10 * g, 9 * g][axis], "Stock outside dimension");
      }
      for (level in 0...2) {
        for (axis in 0...2) {
          for (side in 0...2) {
            final railId = 'rail-$level-$axis-$side';
            final inverse = materia.assembly.AssemblyFrames.inverse(model.pose(railId));
            for (end in 0...2) {
              final bracketId = axis == 0 ? 'bracket-$level-$end-$side-0' : 'bracket-$level-$side-$end-1';
              final nut = model.pose(bracketId + "-rail-nut");
              final p = materia.assembly.AssemblyFrames.transformPoint(inverse, nut.x, nut.y, nut.z);
              near(p.x, 0, "Rail nut is centred across the slot");
              near(p.y, g / 2, "Rail nut seats on the rail face");
              near(p.z, if (end == 0) 0.55 * g else (if (axis == 0) builder.width else builder.depth) - 2.55 * g,
                "Both rail ends align with corner hardware");
            }
          }
        }
      }
      check(materia.machine.assembly.MachineAssembly.decode(assembly.encode(),
        materia.machine.extrusion.ExtrusionComponents.registry()).components().length == 100,
        "Frame assembly is serializable");
    }
    reject(() -> {
      materia.machine.extrusion.ExtrusionFrameBuilder("I5-1x2");
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionFrameBuilder("I5-1x1", 20);
    });
    reject(() -> {
      materia.machine.extrusion.ExtrusionFrameBuilder("I5-1x1", Math.NaN);
    });
    final builder = materia.machine.extrusion.ExtrusionFrameBuilder();
    final bytes = materia.project.SceneArtifact.encode(builder.artifact());
    Files.createDirectory(TestPaths.of("build/extrusion-frame-builder-test")).unwrap();
    final path = TestPaths.of("build/extrusion-frame-builder-test/frame.mtrg");
    Files.write(path, bytes).unwrap();
    final session = app.project.ProjectDocumentSession();
    defer session.dispose();
    session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(bytes), path);
    check(session.scene.items().length == 100, "Generated frame opens all parts in the editor");
    final report = ExtrusionProjectSchedule(EditorExtrusionScene.of(session.scene), RecipeDocuments.of(session));
    check(report.schedule.componentCount == 100 && report.unitemized == 0,
      "Generated frame BOM includes all recipes once");
    near(report.schedule.totalLength, 3680, "Generated frame cut list matches the source plan");
    check(EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:post-0-0").member.length == 300,
      "Generated frame retains profile recipes for mounting");
    final saved = TestPaths.of("build/extrusion-frame-builder-test/frame.materia");
    session.save(saved);
    final reopened = app.project.ProjectDocumentSession();
    reopened.open(saved);
    check(reopened.scene.items().length == 100, "Frame project survives Save/Open");
    reopened.dispose();
  }

  static function sceneEdits():Void {
    final scene = EditorScene([]);
    final browser = ExtrusionBrowser();
    defer scene.dispose();
    check(browser.filtered().length == 157, "All parts are available");
    browser.query = "40x80 slot 8";
    browser.series = "I8";
    browser.kind = "profile";
    check(browser.filtered().length == 1, "Search combines series, kind and every query word");
    check(!browser.canInsert(), "A filtered-out selection cannot be inserted");
    browser.select(browser.filtered()[0].id);
    browser.lengthText = "100oops";
    check(!browser.canInsert(), "Invalid length disables insertion");
    browser.lengthText = "0";
    check(!browser.canInsert(), "Zero length disables insertion");
    browser.lengthText = "125";
    final preview = browser.preview();
    check(preview != null && preview.vertexCount > 0, "Preview uses actual generated geometry");
    check(browser.insert(EditorExtrusionScene.of(scene)), "Library inserts a scene object");
    final first = scene.selectedId;
    final created = scene.object(first);
    check(created != null && created.kind == ExtrusionObjectKind.KIND && length(scene, first) == 125,
      "Authored part retains a recipe");
    check(browser.insert(EditorExtrusionScene.of(scene), true), "Repeat inserts the last part");
    final second = scene.selectedId;
    check(first != second && length(scene, second) == 125, "Repeated part has its own identity");
    final property = [for (p in scene.properties()) if (p.label == "Cut length") p][0];
    check(property != null, "Inspector exposes cut length");
    check(PropertyBinding(property, scene.context()).apply(PropertyValue.Float(250))
      == PropertyEditResult.Applied, "Inspector length edit succeeds");
    check(length(scene, first) == 125 && length(scene, second) == 250, "Length edit preserves the other instance");
    check(scene.document.undo() && length(scene, second) == 125, "One undo restores the cut length");
    check(scene.document.redo() && length(scene, second) == 250, "Redo reapplies the cut length");
    // OCCT bounds include conservative tessellation tolerances.
    final changed = scene.object(second);
    check(changed != null && Math.abs(changed.depth - 0.25) < 0.001,
      "Published scene bounds follow length: " + (changed == null ? "missing" : '${changed.depth}') + " / "
      + SceneCadAdapter.of(scene).cadSession(second).model.sceneDimensions().depth);
    reject(() -> EditorExtrusionScene.of(scene).setExtrusionLength(second, Math.NaN));
    check(length(scene, second) == 250, "Failed edit preserves geometry");
    final encoded = SceneCodec.encode(scene, null, null, BuiltinSceneValidators.all());
    final reopened = EditorScene(SceneCodec.decode(encoded, BuiltinSceneValidators.all()));
    check(length(reopened, first) == 125 && length(reopened, second) == 250,
      "Save and reopen retain independent recipes");
    reopened.dispose();
    check(scene.document.undo() && scene.document.undo(), "Undo length edit and repeated insertion");
    check(scene.object(second) == null && scene.object(first) != null,
      "Insertion undo removes only the inserted part");
    check(scene.document.redo() && scene.object(second) != null, "Insertion redo restores the part");
    browser.query = "";
    browser.series = "";
    browser.kind = "";
    browser.select("cap:I5-1x1");
    browser.lengthText = "invalid";
    check(browser.canInsert() && browser.insert(EditorExtrusionScene.of(scene)), "Accessories do not require a length");
    check([for (p in scene.properties()) if (p.label == "Cut length") p].length == 0,
      "Accessory Inspector omits length");
    reject(() -> EditorExtrusionScene.of(scene).setExtrusionLength(scene.selectedId, 100));
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-7, message + ': $actual / $expected');

  static function endMates():Void {
    final scene = EditorScene([]);
    final browser = ExtrusionBrowser();
    defer scene.dispose();
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(scene), "profile:I5-1x2", 200);
    final parent = scene.selectedId;
    browser.select("cap:I5-1x2");
    browser.mountEnabled = true;
    browser.mountEnd = 1;
    browser.useTarget(EditorExtrusionScene.of(scene), parent);
    final preview = browser.preview(EditorExtrusionScene.of(scene));
    check(preview != null && preview.vertexCount > 0, "End fit preview includes cap and section");
    browser.insert(EditorExtrusionScene.of(scene));
    final child = scene.selectedId;
    var finishCap = scene.object(child);
    if (finishCap == null) throw "Missing finish cap";
    near(finishCap.z, 0.2, "Finish cap is at the cut end");
    var pose = EditorExtrusionScene.of(scene).extrusionPlacement.assembly().pose(child);
    var peg = materia.assembly.AssemblyFrames.transformVector(pose, 0, 0, 1);
    near(peg.z, -1, "Finish cap pegs point into the stock");
    EditorExtrusionScene.of(scene).setExtrusionLength(parent, 300);
    finishCap = scene.object(child);
    if (finishCap == null) throw "Missing resized finish cap";
    near(finishCap.z, 0.3, "Finish cap follows length changes");
    scene.document.undo();
    finishCap = scene.object(child);
    if (finishCap == null) throw "Missing undone finish cap";
    near(finishCap.z, 0.2, "Undo length moves cap back");
    final saved = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    check(EditorExtrusionScene.of(saved).extrusionPlacement.mate(child)?.end == 1,
      "Save/reopen preserves selected end");
    saved.dispose();
    var spec = EditorExtrusionScene.of(scene).extrusionPlacement.pick(parent, [0.005, 0.005, 0], browser.accessory());
    check(spec.end == 0, "Cut-end hit chooses start");
    spec = EditorExtrusionScene.of(scene).extrusionPlacement.pick(parent, [0.005, 0.005, 0.2], browser.accessory());
    check(spec.end == 1, "Cut-end hit chooses finish");
    reject(() -> {
      EditorExtrusionScene.of(scene).extrusionPlacement.pick(parent, [0.01, 0.005, 0.1], browser.accessory());
    });
    browser.mountEnd = 0;
    browser.useTarget(EditorExtrusionScene.of(scene), parent);
    browser.insert(EditorExtrusionScene.of(scene));
    final startCap = scene.object(scene.selectedId);
    if (startCap == null) throw "Missing start cap";
    near(startCap.z, 0, "Start cap stays at origin");
    pose = EditorExtrusionScene.of(scene).extrusionPlacement.assembly().pose(scene.selectedId);
    peg = materia.assembly.AssemblyFrames.transformVector(pose, 0, 0, 1);
    near(peg.z, 1, "Start pegs point inward");
    check(scene.document.undo() && scene.document.redo(), "End cap insertion supports undo/redo");
    check(EditorExtrusionScene.of(scene).detachExtrusion(child) && scene.canMoveObject(child), "End cap can detach");
    browser.select("cap:I5-1x1");
    reject(() -> browser.useTarget(EditorExtrusionScene.of(scene), parent));
    check(!browser.canInsert(EditorExtrusionScene.of(scene)), "Wrong cap section cannot confirm");
  }

  static function slotMates():Void {
    final scene = EditorScene([]);
    final browser = ExtrusionBrowser();
    defer scene.dispose();
    ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(scene), "profile:I5-1x2", 200);
    final parent = scene.selectedId;
    browser.select("nut:I5:M4");
    browser.mountEnabled = true;
    browser.useTarget(EditorExtrusionScene.of(scene), parent);
    browser.mountFace = 0;
    browser.mountSlot = 1;
    browser.mountDistance = "100";
    final before = scene.items().length;
    final revision = scene.document.revision;
    final mesh = browser.preview(EditorExtrusionScene.of(scene));
    check(mesh != null && mesh.vertexCount > 0, "Fit preview contains the actual section and accessory");
    check(scene.items().length == before && scene.document.revision == revision,
      "Preview does not author an object or history entry");
    check(browser.canInsert(EditorExtrusionScene.of(scene)) && browser.insert(EditorExtrusionScene.of(scene)),
      "Confirm inserts a mounted accessory");
    final child = scene.selectedId;
    var item = scene.object(child);
    if (item == null) throw "Mounted child missing";
    near(item.x, 0.01, "Mount is on the +X face");
    near(item.y, -0.01, "Mount chooses the second face slot");
    near(item.z, 0.1, "Distance is in millimetres");
    check(!scene.canMoveObject(child), "Fixed mate owns the accessory's pose");
    final definition = EditorExtrusionScene.of(scene).extrusionPlacement.assembly().definition("slot-test");
    check(definition.joints.length == 1 && '${definition.joints[0].type}' == "fixed",
      "Placement is an actual fixed assembly joint");
    check(scene.document.undo() && scene.object(child) == null, "One undo removes accessory and its mate");
    check(scene.document.redo() && EditorExtrusionScene.of(scene).extrusionPlacement.isMounted(child),
      "Redo restores the persistent mate");
    scene.setPositionXY(parent, 0.2, 0.3);
    item = scene.object(child);
    if (item == null) throw "Missing child";
    near(item.x, 0.21, "Accessory follows parent movement");
    near(item.y, 0.29, "Rotated slot axis stays attached");
    EditorExtrusionScene.of(scene).setExtrusionLength(parent, 250);
    reject(() -> EditorExtrusionScene.of(scene).setExtrusionLength(parent, 90));
    near(length(scene, parent), 250, "A cut that strands an accessory is rejected atomically");
    EditorExtrusionScene.of(scene).setExtrusionSlotDistance(child, 150);
    var mount = EditorExtrusionScene.of(scene).extrusionPlacement.mate(child);
    check(mount != null && mount.distance == 150, "Inspector position changes the mate");
    final undone = scene.document.undo();
    mount = EditorExtrusionScene.of(scene).extrusionPlacement.mate(child);
    check(undone && mount != null && mount.distance == 100, "Slot position supports undo");
    check(scene.document.redo(), "Slot position supports redo");
    final saved = SceneCodec.encode(scene, null, null, BuiltinSceneValidators.all());
    final reopened = EditorScene(SceneCodec.decode(saved, BuiltinSceneValidators.all()));
    check(EditorExtrusionScene.of(reopened).extrusionPlacement.isMounted(child),
      "Save/reopen retains slot-mate metadata");
    reopened.setPositionXY(parent, 0.4, 0.5);
    final followed = reopened.object(child);
    if (followed == null) throw "Missing reopened child";
    near(followed.x, 0.41, "Reopened accessory still follows its parent");
    reopened.dispose();
    scene.select(parent);
    reject(() -> {
      scene.deleteSelected();
    });
    check(EditorExtrusionScene.of(scene).detachExtrusion(child) && scene.canMoveObject(child),
      "Detach restores free placement");
    item = scene.object(child);
    if (item == null) throw "Missing child";
    final x = item.x;
    scene.setPositionXY(parent, 0.5, 0.6);
    item = scene.object(child);
    if (item == null) throw "Missing child";
    near(item.x, x, "Detaching preserves the world pose");
    check(scene.document.undo() && !scene.canMoveObject(child), "Undo detach reattaches to the current parent pose");
    final accessory = materia.machine.extrusion.ExtrusionAccessory.nut();
    final picked = EditorExtrusionScene.of(scene).extrusionPlacement.pick(parent, [0.51, 0.59, 0.12], accessory);
    check(picked.face == 0 && picked.slot == 1, "A surface hit selects the nearest slot");
    near(picked.distance, 120, "A hit measures distance along the stock");
    reject(() -> {
      EditorExtrusionScene.of(scene).extrusionPlacement.frame(materia.machine.extrusion.ExtrusionAccessory.nut("B6",
        "M4"), picked);
    });
    picked.distance = 0;
    reject(() -> {
      EditorExtrusionScene.of(scene).extrusionPlacement.frame(accessory, picked);
    });
    browser.select("bracket:I5:2");
    browser.useTarget(EditorExtrusionScene.of(scene), parent);
    browser.mountFace = 1;
    check(!browser.canInsert(EditorExtrusionScene.of(scene)),
      "A double bracket requires adjacent slots on the selected face");
    browser.mountFace = 0;
    browser.mountSlot = 0;
    browser.mountDistance = "100";
    check(browser.canInsert(EditorExtrusionScene.of(scene)), "Double bracket fits a two-slot face");
    check(browser.insert(EditorExtrusionScene.of(scene)), "Double-width bracket inserts with its midpoint aligned");
    final bracket = scene.object(scene.selectedId);
    if (bracket == null) throw "Missing bracket";
    near(bracket.y, 0.6, "Double-width bracket is centred between the slots");
  }

  static function generatedSlotMates():Void {
    final assembly = materia.machine.assembly.MachineAssembly();
    final member = materia.machine.extrusion.ExtrusionMember("I5-1x1", 200);
    final pose:AssemblyFrame = AssemblyFrame(100, 200, 300, 0, 0,
      Math.sin(Math.PI / 4), Math.cos(Math.PI / 4));
    assembly.addComponent("profile", member, pose);
    final artifact = materia.machine.assembly.AssemblyPreview.scene(assembly, "generated-slot-parent");
    final document = materia.cad.parametric.Document();
    final type = member.type;
    if (type == null) throw "Missing member recipe type";
    final definition = materia.machine.document.MachineKitDocuments.define(document, type, member.values());
    final instance = document.createInstance("profile", definition);
    instance.restoreProperty("machinekit.occurrence", materia.cad.parametric.TypedProperty.text("machinekit.occurrence",
      "profile"));
    artifact.recipeDocument = materia.cad.parametric.DocumentCodec.encode(document);
    materia.machine.document.MachineKitRecipes.forget(document);
    document.close();
    final bytes = materia.project.SceneArtifact.encode(artifact);
    Files.createDirectory(TestPaths.of("build/extrusion-placement-test")).unwrap();
    final source = TestPaths.of("build/extrusion-placement-test/profile.mtrg");
    Files.write(source, bytes).unwrap();
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(bytes);
    final session = app.project.ProjectDocumentSession();
    defer session.dispose();
    session.openGeneratedProject(generated, source);
    final target = EditorExtrusionScene.of(session.scene).extrusionPlacement.target("project:profile");
    near(target.pose.x, 100, "Generated target uses its CAD origin, not the centred preview origin");
    final spec:materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate = {
      parent: "project:profile",
      face: 0,
      slot: 0,
      distance: 100
    };
    check(ExtrusionEditing.insertExtrusion(EditorExtrusionScene.of(session.scene), "nut:I5:M4", 100, spec),
      "Accessories attach to generated project profiles");
    final child = session.scene.object(session.scene.selectedId);
    if (child == null) throw "Missing child";
    near(child.x, 0.1, "Generated parent rotation is applied");
    near(child.y, 0.21, "Generated parent CAD units convert to scene metres");
    near(child.z, 0.4, "Generated preview centring does not displace the attachment");
    final id = child.id;
    final file = TestPaths.of("build/extrusion-placement-test/attached.materia");
    session.save(file);
    final reopened = app.project.ProjectDocumentSession();
    reopened.open(file);
    final restored = reopened.scene.object(id);
    if (restored == null) throw "Missing restored project accessory";
    check(EditorExtrusionScene.of(reopened.scene).extrusionPlacement.isMounted(id),
      "A saved generated project restores its slot mate");
    near(restored.z, 0.4, "Generated-project reopen resolves the mounting origin again");
    check(EditorExtrusionScene.of(reopened.scene).extrusionPlacement.diagnostics.length == 0,
      "Loaded generated mate has no unresolved target");
    reopened.dispose();
  }

  static function typedInput():Void {
    final browser = ExtrusionBrowser();
    for (sample in [
      {text: "1.2 m", mm: 1200.0},
      {text: "10cm", mm: 100.0},
      {text: "2 in", mm: 50.8},
      {
        text: "75 MM",
        mm: 75.0
      }
    ]) {
      browser.lengthText = sample.text;
      near(browser.length(), sample.mm, "A length may name its unit: " + sample.text);
    }
    browser.lengthText = "mm";
    check(!browser.canInsert(), "A unit alone is not a length");
    browser.lengthText = "100";
    final shown = browser.shownPreview();
    check(shown != null, "The library previews its selection");
    browser.lengthText = "1000";
    browser.previewPending = true;
    check(browser.shownPreview() == shown, "Typing keeps the built preview");
    browser.applyPreview();
    check(!browser.previewPending && browser.shownPreview() != shown, "Applying the length builds the new preview");
    browser.lengthText = "";
    browser.previewPending = true;
    browser.applyPreview();
    check(browser.previewPending, "An invalid length is not applied");
    var builds = 0;
    function failing():Void _ = browser.built("broken", () -> {
      builds++;
      throw "Broken geometry";
    });
    reject(failing);
    reject(failing);
    check(builds == 1, "A failed preview is reported again without building it again");
  }

  static function locksAndNewFrame():Void {
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    final folder = TestPaths.of("build/extrusion-new-frame-" + std.random.Random.fromEntropy().int(100000000));
    Files.createDirectory(folder).unwrap();
    final editor = EditorApp(fonts, folder + "/workspace.json");
    defer {
      editor.dispose();
      fonts.dispose();
    }
    check(ExtrusionLibraryPanel.lockReason(extrusionHost(editor)) == null, "An empty scene takes extrusions");
    check(editor.scene.createRectangle(), "The open scene has unsaved work");
    final open = editor.session;
    final tabs = editor.openTabs.length;
    final objects = editor.scene.objects.length;
    final path = folder + "/frame.mtrg";
    ExtrusionLibraryPanel.saveFrameProject(extrusionHost(editor), extrusionHost(editor).extrusionBrowser.frame(),
      path);
    check(editor.openTabs.length == tabs + 1 && editor.session != open,
      "A new frame opens beside an unsaved document");
    check(open.isDirty() && open.scene.objects.length == objects, "The unsaved document keeps its work");
    reject(() -> ExtrusionLibraryPanel.saveFrameProject(extrusionHost(editor),
      extrusionHost(editor).extrusionBrowser.frame(), path));

    final house = folder + "/house.hxon";
    Files.writeText(house, Files.readText(TestPaths.of("aec/arch/examples/house.hxon")).unwrap()).unwrap();
    editor.openPathInNewTab(house);
    check(editor.session.extensions.get(ArchitectureSession.DOC_KEY) != null, "The building opened");
    final reason = ExtrusionLibraryPanel.lockReason(extrusionHost(editor));
    check(reason != null && reason.contains("building"), "The lock names the document type: " + reason);
  }

  static function controls():Void {
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    Files.createDirectory(TestPaths.of("build/extrusion-library-test")).unwrap();
    final editor = EditorApp(fonts, TestPaths.of("build/extrusion-library-test/workspace.json"));
    defer {
      editor.dispose();
      fonts.dispose();
    }
    editor.commands.execute("extrusion.browse");
    check(editor.workspace.isOpen("extrusions"), "Add command opens the docked library");
    final frame = LayoutFrame(1600, 1000);
    var root = editor.submit(frame);
    final heading = UiQuery.find(root, "EXTRUSION LIBRARY", AccessibilityRole.Text);
    final panel = heading?.parent;
    check(panel != null, "Browser panel is mounted");
    if (panel == null) throw "Browser panel missing";
    check(UiQuery.find(panel, "Search parts…", AccessibilityRole.TextField) != null
      && UiQuery.find(panel, "Extrusion series") != null && UiQuery.find(panel, "Part type") != null,
      "Browser has search and filters");
    final preview = UiQuery.find(root, "Selected component preview");
    check(preview != null && preview.resolved != null && Present.of(preview.resolved).width > 0
      && Present.of(preview.resolved).height > 0,
      "Selected part has a visible geometry preview");
    final before = editor.scene.objects.length;
    clickButton(editor, frame, "Insert part");
    check(editor.scene.objects.length == before + 1, "Insert button changes the scene");
    clickButton(editor, frame, "Repeat last");
    check(editor.scene.objects.length == before + 2, "Repeat button changes the scene");
    editor.commands.execute("editor.undo");
    check(editor.scene.objects.length == before + 1, "Toolbar history owns insertion undo");
    final profile = editor.scene.selectedId;
    extrusionHost(editor).extrusionBrowser.select("nut:I5:M4");
    editor.invalidateView();
    final count = editor.scene.items().length;
    final revision = editor.scene.document.revision;
    clickButton(editor, frame, "Mount to slot…");
    check(extrusionHost(editor).extrusionBrowser.mountEnabled
      && extrusionHost(editor).extrusionBrowser.mountTarget == profile,
      "Mount mode uses the selected profile");
    root = editor.submit(frame);
    final fit = UiQuery.find(root, "Mount fit preview");
    check(fit != null && fit.resolved != null && Present.of(fit.resolved).width > 0,
      "Mount mode previews the generated fit");
    clickButton(editor, frame, "Cancel / choose another part");
    check(editor.scene.items().length == count && editor.scene.document.revision == revision,
      "Cancel leaves document and history untouched");
    clickButton(editor, frame, "Mount to slot…");
    TestEventRuntime.withEvents(events -> {
      final host = UiHostContext.detached(fonts, events, () -> {});
      final viewport = app.viewport.EditorPerspectiveViewport("scene-perspective", editor.scene, host);
      editor.setPerspectiveViewport(viewport);
      editor.workspace.activate("perspective");
      editor.invalidateView();
      editor.submit(frame);
      viewport.frameSelected();
      editor.invalidateView();
      clickButton(editor, frame, "Pick profile slot in viewport");
      check(extrusionHost(editor).extrusionBrowser.picking, "Pick button starts viewport slot picking");
      final viewportNode = UiQuery.find(editor.submit(frame), "Scene perspective GPU view", AccessibilityRole.Image);
      if (viewportNode == null) throw "Missing viewport node";
      final bounds = viewportNode.globalBounds();
      viewport.viewportWidth = bounds.width;
      viewport.viewportHeight = bounds.height;
      viewport.renderedWidth = bounds.width.toInt();
      viewport.renderedHeight = bounds.height.toInt();
      final projected = viewport.camera.project(0.01, 0.004, 0.05, bounds.width, bounds.height);
      if (projected == null) throw "Profile projection is behind the camera";
      editor.ui.pointerDown(bounds.x + projected.x, bounds.y + projected.y, 0);
      editor.ui.pointerUp(bounds.x + projected.x, bounds.y + projected.y, 0);
      editor.submit(frame);
      check(!extrusionHost(editor).extrusionBrowser.picking
        && extrusionHost(editor).extrusionBrowser.mountTarget == profile,
        "Viewport click resolves a profile slot and ends picking: " + extrusionHost(editor).extrusionBrowser.error
        + " picking="
        + extrusionHost(editor).extrusionBrowser.picking + " target="
        + extrusionHost(editor).extrusionBrowser.mountTarget + " expected="
        + profile);
      clickButton(editor, frame, "Pick profile slot in viewport");
      editor.commands.execute("scene.cancel-drag");
      check(!extrusionHost(editor).extrusionBrowser.picking, "Cancelling the picker resets browser state");
      viewport.dispose();
      editor.setPerspectiveViewport(null);
      return null;
    });
    extrusionHost(editor).extrusionBrowser.mountDistance = "0";
    editor.invalidateView();
    final confirm = UiQuery.find(editor.submit(frame), "Confirm fixed slot mate", AccessibilityRole.Button);
    check(confirm != null && !confirm.enabled, "Invalid end clearance disables confirmation");
    extrusionHost(editor).extrusionBrowser.mountDistance = "50";
    editor.invalidateView();
    clickButton(editor, frame, "Confirm fixed slot mate");
    final mounted = editor.scene.selectedId;
    check(EditorExtrusionScene.of(editor.scene).extrusionPlacement.isMounted(mounted),
      "Confirm button authors a persistent slot mate");
    editor.commands.execute("extrusion.detach");
    check(!EditorExtrusionScene.of(editor.scene).extrusionPlacement.isMounted(mounted),
      "Inspector detach command removes the mate");
    editor.commands.execute("editor.undo");
    check(EditorExtrusionScene.of(editor.scene).extrusionPlacement.isMounted(mounted),
      "Detach command participates in editor history");
    extrusionHost(editor).extrusionBrowser.mountEnabled = false;
    editor.scene.select(profile);
    extrusionHost(editor).extrusionBrowser.select("cap:I5-1x1");
    editor.invalidateView();
    clickButton(editor, frame, "Mount to end…");
    check(UiQuery.find(editor.submit(frame), "Profile end") != null, "Cap panel exposes the end selector");
    check(UiQuery.find(editor.submit(frame), "Distance from profile start in mm", AccessibilityRole.TextField)
      == null,
      "Cap panel omits slot distance");
    extrusionHost(editor).extrusionBrowser.mountEnd = 1;
    editor.invalidateView();
    clickButton(editor, frame, "Confirm fixed end mate");
    check(EditorExtrusionScene.of(editor.scene).extrusionPlacement.mate(editor.scene.selectedId)?.end == 1,
      "Cap confirm saves the chosen end");
    extrusionHost(editor).extrusionBrowser.mountEnabled = false;
    extrusionHost(editor).extrusionBrowser.select("profile:I5-1x1");
    editor.invalidateView();
    clickButton(editor, frame, "Motedis product catalog…");
    check(UiQuery.find(editor.submit(frame), "Motedis category") != null,
      "Motedis catalog exposes category filtering");
    final motedis =
      editor.catalogBrowser.source("motedis") as? MotedisCatalogSource
      ?? throw "Missing Motedis catalog source";
    motedis.state.query = "1076";
    editor.invalidateView();
    final product1076 = UiQuery.first(editor.submit(frame), node -> {
      final semantics = node.semantics;
      return semantics != null && semantics.role == AccessibilityRole.Button
        && Present.of(semantics.label).startsWith("1076 · ");
    });
    check(product1076 != null, "Motedis SKU 1076 result button exists");
    if (product1076 == null) throw "Missing Motedis 1076 button";
    UiQuery.click(editor.ui, product1076);
    editor.submit(frame);
    check(UiQuery.find(editor.submit(frame), "Open official product page", AccessibilityRole.Button) != null
      && UiQuery.find(editor.submit(frame), "Import STEP for this product…", AccessibilityRole.Button) != null,
      "Real product details expose shop and STEP actions");
    clickButton(editor, frame, "Back to extrusion library");
    editor.invalidateView();
    clickButton(editor, frame, "Build rectangular frame…");
    check(UiQuery.find(editor.submit(frame), "Outside width in mm", AccessibilityRole.TextField) != null
      && UiQuery.find(editor.submit(frame), "Frame profile") != null,
      "Frame builder exposes dimensions and profile");
    check(UiQuery.find(editor.submit(frame), "Create new frame project…", AccessibilityRole.Button) != null,
      "Frame builder has a project creation action");
    extrusionHost(editor).extrusionBrowser.frameWidth = "2";
    reject(() -> {
      extrusionHost(editor).extrusionBrowser.frame();
    });
    clickButton(editor, frame, "Back to library");
    clickButton(editor, frame, "Cut list & BOM…");
    check(UiQuery.find(editor.submit(frame), "Export cut list CSV…", AccessibilityRole.Button) != null
      && UiQuery.find(editor.submit(frame), "Export project BOM CSV…", AccessibilityRole.Button) != null,
      "Schedule panel exposes separate CSV exports");
    check(UiQuery.find(editor.submit(frame), "Available bar lengths (mm, comma separated)",
      AccessibilityRole.TextField) != null
      && UiQuery.find(editor.submit(frame), "Export stock cutting plan CSV…", AccessibilityRole.Button) != null,
      "Schedule panel exposes stock inputs and a plan export");
    clickButton(editor, frame, "Back to library");
    extrusionHost(editor).extrusionBrowser.query = "no matching part";
    editor.invalidateView();
    root = editor.submit(frame);
    check(UiQuery.find(root, "Selected component preview") == null, "Empty results remove the stale preview");
    for (width in [1024, 800]) {
      extrusionHost(editor).extrusionBrowser.query = "";
      editor.invalidateView();
      final narrow = editor.submit(LayoutFrame(width, 768));
      final narrowHeading = UiQuery.find(narrow, "EXTRUSION LIBRARY", AccessibilityRole.Text);
      final narrowPanel = narrowHeading?.parent;
      if (narrowPanel == null) throw "Missing narrow library panel";
      final panelBounds = narrowPanel.globalBounds();
      for (item in [
        {label: "Insert part", role: AccessibilityRole.Button},
        {label: "Repeat last", role: AccessibilityRole.Button},
        {label: "Cut length (mm)", role: AccessibilityRole.TextField}
      ]) {
        final node = UiQuery.find(narrow, item.label, item.role);
        check(node != null && node.resolved != null && Present.of(node.resolved).clippedViewportBounds().height > 0,
          'Control remains visible at $width: ${item.label}');
        if (node != null && node.resolved != null) {
          final nodeBounds = node.globalBounds();
          check(nodeBounds.x >= panelBounds.x
            && nodeBounds.x + nodeBounds.width <= panelBounds.x + panelBounds.width + 1,
            'Control fits the panel at $width: ${item.label}');
        }
      }
    }
    check(extrusionHost(editor).extrusionBrowser.last != null, "Browser retains the last library insertion");
    extrusionHost(editor).extrusionBrowser.mountEnabled = true;
    extrusionHost(editor).extrusionBrowser.mountTarget = "old-profile";
    editor.session.newDocument();
    editor.documentChanged();
    final last = extrusionHost(editor).extrusionBrowser.last;
    check(last != null && last.mate == null && !extrusionHost(editor).extrusionBrowser.mountEnabled
      && extrusionHost(editor).extrusionBrowser.mountTarget == "",
      "Document replacement keeps the part choice but drops old assembly references");
  }

  public static function clickButton(editor:EditorApp, frame:LayoutFrame, label:String):Void {
    final node = UiQuery.require(editor.submit(frame), label, AccessibilityRole.Button);
    check(UiQuery.visible(node), 'Control is visible: $label');
    UiQuery.click(editor.ui, node);
    editor.submit(frame);
  }
}

private class QuotedTestComponent extends materia.machine.component.MachineComponent {
  public function new(partNumber:String, description:String, material:String) super(partNumber, description, material);
}
