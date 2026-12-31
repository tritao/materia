package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.cnc.CncCompiler;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.machine.process.foam.WireCutEnvironment;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.testing.FoamCutterFixture;
import materia.machine.testing.FoamCutterJobsFixture;
import materia.machine.ui.ProcessJobCapabilities.WireCutJobCapability;
import materia.project.scene.ProjectVariants;
import materia.sim.runtime.ProjectProcessSource;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.spatial.Vec3;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.WireCutConfiguration;
import materia.toolpath.motion.WireProcessChecks;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;

/**
 * Generated CAD -> CAM -> Mach3 -> portable app job. These checks establish
 * source/target frames and process preflight, not manufactured-part accuracy.
 */
class WireCamJobTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static inline final VARIANT_MANIFEST:String = 'project "Hot-wire foam cutter" {\n'
    + '  version = 1\n'
    + '  manifest = "haxeon.toml"\n'
    + '  defaultEntrypoint = "cutter"\n'
    + '  defaultVariant = "cutter"\n'
    + '  entrypoint "cutter" { module = "FoamCutterPreview" function = "cutter" cache = true }\n'
    + '  entrypoint "star" { module = "FoamCutterPreview" function = "star" cache = true }\n'
    + '  entrypoint "wing" { module = "FoamCutterPreview" function = "wing" cache = true }\n'
    + '  variant "cutter" { label = "Machine" entrypoint = "cutter" summary = "Inspect the four-axis hot-wire cutter." }\n'
    + '  variant "star" { label = "Star prism" entrypoint = "star" summary = "Cut a 300 mm span star prism from EPS stock." }\n'
    + '  variant "wing" { label = "Wing panel" entrypoint = "wing" summary = "Cut a 600 mm span NACA 2412 wing panel from EPS stock." }\n'
    + '}\n';

  public static function run(_root:String):Void {
    checks = 0;
    final manifest = ProjectVariants.parse(VARIANT_MANIFEST);
    check([for (variant in manifest.variants) variant.id].join(",") == "cutter,star,wing",
      "machine, star and wing are selectable project variants");
    check(ProjectVariants.entrypoint(manifest, null) == "cutter",
      "opening the project defaults to machine inspection");
    for (fixture in [
      {name: "star", make: FoamCutterJobsFixture.star, span: 0.3},
      {name: "wing", make: FoamCutterJobsFixture.wing, span: 0.6}
    ]) {
      check(ProjectVariants.entrypoint(manifest, fixture.name) == fixture.name,
        "selected CAM variant resolves its authored entrypoint");
      final generated = MachineArtifacts.artifactLoader(SceneArtifactValidators.validation()).load(fixture.make());
      final document = ProjectDocumentSession(false);
      defer document.dispose();
      document.openGeneratedProject(generated, null);
      final loaded = WireCutJobCapability.of(EditorMachineDocument.of(document));
      if (loaded == null) throw "Generated CAM example lost its wire job";
      final job = loaded.specification;
      final source = loaded.stockSources[0];
      final target = loaded.target;
      check(loaded.stockSources.length == 1 && job.program.stocks.join(",") == "foam",
        fixture.name + " names one physical stock");
      check(target != null && target.positions.length > 0, fixture.name + " carries its CAD target");
      check(document.scene.object("project:wire-target") == null,
        "target reference cannot become a physical obstacle");
      check(job.material.assumed && job.heatTransfer.assumed,
        "uncalibrated process assumptions survive artifact loading");
      final environment = WireCutEnvironment(job,
        ProjectProcessSource(Present.of(document.extensions.get(SimulationHostServices.PROJECT))));
      final bounds = environment.stock;
      check(Math.abs(bounds.minX - 0.1) < 1e-7 && Math.abs(bounds.minY + bounds.maxY) < 1e-7,
        "loaded CAM stock stays ahead of the startup/home wire and centred between towers");
      check(Math.abs(bounds.bottom - FoamCutterFixture.TABLE_TOP / 1000) < 1e-7,
        "stock bottom rests on the physical table");
      check(Math.abs(bounds.maxY - bounds.minY - fixture.span) < 1e-7,
        "source span matches the authored material stations");
      if (target == null) throw "Generated CAM example lost target geometry";
      for (i in 0...target.positions.length) {
        final axis = i % 3;
        check(target.positions[i] >= source.minimum[axis] - 1e-7
          && target.positions[i] <= source.maximum[axis] + 1e-7,
          "reference CAD stays in its source occurrence frame and inside the stock");
      }
      final configuration = WireCutConfiguration(job);
      final controller = configuration.newController();
      final initial = FoamCutterJobsFixture.home(FoamCutterFixture());
      check(initial[1] > 1 && initial[3] > 1 && initial[0] < 0.01 && initial[2] < 0.01,
        "CAM starts from wired upper vertical homes and lower horizontal homes");
      final imported = CncCompiler.compileHotWire(job.program.source, controller, initial);
      check(imported.diagnostics.length == 0, fixture.name + " generated Mach3 code imports without diagnostics");
      final post = controller.hotwire;
      if (post == null) throw "CAM example lost installed guide mapping";
      final authored = ToolpathProgram(imported.program.ops, imported.program.tools,
        [Setup("1", Vec3(0, 0, 0), bounds, post.frame, post.wires)]);
      final machine = configuration.newMachine(0.1);
      final lowered = ToolpathMotion.lower(authored, machine, WireProcessChecks.inspect(authored, machine));
      check(lowered.program != null && lowered.sourceMap.entries.length > 10,
        "generated CAM survives the app's real stock/fixture/process preflight");
      println('Wire CAM artifact ${fixture.name}: ${job.program.source.byteLength()} G-code characters, ${lowered.sourceMap.entries.length} mapped spans');
    }
    println('Wire CAM artifacts: $checks assertions passed');
  }
}
