package app;

import FoamCutter;
import FoamCutterJobs;
import cnckit.CncCompiler;
import spatialkit.Vec3;
import std.fs.Files;
import std.toml.Toml;
import toolpathkit.motion.ToolpathMotion;
import toolpathkit.motion.WireProcessChecks;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Setup;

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

  public static function run(root:String):Void {
    checks = 0;
    var manifestPath = root + "/manufacturing/machinekit/examples/foam-cutter/materia.project.hxd";
    var manifest = Toml.parse(Files.readText(manifestPath).unwrap()).unwrap();
    check([for (variant in ProjectVariants.decode(manifest)) variant.id].join(",") == "cutter,star,wing",
      "machine, star and wing are selectable project variants");
    check(ProjectVariants.entrypoint(manifest, null) == "cutter",
      "opening the project defaults to machine inspection");
    for (fixture in [
      {name: "star", make: FoamCutterJobs.star, span: 0.3},
      {name: "wing", make: FoamCutterJobs.wing, span: 0.6}
    ]) {
      check(ProjectVariants.entrypoint(manifest, fixture.name) == fixture.name,
        "selected CAM variant resolves its authored entrypoint");
      var generated = new ProjectArtifactLoader().load(fixture.make());
      var document = new ProjectDocumentSession(null, false);
      try {
        document.openGeneratedProject(generated, null);
        var loaded = document.wireJob;
        if (loaded == null) throw "Generated CAM example lost its wire job";
        var job = loaded.specification, source = loaded.stockSources[0], target = loaded.target;
        check(loaded.stockSources.length == 1 && job.program.stocks.join(",") == "foam",
          fixture.name + " names one physical stock");
        check(target != null && target.positions.length > 0, fixture.name + " carries its CAD target");
        check(document.scene.object("project:wire-target") == null,
          "target reference cannot become a physical obstacle");
        check(job.material.assumed && job.heatTransfer.assumed,
          "uncalibrated process assumptions survive artifact loading");
        var environment = new WireCutEnvironment(job, document), bounds = environment.stock;
        check(Math.abs(bounds.minX - 0.1) < 1e-7 && Math.abs(bounds.minY + bounds.maxY) < 1e-7,
          "loaded CAM stock stays ahead of the startup/home wire and centred between towers");
        check(Math.abs(bounds.bottom - FoamCutter.TABLE_TOP / 1000) < 1e-7,
          "stock bottom rests on the physical table");
        check(Math.abs(bounds.maxY - bounds.minY - fixture.span) < 1e-7,
          "source span matches the authored material stations");
        if (target == null) throw "Generated CAM example lost target geometry";
        for (i in 0...target.positions.length) {
          var axis = i % 3;
          check(target.positions[i] >= source.minimum[axis] - 1e-7
            && target.positions[i] <= source.maximum[axis] + 1e-7,
            "reference CAD stays in its source occurrence frame and inside the stock");
        }
        var configuration = new WireCutConfiguration(job), controller = configuration.newController();
        var initial = FoamCutterJobs.home(new FoamCutter());
        check(initial[1] > 1 && initial[3] > 1 && initial[0] < 0.01 && initial[2] < 0.01,
          "CAM starts from wired upper vertical homes and lower horizontal homes");
        var imported = CncCompiler.compileHotWire(job.program.source, controller, initial);
        check(imported.diagnostics.length == 0, fixture.name + " generated Mach3 code imports without diagnostics");
        var post = controller.hotwire;
        if (post == null) throw "CAM example lost installed guide mapping";
        var authored = new ToolpathProgram(imported.program.ops, imported.program.tools,
          [new Setup("1", new Vec3(0, 0, 0), bounds, post.frame, post.wires)]);
        var machine = configuration.newMachine(0.1);
        var lowered = ToolpathMotion.lower(authored, machine, WireProcessChecks.inspect(authored, machine));
        check(lowered.program != null && lowered.sourceMap.entries.length > 10,
          "generated CAM survives the app's real stock/fixture/process preflight");
        println('Wire CAM artifact ${fixture.name}: ${job.program.source.length} G-code characters, ${lowered.sourceMap.entries.length} mapped spans');
        document.dispose();
      } catch (error:Dynamic) {
        document.dispose();
        throw error;
      }
    }
    println('Wire CAM artifacts: $checks assertions passed');
  }
}
