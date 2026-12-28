package tests;

import app.Main.ReferenceEditorApp;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.ui.LaunchContributor;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneGeometrySpec;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import app.project.ProjectDocumentSession;
import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import cadkit.ui.CadRenderContributor;
import humankit.ui.HumanLaunchContributor;
import humankit.ui.HumanWorkerRenderContributor;
import machinekit.ui.ExtrusionRenderContributor;
import machinekit.ui.StockSimulationRenderContributor;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import simkit.ui.RobotLaunchContributor;
import cadkit.ui.SketchLaunchContributor;

/** Verifies `EditorPluginBundle` immutability, isolation, factory freshness, and host wiring. */
class EditorPluginBundleTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  public static function run():Void {
    testImmutability();
    testBundleIsolationAndFactories();
    testHostIntegrationWithoutGlobalLeakage();
    testDefaultBundleCompleteness();
  }

  static function testImmutability():Void {
    final base = EditorPluginBundle.empty();
    final listenerHits:Array<String> = [];
    final derived = base.withWorkbench(() -> StubWorkbench("wb-one"))
      .withOwnerWorkbenches(_ -> [StubWorkbench("owner-one")])
      .withWorkbenchRegistrationListener(wb -> listenerHits.push(wb.descriptor().id))
      .withRenderContributor(() -> RecordingRenderContributor("rc-one"))
      .withHxonOpener(StubHxonOpener("custom-one", "KindOne"))
      .withDefaultHxonOpener(StubHxonOpener("default-one", "DefaultOne"))
      .withExtensionOpenersProvider(() -> [StubHxonOpener("ext-one", "ExtOne")])
      .withViewportInputHandler(() -> StubInputHandler("ih-one", ViewportInputHandlers.PRIORITY_SKETCH))
      .withLaunchContributor(StubLaunchContributor("lc-one", "--one"));

    check(base.createWorkbenches().all().length == 0, "base bundle must have no workbenches");
    check(base.createWorkbenchesFor(StubOwner()).length == 0, "base bundle must have no owner workbenches");
    base.notifyWorkbenchRegistered(StubWorkbench("ignored"));
    check(listenerHits.length == 0, "base bundle must have no registration listener");
    check(base.createRenderContributors().all().length == 0, "base bundle must have no render contributors");
    check(base.hxonOpeners().length == 0, "base bundle must have no HXON openers");
    check(base.createViewportInputHandlers().all().length == 0, "base bundle must have no input handlers");
    check(base.createLaunchContributors().all().length == 0, "base bundle must have no launch contributors");

    check(derived.createWorkbenches().byId("wb-one") != null, "derived bundle missing workbench");
    check(derived.createWorkbenchesFor(StubOwner()).length == 1, "derived bundle missing owner workbench");
    derived.notifyWorkbenchRegistered(StubWorkbench("wb-one"));
    check(listenerHits.join(",") == "wb-one", "derived bundle listener was not invoked");
    check(derived.createRenderContributors().find("rc-one") != null, "derived bundle missing render contributor");
    check(derived.createViewportInputHandlers().find("ih-one") != null, "derived bundle missing input handler");
    check(derived.createLaunchContributors().ownsArgument("--one"), "derived bundle missing launch contributor");

    final openerIds = [for (opener in derived.hxonOpeners()) opener.id()];
    check(openerIds.join(",") == "custom-one,ext-one,default-one",
      'Expected HXON opener order custom,ext,default, got ${openerIds.join(",")}');

    // Duplicate default opener id is idempotent; empty opener id is rejected.
    final deduped = derived.withDefaultHxonOpener(StubHxonOpener("default-one", "Duplicate"));
    check(deduped.hxonOpeners().length == 3, "withDefaultHxonOpener must be idempotent by id");
    check(refused(() -> base.withHxonOpener(StubHxonOpener("", "Empty"))),
      "withHxonOpener must reject empty id");
    check(refused(() -> base.withDefaultHxonOpener(StubHxonOpener("", "Empty"))),
      "withDefaultHxonOpener must reject empty id");
  }

  static function testBundleIsolationAndFactories():Void {
    var renderBuildsA = 0;
    var renderBuildsB = 0;
    var handlerBuildsA = 0;
    var handlerBuildsB = 0;

    final openerA = StubHxonOpener("opener-a", "RootA");
    final openerB = StubHxonOpener("opener-b", "RootB");

    final bundleA = EditorPluginBundle.empty()
      .withWorkbench(() -> StubWorkbench("wb-a"))
      .withRenderContributor(() -> {
        renderBuildsA++;
        return RecordingRenderContributor("rc-a");
      })
        .withHxonOpener(openerA)
        .withViewportInputHandler(() -> {
      handlerBuildsA++;
      return StubInputHandler("ih-a", ViewportInputHandlers.PRIORITY_MODAL);
    })
      .withLaunchContributor(StubLaunchContributor("lc-a", "--alpha"));

    final bundleB = EditorPluginBundle.empty()
      .withWorkbench(() -> StubWorkbench("wb-b"))
      .withRenderContributor(() -> {
        renderBuildsB++;
        return RecordingRenderContributor("rc-b");
      })
        .withHxonOpener(openerB)
        .withViewportInputHandler(() -> {
      handlerBuildsB++;
      return StubInputHandler("ih-b", ViewportInputHandlers.PRIORITY_HANDLES);
    })
      .withLaunchContributor(StubLaunchContributor("lc-b", "--beta"));

    check(bundleA.createWorkbenches().byId("wb-a") != null && bundleA.createWorkbenches().byId("wb-b") == null,
      "bundleA workbenches leaked bundleB");
    check(bundleB.createWorkbenches().byId("wb-b") != null && bundleB.createWorkbenches().byId("wb-a") == null,
      "bundleB workbenches leaked bundleA");

    final rcA1 = bundleA.createRenderContributors();
    final rcA2 = bundleA.createRenderContributors();
    check(renderBuildsA == 2 && renderBuildsB == 0
      && rcA1.find("rc-a") != rcA2.find("rc-a") && rcA1.find("rc-b") == null,
      "Render contributor factories must produce fresh isolated instances per scene");

    final ihB1 = bundleB.createViewportInputHandlers();
    final ihB2 = bundleB.createViewportInputHandlers();
    check(handlerBuildsB == 2 && handlerBuildsA == 0
      && ihB1.find("ih-b") != ihB2.find("ih-b") && ihB1.find("ih-a") == null,
      "Viewport input handler factories must produce fresh isolated instances per viewport");

    check(bundleA.createLaunchContributors().ownsArgument("--alpha")
      && !bundleA.createLaunchContributors().ownsArgument("--beta"),
      "bundleA launch contributors leaked bundleB");
    check(bundleB.createLaunchContributors().ownsArgument("--beta")
      && !bundleB.createLaunchContributors().ownsArgument("--alpha"),
      "bundleB launch contributors leaked bundleA");

    final sessionA = ProjectDocumentSession(false, bundleA);
    defer sessionA.dispose();
    final sessionB = ProjectDocumentSession(false, bundleB);
    defer sessionB.dispose();

    final parsedA = std.document.Document.parse('RootA "One" {}').unwrap();
    final parsedB = std.document.Document.parse('RootB "Two" {}').unwrap();
    bundleA.openHxon(HxonOpenContext(sessionA, null, 'RootA "One" {}', parsedA, "RootA", null, null, null));
    check(openerA.opened.join(",") == "RootA" && openerB.opened.length == 0,
      "bundleA.openHxon must dispatch only to bundleA openers");
    check(refused(() -> bundleA.openHxon(HxonOpenContext(sessionA, null, 'RootB "Two" {}', parsedB, "RootB", null,
      null, null))), "bundleA.openHxon must reject RootB");
    bundleB.openHxon(HxonOpenContext(sessionB, null, 'RootB "Two" {}', parsedB, "RootB", null, null, null));
    check(openerB.opened.join(",") == "RootB", "bundleB.openHxon must dispatch to bundleB openers");
  }

  static function testHostIntegrationWithoutGlobalLeakage():Void {
    final contributorA = RecordingRenderContributor("host.rc-a");
    final openerA = StubHxonOpener("host.opener-a", "HostKindA");
    final bundleA = EditorPluginBundle.empty()
      .withWorkbench(() -> StubWorkbench("host.wb-a"))
      .withRenderContributor(() -> contributorA)
      .withHxonOpener(openerA)
      .withViewportInputHandler(() -> StubInputHandler("host.ih-a", ViewportInputHandlers.PRIORITY_SKETCH))
      .withLaunchContributor(StubLaunchContributor("host.lc-a", "--host-a"));

    final sceneA = EditorScene([
      SceneObjectData {
        id = "obj-a",
        label = "A",
        type = "rectangle",
        x = 0.0,
        y = 0.0,
        z = 0.0,
        width = 0.5,
        height = 0.5,
        depth = 0.5,
        red = 0.5,
        green = 0.5,
        blue = 0.5,
        visible = true,
        collisionEnabled = true,
        dynamicBody = false,
        mass = 1.0
      }
    ], plugins: bundleA);
    defer sceneA.dispose();
    check(sceneA.renderContributors.all().length == 1
      && sceneA.renderContributors.find("host.rc-a") == contributorA
      && sceneA.renderContributors.find(CadRenderContributor.ID) == null,
      "EditorScene with custom bundle must use only that bundle's render contributors");
    check(contributorA.preparedIds.join(",") == "obj-a" && contributorA.initialCount == 1,
      "Custom bundle render contributor did not receive scene load hooks");

    final app = ReferenceEditorApp(null, null, null, {plugins: bundleA});
    defer app.dispose();
    check(app.plugins == bundleA, "ReferenceEditorApp did not retain injected EditorPluginBundle");
    check(app.session.workbenches().all().length == 1 && app.session.workbenches().byId("host.wb-a") != null,
      "ReferenceEditorApp session must use only injected bundle's workbenches");
    check(app.scene.renderContributors.all().length == 1
      && app.scene.renderContributors.find("host.rc-a") != null,
      "ReferenceEditorApp scene must use only injected bundle's render contributors");
    app.session.openDesign(null, 'HostKindA "Test" {}');
    check(openerA.opened.join(",") == "HostKindA",
      "ReferenceEditorApp session.openDesign did not dispatch via injected bundle");
    check(refused(() -> app.session.openDesign(null, 'Building "ShouldFail" {}')),
      "Custom bundle session must not dispatch to default Building opener");

    // Default scene and default bundle remain untouched.
    final defaultScene = EditorScene();
    defer defaultScene.dispose();
    check(defaultScene.renderContributors.find("host.rc-a") == null
      && defaultScene.renderContributors.find(CadRenderContributor.ID) != null,
      "Custom bundle must not leak into default EditorScene");
  }

  static function testDefaultBundleCompleteness():Void {
    final bundle = BuiltinWorkbenches.defaultBundle();
    final workbenches = bundle.createWorkbenches();
    check(workbenches.all().length == 6, 'Expected 6 default workbenches, got ${workbenches.all().length}');
    final contributors = bundle.createRenderContributors();
    check(contributors.find(CadRenderContributor.ID) != null
      && contributors.find(HumanWorkerRenderContributor.ID) != null
      && contributors.find(StockSimulationRenderContributor.ID) != null
      && contributors.find(ExtrusionRenderContributor.ID) != null,
      "Default bundle missing built-in render contributors");
    final launch = bundle.createLaunchContributors();
    check(launch.find(SketchLaunchContributor.ID) != null
      && launch.find(RobotLaunchContributor.ID) != null
      && launch.find(HumanLaunchContributor.ID) != null,
      "Default bundle missing built-in launch contributors");
    final handlerIds = [for (handler in bundle.createViewportInputHandlers().all()) handler.id()];
    check(handlerIds.join(",") == "machinekit.recipe.mate-pick,cadkit.tape-measure,cadkit.material-dropper,"
      + "cadkit.modeless-face-sketch,cadkit.sketch,simkit.blueprint.handles",
      'Unexpected default input handler order: ${handlerIds.join(",")}');
    final openerIds = [for (opener in bundle.hxonOpeners()) opener.id()];
    check(openerIds.contains("building") && openerIds.contains("site")
      && openerIds.contains("document-kind:machining-job"),
      'Default bundle missing built-in HXON openers: ${openerIds.join(",")}');
  }
}

