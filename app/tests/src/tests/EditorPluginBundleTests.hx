package tests;

import app.EditorApp;
import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.project.FileDocumentOpener;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.project.HxonDocumentOpener;
import app.core.project.HxonDocumentOpener.HxonOpenContext;
import app.core.ui.EditorMode;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.EditorWorkspaceLayout.SimulateLayoutOptions;
import app.core.ui.LaunchContributor;
import app.core.ui.SceneRenderContributor;
import app.core.ui.SceneRenderContributor.SceneGeometrySpec;
import app.core.ui.SceneRenderContributor.SceneRenderHost;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import app.session.EditorSessionManager;
import app.desktop.BuiltinWorkbenches;
import materia.bim.ui.IfcDocumentDomain.IfcFileOpener;
import materia.cad.ui.CadEditorExtension;
import materia.cad.ui.CadRenderContributor;
import materia.cad.ui.SketchLaunchContributor;
import haxeon.ui.docking.DockNode;
import haxeon.ui.docking.DockNode.DockSplitAxis;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import hobber.ui.HobberEditorExtension;
import materia.human.ui.HumanLaunchContributor;
import materia.human.ui.HumanWorkerRenderContributor;
import materia.machine.extrusion.ui.ExtrusionRenderContributor;
import materia.machine.printing.ui.PrinterCommands;
import materia.machine.stock.ui.StockSimulationRenderContributor;
import materia.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import materia.machine.sim.ui.RobotLaunchContributor;
import materia.sim.ui.SimulationEditorExtension;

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
    testDefaultBundleCompleteness();
    testDefaultBundleExtensions();
    testDefaultBundleLayouts();
    testMinimalBundleLayouts();
    testHostIntegrationWithoutGlobalLeakage();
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
      .withFileOpener(StubFileOpener("file-custom", ".custom"))
      .withDefaultFileOpener(StubFileOpener("file-default", ".default"))
      .withViewportInputHandler(() -> StubInputHandler("ih-one", ViewportInputHandlers.PRIORITY_SKETCH))
      .withLaunchContributor(StubLaunchContributor("lc-one", "--one"))
      .withObjectValidator({kinds: ["test-custom-object"]})
      .withSettingsContributor(registry -> registry.define("test/plugin/flag", PropertyType.Bool,
      PropertyValue.Bool(true)));

    check(base.createWorkbenches().all().length == 0, "base bundle must have no workbenches");
    check(base.createObjectKinds().all().length == 1, "base bundle must contain only the built-in rectangle kind");
    check(base.createWorkbenchesFor(StubOwner()).length == 0, "base bundle must have no owner workbenches");
    base.notifyWorkbenchRegistered(StubWorkbench("ignored"));
    check(listenerHits.length == 0, "base bundle must have no registration listener");
    check(base.createRenderContributors().all().length == 0, "base bundle must have no render contributors");
    check(base.hxonOpeners().length == 0, "base bundle must have no HXON openers");
    check(base.fileOpeners().length == 0 && !base.matchesFile("/tmp/a.custom"),
      "base bundle must have no file openers");
    check(base.createViewportInputHandlers().all().length == 0, "base bundle must have no input handlers");
    check(base.createLaunchContributors().all().length == 0, "base bundle must have no launch contributors");
    check(base.objectValidators().length == 0, "base bundle must have no object validators");
    check(base.createSettingsRegistry().get("test/plugin/flag") == null,
      "base bundle must have no plugin-contributed settings");
    check(base.createSettingsRegistry().get(PrinterCommands.PRINTER_ENDPOINT) == null,
      "empty bundle must not register printer settings");
    check(base.createSettingsRegistry().get(CadEditorExtension.COSMETIC_THREADS) == null,
      "empty bundle must not register CAD cosmetic threads setting");
    check(base.createSettingsRegistry().get(SimulationEditorExtension.SIMULATION_OVERLAYS) == null
      && base.createSettingsRegistry().get(SimulationEditorExtension.COLLISIONS_VISIBLE) == null
      && base.createSettingsRegistry().get(SimulationEditorExtension.COLLISION_NEAR) == null,
      "empty bundle must not register simulation settings");
    check(refused(() -> base.withObjectValidator({kinds: []})),
      "object validator with empty kinds must be rejected");
    final customDomain = WorkbenchDomain.custom("test.custom");
    final customDescriptor = WorkbenchDescriptor("test.domain", "Custom", customDomain,
      "Custom domain workbench", true, []);
    check(customDescriptor.matches(customDomain)
      && customDescriptor.matches(WorkbenchDomain.All)
      && !customDescriptor.matches(WorkbenchDomain.Cad),
      "WorkbenchDomain.custom must match itself and All only");
    check(refused(() -> WorkbenchDomain.custom("  ")), "blank custom domain id must be rejected");

    check(derived.createWorkbenches().byId("wb-one") != null, "derived bundle missing workbench");
    check(derived.createWorkbenchesFor(StubOwner()).length == 1, "derived bundle missing owner workbench");
    derived.notifyWorkbenchRegistered(StubWorkbench("wb-one"));
    check(listenerHits.join(",") == "wb-one", "derived bundle listener was not invoked");
    check(derived.createRenderContributors().find("rc-one") != null, "derived bundle missing render contributor");
    check(derived.createViewportInputHandlers().find("ih-one") != null, "derived bundle missing input handler");
    check(derived.createLaunchContributors().ownsArgument("--one"), "derived bundle missing launch contributor");
    check(derived.objectValidators().length == 1, "derived bundle missing object validator");
    final customObject = SceneObjectData {
      id = "custom-1",
      label = "Custom",
      type = "test-custom-object",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 1.0,
      height = 1.0,
      depth = 1.0,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = true
    };
    final composed = SceneCodec.composeValidators(derived.objectValidators());
    final encoded = SceneCodec.encode({recordsForSave: () -> [customObject]}, null, null, composed);
    check(refused(() -> SceneCodec.decode(encoded)),
      "default validators must reject custom plugin object kind");
    check(SceneCodec.decode(encoded, composed).length == 1,
      "composed validators must accept custom plugin object kind");
    check(derived.createSettingsRegistry().get("test/plugin/flag") != null,
      "derived bundle missing contributed setting");

    final openerIds = [for (opener in derived.hxonOpeners()) opener.id()];
    check(openerIds.join(",") == "custom-one,ext-one,default-one",
      'Expected HXON opener order custom,ext,default, got ${openerIds.join(",")}');

    final fileOpenerIds = [for (opener in derived.fileOpeners()) opener.id()];
    check(fileOpenerIds.join(",") == "file-custom,file-default",
      'Expected file opener order custom,default, got ${fileOpenerIds.join(",")}');
    check(derived.matchesFile("/tmp/a.custom") && derived.matchesFile("/tmp/b.default"),
      "derived bundle must match registered file openers");

    // Duplicate default opener id is idempotent; empty opener id is rejected.
    final deduped = derived.withDefaultHxonOpener(StubHxonOpener("default-one", "Duplicate"));
    check(deduped.hxonOpeners().length == 3, "withDefaultHxonOpener must be idempotent by id");
    check(refused(() -> base.withHxonOpener(StubHxonOpener("", "Empty"))),
      "withHxonOpener must reject empty id");
    check(refused(() -> base.withDefaultHxonOpener(StubHxonOpener("", "Empty"))),
      "withDefaultHxonOpener must reject empty id");

    final dedupedFile = derived.withDefaultFileOpener(StubFileOpener("file-default", ".dup"));
    check(dedupedFile.fileOpeners().length == 2, "withDefaultFileOpener must be idempotent by id");
    check(refused(() -> base.withFileOpener(StubFileOpener("", ".empty"))),
      "withFileOpener must reject empty id");
    check(refused(() -> base.withDefaultFileOpener(StubFileOpener("", ".empty"))),
      "withDefaultFileOpener must reject empty id");
  }

  static function testBundleIsolationAndFactories():Void {
    var renderBuildsA = 0;
    var renderBuildsB = 0;
    var handlerBuildsA = 0;
    var handlerBuildsB = 0;

    final openerA = StubHxonOpener("opener-a", "RootA");
    final openerB = StubHxonOpener("opener-b", "RootB");
    final fileOpenerA = StubFileOpener("file-a", ".fa");
    final fileOpenerB = StubFileOpener("file-b", ".fb");

    final bundleA = EditorPluginBundle.empty()
      .withWorkbench(() -> StubWorkbench("wb-a", [StubObjectKind("kind-a")]))
      .withRenderContributor(() -> {
        renderBuildsA++;
        return RecordingRenderContributor("rc-a");
      })
        .withHxonOpener(openerA)
        .withFileOpener(fileOpenerA)
        .withViewportInputHandler(() -> {
      handlerBuildsA++;
      return StubInputHandler("ih-a", ViewportInputHandlers.PRIORITY_MODAL);
    })
      .withLaunchContributor(StubLaunchContributor("lc-a", "--alpha"));

    final bundleB = EditorPluginBundle.empty()
      .withWorkbench(() -> StubWorkbench("wb-b", [StubObjectKind("kind-b")]))
      .withRenderContributor(() -> {
        renderBuildsB++;
        return RecordingRenderContributor("rc-b");
      })
        .withHxonOpener(openerB)
        .withFileOpener(fileOpenerB)
        .withViewportInputHandler(() -> {
      handlerBuildsB++;
      return StubInputHandler("ih-b", ViewportInputHandlers.PRIORITY_HANDLES);
    })
      .withLaunchContributor(StubLaunchContributor("lc-b", "--beta"));

    check(bundleA.createWorkbenches().byId("wb-a") != null && bundleA.createWorkbenches().byId("wb-b") == null,
      "bundleA workbenches leaked bundleB");
    check(bundleB.createWorkbenches().byId("wb-b") != null && bundleB.createWorkbenches().byId("wb-a") == null,
      "bundleB workbenches leaked bundleA");
    final kindsA = bundleA.createObjectKinds();
    final kindsB = bundleB.createObjectKinds();
    check(kindsA.find("kind-a") != null && kindsA.find("kind-b") == null && kindsA.find("rectangle") != null,
      "bundleA object kinds leaked bundleB or missed rectangle");
    check(kindsB.find("kind-b") != null && kindsB.find("kind-a") == null && kindsB.find("rectangle") != null,
      "bundleB object kinds leaked bundleA or missed rectangle");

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

    bundleA.openFile(FileOpenContext(sessionA, "/tmp/demo.fa", std.bytes.Bytes.ofString("alpha")));
    check(fileOpenerA.opened.join(",") == "alpha" && fileOpenerB.opened.length == 0,
      "bundleA.openFile must dispatch only to bundleA file openers");
    check(refused(() -> bundleA.openFile(FileOpenContext(sessionA, "/tmp/demo.fb", std.bytes.Bytes.ofString("beta")))),
      "bundleA.openFile must reject .fb");
    bundleB.openFile(FileOpenContext(sessionB, "/tmp/demo.fb", std.bytes.Bytes.ofString("beta")));
    check(fileOpenerB.opened.join(",") == "beta", "bundleB.openFile must dispatch to bundleB file openers");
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

    final app = EditorApp(null, null, null, {plugins: bundleA});
    defer app.dispose();
    check(app.plugins == bundleA, "EditorApp did not retain injected EditorPluginBundle");
    check(app.session.workbenches().all().length == 1 && app.session.workbenches().byId("host.wb-a") != null,
      "EditorApp session must use only injected bundle's workbenches");
    check(app.scene.renderContributors.all().length == 1
      && app.scene.renderContributors.find("host.rc-a") != null,
      "EditorApp scene must use only injected bundle's render contributors");
    app.session.openDesign(null, 'HostKindA "Test" {}');
    check(openerA.opened.join(",") == "HostKindA",
      "EditorApp session.openDesign did not dispatch via injected bundle");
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
    check(handlerIds.join(",")
      == "app.viewport-xray,app.modal-point-pick,materia.cad.section-plane,materia.cad.tape-measure,materia.cad.protractor,"
      + "materia.cad.material-dropper,materia.cad.modeless-face-sketch,materia.cad.sketch,materia.sim.blueprint.handles",
      'Unexpected default input handler order: ${handlerIds.join(",")}');
    final openerIds = [for (opener in bundle.hxonOpeners()) opener.id()];
    check(openerIds.contains("building") && openerIds.contains("site")
      && openerIds.contains("document-kind:machining-job"),
      'Default bundle missing built-in HXON openers: ${openerIds.join(",")}');
    check(bundle.fileOpeners().exists(opener -> opener.id() == IfcFileOpener.ID)
      && bundle.matchesFile("/tmp/model.IFC"), "Default bundle missing IFC file opener");
    final objectKinds = bundle.createObjectKinds(workbenches);
    check(objectKinds.find("rectangle") != null && objectKinds.find("cad-part") != null
      && objectKinds.find("human-worker") != null, "Default bundle missing built-in object kinds");
    final validatedKinds:Array<String> = [];
    for (validator in bundle.objectValidators()) {
      for (kind in validator.kinds) validatedKinds.push(kind);
    }
    check(validatedKinds.join(",")
      == "cad-plate,cad-bracket,cad-step,cad-part,cad-preview,cad-extrusion-library,stock-simulation,human-worker",
      'Unexpected default object validator kinds: ${validatedKinds.join(",")}');
    final settings = bundle.createSettingsRegistry();
    check(settings.get(PrinterCommands.PRINTER_ENDPOINT) != null
      && settings.get(PrinterCommands.PRINTER_CONFIG) != null,
      "Default bundle missing contributed printer settings");
    check(settings.get(CadEditorExtension.COSMETIC_THREADS) != null,
      "Default bundle missing contributed CAD cosmetic threads setting");
    check(settings.get(SimulationEditorExtension.SIMULATION_OVERLAYS) != null
      && settings.get(SimulationEditorExtension.COLLISION_DETAILS) != null
      && settings.get(SimulationEditorExtension.SENSOR_MOUNTS) != null
      && settings.get(SimulationEditorExtension.SENSOR_READINGS) != null
      && settings.get(SimulationEditorExtension.LINK_FRAMES) != null
      && settings.get(SimulationEditorExtension.ANNOTATIONS_THROUGH_GEOMETRY) != null
      && settings.get(SimulationEditorExtension.COLLISIONS_VISIBLE) != null
      && settings.get(SimulationEditorExtension.COLLISION_NEAR) != null,
      "Default bundle missing contributed simulation settings");
  }

  static function around(left:DockNode, right:DockNode):DockNode
    return DockNode.Split(DockSplitAxis.Horizontal, 0.20, left,
      DockNode.Split(DockSplitAxis.Horizontal, 0.725, DockNode.Panel("perspective"), right));

  static function beside(bottom:DockNode, strip:DockNode):DockNode
    return DockNode.Split(DockSplitAxis.Horizontal, 0.74,
      DockNode.Split(DockSplitAxis.Vertical, 0.68, DockNode.Panel("perspective"), bottom), strip);

  /** The standard editor, put together from where each kit says its panels go. */
  static function testDefaultBundleLayouts():Void {
    final placements = BuiltinWorkbenches.standard().collectPanelPlacements();
    final standard = around(DockNode.Tabs(["hierarchy", "bim", "sensors"], "hierarchy"),
      DockNode.Tabs(["inspector", "machine-control"], "inspector"));
    final built = EditorWorkspaceLayout.buildDefaultLayout(placements);
    check(built.same(standard), 'Default layout of the built-in extensions: $built');
    final workspace = EditorSessionManager.createWorkspaceModel();
    check(workspace.root.same(standard), 'Layout of a new workspace: ${workspace.root}');

    final bottom = DockNode.Tabs(["console", "telemetry"], "console");
    final strip = ["sensors", "cnc", "machine-control", "inspector", "hierarchy"];
    for (front in [null, "machine-control"]) {
      final idle = EditorWorkspaceLayout.buildSimulateLayout(placements, SimulateLayoutOptions(["mission"], front));
      check(idle.same(beside(bottom, DockNode.Tabs(strip, front ?? "sensors"))),
        'Simulate layout without missions: $idle');
      final mission = EditorWorkspaceLayout.buildSimulateLayout(placements, SimulateLayoutOptions([], front));
      check(mission.same(beside(bottom, DockNode.Tabs(["mission"].concat(strip), front ?? "mission"))),
        'Simulate layout with missions: $mission');
    }

    final menu = [for (entry in EditorWorkspaceLayout.generalPanels(placements)) entry.name + ":" + entry.panel];
    check(menu.join(",") == "hierarchy:hierarchy,inspector:inspector,project-variants:project-variants,drawing:drawing,"
      + "cutting-plan:cutting-plan,sensors:sensors,machine:machine-control,cnc:cnc,console:console,telemetry:telemetry",
      'Panels menu: ${menu.join(",")}');

    // A placement may name panels of kits that are left out, but in the whole editor a name nobody has is a typo.
    for (entry in placements) {
      for (neighbour in entry.placement.showNeighbours)
        check(workspace.get(neighbour) != null, '${entry.id} opens beside an unknown panel $neighbour');
    }
  }

  /** Without the kits, the editor has only its own panels. */
  static function testMinimalBundleLayouts():Void {
    final bundle = EditorPluginBundle.empty().withWorkbench(() -> StubWorkbench("host.minimal"));
    final workspace = EditorSessionManager.createWorkspaceModel(bundle);
    check(workspace.root.same(around(DockNode.Panel("hierarchy"), DockNode.Panel("inspector"))),
      'Layout of a minimal workspace: ${workspace.root}');
    final placements = EditorWorkspaceLayout.placementsOf(workspace);
    check(placements.length == 0, "A workbench without panels has placements");
    check([for (entry in EditorWorkspaceLayout.generalPanels(placements)) entry.name].join(",")
      == "hierarchy,inspector,console", "The Panels menu of a minimal editor lists panels it does not have");

    final app = EditorApp(null, null, null, {plugins: bundle});
    defer app.dispose();
    check(app.commands.get("workspace.show.console") != null && app.commands.get("workspace.show.telemetry") == null,
      "A minimal editor has commands for panels it does not have");
    app.switchMode(EditorMode.Simulate);
    check(app.workspace.defaultRoot.same(beside(DockNode.Panel("console"),
      DockNode.Tabs(["inspector", "hierarchy"], "inspector"))),
      'Simulate layout of a minimal editor: ${app.workspace.defaultRoot}');
  }

  /** Each kit is one extension, composed after those it builds on. */
  static function testDefaultBundleExtensions():Void {
    final manifests = BuiltinWorkbenches.defaultBundle().extensions();
    check([for (manifest in manifests) manifest.id].join(",")
      == "materia.cad.ui,materia.sim.blueprint.ui,materia.sim.blueprint.presentation.ui,materia.machine.stock.ui,materia.machine.ui,"
      + "materia.machine.extrusion.ui,materia.sim.ui,materia.machine.sim.ui,materia.machine.pressbrake.ui,"
      + "materia.machine.screwdriving.ui,materia.machine.welding.ui,materia.machine.printing.ui,materia.machine.foam.ui,"
      + "materia.bim.ui,materia.aec,materia.framing.ui,materia.cabinetry.ui,hobber.ui,materia.human.ui,app.inspection-camera,"
      + "materia.cabinetry-cnc",
      'Unexpected default extensions: ${[for (manifest in manifests) manifest.id]}');
    final composed:Array<String> = [];
    for (manifest in manifests) {
      for (dependency in manifest.dependsOn)
        check(composed.contains(dependency), '${manifest.id} is composed before $dependency');
      composed.push(manifest.id);
    }

    // Kits compose without the ones that add to them, but not without the ones they add to.
    final cad = EditorPluginBundle.empty().withExtension(CadEditorExtension());
    check([for (bench in cad.createWorkbenches().all()) bench.descriptor().id].join(",") == "cad,sketch",
      "The CAD extension does not work by itself");
    check(refused(() -> EditorPluginBundle.empty().withExtension(HobberEditorExtension())),
      "The hobber was composed without the machines it adds to");
  }
}

