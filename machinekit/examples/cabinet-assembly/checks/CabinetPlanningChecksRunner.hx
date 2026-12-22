import collisionkit.native.NativeCollisionWorld;
import machinekit.component.CollisionHullFacet;
import spatialkit.Transform3;
import std.test.Shards;

/**
 * Sharded cabinet-assembly planning and design check runner
 * (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`).
 */
class CabinetPlanningChecksRunner {
  static function productCollisionChecks():Void {
    function probe(pieces:Array<Array<Float>>,
        x:Float,
        y:Float,
        z:Float,
        radius:Float,
        shift:Float):Void {
      var world = new NativeCollisionWorld();
      try {
        for (hull in pieces) world.add(-1, Transform3.identity(), Convex([for (value in hull) value * 0.001]));
        var body = world.addBody(0);
        world.add(body, Transform3.identity(), Sphere(radius * 0.001));
        world.setBodyPose(body, Transform3.fromTranslation(x * 0.001, y * 0.001, z * 0.001));
        if (world.colliding(0).length != 0) throw "Gauge must pass through the authored cabinet bore/cavity";
        world.setBodyPose(body, Transform3.fromTranslation((x + shift) * 0.001, y * 0.001, z * 0.001));
        if (world.colliding(0).length == 0) throw "Gauge moved into cabinet material must collide";
        world.dispose();
      } catch (error:Exception) {
        world.dispose();
        throw error;
      }
    }
    var product = new CabinetProduct();
    var module = CollisionHullFacet.of(product.member("controller").component);
    var plate = CollisionHullFacet.of(product.plate);
    var spacer = CollisionHullFacet.of(product.member("controller-support1").component);
    var shell = CollisionHullFacet.of(product.enclosure);
    if (module == null || plate == null || spacer == null || shell == null)
      throw "Cabinet parts need authored solid collisions";
    probe(module.hulls, -40, 0, 1.5, 1.5, 2.0);
    probe(plate.hulls, -130, 65, 1.5, 1.0, 2.0);
    probe(spacer.hulls, 0, 0, 5, 1.0, 2.0);
    probe(shell.hulls, 0, 0, 60, 5, 189);
    println('Cabinet product solid collision: module, backplate (${plate.hulls.length} pieces), support and enclosure cavity passed.');
  }

  public static function main():Void {
    var everything = Shards.run([
      {name: "CabinetChecks", run: CabinetChecks.run, weight: 0.5},
      {name: "CabinetProductCollisionChecks", run: productCollisionChecks, weight: 0.2},
      {name: "CabinetScrewToolChecks", run: CabinetScrewToolChecks.run, weight: 0.5},
      {name: "ControllerPlanningCore", run: ControllerPlanningTests.runCore, weight: 0.5},
      {name: "ControllerPlanningPaths", run: ControllerPlanningTests.checkPaths, weight: 1.5},
      {name: "ControllerSequence", run: ControllerPlanningTests.checkSequence, weight: 1.5},
      {name: "ToolSetPlanning", run: ToolSetPlanningTests.run, weight: 1.0},
      {name: "ToolExchange", run: ToolExchangeTests.run, weight: 1.5},
      {name: "ContinuousController", run: () -> ContinuousControllerTests.run(false), weight: 2.0},
      {name: "ContinuousControllerFault", run: () -> ContinuousControllerTests.run(true), weight: 1.5},
      {name: "BackplateLayout", run: BackplateLayoutTests.main, weight: 1.0},
      {name: "BackplateScene", run: BackplateSceneTests.main, weight: 1.0},
      {name: "BackplateEndpoints", run: BackplateEndpointTests.main, weight: 1.0},
      {name: "BackplatePerception", run: BackplatePerceptionTests.main, weight: 1.5},
      {name: "BackplateGuards", run: BackplateGuardTests.main, weight: 1.5},
      {name: "BackplateFasteningFault", run: BackplateFasteningFaultTests.main, weight: 1.5},
      {name: "BackplateAssembly", run: BackplateAssemblyTests.main, weight: 4.0},
      {name: "TerminalPresentation", run: () -> TerminalPresentationTests.run(true), weight: 2.0},
      {name: "HarnessPlanning", run: HarnessPlanningTests.main, weight: 1.0},
      {name: "HarnessExecution", run: HarnessExecutionTests.main, weight: 1.5},
      {name: "ClosureDesign", run: ClosureDesignTests.main, weight: 0.5},
      {name: "ClosureScene", run: ClosureSceneTests.main, weight: 1.0},
      {name: "LifterTool", run: LifterToolTests.main, weight: 1.5},
      {name: "PanelTransfer", run: PanelTransferTests.main, weight: 2.0},
      {name: "FasteningPhases", run: () -> FasteningPhaseTests.run(false), weight: 2.0},
      {name: "FasteningFixtureFollow", run: () -> FasteningPhaseTests.run(true), weight: 2.0},
      {name: "CabinetProcess", run: CabinetProcessTests.main, weight: 0.2},
      {name: "CabinetProcessExecution", run: CabinetProcessExecutionTests.main, weight: 1.5},
      {name: "CabinetClosurePreflight", run: () -> CabinetContinuousTests.run(true), weight: 2.0},
      {name: "CabinetFullSequence", run: () -> CabinetContinuousTests.run(false), weight: 8.0}
    ]);
    if (everything) println("Cabinet assembly planning checks passed.");
  }
}
