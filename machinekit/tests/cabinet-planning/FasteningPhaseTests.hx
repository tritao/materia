/** Full closure input, executing controller screws in two phases while later
 * modules/panels remain unseated. Uses the actual shared pickup/entry/process
 * runner. The optional observed relocation isolates native fixture following;
 * this does not claim actual panel carrying or whole-recipe completion.
 */
class FasteningPhaseTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function refuses(action:Void->Void):Void {var refused=false;try action() catch (_:Dynamic) refused=true;check(refused,"Invalid phase must refuse");}
  public static function main():Void run(false);
  public static function run(relocate:Bool):Void {
    var assets=CabinetToolExchange.prepare(CabinetClosureCell.scene(),CabinetToolSet.cabinetTools());
    var assembly=new CabinetBackplateAssembly(assets),owner=assembly.owner;
    var sequence:Null<CabinetControllerSequence> = null;
    try {
      owner.select("driver");owner.approachFastening();
      var jobs=[for (step in assets.scene.missions[0].steps) materia.project.SceneScrewInvocation.job(step.screw,assets.scene.missions[0].steps)];
      var controller=[for (job in jobs) if (job!=null && job.clamped=="work/controller") job];
      var cover=[for (job in jobs) if (job!=null && job.clamped=="work/cover") job];
      check(jobs.length==20 && controller.length==2 && cover.length==4,"Fixture must retain all twenty actual jobs");
      var generation=assembly.recipe.run.generation;
      sequence=new CabinetControllerSequence(assets.scene,null,assets.physical,owner,
        completion -> assembly.recipe.fastened(completion,generation),[controller[0].screw]);
      var contact=sequence.contact,clock=owner.cell.timeSeconds,nativeTime=contact.h.simulation.simulationTime();
      refuses(() -> sequence.runJobs([]));
      refuses(() -> sequence.runJobs([controller[0].screw,"unknown"]));
      refuses(() -> sequence.runJobs([controller[0].screw,controller[0].screw]));
      refuses(() -> sequence.runJobs([controller[0].screw,cover[0].screw]));
      refuses(() -> sequence.runJobs([controller[0].screw,controller[1].screw],job -> {
        if (job.screw==controller[1].screw) throw "Reference recipe guard refusal";
      }));
      check(owner.cell.timeSeconds==clock && contact.h.simulation.simulationTime()==nativeTime && sequence.results.length==0 &&
        owner.cell.parent(controller[0].screw)==null,"Whole-phase preflight refusals must preserve both clocks and every attachment");
      sequence.runJobs([controller[0].screw],job -> assembly.recipe.requireJob(job,generation));
      check(sequence.results.length==1 && contact.attached(controller[0]) && assembly.recipe.run.completed().indexOf("fasten-controller")<0,
        "First phase must retain its screw while the two-screw recipe operation stays incomplete");
      clock=owner.cell.timeSeconds;nativeTime=contact.h.simulation.simulationTime();
      refuses(() -> sequence.runJobs([controller[1].screw,controller[0].screw]));
      refuses(() -> sequence.runJobs([controller[0].screw]));
      check(owner.cell.timeSeconds==clock && contact.h.simulation.simulationTime()==nativeTime && owner.cell.parent(controller[1].screw)==null,
        "Repeated accepted jobs must refuse the entire phase before the next screw moves");
      if (relocate) {
        var identities=[for (id in ["work/backplate","work/controller",controller[0].frame,controller[1].frame]) {
          var body=contact.bodies.get(id);if (body==null) throw "Missing contact fixture body";
          {id:id,handle:body.handle};
        }];
        // Declared observed fixture relocation isolates the fidelity boundary;
        // actual robot panel carrying has its separate populated-transfer gate.
        var start=owner.worldPose("work/backplate");
        var offset=new robotkit.spatial.Transform3(new robotkit.spatial.Vec3(0.004,0.003,0.002),
          new robotkit.spatial.Quat(0,0,Math.sin(0.0025),Math.cos(0.0025)));
        owner.cell.detach("work/backplate");owner.cell.observe("work/backplate",offset.compose(start));
        owner.planner.observationsChanged();
        contact.synchronizeFixtures();
        check(owner.cell.timeSeconds==clock && contact.h.simulation.simulationTime()==nativeTime && contact.attached(controller[0]),
          "Fixture synchronization must preserve clocks and the accepted native carrier");
        check(contact.committedPose(controller[0]).translation.sub(owner.worldPose(controller[0].screw).translation).norm()<1e-6,
          "Committed process pose must follow the measured member rather than its constructor pose");
        contact.armOwnsAxialMotion=true;contact.step();owner.planner.wait(CabinetDriverContact.DT);
        for (identity in identities) {
          var body=contact.bodies.get(identity.id);if (body==null) throw "Lost contact fixture body";
          var actual=contact.partPose(identity.id),expected=owner.worldPose(identity.id);
          check(body.handle==identity.handle && actual.translation.sub(expected.translation).norm()<1e-6 &&
            actual.rotation.angularDistance(expected.rotation)<1e-7,"Relocated native fixture identity/COM conversion must follow canonical CAD: "+identity.id);
        }
        check(contact.partPose(controller[0].screw).translation.sub(owner.worldPose(controller[0].screw).translation).norm()<1e-6 &&
          contact.attached(controller[0]) && contact.present(controller[1]),
          "Retained screw must follow the moved support while the next loose screw stays in its presenter");
      }
      var phaseCompleted=false;
      sequence.runJobs([controller[1].screw],job -> assembly.recipe.requireJob(job,generation),completion -> {
        check(completion.job.screw==controller[1].screw,"Phase callback needs its bound screw");
        assembly.recipe.fastened(completion,generation);phaseCompleted=true;
      });
      check(phaseCompleted && sequence.contact==contact && sequence.planner==owner.planner && sequence.results.length==2 &&
        assembly.recipe.run.completed().indexOf("fasten-controller")>=0,"Later phase must reuse the runner owner and complete bound recipe receipts");
      for (job in controller) check(contact.attached(job) && owner.cell.parent(job.screw)==job.frame &&
        contact.partPose(job.screw).translation.sub(owner.worldPose(job.screw).translation).norm()<1e-6,
        "Both phase attachments must agree in the persistent native and canonical scenes");
      check(owner.cell.parent("work/cover")==null && owner.cell.parent("work/power")==null,
        "Future unseated panels and modules must remain untouched");
      Sys.println('Fastening phases${relocate ? " with observed fixture relocation" : ""}: twenty-job source, two actual controller phases, atomic preflight faults and retained recipe/native attachments passed at ${owner.cell.timeSeconds} planning seconds.');
      sequence.dispose();assembly.dispose();
    } catch (error:Dynamic) {if (sequence!=null) sequence.dispose();assembly.dispose();throw error;}
  }
}
