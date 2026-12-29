import CabinetHarnessPlan.CabinetHarnessObservation;
import CabinetPanelTransfer.CabinetPanelPickup;
import CabinetProcessProgram.CabinetProcessSample;
import materia.process.screwdriving.ScrewdrivingArtifact;

typedef CabinetClosureInputs = {
  poses:CabinetPoseInput, harness:(String) -> CabinetHarnessObservation,
  sample:(String, Float, Int) -> CabinetProcessSample, pickup:(String) -> CabinetPanelPickup
};

/** Continuous planning coordinator. The prepared controller/support boundary is
 * explicit; no later operation is skipped or marked complete by this runner.
 */
class CabinetClosureExecution {
  public final processes:CabinetProcessExecution;
  public final panels:CabinetPanelTransfer;
  final poses:CabinetPoseInput;
  final sample:(String, Float, Int) -> CabinetProcessSample;
  final pickup:(String) -> CabinetPanelPickup;
  final harness:(String) -> CabinetHarnessObservation;
  public function new(public final assembly:CabinetBackplateAssembly, program:CabinetProcessProgram,
      inputs:CabinetClosureInputs) {
    if (assembly == null || inputs == null || inputs.poses == null || inputs.sample == null || inputs.pickup == null
      || inputs.harness == null) {
      throw "Closure needs explicit pose and process input sources";
    }
    for (member in assembly.layout.product.members) {
      if (!assembly.owner.hasPart("work/" + member.id))
        throw "Continuous closure needs every product occurrence";
    }
    final missions = assembly.owner.assets.scene.missions;
    if (missions == null || missions.length == 0
      || missions[0].steps.length != 20) {
      throw "Continuous closure needs every bound product fastening";
    }
    if (!assembly.owner.assets.available.contains("lifter")) throw "Continuous closure needs its actual panel lifter";
    poses = inputs.poses;
    sample = inputs.sample;
    pickup = inputs.pickup;
    harness = inputs.harness;
    processes = CabinetProcessExecution(assembly, program);
    panels = CabinetPanelTransfer(assembly.owner, assembly.layout.product, poses);
  }
  function pending(operation:String):Bool return !assembly.recipe.run.completed().contains(operation);
  function process(operation:String):Void {
    if (!pending(operation)) return;
    assembly.recipe.requireReady(operation);
    processes.execute(operation, sample(operation, assembly.owner.cell.timeSeconds, assembly.recipe.run.generation));
  }
  function install(panel:String):Void {
    final operation = panel == "backplate" ? "install-backplate" : "place-cover";
    if (!pending(operation)) return;
    assembly.recipe.requireReady(operation);
    if (!assembly.owner.carriesPanel("work/" + panel)) {
      if (assembly.owner.active != "lifter") assembly.owner.select("lifter");
      panels.approach(panel);
      panels.capture(panel, pickup("work/" + panel));
    }
    panels.placeCaptured(panel);
    assembly.recipe.placed(panel);
  }
  function fasten(panel:String):Void {
    if (!pending("fasten-" + panel)) return;
    assembly.recipe.requireReady("fasten-" + panel);
    assembly.owner.select("driver");
    assembly.owner.approachFastening();
    final missions = assembly.owner.assets.scene.missions;
    if (missions == null || missions.length == 0) throw "Closure fastening needs its authored mission";
    final jobs = [for (step in missions[0].steps)
      materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step), missions[0].steps)];
    assembly.fastenJobs([for (job in jobs) if (job != null && job.clamped == "work/" + panel) job.screw]);
  }
  public function close():Void {
    process("inspect-backplate");
    process("test-backplate");
    process("release-fixture");
    install("backplate");
    fasten("backplate");
    process("inspect-cabinet");
    install("cover");
    fasten("cover");
    process("accept-product");
    if (!assembly.recipe.run.finished()) throw "Closure must finish every recipe operation";
  }
  /** One unit record, serializable by the caller. No attempt directories,
   * frozen binaries or physics qualification are produced by this example.
   */
  public function report():String {
    final owner = assembly.owner;
    return materia.project.CanonicalJson.write({version: 1, unit: processes.program.unit, fidelity: "planning",
      metresPerUnit: 1,
      seconds: owner.cell.timeSeconds, recipe: std.json.Json.parse(assembly.recipe.run.report()).unwrap(),
      processResults: processes.results(),
      attachments: [for (member in assembly.layout.product.members) {
        final id = "work/" + member.id, pose = owner.worldPose(id);
        {
          member: id, parent: owner.cell.parent(id), position: pose.translation().toArray(),
          rotation: pose.rotation().toArray()
        };
      }]});
  }
  public function run():Void {
    assembly.observeWith(poses);
    assembly.run();
    assembly.installHarnesses(harness);
    close();
  }
}
