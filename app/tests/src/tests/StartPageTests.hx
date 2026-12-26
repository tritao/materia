package tests;

import app.Main.ReferenceEditorApp;
import app.Present;
import app.editor.ExampleBrowser;
import app.editor.ExampleCatalog;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

@:access(app.Main.ReferenceEditorApp) class StartPageTests {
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
    var all = ExampleCatalog.entries;
    check(ExampleBrowser.categories.length == ExampleCatalog.categories.length + 1,
      "Start page categories are derived from ExampleCatalog");
    var groups = ExampleBrowser.families(all);
    var seen:Map<String, Bool> = new Map();
    for (family in groups) {
      check(family.category != null && ExampleBrowser.categories.indexOf(family.category) > 0,
        "each family has a category");
      for (entry in family.examples) {
        check(!seen.exists(entry.id), "variants appear in exactly one family");
        seen.set(entry.id, true);
      }
    }
    for (entry in all) check(seen.exists(entry.id), "all catalogue entries remain reachable");
    var started = std.fs.Files.workingDirectory().toString();
    std.fs.Files.setWorkingDirectory(TestPaths.of("app")).unwrap();
    var available = ExampleCatalog.available().length;
    std.fs.Files.setWorkingDirectory(started).unwrap();
    check(available == all.length,
      'every example is found when the editor runs from app/ ($available of ${all.length})');
    var browser = new ExampleBrowser();
    browser.selectCategory("Welding");
    check(browser.filtered(all).length == 4, "nine welding examples form four families");
    browser.search("  WOVEN seam  ");
    var matches = browser.filtered(all);
    check(matches.length == 1 && matches[0].id == "robot-welding", "search finds variants regardless of case");
    check(matches[0].examples.length == 1 && matches[0].examples[0].id == "robot-welder-weave",
      "search exposes only the matching runnable variant");
    browser.selectCategory("Machining");
    check(browser.filtered(all).length == 0, "search and category compose");
    browser.search("");
    var machining = browser.filtered(all);
    check(machining.length == 5,
      "mill, bench mills, desktop router, sheet router and press brake form separate machining families");
    check([for (family in machining) if (family.id == "sheet-router") family].length == 1,
      "sheet router is directly accessible");
    var mills = [for (family in machining) if (family.id == "bench-mills") family];
    check(mills.length == 1 && mills[0].examples.length == 2
      && mills[0].examples[0].id == "bench-mill" && mills[0].examples[1].id == "enclosed-bench-mill",
      "both bench mill variants share exactly one card");
    var modernMills = [for (family in machining) if (family.id == "mill") family];
    check(modernMills.length == 1 && modernMills[0].examples.length == 1,
      "Small and Compact VMC have their own project card, separate from bench mills");
    var benchEntry = ExampleCatalog.find("bench-mill");
    if (benchEntry == null) throw "Bench mill entry is missing";
    switch benchEntry.kind {
      case Project(path):
        check(path.endsWith("materia.bench.project.hxon"), "bench mill card opens its own project");
      default:
        throw "Bench mill must open a source project";
    }
    var presses = [for (family in machining) if (family.id == "press-brake") family];
    check(presses.length == 1 && presses[0].examples.length == 1 && presses[0].examples[0].id == "press-brake",
      "the press brake remains directly accessible in its own machining card");
    browser.selectCategory("Gear cutting");
    var gears = browser.filtered(all);
    check(gears.length == 1 && gears[0].examples[0].id == "flexspline-hobber",
      "hobber is directly accessible under Gear cutting");
    var hobber = ExampleCatalog.find("flexspline-hobber");
    check(hobber != null && std.fs.Files.metadata("machines/flexspline-hobber/materia.project.hxon").isOk(),
      "hobber project exists");
    browser.selectCategory("Foam cutting");
    var foam = browser.filtered(all);
    check(foam.length == 1 && foam[0].examples[0].id == "foam-cutter",
      "foam cutter is directly accessible under Foam cutting");
    var foamEntry = ExampleCatalog.find("foam-cutter");
    check(foamEntry != null
      && std.fs.Files.metadata("manufacturing/machinekit/examples/foam-cutter/materia.project.hxon").isOk(),
      "foam cutter project exists");
    browser.selectCategory("CAD & design");
    var cad = browser.filtered(all);
    check([for (family in cad) if (family.id == "cabinet-assembly") family].length == 1,
      "cabinet assembly is directly accessible under CAD & design");
    var cabinetEntry = ExampleCatalog.find("cabinet-assembly");
    check(cabinetEntry != null
      && std.fs.Files.metadata("manufacturing/machinekit/examples/cabinet-assembly/materia.project.hxon").isOk(),
      "cabinet assembly project exists");
    browser.selectCategory("Machines");
    var adrMachines = browser.filtered(all);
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
      var entry = ExampleCatalog.find("machine-" + name);
      check(entry != null && std.fs.Files.metadata('machines/$name/materia.project.hxon').isOk(),
        'ADR-006 machine catalog entry and project exist: $name');
    }
    browser.selectCategory("All");

    // A partial installation still groups only the variants that are actually available.
    var variant = ExampleCatalog.find("robot-welder-weave");
    check(variant != null, "woven seam exists");
    var partial = browser.filtered([Present.of(variant)]);
    check(partial.length == 1 && partial[0].title == "Robot welding" && partial[0].examples.length == 1,
      "a family works even when its primary example is absent");

    var directory = TestPaths.of("build/start-page-test");
    std.fs.Files.createDirectory(directory).unwrap();
    var fonts = FontCollection.create();
    var font = TestPaths.font();
    check(std.fs.Files.metadata(font).isOk(), "test font exists");
    fonts.add(font);
    var editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    editor.commands.execute("start.show");
    var frame = new LayoutFrame(1600, 1200);
    var root = editor.submit(frame);
    var startRoot = startContent(root);
    check(startRoot != null && UiQuery.find(startRoot, "Search examples...", AccessibilityRole.TextField) != null,
      "search is present");
    checkFirstScreen(editor.submit(new LayoutFrame(1600, 1000)));
    root = editor.submit(frame);
    click(editor, frame, "Welding");
    check(editor.startExamples.category == "Welding", "category button updates navigation");
    root = editor.submit(frame);
    check(UiQuery.find(root, "Robot welding", AccessibilityRole.Text) != null, "family heading is present");
    var welderCard = UiQuery.find(root, openLabel("robot-welder"), AccessibilityRole.Button);
    var preview = welderCard == null ? null : UiQuery.first(welderCard,
      node -> node.visualKind == LayoutVisualKind.Custom);
    var previewBox = preview == null ? null : preview.resolved;
    check(previewBox != null && previewBox.width > 0 && previewBox.height > 0,
      "preview illustrations have paintable dimensions");
    for (id in [
      "robot-welder",
      "robot-welder-seam",
      "robot-welder-post",
      "robot-welder-weave",
      "robot-welder-multipass"
    ]) check(UiQuery.find(root, openLabel(id), AccessibilityRole.Button) != null,
      "family exposes " + id + " directly");
    check(UiQuery.find(root, "Back", AccessibilityRole.Button) == null, "examples have no drill-down navigation");
    editor.startExamples.search("Complete weldment");
    editor.invalidateView();
    click(editor, frame, openLabel("robot-welder"));
    check(editor.startLoading != null && editor.startLoading.id == "robot-welder",
      "one card click starts the chosen example");
    editor.cancelExampleLoad();
    editor.startExamples.search("nothing matches 12345");
    editor.invalidateView();
    check(UiQuery.find(editor.submit(frame), "Clear filters", AccessibilityRole.Button) != null,
      "empty search offers recovery");
    click(editor, frame, "Clear filters");
    check(editor.startExamples.query == "" && editor.startExamples.category == "All", "clear restores all families");
    for (width in [1024, 800]) {
      var narrow = editor.submit(new LayoutFrame(width, 768));
      check(UiQuery.find(narrow, "Welding", AccessibilityRole.Button) != null
        && UiQuery.find(narrow, "People & simulation", AccessibilityRole.Button) != null,
        "all categories remain available in a narrower window");
      var content = Present.of(startContent(narrow));
      check(content.resolved != null, "start content has bounds");
      var cards = 0;
      for (entry in ExampleCatalog.available()) {
        var card = UiQuery.find(narrow, "Open " + entry.title, AccessibilityRole.Button);
        if (card == null) continue;
        cards++;
        var right = content.globalBounds().x + content.globalBounds().width;
        check(card.resolved != null && card.globalBounds().x + card.globalBounds().width <= right + 1.0,
          "example fits the pane: " + entry.id);
      }
      check(cards > 0, "the Start page shows example cards at width " + width);
    }
    // Loading feedback belongs to the editor, even when the Start tab is closed.
    editor.workspace.close("start");
    editor.openProjectInBackground("app/tests/fixtures/project-variants/materia.project.hxon");
    check(!editor.workspace.isOpen("start"), "opening a project preserves workspace tabs");
    var pending = new PendingExampleLoadJob();
    editor.startJob = pending;
    pending.control.phase("Generating geometry");
    editor.tick();
    check(editor.statusSelectionLabel().indexOf("Generating geometry") >= 0, "busy status does not say Ready");
    var loadingTitle = "";
    for (width in [1600, 800, 480]) {
      var loadingFrame = new LayoutFrame(width, 768);
      var loadingRoot = editor.submit(loadingFrame);
      var cancel = UiQuery.find(loadingRoot, "Cancel", AccessibilityRole.Button);
      var status = editor.projectLoadingStatus();
      if (status == null) throw "Expected pending project status";
      loadingTitle = status.title;
      check(UiQuery.find(loadingRoot, status.title) != null && cancel != null && cancel.resolved != null,
        "global progress and cancel exist without Start at width " + width);
      var bounds = Present.of(cancel).globalBounds();
      check(bounds.width > 0 && bounds.x >= 0 && bounds.x + bounds.width <= width, "Cancel remains on screen");
    }
    pending.control.phase("Preparing geometry and physics");
    editor.tick();
    check(editor.statusSelectionLabel().indexOf("Preparing geometry") >= 0, "new phase reaches shared status");
    check(UiQuery.first(editor.submit(frame), node -> node.semantics != null && node.semantics.label != null
      && node.semantics.label.indexOf("Preparing geometry and physics") >= 0) != null,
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
    editor.dispose();
    fonts.dispose();
  }

  /** The Start page's scroll area: the one its EXAMPLES heading is shown in. */
  static function startContent(root:RenderNode):Null<RenderNode> {
    var heading = UiQuery.find(root, "EXAMPLES", AccessibilityRole.Text);
    return heading == null ? null : UiQuery.ancestor(heading, AccessibilityRole.ScrollArea);
  }

  /** In a 1600 x 1000 window the new-file cards share one row, and the first examples' pictures show unscrolled. */
  static function checkFirstScreen(root:RenderNode):Void {
    var first = Present.of(UiQuery.find(root, "Empty scene", AccessibilityRole.Button)).globalBounds();
    var last = Present.of(UiQuery.find(root, "New project...", AccessibilityRole.Button)).globalBounds();
    check(Math.abs(first.y - last.y) < 1.0, "the new-file cards fit on one row");
    var content = Present.of(startContent(root)).globalBounds();
    var card = Present.of(UiQuery.find(root, openLabel("picking-station"), AccessibilityRole.Button));
    var preview = Present.of(UiQuery.first(card, node -> node.visualKind == LayoutVisualKind.Custom)).globalBounds();
    check(preview.height > 0 && preview.y + preview.height <= content.y + content.height,
      'the first example picture ends at ${preview.y + preview.height}, inside ${content.y + content.height}');
  }

  /** The accessible label of the card that opens example `id`. */
  static function openLabel(id:String):String {
    var entry = ExampleCatalog.find(id);
    if (entry == null) throw "Unknown example " + id;
    return "Open " + entry.title;
  }

  /** Clicks the button labelled `label` in a fresh submission, and submits again. */
  static function click(editor:ReferenceEditorApp, frame:LayoutFrame, label:String):Void {
    var node = UiQuery.find(editor.submit(frame), label, AccessibilityRole.Button);
    check(node != null && UiQuery.visible(node), "control is visible: " + label);
    UiQuery.click(editor.ui, Present.of(node));
    editor.submit(frame);
  }
}

/** Deterministic pending operation: no compiler or child process is started. */
private class PendingExampleLoadJob extends app.ExampleLoadJob {
  public var finished = false;
  public function new() {
    super({
      id: "loading-test",
      title: "Test project",
      description: [],
      tag: "",
      category: null,
      kind: app.editor.ExampleCatalog.ExampleKind.WorkerRackToTable
    });
  }
  override public function isFinished():Bool return finished;
}
