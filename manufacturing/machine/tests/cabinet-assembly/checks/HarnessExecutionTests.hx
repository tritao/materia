import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.simulation.ClockedTighteningProcess;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Isolated stage-seven fixture: all modules are declared seated, and shared
 * process-model results prepare the twelve preceding screw attachments. This
 * is not pickup/entry or continuous module-assembly qualification.
 */
class HarnessExecutionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(work:() -> Void):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, "Invalid harness execution must refuse");
  }
  public static function prepare(assembly:CabinetBackplateAssembly):Void {
    final owner = assembly.owner;
    final recipe = assembly.recipe;
    for (id in assembly.layout.product.modules) {
      if (id != "controller") {
        owner.cell.attach("work/" + id, "work/backplate", owner.metricConnector("work/" + id, "mount"),
          owner.metricConnector("work/backplate", id), 0.0005, 0.02);
        recipe.placed(id);
      }
    }
    final scene = owner.assets.scene;
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing fixture mission";
    for (step in missions[0].steps) {
      final foundJob = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (foundJob == null) throw "Missing fixture fastening";
      final job = foundJob;
      if (!assembly.layout.product.modules.contains(job.clamped.removePrefix("work/"))) continue;
      recipe.requireJob(job, recipe.run.generation);
      final model = TighteningModel(TighteningProgram(job.program), ScrewScenePlan.joint(job, 1000));
      final process = ClockedTighteningProcess(model, job.slot, TighteningInput(screwPresent: true,
        vacuum: true, start: false,
        angle: 0,
        strokeMm: job.program.minimumStroke,
        radialErrorMm: 0,
        axialErrorMm: 0,
        axisAngle: 0,
        damagedLeadIn: false), () -> {
          final seated = owner.worldPose(job.frame).compose(ScrewScenePlan.frame(job.seat))
            .compose(ScrewScenePlan.frame(job.socket).inverse());
          owner.cell.observe(job.screw, seated);
          owner.cell.attach(job.screw, job.frame, Transform3.identity(),
            owner.worldPose(job.frame).inverse().compose(seated), 0.00005, 0.0001);
        });
      final start = owner.cell.timeSeconds;
      process.start(true);
      for (_ in 0...2000) {
        process.update(0.02);
        owner.planner.wait(0.02);
        if (process.reading().result != ScrewdriverContract.NONE) break;
      }
      final reading = process.reading();
      check(reading.result == ScrewdriverContract.OK, "Prepared stage needs actual shared-model acceptance");
      process.start(false);
      process.vacuum(false);
      recipe.fastened({
        job: job,
        result: {fastening: job.fastening, torqueNm: reading.torqueNm, angle: reading.angle, outcome: reading.result},
        startedAt: start,
        finishedAt: owner.cell.timeSeconds,
        socketReleased: !process.reading().vacuum
      }, recipe.run.generation);
    }
    owner.planner.observationsChanged();
  }
  public static function main():Void {
    final product = CabinetProduct();
    final assets = CabinetToolExchange.prepare(CabinetScrewdrivingCell.scene(false, true, product.modules, false, true),
      CabinetToolSet.backplateTools());
    final assembly = CabinetBackplateAssembly(assets);
    defer assembly.dispose();
    final owner = assembly.owner;
    final stage = assembly.harnesses;
    var clock = owner.cell.timeSeconds;
    refuses(() -> stage.install(product.connections[0].id, stage.plan.referenceKit(product.connections[0].id)));
    check(owner.cell.timeSeconds == clock, "Unfastened-module prerequisite must refuse before time/motion");
    prepare(assembly);
    // Park through the same actual-arm collision planner before the operator
    // accesses sockets. No coordinate or scene reset is used.
    owner.moveTool(Transform3.from(Vec3(-0.25, -0.15, 0.5), Quat(1, 0, 0, 0)));
    for (i in 0...2) stage.install(product.connections[i].id, stage.plan.referenceKit(product.connections[i].id));
    final third = product.connections[2];
    final missingBase = stage.plan.referenceKit(third.id);
    final missing:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: missingBase.harness,
      present: false,
      from: missingBase.from,
      to: missingBase.to
    };
    clock = owner.cell.timeSeconds;
    var q = owner.planner.coordinates();
    final before = owner.worldPose("work/" + third.harness);
    refuses(() -> stage.install(third.id, missing));
    final wrongBase = stage.plan.referenceKit(third.id);
    final wrong:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: wrongBase.harness,
      present: wrongBase.present,
      from: wrongBase.from,
      to: {part: "terminals", connector: wrongBase.to.connector}
    };
    refuses(() -> stage.install(third.id, wrong));
    check(owner.cell.timeSeconds == clock && owner.cell.parent("work/" + third.harness) == null
      && owner.worldPose("work/" + third.harness).translation().sub(before.translation()).norm() < 1e-12,
      "Missing/wrong kit must preserve process time, kit pose and ownership");
    final after = owner.planner.coordinates();
    for (i in 0...q.length) check(q[i] == after[i], "A refused kit moved the arm");
    for (i in 0...product.connections.length) {
      check(owner.cell.parent("work/" + product.connections[i].harness)
        == (i < 2 ? "work/backplate" : null),
        "A later missing harness must retain preceding attachments and leave later kit untouched");
    }
    refuses(() -> stage.requireInstalled());
    refuses(() -> assembly.recipe.requireReady("inspect-backplate"));
    for (i in 2...product.connections.length) {
      stage.install(product.connections[i].id,
        stage.plan.referenceKit(product.connections[i].id));
    }
    stage.requireInstalled();
    assembly.recipe.requireReady("inspect-backplate");
    check(assembly.recipe.run.completed().length == 27 && owner.cell.timeSeconds == owner.planner.timeSeconds,
      "All eight installed connections must unblock inspection on the same clock");
    stage.remove(third.id);
    check(assembly.recipe.run.generation == 1 && assembly.recipe.run.completed().length == 26
      && owner.cell.parent("work/" + third.harness) == null,
      "Disconnect rework must return its kit member and revoke dependent acceptance");
    refuses(() -> stage.requireInstalled());
    refuses(() -> assembly.recipe.requireReady("inspect-backplate"));
    stage.install(third.id, stage.plan.referenceKit(third.id));
    stage.requireInstalled();
    assembly.recipe.requireReady("inspect-backplate");
    q = owner.planner.coordinates();
    check(owner.planner.certify(q, q), "Installed route set must leave the parked actual robot clear");
    final cube = [for (x in [-0.01, 0.01]) for (y in [-0.01, 0.01]) for (z in [-0.01, 0.01]) for (v in [x, y, z]) v];
    owner.addProcessPart({id: "test-obstruction", pose: owner.worldPose("arm/toolFlange"), hulls: [cube]});
    check(!owner.planner.certify(q, q),
      "New process geometry must invalidate arm certificates and participate in full CAD queries");
    println("Harness execution: precedence, shared clock, kit refusals, retained earlier work, eight attachments/recipe results, disconnect/reconnect rework and common collision geometry passed.");
  }
}