private class StubOwner implements WorkbenchDocumentOwner {
  public function new() {}
}

private class StubWorkbench implements Workbench implements ObjectKindContributor {
  var enabled:Bool = true;
  final contributedKinds:Array<ObjectKindProvider>;

  public function new(final wbId:String, ?kinds:Array<ObjectKindProvider>) {
    contributedKinds = kinds ?? [];
  }

  public function descriptor():WorkbenchDescriptor
    return WorkbenchDescriptor(wbId, wbId, All, "Test workbench", true, []);

  public function active():Bool return enabled;

  public function setActive(next:Bool):Void enabled = next;

  public function objectKindProviders():Array<ObjectKindProvider> return contributedKinds.copy();
}

private class StubObjectKind implements ObjectKindProvider {
  public function new(final kindId:String) {}

  public function id():String return kindId;
  public function addSection():String return "";
  public function addLabel():String return kindId;
  public function addCommand():String return "";
  public function isCad():Bool return false;
  public function supportsFaceHover():Bool return false;
  public function supportsEdgeHover():Bool return false;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return false;

  public function createDefaultRecord(id:String):SceneObjectData return SceneObjectData {
    id,
    label = kindId,
    type = kindId,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = 1.0,
    height = 1.0,
    depth = 1.0,
    collisionEnabled = false,
    dynamicBody = false,
    mass = 1.0,
    red = 0.5,
    green = 0.5,
    blue = 0.5,
    visible = true
  };

  public function properties(scene:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor>
    return scene.commonProperties(id, prefix, []);

  public function commands(_scene:SceneSurface, _id:String):Array<String> return [];
}

private class StubFileOpener implements FileDocumentOpener {
  public final opened:Array<String> = [];

  public function new(final openerId:String, final ext:String) {}

  public function id():String return openerId;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(ext);

  public function open(context:FileOpenContext):Void opened.push(context.text());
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
