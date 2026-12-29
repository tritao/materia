import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.Diagnostics;
import materia.machine.process.screwdriving.ScrewdrivingMission;
import materia.machine.process.screwdriving.ScrewdrivingMission.ScrewAccess;
import materia.machine.process.screwdriving.ScrewdrivingScene;
import materia.machine.screwdriving.Fastening;
import materia.machine.screwdriving.Fastenings.FasteningsResult;
import materia.machine.testing.ScrewdrivingCellFixture;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;

private class BlockedScrewAccess implements ScrewAccess {
  public var visited:Array<String> = [];
  public function new() {}
  public function problem(fastening:Fastening):Null<String> {
    visited.push(fastening.screw.member);
    return fastening.screw.member == "flange/screw3" ? "Fixture blocks the bit approach" : null;
  }
}

/** CAD order and named diagnostics are proved before a whole-cell motion is attempted. */
class ScrewdrivingMissionTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function jobs(mission:ScrewdrivingMission):Array<SceneScrew> {
    final result:Array<SceneScrew> = [];
    for (step in mission.steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        mission.steps);
      if (job == null) throw "Generated step lost its screw job";
      result.push(job);
    }
    return result;
  }
  public static function run():Void {
    count = 0;
    final cell = ScrewdrivingCellFixture({bearing: materia.machine.standard.DeepGrooveBearing.metric("6003")});
    final unqualified = cell.work.fastenings().require();
    for (fastening in unqualified) {
      cell.work.declareFastening(fastening.screw.member,
        null,
        {minimum: 0.2, maximum: 1.0},
        {torqueNm: 9.9, source: "test:mission-joint-specification"});
    }
    final found = cell.work.fastenings();
    final scene = AssemblyPreview.scene(cell, "screw-mission-checks");
    function job(fastening:Fastening):SceneScrew return ScrewdrivingScene.fromFastening(cell.work,
      fastening,
      "work/",
      scene,
      {
        presenter: "presenter/nest",
        presentedScrew: "presenter/screw",
        presentSensor: "presenter/part-present",
        slot: 1
      },
      {
        policy: {
          runDownSpeed: 20,
          finalSpeed: 2,
          runDownTorqueLimit: 1,
          finalTorqueLimit: 19.5,
          maximumRunDownAngle: 180,
          minimumStroke: 2,
          maximumStroke: 18
        },
        simulation: {
          leadInMm: 0.5,
          maximumAxisAngle: 0.1,
          prevailingTorque: 0.2,
          stiffnessNmPerRad: 40,
          stripTorque: 22
        }
      });
    final mission = ScrewdrivingMission.generate(found, job);
    check(mission.require().length == 4, "Every current flange fastening produces a presenter trip");
    check([for (request in jobs(mission))
      if (request.program.targetTorque == 9.9
      && request.program.targetTorqueSource == "test:mission-joint-specification") request].length == 4,
      "Every generated job preserves its authored joint target and source");
    check([for (fastening in mission.fastenings) fastening.screw.member].join(",")
      == "flange/screw1,flange/screw3,flange/screw2,flange/screw4",
      "Four CAD bolt-circle screws follow cross order");
    check([for (entry in jobs(mission)) entry.screw].join(",")
      == "work/flange/screw1,work/flange/screw3,work/flange/screw2,work/flange/screw4",
      "Jobs retain exact source body identities");
    check([for (entry in jobs(mission)) entry.threadFace].join(",")
      == [for (fastening in mission.fastenings) fastening.threaded.faceName].join(","),
      "Jobs retain the exact named CAD faces");
    check([for (entry in jobs(mission)) entry.clamped].join(",")
      == [for (fastening in mission.fastenings) "work/" + fastening.clamped.member].join(","),
      "Jobs retain the exact CAD clamped members after the seated screw mate is removed");
    final reversed = found.fastenings.copy();
    reversed.reverse();
    final reordered = ScrewdrivingMission.generate(FasteningsResult(reversed, Diagnostics()), job);
    check([for (fastening in reordered.fastenings) fastening.name()].join(",")
      == [for (fastening in mission.fastenings) fastening.name()].join(","),
      "Discovery order cannot change the CAD cross sequence");
    final access = BlockedScrewAccess();
    final blocked = ScrewdrivingMission.generate(found, job, access);
    check(blocked.steps.length == 0 && access.visited.length == 4,
      "Access checks every connection and forbids partial missions");
    check(blocked.diagnostics.items.length == 1 && blocked.diagnostics.items[0].subject == mission.fastenings[1].name()
      && blocked.diagnostics.items[0].message.contains("Fixture blocks"),
      "Clearance diagnostics identify the exact blocked fastening");
    var refused = false;
    try {
      blocked.require();
    } catch (_:Exception) refused = true;
    check(refused, "An inaccessible mission cannot be required");
    final empty = ScrewdrivingMission.generate(FasteningsResult([], Diagnostics()), job);
    check(empty.steps.length == 0 && empty.diagnostics.hasErrors(),
      "An empty assembly is diagnosed rather than reported complete");
    final duplicate = ScrewdrivingMission.generate(FasteningsResult([found.fastenings[0], found.fastenings[0]],
      Diagnostics()),
      job);
    check(duplicate.steps.length == 0 && duplicate.diagnostics.hasErrors(),
      "Duplicate connection and body identities cannot enter a mission");
    final wrong = ScrewdrivingMission.generate(found, (_) -> job(found.fastenings[0]));
    check(wrong.steps.length == 0 && wrong.diagnostics.hasErrors(),
      "A job author cannot substitute another source fastening");
    function withRecovery(selected:SceneScrew,
        recovery:materia.process.screwdriving.SceneScrewDefinition.ScrewRecovery):SceneScrew return {
          fastening: selected.fastening,
          screw: selected.screw,
          frame: selected.frame,
          threadFace: selected.threadFace,
          presenter: selected.presenter,
          presentSensor: selected.presentSensor,
          socket: selected.socket,
          pickup: selected.pickup,
          entry: selected.entry,
          seat: selected.seat,
          hole: selected.hole,
          leadMm: selected.leadMm,
          hand: selected.hand,
          slot: selected.slot,
          program: selected.program,
          simulation: selected.simulation,
          approach: selected.approach,
          recovery: recovery,
          delivery: selected.delivery,
          clamped: selected.clamped
        };
    final reusedSpare = ScrewdrivingMission.generate(found, (fastening) -> {
      final selected = job(fastening);
      final pickup = selected.pickup;
      if (pickup == null) throw "Missing pickup";
      return withRecovery(selected, {
        replacement: {
          screw: "shared/spare",
          presenter: "reserve/nest",
          presentSensor: "reserve/present",
          pickup: pickup
        },
        rejectMember: "reject",
        reject: pickup
      });
    });
    check(reusedSpare.steps.length == 0 && reusedSpare.diagnostics.hasErrors(),
      "A reserved replacement cannot supply two fastenings");
    final reusedPrimary = ScrewdrivingMission.generate(found, (fastening) -> {
      final selected = job(fastening);
      final pickup = selected.pickup;
      if (pickup == null) throw "Missing pickup";
      return withRecovery(selected, {
        replacement: {
          screw: "work/flange/screw4",
          presenter: "reserve/nest",
          presentSensor: "reserve/present",
          pickup: pickup
        },
        rejectMember: "reject",
        reject: pickup
      });
    });
    check(reusedPrimary.steps.length == 0 && reusedPrimary.diagnostics.hasErrors(),
      "A replacement cannot consume another fastening's primary supply");
    println('Screwdriving mission: $count checks passed');
    count = 0;
    final staged = ScrewdrivingMission.generate(found, (fastening) -> {
      final request = job(fastening);
      final pickup = request.pickup;
      if (pickup == null) throw "Missing pickup";
      return withRecovery(request, {
        replacement: {
          screw: "reserve/" + fastening.screw.member,
          presenter: "reserve/nest",
          presentSensor: "reserve/present",
          pickup: pickup
        },
        rejectMember: "reject",
        reject: pickup
      });
    }, null, (_) -> 2);
    check(staged.require().length == 8, "A staged mission runs four snug passes then four final passes");
    materia.process.screwdriving.SceneScrewInvocation.validate(staged.steps);
    for (index in 0...4) {
      final first = ScrewdrivingArtifact.invocation(staged.steps[index]);
      final finalPass = ScrewdrivingArtifact.invocation(staged.steps[index + 4]);
      if (first == null || finalPass == null) throw "Staged generator lost an invocation";
      check(switch first {
        case Snug(snugJob, slot):
          slot == 2 && snugJob.fastening == staged.fastenings[index].name();
        case _:
          false;
      }, "Snug keeps the CAD cross order and its explicitly qualified slot");
      check(switch finalPass {
        case Final(name):
          name == staged.fastenings[index].name();
        case _:
          false;
      }, "Final references the corresponding snug job without duplicating supplies or qualification");
    }
    final missingPolicy = ScrewdrivingMission.generate(found, job, null, (_) -> 2);
    check(missingPolicy.steps.length == 0 && missingPolicy.diagnostics.hasErrors(),
      "Missing staged replacement policy produces named generation diagnostics before scene encoding");
    println('Screw staged generation: $count checks passed');
  }
  static function main():Void run();
}
