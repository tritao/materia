package tests;

import app.EditorApp;
import app.Present;
import app.chrome.ExampleBrowser;
import app.chrome.ExampleCatalog;
import app.core.testing.UiQuery;
import app.project.ExampleLoadController;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

@:access(app.EditorApp)
@:access(app.chrome.DocumentThumbnails)
@:access(app.chrome.HeadlessDocumentThumbnailer)
@:access(materia.scene.HeadlessSceneRenderer)
class StartPageTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function main():Int {
    try {
      TestPaths.fromRepository(run);
      println("Start-page grouping, direct access and responsive layout passed");
      return 0;
    } catch (error:Exception) {
      println('Start-page tests failed: $error');
      return 1;
    }
  }

  static function run():Void {
    final all = ExampleCatalog.entries;
    check(ExampleBrowser.categories.length == ExampleCatalog.categories.length + 1,
      "Start page categories are derived from ExampleCatalog");
    final groups = ExampleBrowser.families(all);
    final seen:Map<String, Bool> = Map();
    for (family in groups) {
      check(family.category != null && ExampleBrowser.categories.indexOf(family.category) > 0,
        "each family has a category");
      for (entry in family.examples) {
        check(!seen.exists(entry.id), "variants appear in exactly one family");
        seen.set(entry.id, true);
      }
    }
    for (entry in all) check(seen.exists(entry.id), "all catalogue entries remain reachable");
    final started = std.fs.Files.workingDirectory().toString();
    std.fs.Files.setWorkingDirectory(TestPaths.of("app")).unwrap();
    final available = ExampleCatalog.available().length;
    std.fs.Files.setWorkingDirectory(started).unwrap();
    check(available == all.length,
      'every example is found when the editor runs from app/ ($available of ${all.length})');
    final browser = ExampleBrowser();
    browser.selectCategory("Machines");
    final machines = browser.filtered(all);
    check(machines.length == 20, 'all 20 ADR-006 machines appear under Machines (found ${machines.length})');
    browser.search("  MINERAL-CAST base  ");
    final matches = browser.filtered(all);
    check(matches.length == 1 && matches[0].id == "machine-bench-mill", "search finds machines regardless of case");
    check(matches[0].examples.length == 1 && matches[0].examples[0].id == "machine-bench-mill",
      "search exposes only the matching runnable machine");
    browser.selectCategory("Gear cutting");
    check(browser.filtered(all).length == 0, "search and category compose");
    browser.search("");
    browser.selectCategory("Machines");
    check([for (family in browser.filtered(all)) if (family.id == "machine-sheet-router") family].length == 1,
      "sheet router is directly accessible under Machines");
    final benchEntry = ExampleCatalog.find("machine-bench-mill");
    if (benchEntry == null) throw "Bench mill entry is missing";
    switch benchEntry.kind {
      case DocumentProject(path):
        check(path == "machines/bench-mill/materia.project.hxon", "bench mill card opens its ADR-006 project");
      default:
        throw "Bench mill must open a document project";
    }
    browser.selectCategory("Gear cutting");
    final gears = browser.filtered(all);
    check(gears.length == 1 && gears[0].examples[0].id == "flexspline-hobber",
      "hobber is directly accessible under Gear cutting");
    final hobber = ExampleCatalog.find("flexspline-hobber");
    check(hobber != null && std.fs.Files.metadata("machines/flexspline-hobber/materia.project.hxon").isOk(),
      "hobber project exists");
    browser.selectCategory("CAD & design");
    final cad = browser.filtered(all);
    check([for (family in cad) if (family.id == "extrusion-frame") family].length == 1,
      "extrusion frame is directly accessible under CAD & design");
    browser.selectCategory("Machines");
    final adrMachines = browser.filtered(all);
    check(adrMachines.length == 20, 'all 20 ADR-006 machines appear under Machines (found ${adrMachines.length})');
    for (name in [
      "xyz-stage",
      "gantry-picker",
      "gantry-welder",
      "corexy",
      "cnc-router",
      "foam-cutter",
      "printer",
      "mobile-base",
      "sheet-router",
      "bench-mill",
      "press-brake",
      "cabinet-assembly",
      "robot-arm",
      "cobot-arm",
      "overhead-arm",
      "track-arm",
      "robot-welder",
      "robot-screwdriver",
      "picking-station",
      "machine-tending"
    ]) {
      final entry = ExampleCatalog.find("machine-" + name);
      check(entry != null && std.fs.Files.metadata('machines/$name/materia.project.hxon').isOk(),
        'ADR-006 machine catalog entry and project exist: $name');
    }
    browser.selectCategory("All");

    // A partial installation still groups only the entries that are actually available.
    final variant = ExampleCatalog.find("machine-bench-mill");
    check(variant != null, "ADR-006 bench mill exists");
    final partial = browser.filtered([Present.of(variant)]);
    check(partial.length == 1 && partial[0].id == "machine-bench-mill" && partial[0].examples.length == 1,
      "a partial catalogue exposes only the available example");

    final directory = TestPaths.of("build/start-page-test");
    std.fs.Files.createDirectory(directory).unwrap();
    final fonts = FontCollection.create();
    final font = TestPaths.font();
    check(std.fs.Files.metadata(font).isOk(), "test font exists");
    fonts.add(font);
    final editor = EditorApp(fonts, directory + "/workspace.json");
    editor.commands.execute("start.show");
    final frame = LayoutFrame(1600, 1200);
    var root = editor.submit(frame);
    final startRoot = startContent(root);
    check(startRoot != null && UiQuery.find(startRoot, "Search examples...", AccessibilityRole.TextField) != null,
      "search is present");
    checkFirstScreen(editor.submit(LayoutFrame(1600, 1000)));
    root = editor.submit(frame);
    click(editor, frame, "Machines");
    check(editor.startExamples.category == "Machines", "category button updates navigation");
    root = editor.submit(frame);
    final benchCard = UiQuery.find(root, openLabel("machine-bench-mill"), AccessibilityRole.Button);
    final preview = benchCard == null ? null : UiQuery.first(benchCard,
      node -> node.visualKind == LayoutVisualKind.Custom);
    final previewBox = preview?.resolved;
    check(previewBox != null && previewBox.width > 0 && previewBox.height > 0,
      "preview illustrations have paintable dimensions");
    for (id in ["machine-bench-mill", "machine-sheet-router"]) {
      check(UiQuery.find(root, openLabel(id), AccessibilityRole.Button) != null,
        "Machines exposes " + id + " directly");
    }
    check(UiQuery.find(root, "Back", AccessibilityRole.Button) == null, "examples have no drill-down navigation");
    click(editor, frame, "CAD & design");
    editor.startExamples.search("Slot profiles");
    editor.invalidateView();
    click(editor, frame, openLabel("extrusion-frame"));
    check(editor.startLoading != null && editor.startLoading.id == "extrusion-frame",
      "one card click starts the chosen example");
    ExampleLoadController.cancelExampleLoad(editor);
    editor.startExamples.search("nothing matches 12345");
    editor.invalidateView();
    check(UiQuery.find(editor.submit(frame), "Clear filters", AccessibilityRole.Button) != null,
      "empty search offers recovery");
    click(editor, frame, "Clear filters");
    check(editor.startExamples.query == "" && editor.startExamples.category == "All", "clear restores all families");
    for (width in [1024, 800]) {
      final narrow = editor.submit(LayoutFrame(width, 768));
      check(UiQuery.find(narrow, "Machines", AccessibilityRole.Button) != null
        && UiQuery.find(narrow, "People & simulation", AccessibilityRole.Button) != null,
        "all categories remain available in a narrower window");
      final content = Present.of(startContent(narrow));
      check(content.resolved != null, "start content has bounds");
      var cards = 0;
      for (entry in ExampleCatalog.available()) {
        final card = UiQuery.find(narrow, "Open " + entry.title, AccessibilityRole.Button);
        if (card == null) continue;
        cards++;
        final right = content.globalBounds().x + content.globalBounds().width;
        check(card.resolved != null && card.globalBounds().x + card.globalBounds().width <= right + 1.0,
          "example fits the pane: " + entry.id);
      }
      check(cards > 0, "the Start page shows example cards at width " + width);
    }
    // Loading feedback belongs to the editor, even when the Start tab is closed.
    editor.workspace.close("start");
    editor.openProjectInBackground("app/tests/fixtures/project-variants/materia.project.hxon");
    check(!editor.workspace.isOpen("start"), "opening a project preserves workspace tabs");
    final pending = PendingExampleLoadJob();
    editor.startJob = pending;
    pending.control.phase("Generating geometry");
    editor.tick();
    check(editor.statusSelectionLabel().contains("Generating geometry"), "busy status does not say Ready");
    var loadingTitle = "";
    for (width in [1600, 800, 480]) {
      final loadingFrame = LayoutFrame(width, 768);
      final loadingRoot = editor.submit(loadingFrame);
      final cancel = UiQuery.find(loadingRoot, "Cancel", AccessibilityRole.Button);
      final status = ExampleLoadController.loadingStatus(editor);
      if (status == null) throw "Expected pending project status";
      loadingTitle = status.title;
      check(UiQuery.find(loadingRoot, status.title) != null && cancel != null && cancel.resolved != null,
        "global progress and cancel exist without Start at width " + width);
      final bounds = Present.of(cancel).globalBounds();
      check(bounds.width > 0 && bounds.x >= 0 && bounds.x + bounds.width <= width, "Cancel remains on screen");
    }
    pending.control.phase("Preparing geometry and physics");
    editor.tick();
    check(editor.statusSelectionLabel().contains("Preparing geometry"), "new phase reaches shared status");
    check(UiQuery.first(editor.submit(frame), node -> node.semantics != null && node.semantics.label != null
      && node.semantics.label.contains("Preparing geometry and physics")) != null,
      "phase update reaches retained toolbar text");
    click(editor, frame, "Cancel");
    check(pending.control.isCancelled() && editor.startLoading != null,
      "Cancel requests stop and waits for worker completion");
    pending.finished = true;
    editor.tick();
    check(UiQuery.find(editor.submit(frame), loadingTitle) == null
      && UiQuery.find(editor.submit(frame), "Cancel", AccessibilityRole.Button) == null,
      "cancelled completion clears global busy state");
    editor.startFailure = "Could not open test project";
    editor.invalidateView();
    check(UiQuery.find(editor.submit(frame), "Dismiss", AccessibilityRole.Button) != null,
      "failure stays visible without Start");
    click(editor, frame, "Dismiss");
    check(editor.projectLoadingFailure() == null, "global error is dismissible");
    editor.openProjectInBackground("app/tests/fixtures/project-variants/materia.project.hxon");
    click(editor, frame, "Cancel");
    check(editor.startLoading == null && editor.startJob == null,
      "queued load can be cancelled before a worker starts");

    testBorrowedGpuThumbnailer(directory);

    // Headless thumbnail generation uses plugin-contributed providers and produces valid PNGs without a viewport.
    final thumbDir = directory + "/headless-thumbs";
    final headlessThumbs = app.chrome.DocumentThumbnails(directory + "/workspace.json", thumbDir);
    final thumbProviders = app.workbench.BuiltinWorkbenches.defaultBundle().thumbnailMeshProviders();
    check(thumbProviders.length == 4,
      'BuiltinWorkbenches registers all 4 thumbnail mesh providers (found ${thumbProviders.length})');
    for (provider in thumbProviders) headlessThumbs.registerMeshProvider(provider);
    for (sample in [
      {path: "aec/arch/examples/house.hxon", label: "building .hxon"},
      {path: "machines/cnc-router/jobs/mount-plate.job.hxon", label: "machining .job.hxon"},
      {path: "cad/examples/mounting-plate.part.hxon", label: "CAD .part.hxon"}
    ]) {
      check(headlessThumbs.generateAndSave(sample.path), 'headless thumbnailer renders unopened ${sample.label}');
      final thumbFile = headlessThumbs.fileFor(sample.path);
      check(thumbFile != null && std.fs.Files.metadata(thumbFile).isOk(),
        'headless ${sample.label} thumbnail PNG exists on disk');
      if (thumbFile != null) {
        final png = std.fs.Files.read(thumbFile).unwrap();
        check(png.length > 64 && png.get(0) == 0x89 && png.get(1) == 0x50 && png.get(2) == 0x4E && png.get(3) == 0x47,
          'headless ${sample.label} thumbnail has PNG signature');
        final w = (png.get(16) << 24) | (png.get(17) << 16) | (png.get(18) << 8) | png.get(19);
        final h = (png.get(20) << 24) | (png.get(21) << 16) | (png.get(22) << 8) | png.get(23);
        check(w == app.chrome.DocumentThumbnails.WIDTH && h == app.chrome.DocumentThumbnails.HEIGHT,
          'headless ${sample.label} thumbnail has expected dimensions (${w}x${h})');
      }
    }
    // Stale thumbnail detection (mtime) and explicit invalidation re-queue background regeneration.
    final tempSource = directory + "/freshness-plate.part.hxon";
    final plateSource = std.fs.Files.readText("cad/examples/mounting-plate.part.hxon").unwrap();
    std.fs.Files.writeText(tempSource, plateSource).unwrap();
    check(headlessThumbs.generateAndSave(tempSource), "headless thumbnailer generates temp part thumbnail");
    final tempThumbFile = headlessThumbs.fileFor(tempSource);
    check(tempThumbFile != null && std.fs.Files.metadata(tempThumbFile).isOk(),
      "temp part thumbnail PNG exists on disk");
    if (tempThumbFile != null) {
      check(!headlessThumbs.isStale(tempSource, tempThumbFile),
        "freshly generated thumbnail is not stale");
      check(!headlessThumbs.isStale(directory + "/missing.part.hxon", tempThumbFile),
        "isStale returns false when source document is missing");
      check(!headlessThumbs.isStale(tempSource, directory + "/missing.png"),
        "isStale returns false when cached thumbnail is missing");
      // Advance source mtime strictly beyond the cached thumbnail's mtime.
      final thumbModified = std.fs.Files.metadata(tempThumbFile).unwrap().modified;
      var attempts = 0;
      while (attempts < 60 && std.fs.Files.metadata(tempSource).unwrap().modified <= thumbModified) {
        std.time.Clock.sleep(0.02);
        std.fs.Files.writeText(tempSource, plateSource).unwrap();
        attempts++;
      }
      check(headlessThumbs.isStale(tempSource, tempThumbFile),
        "rewriting source file after thumbnail marks it stale");
      _ = headlessThumbs.load(tempSource, false);
      check(!headlessThumbs.attempted.exists(tempThumbFile),
        "load with generateIfMissing=false does not queue stale regeneration");
      _ = headlessThumbs.load(tempSource, true);
      check(headlessThumbs.attempted.exists(tempThumbFile),
        "load with generateIfMissing=true queues stale regeneration");
      final revBeforeEmpty = headlessThumbs.revision;
      headlessThumbs.invalidate("");
      check(headlessThumbs.revision == revBeforeEmpty,
        "invalidate ignores empty path");
      final revBefore = headlessThumbs.revision;
      headlessThumbs.invalidate(tempSource);
      check(headlessThumbs.revision == revBefore + 1,
        "invalidate increments revision");
      check(!headlessThumbs.attempted.exists(tempThumbFile),
        "invalidate clears attempted flag so regeneration can run again");
      check(!headlessThumbs.images.exists(tempThumbFile),
        "invalidate clears cached image entry");
      _ = headlessThumbs.load(tempSource, true);
      check(headlessThumbs.attempted.exists(tempThumbFile),
        "load after invalidate re-queues stale regeneration");
      check(headlessThumbs.generateAndSave(tempSource),
        "re-generating stale thumbnail succeeds");
      check(!headlessThumbs.isStale(tempSource, tempThumbFile),
        "re-generated thumbnail is fresh again");
    }
    headlessThumbs.close();

    editor.dispose();
    fonts.dispose();
  }

  /** Verifies borrowed host renderer ID behavior for `HeadlessSceneRenderer` and `DocumentThumbnails.poll()`. */
  static function testBorrowedGpuThumbnailer(directory:String):Void {
    final box = materia.image.ShadedMeshPrimitives.box("test-box",
      {cx: 0.0, cy: 0.0, cz: 0.0, hx: 10.0, hy: 10.0, hz: 10.0},
      {r: 0.4, g: 0.5, b: 0.7, metallic: 0.2, roughness: 0.5});
    final gpuOpts:materia.image.ShadedMeshRenderer.ShadedRenderOptions = {
      width: 240,
      height: 160,
      views: ["iso"],
      perspective: true,
      showEdges: true,
      showAxes: false,
      showLabels: false,
      background: "light",
      backend: "gpu"
    };

    // Provider returning 0 reports not ready and fails cleanly without touching SharedHeadlessGpu.
    final unready = materia.scene.HeadlessSceneRenderer(() -> 0);
    check(!unready.isBorrowedHostReady(), "borrowed renderer with ID 0 reports not ready");
    switch unready.renderPng([box], gpuOpts) {
      case Ok(_): throw "Expected Err when borrowed host GPU renderer ID is 0";
      case Err(msg): check(msg.contains("not ready"), 'unexpected unready error: $msg');
    }
    check(materia.scene.HeadlessSceneRenderer.shared.gpu == null
      && materia.scene.HeadlessSceneRenderer.shared.owners == 0,
      "unready borrowed renderer does not touch SharedHeadlessGpu");
    unready.dispose();
    check(materia.scene.HeadlessSceneRenderer.shared.gpu == null
      && materia.scene.HeadlessSceneRenderer.shared.owners == 0,
      "disposing unready borrowed renderer leaves SharedHeadlessGpu untouched");

    // Borrow a real headless host Renderer handle, render a PNG, and ensure dispose() keeps the host alive.
    final hostGpu = switch haxeon.gpu.Renderer.createHeadless() {
      case Ok(r): r;
      case Err(err): throw 'Could not create host headless GPU renderer: $err';
    };
    defer hostGpu.dispose();
    final hostId = hostGpu.nativeHandle().rawValue;
    check(hostId != 0, "host headless GPU renderer has non-zero ID");

    final borrowed = materia.scene.HeadlessSceneRenderer(() -> hostId);
    check(borrowed.isBorrowedHostReady(), "borrowed renderer with live host ID reports ready");
    switch borrowed.renderPng([box], gpuOpts) {
      case Ok(res):
        check(res.width == 240 && res.height == 160,
          'borrowed render dimensions mismatch (${res.width}x${res.height})');
        check(res.png.length > 64 && res.png.get(0) == 0x89 && res.png.get(1) == 0x50
          && res.png.get(2) == 0x4E && res.png.get(3) == 0x47,
          "borrowed render output has PNG signature");
      case Err(err):
        throw 'Borrowed GPU render failed: $err';
    }
    check(materia.scene.HeadlessSceneRenderer.shared.gpu == null
      && materia.scene.HeadlessSceneRenderer.shared.owners == 0,
      "live borrowed renderer does not acquire SharedHeadlessGpu");
    borrowed.setBorrowedRendererIdProvider(() -> 0);
    check(!borrowed.isBorrowedHostReady(), "switching borrowed provider back to 0 reports not ready");
    borrowed.dispose();
    verifyHostRendererAlive(hostGpu, "after HeadlessSceneRenderer.dispose()");

    // DocumentThumbnails.poll() defers draining ready bundles until the borrowed host renderer ID is non-zero.
    var deferredHostId = 0;
    final deferredThumbs = app.chrome.DocumentThumbnails(directory + "/workspace.json", directory + "/deferred-thumbs");
    deferredThumbs.setBorrowedRendererIdProvider(() -> deferredHostId);
    final deferredPath = directory + "/deferred-box.part.hxon";
    final deferredFile = deferredThumbs.fileFor(deferredPath);
    check(deferredFile != null, "deferred thumbnail file path resolves");
    if (deferredFile != null) {
      deferredThumbs.thumbnailer.state.withVoid(s -> {
        s.ready.push({path: deferredPath, file: deferredFile, items: [box]});
      });
      check(deferredThumbs.poll(4) == 0, "poll() defers ready bundles while borrowed host ID is 0");
      check(deferredThumbs.thumbnailer.state.with(s -> s.ready.length) == 1,
        "ready bundle remains queued while host GPU is not ready");
      check(!std.fs.Files.metadata(deferredFile).isOk(),
        "deferred thumbnail PNG is not written before host GPU is ready");

      deferredHostId = hostId;
      check(deferredThumbs.poll(4) == 1, "poll() renders deferred bundle once host GPU ID becomes non-zero");
      check(deferredThumbs.thumbnailer.state.with(s -> s.ready.length) == 0,
        "ready queue is empty after deferred bundle renders");
      final png = std.fs.Files.read(deferredFile).unwrap();
      check(png.length > 64 && png.get(0) == 0x89 && png.get(1) == 0x50
        && png.get(2) == 0x4E && png.get(3) == 0x47,
        "deferred thumbnail PNG has valid signature");
      final w = (png.get(16) << 24) | (png.get(17) << 16) | (png.get(18) << 8) | png.get(19);
      final h = (png.get(20) << 24) | (png.get(21) << 16) | (png.get(22) << 8) | png.get(23);
      check(w == app.chrome.DocumentThumbnails.WIDTH && h == app.chrome.DocumentThumbnails.HEIGHT,
        'deferred thumbnail PNG has expected dimensions (${w}x${h})');
    }
    deferredThumbs.close();
    verifyHostRendererAlive(hostGpu, "after DocumentThumbnails.close()");
  }

  static function verifyHostRendererAlive(hostGpu:haxeon.gpu.Renderer, stage:String):Void {
    final scene = materia.scene.Scene.create();
    defer scene.dispose();
    final snapshot = scene.snapshot();
    defer snapshot.dispose();
    final sr = materia.scene.SceneRenderer.create(hostGpu.nativeHandle());
    defer sr.dispose();
    final view = materia.scene.SceneView();
    view.setViewProjection(materia.scene.Transform.identity());
    final pixels = sr.captureRgba8(snapshot, view, 8, 8);
    check(pixels.length == 8 * 8 * 4, 'host GPU renderer remained usable $stage');
  }

  /** The Start page's scroll area: the one its EXAMPLES heading is shown in. */
  static function startContent(root:RenderNode):Null<RenderNode> {
    final heading = UiQuery.find(root, "EXAMPLES", AccessibilityRole.Text);
    return heading == null ? null : UiQuery.ancestor(heading, AccessibilityRole.ScrollArea);
  }

  /** In a 1600 x 1000 window the new-file cards share one row, and the first examples' pictures show unscrolled. */
  static function checkFirstScreen(root:RenderNode):Void {
    final first = Present.of(UiQuery.find(root, "Empty scene", AccessibilityRole.Button)).globalBounds();
    final last = Present.of(UiQuery.find(root, "New project...", AccessibilityRole.Button)).globalBounds();
    check(Math.abs(first.y - last.y) < 1.0, "the new-file cards fit on one row");
    final content = Present.of(startContent(root)).globalBounds();
    final card = Present.of(UiQuery.find(root, openLabel("reference-arms"), AccessibilityRole.Button));
    final preview = Present.of(UiQuery.first(card, node -> node.visualKind == LayoutVisualKind.Custom)).globalBounds();
    check(preview.height > 0 && preview.y + preview.height <= content.y + content.height,
      'the first example picture ends at ${preview.y + preview.height}, inside ${content.y + content.height}');
  }

  /** The accessible label of the card that opens example `id`. */
  static function openLabel(id:String):String {
    final entry = ExampleCatalog.find(id);
    if (entry == null) throw "Unknown example " + id;
    return "Open " + entry.title;
  }

  /** Clicks the button labelled `label` in a fresh submission, and submits again. */
  static function click(editor:EditorApp, frame:LayoutFrame, label:String):Void {
    final node = UiQuery.find(editor.submit(frame), label, AccessibilityRole.Button);
    check(node != null && UiQuery.visible(node), "control is visible: " + label);
    UiQuery.click(editor.ui, Present.of(node));
    editor.submit(frame);
  }
}

/** Deterministic pending operation: no compiler or child process is started. */
private class PendingExampleLoadJob extends app.project.ExampleLoadJob {
  public var finished = false;
  public function new() {
    super({
      id: "loading-test",
      title: "Test project",
      description: [],
      tag: "",
      category: null,
      kind: app.persistence.ExampleCatalogData.ExampleKind.WorkerRackToTable
    });
  }
  override public function isFinished():Bool return finished;
}
