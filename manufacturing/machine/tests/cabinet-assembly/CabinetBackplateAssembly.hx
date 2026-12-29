import CabinetToolExchange.CabinetExchangeAssets;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** One continuous planning owner through module placement, tool transfers and
 * the shared physical-entry/process-fastening runner. Grip and fixture retention
 * are process assumptions; only the retained controller campaign qualifies seating forces.
 */
class CabinetBackplateAssembly implements std.Disposable {
  public final owner:CabinetToolExchange;
  public final layout:CabinetBackplateLayout;
  public final recipe:CabinetRecipeExecution;
  public final harnesses:CabinetHarnessExecution;
  public private(set) var poseInput:Null<CabinetPoseInput>;
  public private(set) var fastening:Null<CabinetControllerSequence>;
  public final placed:Array<String> = ["controller"];
  public function new(assets:CabinetExchangeAssets) {
    if (!assets.available.contains("terminals")) throw "Backplate assembly needs its actual smaller gripper";
    layout = CabinetBackplateLayout();
    final moving = ["work/backplate"];
    final whole = [for (part in assets.main) if (part.id == "work/cover") part].length == 1;
    if (whole) {
      moving.push("work/cover");
      for (c in layout.product.connections) moving.push("work/" + c.harness);
      for (i in 1...5) {
        moving.push('work/plate-support$i');
        moving.push('work/cover-boss$i');
      }
    }
    for (id in layout.product.modules) {
      moving.push("work/" + id);
      for (i in 1...3) moving.push('work/$id-support$i');
    }
    owner = CabinetToolExchange(assets, null, moving);
    var createdRecipe:CabinetRecipeExecution;
    var createdHarnesses:CabinetHarnessExecution;
    try {
      // Initial prepared-plate/fixture receipts, with pose-preserving ownership.
      final plate = "work/backplate";
      final fixture = "fixture";
      owner.cell.attach(plate, fixture, Transform3.identity(),
        owner.cell.pose(fixture).inverse().compose(owner.cell.pose(plate)), 0.0005, 0.02);
      for (id in layout.product.modules) {
        for (i in 1...3) {
          owner.cell.attach('work/$id-support$i', plate, owner.metricConnector('work/$id-support$i', "mount"),
            owner.metricConnector(plate, '$id-support$i'), 0.0005, 0.02);
        }
      }
      owner.cell.attach("work/controller", plate, owner.metricConnector("work/controller", "mount"),
        owner.metricConnector(plate, "controller"), 0.0005, 0.02);
      if (whole) {
        for (prefix in ["plate-support", "cover-boss"]) {
          for (i in 1...5) {
            final id = prefix + i;
            owner.cell.attach("work/" + id, "work/enclosure", owner.metricConnector("work/" + id, "mount"),
              owner.metricConnector("work/enclosure", prefix == "plate-support" ? 'support$i' : id), 0.0005, 0.02);
          }
        }
      }
      createdRecipe = CabinetRecipeExecution(layout.product, owner);
      createdHarnesses = CabinetHarnessExecution(layout.product, owner, createdRecipe);
    } catch (error:Exception) {
      owner.dispose();
      throw error;
    }
    recipe = createdRecipe;
    harnesses = createdHarnesses;
  }
  public function observeWith(input:CabinetPoseInput):Void {
    if (input == null || placed.length != 1
      || fastening != null) {
      throw "Configure pose inputs before module placement starts";
    }
    poseInput = input;
  }
  static function raised(pose:Transform3, distance:Float):Transform3
    return Transform3.from(pose.translation().add(Vec3(0, 0, distance)), pose.rotation());
  public function place(id:String):Void {
    if (placed.contains(id)) throw "Module placement cannot be repeated without rework";
    recipe.requireReady('place-$id');
    final chosen = layout.grip(id);
    if (owner.active != chosen.tool) throw "Module placement requires its actual compatible mounted gripper";
    final input = poseInput;
    if (input == null) throw "Module placement has no pose observation source";
    final estimates = input.placement(id, std.Int64.fromFloat(owner.cell.timeSeconds * 1e9));
    owner.planner.withCollisionChecks(() -> {
      final module = "work/" + id, pose = estimates.part.pose;
      final local = CabinetToolExchange.metric(layout.graspFrame(id, materia.assembly.AssemblyFrames.identity()));
      final pick = pose.compose(local);
      owner.moveTool(raised(pick, 0.08));
      owner.moveTool(pick);
      final actual = owner.activeToolFrame();
      if (actual.translation().sub(pick.translation()).norm() > 0.00005
        || actual.rotation().angularDistance(pick.rotation()) > 0.0001) {
        throw "Actual gripper is outside its declared grasp capture";
      }
      owner.gripWidth(chosen.widthMm, module);
      owner.captureModule(module, local);
      owner.moveTool(raised(pick, 0.12));
      final transit = Transform3.from(Vec3(-0.25, -0.15, 0.5), pick.rotation());
      owner.moveTool(transit);
      // A 20 micrometre planning gap bounds IK residue at the intentional
      // support interface; acceptance still uses the authored 0.5 mm pose window.
      final estimatedTarget = estimates.backplate.pose.compose(owner.metricConnector("work/backplate", id))
        .compose(owner.metricConnector(module, "mount").inverse());
      final target = raised(estimatedTarget, CabinetBackplateLayout.CONTACT_GAP_MM * 0.001),
        drop = target.compose(local);
      owner.moveTool(raised(drop, 0.08));
      owner.moveTool(drop);
      owner.seatModule(module, "work/backplate", owner.metricConnector(module, "mount"),
        owner.metricConnector("work/backplate", id));
      owner.gripWidth(null, module);
      owner.moveTool(raised(drop, 0.08));
      owner.clearGripContact();
      owner.requireSeatedModule(module);
      recipe.placed(id);
      placed.push(id);
      println('Placed $id at ${owner.cell.timeSeconds} planning seconds.');
      _ = std.io.Stdio.stdout().flush();
      return true;
    });
  }
  public function run(?absentScrew:String):Void {
    if (placed.length != 1 || fastening != null) throw "Backplate sequence already started";
    for (id in layout.product.modules) {
      if (id != "controller" && layout.grip(id).tool == "gripper") place(id);
    }
    owner.select("terminals");
    place("terminals");
    for (id in layout.product.modules) owner.requireSeatedModule("work/" + id);
    owner.select("driver");
    owner.approachFastening();
    final missions = owner.assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Backplate sequence needs its authored fastening mission";
    final jobs = [for (step in missions[0].steps)
      materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step), missions[0].steps)];
    fastenJobs([for (job in jobs) if (job != null
      && layout.product.modules.contains(job.clamped.removePrefix("work/"))) job.screw], absentScrew);
  }
  /** Module, plate and cover phases share the same canonical attachment owner. */
  public function fastenJobs(screws:Array<String>, ?absentScrew:String):Void {
    if (screws == null || screws.length == 0) throw "Fastening phase needs explicit screw identities";
    final missions = owner.assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Fastening phase needs its authored fastening mission";
    final generation = recipe.run.generation;
    for (id in screws) {
      final jobs = [for (step in missions[0].steps)
        materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps)];
      final selected = [for (job in jobs) if (job != null && job.screw == id) job];
      if (selected.length != 1) throw "Unknown phase screw";
      recipe.requireJob(selected[0], generation);
    }
    if (fastening != null
      && absentScrew != null) {
      throw "Missing-screw input must be configured before fastening execution";
    }
    final seq = if (fastening != null) fastening else {
      final created = CabinetControllerSequence(owner, absentScrew, null, screws);
      fastening = created;
      created;
    };
    seq.runJobs(screws, job -> recipe.requireJob(job, generation), completed -> {
      if (!seq.attached(completed.job)) throw "Recipe needs the accepted canonical attachment";
      recipe.fastened(completed, generation);
    });
  }
  public function dispose():Void {
    fastening?.dispose();
    owner.dispose();
  }
  public function installHarnesses(observe:(String) -> CabinetHarnessPlan.CabinetHarnessObservation):Void {
    if (observe == null) throw "Harness stage needs an explicit kit observation source";
    for (id in layout.product.modules) {
      if (!recipe.run.completed().contains('fasten-$id'))
        throw "Harness stage requires the completed mounted-module recipe";
    }
    owner.select("gripper");
    for (c in layout.product.connections) harnesses.install(c.id, observe(c.id));
    harnesses.requireInstalled();
  }
}
