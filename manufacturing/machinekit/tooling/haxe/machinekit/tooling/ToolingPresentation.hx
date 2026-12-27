package machinekit.tooling;

import materia.assembly.AssemblyDefinition;
import materia.presentation.AssemblyPresentation;
import projectkit.presentation.PresentationGeometry;
import projectkit.presentation.Procedures;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;

/** Adapts planner order and world withdrawal directions; the viewer never sorts the steps. */
class ToolingPresentation {
  public static function socket(plan:InsertPlatePlan,
      artifact:SceneArtifactData,
      review:InsertFixtureCad.InsertFixtureReview,
      retainedScrewVolume:Float):AssemblyPresentation {
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Tooling presentation requires an assembly";
    var result = SocketFixtureCad.presentation(plan,
      definition),
      fingerprint = PresentationGeometry.fingerprint(artifact);
    var travel = review.removal.travelMm,
      displacements = new Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    for (direction in review.directions) {
      displacements.set(direction.id,
        new AssemblyVector(direction.x * travel, direction.y * travel, direction.z * travel));
    }
    var rawOffsets = ToolingExplode.presentation(definition, "swept-removal", displacements).explode;
    var depths = new Map<String, Int>(), visiting = new Map<String, Bool>();
    function depth(id:String):Int {
      var known = depths.get(id);
      if (known != null) return known;
      if (visiting.exists(id)) throw "Cyclic tooling withdrawal dependencies";
      visiting.set(id, true);
      var value = 1;
      for (edge in review.removal.blocking) {
        if (edge.movingId == id) {
          value = Math.max(value,
            1 + depth(edge.blockerId)).toInt();
        }
      }
      visiting.remove(id);
      depths.set(id, value);
      return value;
    }
    var offsets:Array<ExplodeOffset> = [for (offset in rawOffsets) {
      select: offset.select,
      direction: offset.direction,
      distance: offset.distance,
      stage: depth(offset.select.occurrence),
      source: offset.source
    }];
    var resultWithExplode:AssemblyPresentation = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: offsets,
      procedures: result.procedures
    };
    var release:Array<PartSelector> = [for (id in review.releaseBeforeTranslation) {
      occurrence: id, subtree: false
    }];
    var steps:Array<ProcedureStep> = [
      {
        id: "cure",
        title: "Confirm cure and handling",
        view: "assembled",
        instruction: "Confirm cure and the required handling/process evidence before demoulding.",
        highlight: [],
        action: Note
      },
      {
        id: "release-threads",
        title: "Release the threaded fasteners",
        instruction: "Unscrew the highlighted fasteners before translating any tooling. Thread release is a manual operation.",
        highlight: release,
        action: Note
      }
    ];
    for (id in review.removal.removalOrder) {
      var matches = offsets.filter(offset -> offset.select.occurrence == id);
      if (matches.length != 1) throw 'Missing planned withdrawal "$id"';
      var offset = matches[0];
      steps.push({
        id: "withdraw-" + id,
        title: "Withdraw " + id,
        instruction: "Withdraw " + id + " along the checked straight path.",
        view: "assembled",
        highlight: [offset.select],
        action: Remove(offset.select,
          {
            path: [
              new AssemblyVector(0, 0, 0),
              new AssemblyVector(offset.direction.x * travel, offset.direction.y * travel, offset.direction.z * travel)
            ],
            evidence: Checked("swept-removal", Passed, fingerprint, materia.project.CanonicalJson.write(review.removal))
          })
      });
    }
    var disassembly:Procedure = {
      id: "demould",
      label: "Demould the socket fixture",
      kind: Disassembly,
      start: Assembled,
      steps: steps,
      source: Generated("swept-removal")
    };
    var rawAssembly = Procedures.reverse(disassembly, "assemble", "Assemble the socket fixture", []);
    var assembly:Procedure = {
      id: rawAssembly.id,
      label: rawAssembly.label,
      kind: rawAssembly.kind,
      start: rawAssembly.start,
      steps: [for (step in rawAssembly.steps) if (step.id == "release-threads") {
        id: step.id,
        title: "Complete threaded fixings",
        instruction: "Engage and tighten the threaded fixings to their approved specifications.",
        view: step.view,
        highlight: step.highlight,
        action: step.action
      } else if (step.id == "cure") {
        id: step.id,
        title: "Confirm tooling readiness",
        instruction: "Confirm the required closure, handling and process evidence before pouring.",
        view: step.view,
        highlight: step.highlight,
        action: step.action
      } else step],
      source: rawAssembly.source
    };
    var procedures:Array<Procedure> = [disassembly, assembly];
    if (retainedScrewVolume
      <= review.removal.contactVolumeToleranceMm3) {
      throw "Negative control must have a measured obstruction";
    }
    var plate = plan.assembly.members[1].panel.id,
      offset = offsets.filter(value -> value.select.occurrence == plate)[0];
    procedures.push({
      id: "screws-left-fitted",
      label: "Screws left fitted (negative control)",
      kind: Disassembly,
      start: Assembled,
      source: Generated("swept-removal"),
      steps: [{
        id: "blocked-plate",
        title: "Plate withdrawal is blocked",
        instruction: "The screw heads obstruct this withdrawal. Release the screws before removing the plate.",
        view: "socket-mounting",
        highlight: [offset.select],
        action: Remove(offset.select,
          {
            path: [
              new AssemblyVector(0, 0, 0),
              new AssemblyVector(offset.direction.x * travel, offset.direction.y * travel, offset.direction.z * travel)
            ],
            evidence: Checked("swept-removal",
              Failed,
              fingerprint,
              materia.project.CanonicalJson.write({
                retainedScrewIntersectionMm3: retainedScrewVolume,
                retained: review.releaseBeforeTranslation
              }))
          })
      }]
    });
    var finalResult:AssemblyPresentation = {
      schemaVersion: resultWithExplode.schemaVersion,
      definition: resultWithExplode.definition,
      defaultView: resultWithExplode.defaultView,
      views: resultWithExplode.views,
      explode: resultWithExplode.explode,
      procedures: procedures
    };
    materia.presentation.PresentationCodec.validate(definition, finalResult);
    return finalResult;
  }
  static function assemble(procedure:Procedure, id:String, label:String):Procedure {
    var result = Procedures.reverse(procedure, id, label, []);
    var steps:Array<ProcedureStep> = [for (step in result.steps) switch step.action {
      case Note:
        if (step.id.startsWith("release-")) {
          {
            id: step.id,
            title: "Secure tooling and protection",
            instruction: "Secure the declared fixings, bonds and threaded protection to the approved process before pouring.",
            view: step.view,
            highlight: step.highlight,
            action: step.action
          };
        } else if (step.id == "flip-to-service") {
          {
            id: step.id,
            title: "Set the assembly orientation",
            instruction: "Set the tooling assembly orientation using the approved handling plan.",
            view: step.view,
            highlight: step.highlight,
            action: step.action
          };
        } else if (step.id == "withdraw-cured-casting") {
          {
            id: step.id,
            title: "Confirm the casting setup",
            instruction: "Confirm the empty cavity and permanent insert setup before assembling the surrounding tooling.",
            view: step.view,
            highlight: step.highlight,
            action: step.action
          };
        } else {
          step;
        }
      case _:
        step;
    }];
    return {
      id: result.id,
      label: result.label,
      kind: result.kind,
      start: result.start,
      steps: steps,
      source: result.source
    };
  }

  /** Shared adapter for flat parts and rigid groups already verified together by SweptRemoval. */
  static function planned(artifact:SceneArtifactData,
      result:AssemblyPresentation,
      report:SweptRemoval.RemovalReport,
      directions:Array<{id:String, x:Float, y:Float, z:Float}>,
      groups:Array<{id:String, members:Array<String>}>,
      id:String,
      label:String,
      semantic:Array<ProcedureStep>):AssemblyPresentation {
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Tooling presentation requires an assembly";
    var fingerprint = PresentationGeometry.fingerprint(artifact), travel = report.travelMm;
    var resolved = new Map<String, Array<String>>(),
      deltas = new Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    for (direction in directions) {
      var parts = [direction.id];
      for (group in groups) {
        if (group.id == direction.id) parts = group.members.copy();
      }
      // The cured body is a check solid, not an occurrence in the tooling-only export.
      if (direction.id == "cured-casting" && !groups.any(group -> group.id == direction.id)) parts = [];
      resolved.set(direction.id, parts);
      for (part in parts) {
        if (deltas.exists(part)) throw "Tooling movement belongs to multiple checked groups: " + part;
        deltas.set(part, new AssemblyVector(direction.x * travel, direction.y * travel, direction.z * travel));
      }
    }
    var explode = ToolingExplode.presentation(definition, "swept-removal", deltas).explode;
    var depths = new Map<String, Int>(), visiting = new Map<String, Bool>();
    function depth(member:String):Int {
      var known = depths.get(member);
      if (known != null) return known;
      if (visiting.exists(member)) throw "Cyclic tooling withdrawal dependencies";
      visiting.set(member, true);
      var value = 1;
      for (edge in report.blocking) {
        if (edge.movingId == member) {
          value = Math.max(value,
            1 + depth(edge.blockerId)).toInt();
        }
      }
      visiting.remove(member);
      depths.set(member, value);
      return value;
    }
    var byPart = new Map<String, Int>();
    for (oi in 0...explode.length) byPart.set(explode[oi].select.occurrence, oi);
    var steps = semantic.copy();
    for (member in report.removalOrder) {
      var parts = resolved.get(member);
      if (parts == null) throw "Missing checked tooling withdrawal direction: " + member;
      var motions:Array<PartMotion> = [];
      for (part in parts) {
        var offsetIndex = byPart.get(part);
        if (offsetIndex == null) throw "Missing tooling withdrawal offset: " + part;
        var existingOffset = explode[offsetIndex];
        var offset:ExplodeOffset = {
          select: existingOffset.select,
          direction: existingOffset.direction,
          distance: existingOffset.distance,
          stage: depth(member),
          source: existingOffset.source
        };
        explode[offsetIndex] = offset;
        motions.push({
          select: offset.select,
          motion: {
            path: [
              new AssemblyVector(0, 0, 0),
              new AssemblyVector(offset.direction.x * offset.distance, offset.direction.y * offset.distance,
                offset.direction.z * offset.distance)
            ],
            evidence: Checked("swept-removal",
              Passed,
              fingerprint,
              materia.project.CanonicalJson.write({
                member: member,
                parts: parts,
                travelMm: travel,
                contactVolumeToleranceMm3: report.contactVolumeToleranceMm3,
                blockers: [for (edge in report.blocking) if (edge.movingId == member) edge.blockerId]
              }))
          }
        });
      }
      var action:StepAction = motions.length == 0 ? Note : motions.length == 1 ? Remove(motions[0].select,
        motions[0].motion) : RemoveGroup(motions);
      steps.push({
        id: "withdraw-" + member,
        title: "Withdraw " + member,
        instruction: motions.length == 0
          ? "Remove the cured casting after the surrounding tooling is released. The casting check solid is not included in this tooling scene."
          : "Withdraw the highlighted tooling together along the checked straight path.",
        highlight: [for (motion in motions) motion.select],
        action: action
      });
    }
    var procedure:Procedure = {
      id: id,
      label: label,
      kind: Disassembly,
      start: Assembled,
      steps: steps,
      source: Generated("swept-removal")
    };
    var finalResult:AssemblyPresentation = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: explode,
      procedures: [procedure, assemble(procedure, id + "-assembly", "Assemble tooling")]
    };
    materia.presentation.PresentationCodec.validate(definition, finalResult);
    return finalResult;
  }

  public static function box(plan:materia.tooling.casting.CastingMoldPlan,
      artifact:SceneArtifactData,
      review:BoxMoldCad.BoxMoldReview):AssemblyPresentation {
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Box presentation requires an assembly definition";
    var result = planned(artifact,
      BoxMoldCad.presentation(plan, definition),
      review.demolding,
      review.demoldingMotions,
      review.rigidGroups,
      "demould",
      "Demould the box mould",
      [{
        id: "release-fixings",
        title: "Release tooling fixings",
        instruction: "Release loose fasteners and the declared adhesive bonds before straight withdrawal. EPS breakup is a manual operation.",
        highlight: [],
        action: Note
      }]);
    var finalResult:AssemblyPresentation = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: result.explode,
      procedures: [result.procedures[0], assemblyProcedure(artifact, review.assemblyPlan)]
    };
    materia.presentation.PresentationCodec.validate(definition, finalResult);
    return finalResult;
  }

  /** Adapt the ordered manufacturing plan without inventing operations, dependencies or paths. */
  static function assemblyProcedure(artifact:SceneArtifactData,
      plan:materia.tooling.casting.MoldAssemblyPlanner.MoldAssemblyPlan):Procedure {
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Assembly presentation requires a definition";
    var displacements = new Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    var installed = new Map<String, Bool>();
    for (step in plan.steps) {
      for (id in step.memberIds) {
        if (installed.exists(id)) throw "Duplicate planned installation: " + id;
        installed.set(id, true);
        displacements.set(id, step.clearance);
      }
    }
    var flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    // Reserved rendering reference, not a physical tooling installation.
    for (part in flat.occurrences) {
      if (part.id != "finished-casting"
        && !installed.exists(part.id)) {
        throw "Occurrence has no planned assembly operation: " + part.id;
      }
    }
    var offsets = ToolingExplode.presentation(definition, "assembly-plan", displacements).explode;
    var byPart = new Map<String, ExplodeOffset>();
    for (offset in offsets) byPart.set(offset.select.occurrence, offset);
    var fingerprint = PresentationGeometry.fingerprint(artifact), steps:Array<ProcedureStep> = [];
    for (planned in plan.steps) {
      var movements:Array<PartMotion> = [];
      for (id in planned.memberIds) {
        var offset = byPart.get(id);
        var clearance = offset == null ? new AssemblyVector(0, 0, 0)
          : new AssemblyVector(offset.direction.x * offset.distance,
          offset.direction.y * offset.distance,
          offset.direction.z * offset.distance);
        var evidence:MotionEvidence = switch planned.evidence.kind {
          case CheckedSweep:
            Checked("swept-removal", Passed, fingerprint, materia.project.CanonicalJson.write(planned.evidence));
          case ManualOperation:
            Illustrative;
          default:
            throw "Unknown planned assembly evidence";
        };
        movements.push({
          select: {occurrence: id, subtree: false},
          motion: {path: [new AssemblyVector(0, 0, 0), clearance], evidence: evidence}
        });
      }
      var action:StepAction = movements.length == 0 ? Note : movements.length == 1 ? Install(movements[0].select,
        movements[0].motion) : InstallGroup(movements);
      steps.push({
        id: planned.id,
        title: planned.title,
        instruction: planned.instruction,
        highlight: [for (id in planned.highlightIds) {
          occurrence: id, subtree: false
        }],
        action: action
      });
    }
    return {
      id: "assemble",
      label: "Assemble the casting mould",
      kind: Assembly,
      start: Disassembled,
      steps: steps,
      source: Generated("assembly-plan")
    };
  }

  public static function casting(plan:materia.tooling.casting.CastingMoldPlan,
      artifact:SceneArtifactData,
      review:CastingMoldCad.CastingMoldReview):AssemblyPresentation {
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Casting presentation requires an assembly definition";
    var result = planned(artifact,
      CastingMoldCad.presentation(plan, definition),
      review.demolding,
      review.demoldingMotions,
      review.permanentGroups,
      "demould",
      "Demould the casting mould",
      []);
    var procedure = result.procedures[0], withdrawals = new Map<String, ProcedureStep>();
    for (step in procedure.steps) withdrawals.set(step.id, step);
    var steps:Array<ProcedureStep> = [];
    // The planner has already ordered the semantic dependencies and withdrawals.
    for (plannedStep in review.demoldingSteps) {
      var withdrawal = withdrawals.get(plannedStep.id);
      if (withdrawal != null) {
        steps.push(withdrawal);
        continue;
      }
      var highlights:Array<PartSelector> = [];
      for (member in plannedStep.memberIds) {
        if (member != "cured-casting") {
          highlights.push({
            occurrence: member,
            subtree: false
          });
        }
      }
      steps.push({
        id: plannedStep.id,
        title: plannedStep.id,
        instruction: plannedStep.kind == CastingMoldCad.DemoldingStepKind.FlipToService
          ? "Flip the cured casting using the qualified handling plan. This is a manual handling operation."
          : plannedStep.kind == CastingMoldCad.DemoldingStepKind.BreakoutEPS
          ? "Break up and remove the sacrificial EPS through its declared opening after lifting the casting. This manual process requires qualification; no intact withdrawal is claimed."
          : plannedStep.kind == CastingMoldCad.DemoldingStepKind.ReleaseEPSBonds
          ? "Release the declared EPS-to-bed or carrier bonds before rigid tooling withdrawal. Qualify this manual release process before pouring."
          : "Release the highlighted loose hardware and threaded protection before withdrawing tooling. This is a manual operation.",
        highlight: highlights,
        action: Note
      });
    }
    var updatedProcedure:Procedure = {
      id: procedure.id,
      label: procedure.label,
      kind: procedure.kind,
      start: procedure.start,
      steps: steps,
      source: procedure.source
    };
    var finalResult:AssemblyPresentation = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: result.explode,
      procedures: [updatedProcedure, assemblyProcedure(artifact, review.assemblyPlan)]
    };
    materia.presentation.PresentationCodec.validate(definition, finalResult);
    return finalResult;
  }

}
