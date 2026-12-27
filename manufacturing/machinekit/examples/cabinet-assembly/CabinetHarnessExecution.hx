import CabinetHarnessPlan.CabinetHarnessObservation;
import spatialkit.Transform3;

/** Clocked operator process, sharing the live cell, attachment graph and recipe.
 * Route envelopes are process state: this transition is not a rigid robot path
 * or simulated flexible-cable routing. Actual robot paths still check all
 * installed envelopes through the tool owner's common geometry observer.
 */
class CabinetHarnessExecution {
  public final plan:CabinetHarnessPlan;
  final owner:CabinetToolExchange;
  final recipe:CabinetRecipeExecution;
  final kitPoses:Map<String, Transform3> = [];
  public function new(product:CabinetProduct, owner:CabinetToolExchange, recipe:CabinetRecipeExecution) {
    this.owner = owner;
    this.recipe = recipe;
    plan = new CabinetHarnessPlan(product);
    for (i in 0...product.connections.length) {
      var c = product.connections[i];
      var pose = CabinetToolExchange.metric(plan.kitFrame(i));
      kitPoses.set(c.id, pose);
      var member = "work/" + c.harness;
      if (owner.hasPart(member)) {
        if (owner.cell.parent(member) != null || owner.worldPose(member).translation().sub(pose.translation()).norm()
          > 0.000005 || owner.worldPose(member).rotation().angularDistance(pose.rotation()) > 0.00005) {
          throw "Prepared harness occurrence must match its independent kit datum";
        }
      } else {
        owner.addProcessPart({id: member, hulls: plan.solids(c.id), pose: pose, capsules: plan.capsules(c.id)});
      }
    }
  }
  public function install(id:String, observation:CabinetHarnessObservation):Void {
    recipe.requireReady('connect-$id');
    var c = plan.connection(id), member = "work/" + c.harness;
    if (owner.active != "gripper" || owner.cell.parent(member) != null)
      throw "Harness process needs the available handling tool and an uninstalled kit member";
    for (end in [c.from, c.to]) owner.requireSeatedModule("work/" + end.part);
    var target = plan.target(owner.worldPose("work/backplate")), generation = recipe.run.generation;
    var result = plan.qualify(id, target, owner.collisionParts(["work/" + c.from.part, "work/" + c.to.part]),
      observation);
    // No state/time changes precede identity, precedence, mating and clearance
    // acceptance. Routing and two plug checks then consume the shared clock.
    owner.planner.wait(result.seconds);
    owner.cell.observe(member, target);
    owner.cell.attach(member, "work/backplate", Transform3.identity(),
      owner.worldPose("work/backplate").inverse().compose(target), 0.0005, 0.02);
    owner.planner.observationsChanged();
    recipe.connected(id, generation);
    println('Connected $id at ${owner.cell.timeSeconds} planning seconds.');
    _ = std.io.Stdio.stdout().flush();
  }
  public function requireInstalled():Void {
    var completed = recipe.run.completed();
    for (c in plan.product.connections) {
      if (!completed.contains('connect-${c.id}') || owner.cell.parent("work/" + c.harness) != "work/backplate")
        throw "Harness recipe/attachment set is incomplete";
      plan.qualify(c.id, owner.worldPose("work/" + c.harness), owner.collisionParts([
        "work/" + c.from.part,
        "work/" + c.to.part
      ]), plan.referenceKit(c.id));
    }
  }
  /** Explicit operator rework: invalidate dependent inspection/acceptance,
   * disconnect both ends and return the envelope to its named kit input.
   */
  public function remove(id:String):Void {
    var c = plan.connection(id), member = "work/" + c.harness;
    if (owner.active != "gripper" || owner.cell.parent(member) != "work/backplate")
      throw "Harness removal needs its handling tool and retained installed member";
    var result = plan.qualify(id, owner.worldPose(member), owner.collisionParts([
      "work/" + c.from.part,
      "work/" + c.to.part
    ]), plan.referenceKit(id));
    recipe.run.invalidate('connect-$id');
    owner.planner.wait(result.seconds);
    var kitPose = kitPoses.get(id);
    if (kitPose == null) throw "Unknown harness kit pose";
    owner.cell.detach(member);
    owner.cell.observe(member, kitPose);
    owner.planner.observationsChanged();
  }
}
