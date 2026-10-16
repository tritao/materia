/** Development gate: every simulated operation in one planning scene. */
class CabinetContinuousTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function main():Void run();
  public static function run(preflightOnly:Bool=false):Void {
    var began=Sys.time();
    var assets=CabinetToolExchange.prepare(CabinetClosureCell.scene(),CabinetToolSet.cabinetTools());
    var assembly=new CabinetBackplateAssembly(assets),owner=assembly.owner;
    var program=new CabinetProcessProgram(assembly.layout.product,"reference-cabinet-001"),poses=CabinetPoseInput.reference(owner.worldPose);
    var samples:Array<String> = [],rejectFinal=true;
    var execution=new CabinetClosureExecution(assembly,program,{poses:poses,harness:assembly.harnesses.plan.referenceKit,sample:(operation,now,generation) -> {
      samples.push(operation);var input=program.reference(operation,now,generation);
      if (operation=="accept-product" && rejectFinal) {
        rejectFinal=false;
        for (value in input.values) if (value.id=="continuity/power-controller") value.value=4;
      }
      return input;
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
      var finalFailure:Null<String> = null;
      try execution.run() catch (error:Dynamic) finalFailure=Std.string(error);
      check(finalFailure!=null && finalFailure.indexOf("accept-product failed: continuity/power-controller")>=0,
        'Final electrical failure must name its channel after actual closure: $finalFailure');
      var currentFastening:CabinetControllerSequence=cast assembly.fastening;
      check(currentFastening!=null && !assembly.recipe.run.finished() && assembly.recipe.run.completed().length==35 &&
        owner.cell.parent("work/cover")=="work/enclosure" && currentFastening.results.length==20,
        "A failed final electrical test must preserve the closed product and leave acceptance pending");
      var faultClock=owner.cell.timeSeconds,retainedCover=owner.worldPose("work/cover");
      var failedRecord:Dynamic=haxe.Json.parse(execution.report());
      check(failedRecord.recipe.finished==false,"A failed final test must not serialize an accepted product");
      execution.close();
      check(owner.cell.timeSeconds==faultClock+program.seconds("accept-product") &&
        owner.worldPose("work/cover").translation.sub(retainedCover.translation).norm()<1e-12,
        "Retry must consume only a fresh electrical test without repeating mechanical assembly");
      var fastening=assembly.fastening;if (fastening==null) throw "Continuous cabinet lost its persistent driver";
      check(assembly.recipe.run.finished() && assembly.recipe.run.completed().length==36 && fastening.results.length==20,
        "Every product operation and all twenty shared fastenings must complete");
      check(execution.processes.results().length==6 && samples.length==6 && samples.indexOf("test-backplate")>=0 && samples.indexOf("accept-product")>=0,
        "Both bench and final electrical recipes must execute through explicit process inputs");
      check(poses.used().length==14,"All five module and both panel transfers must consume qualified pose pairs");
      for (step in assets.scene.missions[0].steps) {
        var job=materia.project.SceneScrewInvocation.job(step.screw,assets.scene.missions[0].steps);
        if (job==null) throw "Continuous cabinet lost a bound job";
        var socket=owner.worldPose(job.screw).compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket));
        var seat=owner.worldPose(job.frame).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
        check(owner.cell.parent(job.screw)==job.frame && fastening.attached(job) &&
          socket.translation.sub(seat.translation).norm()<0.00005 && socket.rotation.angularDistance(seat.rotation)<0.0001,
          "Every accepted screw attachment must follow the final product: "+job.screw);
      }
      check(owner.cell.parent("work/backplate")=="work/enclosure" && owner.cell.parent("work/cover")=="work/enclosure" &&
        owner.cell.timeSeconds==owner.planner.timeSeconds,"The closed product must retain its original scene and planning clock");
      var record:Dynamic=haxe.Json.parse(execution.report());
      var attachments:Array<Dynamic> = record.attachments,results:Array<Dynamic> = record.processResults;
      check(record.unit==program.unit,'Unit identity must survive serialization: ${record.unit}');
      check(record.fidelity=="planning",'Record must retain its planning fidelity: ${record.fidelity}');
      check(record.recipe.finished==true,"Completed recipe must survive serialization");
      check(attachments.length==57,'Final record must retain all 57 occurrences: ${attachments.length}');
      check(results.length==6,'Final record must retain the failed and five accepted process results: ${results.length}');
      var wallSeconds=Sys.time()-began;
      Sys.println('Whole-cabinet wall time: $wallSeconds s; budget: 60 s.');Sys.stdout().flush();
      // Runtime is reported separately from process correctness, including on busy hosts.
      // SCOPE.md keeps the 60 s budget as a landing gate even if assertions pass.
      Sys.println("Whole-cabinet runtime gate: "+(wallSeconds<60 ? "PASS" : "OPEN (over budget)"));
      Sys.println('Continuous cabinet: all 36 operations, 20 fastenings, 8 harnesses, 2 panels and electrical failure/retry recipes passed at ${owner.cell.timeSeconds} planning seconds.');
      assembly.dispose();
    } catch (error:Dynamic) {assembly.dispose();throw error;}
  }
}