private class StubOwner implements WorkbenchDocumentOwner {
  public function new() {}
}

private class StubWorkbench implements Workbench {
  var enabled:Bool = true;

  public function new(final wbId:String) {}

  public function descriptor():WorkbenchDescriptor
    return WorkbenchDescriptor(wbId, wbId, All, "Test workbench", true, []);

  public function active():Bool return enabled;

  public function setActive(next:Bool):Void enabled = next;
}

private class RecordingRenderContributor implements SceneRenderContributor {
  public var initialCount:Int = 0;
  public final preparedIds:Array<String> = [];

  public function new(final contributorId:String) {}

  public function id():String return contributorId;

  public function onInitialDataLoaded(_host:SceneRenderHost, data:Array<SceneObjectData>):Void {
    initialCount += data.length;
  }

  public function prepareGeometry(_host:SceneRenderHost, spec:SceneGeometrySpec):Null<GeometryData> {
    preparedIds.push(spec.id);
    return null;
  }
}

private class StubHxonOpener implements HxonDocumentOpener {
  public final opened:Array<String> = [];

  public function new(final openerId:String, final root:String) {}

  public function id():String return openerId;

  public function matches(context:HxonOpenContext):Bool return context.rootKind == root;

  public function open(context:HxonOpenContext):Void opened.push(context.rootKind);
}

private class StubInputHandler implements ViewportInputHandler {
  public function new(final handlerId:String, final prio:Int) {}

  public function id():String return handlerId;

  public function priority():Int return prio;
}

private class StubLaunchContributor implements LaunchContributor {
  public function new(final contributorId:String, final flag:String) {}

  public function id():String return contributorId;

  public function ownsArgument(arg:String):Bool return arg == flag;
}
