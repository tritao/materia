/** Development gate: every simulated operation in one planning scene. */
class CabinetContinuousTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function main():Void run();
  public static function run(preflightOnly:Bool=false):Void {
    var assets=CabinetToolExchange.prepare(CabinetClosureCell.scene(),CabinetToolSet.cabinetTools());
    var assembly=new CabinetBackplateAssembly(assets),owner=assembly.owner;
    var program=new CabinetProcessProgram(assembly.layout.product,"reference-cabinet-001"),poses=CabinetPoseInput.reference(owner.worldPose);
    var samples:Array<String> = [];
    var execution=new CabinetClosureExecution(assembly,program,{poses:poses,harness:assembly.harnesses.plan.referenceKit,sample:(operation,now,generation) -> {
      samples.push(operation);return program.reference(operation,now,generation);
    },pickup:panel -> {return {panel:panel,present:true,fixtureReleased:true,vacuumReady:true};}});
    try {
      var clock=owner.cell.timeSeconds,premature=false;
      try execution.close() catch (_:Dynamic) premature=true;
      check(premature && owner.cell.timeSeconds==clock && samples.length==0 && assembly.recipe.run.completed().length==8,
        "Premature closure must refuse before calling process sources, moving or changing prepared recipe inputs");
      if (preflightOnly) {
        var record:Dynamic=haxe.Json.parse(execution.report());
        var attachments:Array<Dynamic> = record.attachments,results:Array<Dynamic> = record.processResults;
        check(record.unit==program.unit,'Unit identity must survive serialization: ${record.unit}');
        check(record.fidelity=="planning",'Record must retain its planning fidelity: ${record.fidelity}');
        check(attachments.length==57,'Prepared record must retain all 57 occurrences: ${attachments.length}');
        check(results.length==0,'Prepared record must contain no process results: ${results.length}');
        check(record.recipe.finished==false,"Prepared inputs cannot report an accepted cabinet");
        assembly.dispose();Sys.println("Continuous closure preflight and incomplete unit record passed.");return;
      }
      execution.run();
      var fastening=assembly.fastening;if (fastening==null) throw "Continuous cabinet lost its persistent driver";
      check(assembly.recipe.run.finished() && assembly.recipe.run.completed().length==36 && fastening.results.length==20,
        "Every product operation and all twenty shared fastenings must complete");
      check(execution.processes.results().length==5 && samples.length==5 && samples.indexOf("test-backplate")>=0 && samples.indexOf("accept-product")>=0,
        "Both bench and final electrical recipes must execute through explicit process inputs");
      check(poses.used().length==14,"All five module and both panel transfers must consume qualified pose pairs");
      for (step in assets.scene.missions[0].steps) {
        var job=materia.project.SceneScrewInvocation.job(step.screw,assets.scene.missions[0].steps);
        if (job==null) throw "Continuous cabinet lost a bound job";
        var nativePose=fastening.contact.partPose(job.screw),canonical=owner.worldPose(job.screw);
        check(owner.cell.parent(job.screw)==job.frame && fastening.contact.attached(job) &&
          nativePose.translation.sub(canonical.translation).norm()<1e-6 && nativePose.rotation.angularDistance(canonical.rotation)<1e-6,
          "Every native/canonical screw attachment must follow the final product: "+job.screw);
      }
      check(owner.cell.parent("work/backplate")=="work/enclosure" && owner.cell.parent("work/cover")=="work/enclosure" &&
        owner.cell.timeSeconds==owner.planner.timeSeconds,"The closed product must retain its original scene and planning clock");
      var record:Dynamic=haxe.Json.parse(execution.report());
      var attachments:Array<Dynamic> = record.attachments,results:Array<Dynamic> = record.processResults;
      check(record.unit==program.unit,'Unit identity must survive serialization: ${record.unit}');
      check(record.fidelity=="planning",'Record must retain its planning fidelity: ${record.fidelity}');
      check(record.recipe.finished==true,"Completed recipe must survive serialization");
      check(attachments.length==57,'Final record must retain all 57 occurrences: ${attachments.length}');
      check(results.length==5,'Final record must retain five process results: ${results.length}');
      Sys.println('Continuous cabinet: all 36 operations, 20 fastenings, 8 harnesses, 2 panels and electrical process recipes passed at ${owner.cell.timeSeconds} planning seconds.');
      assembly.dispose();
    } catch (error:Dynamic) {assembly.dispose();throw error;}
  }
}
