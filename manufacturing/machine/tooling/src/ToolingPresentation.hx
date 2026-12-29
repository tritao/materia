package materia.machine.tooling;

import materia.assembly.AssemblyDefinition;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.presentation.PresentationGeometry;
import materia.project.presentation.Procedures;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;

private typedef PlannedWithdrawal = {
  var report:SweptRemoval.RemovalReport;
  var directions:Array<{id:String, x:Float, y:Float, z:Float}>;
  var groups:Array<{id:String, members:Array<String>}>;
}

private typedef PlannedProcedure = {
  var id:String;
  var label:String;
  var semantic:Array<ProcedureStep>;
}

/** Adapts planner order and world withdrawal directions; the viewer never sorts the steps. */
class ToolingPresentation {
  public static function socket(plan:InsertPlatePlan,
      artifact:SceneArtifactData,
      review:InsertFixtureCad.InsertFixtureReview,
      retainedScrewVolume:Float):AssemblyPresentation {
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Tooling presentation requires an assembly";
    final result = SocketFixtureCad.presentation(plan,
      definition);
    final fingerprint = PresentationGeometry.fingerprint(artifact);
    final travel = review.removal.travelMm;
    final displacements = Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    for (direction in review.directions) {
      displacements.set(direction.id,
        AssemblyVector(direction.x * travel, direction.y * travel, direction.z * travel));
    }
    final rawOffsets = ToolingExplode.presentation(definition, "swept-removal", displacements).explode;
    final depths = Map<String, Int>();
    final visiting = Map<String, Bool>();
    function depth(id:String):Int {
      final known = depths.get(id);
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
    final offsets:Array<ExplodeOffset> = [for (offset in rawOffsets) {
      select: offset.select,
      direction: offset.direction,
      distance: offset.distance,
      stage: depth(offset.select.occurrence),
      source: offset.source
    }];
    final resultWithExplode:AssemblyPresentation = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: offsets,
      procedures: result.procedures
    };
    final release:Array<PartSelector> = [for (id in review.releaseBeforeTranslation) {
      occurrence: id, subtree: false
    }];
    final steps:Array<ProcedureStep> = [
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
      final matches = offsets.filter(offset -> offset.select.occurrence == id);
      if (matches.length != 1) throw 'Missing planned withdrawal "$id"';
      final offset = matches[0];
      steps.push({
        id: "withdraw-" + id,
        title: "Withdraw " + id,
        instruction: "Withdraw " + id + " along the checked straight path.",
        view: "assembled",
        highlight: [offset.select],
        action: Remove(offset.select,
          {
            path: [
              AssemblyVector(0, 0, 0),
              AssemblyVector(offset.direction.x * travel, offset.direction.y * travel, offset.direction.z * travel)
            ],
            evidence: Checked("swept-removal", Passed, fingerprint, materia.project.CanonicalJson.write(review.removal))
          })
      });
    }
    final disassembly:Procedure = {
      id: "demould",
      label: "Demould the socket fixture",
      kind: Disassembly,
      start: Assembled,
      steps: steps,
      source: Generated("swept-removal")
    };
    final rawAssembly = Procedures.reverse(disassembly, "assemble", "Assemble the socket fixture", []);
    final assembly:Procedure = {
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
    final procedures:Array<Procedure> = [disassembly, assembly];
    if (retainedScrewVolume
      <= review.removal.contactVolumeToleranceMm3) {
      throw "Negative control must have a measured obstruction";
    }
    final plate = plan.assembly.members[1].panel.id;
    final offset = offsets.filter(value -> value.select.occurrence == plate)[0];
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
              AssemblyVector(0, 0, 0),
              AssemblyVector(offset.direction.x * travel, offset.direction.y * travel, offset.direction.z * travel)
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
    final finalResult:AssemblyPresentation = {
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
    final result = Procedures.reverse(procedure, id, label, []);
    final steps:Array<ProcedureStep> = [for (step in result.steps) switch step.action {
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
      withdrawal:PlannedWithdrawal,
      procedureSpec:PlannedProcedure):AssemblyPresentation {
    final report = withdrawal.report;
    final directions = withdrawal.directions;
    final groups = withdrawal.groups;
    final id = procedureSpec.id;
    final label = procedureSpec.label;
    final semantic = procedureSpec.semantic;
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Tooling presentation requires an assembly";
    final fingerprint = PresentationGeometry.fingerprint(artifact);
    final travel = report.travelMm;
    final resolved = Map<String, Array<String>>();
    final deltas = Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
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
        deltas.set(part, AssemblyVector(direction.x * travel, direction.y * travel, direction.z * travel));
      }
    }
    final explode = ToolingExplode.presentation(definition, "swept-removal", deltas).explode;
    final depths = Map<String, Int>();
    final visiting = Map<String, Bool>();
    function depth(member:String):Int {
      final known = depths.get(member);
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
    final byPart = Map<String, Int>();
    for (oi in 0...explode.length) byPart.set(explode[oi].select.occurrence, oi);
    final steps = semantic.copy();
    for (member in report.removalOrder) {
      final parts = resolved.get(member);
      if (parts == null) throw "Missing checked tooling withdrawal direction: " + member;
      final motions:Array<PartMotion> = [];
      for (part in parts) {
        final offsetIndex = byPart.get(part);
        if (offsetIndex == null) throw "Missing tooling withdrawal offset: " + part;
        final existingOffset = explode[offsetIndex];
        final offset:ExplodeOffset = {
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
              AssemblyVector(0, 0, 0),
              AssemblyVector(offset.direction.x * offset.distance, offset.direction.y * offset.distance,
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
      final action:StepAction = if (motions.length == 0) Note else if (motions.length == 1) Remove(motions[0].select,
        motions[0].motion) else RemoveGroup(motions);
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
    final procedure:Procedure = {
      id: id,
      label: label,
      kind: Disassembly,
      start: Assembled,
      steps: steps,
      source: Generated("swept-removal")
    };
    final finalResult:AssemblyPresentation = {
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
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Box presentation requires an assembly definition";
    final result = planned(artifact,
      BoxMoldCad.presentation(plan, definition),
      {report: review.demolding, directions: review.demoldingMotions, groups: review.rigidGroups},
      {
        id: "demould",
        label: "Demould the box mould",
        semantic: [{
          id: "release-fixings",
          title: "Release tooling fixings",
          instruction: "Release loose fasteners and the declared adhesive bonds before straight withdrawal. EPS breakup is a manual operation.",
          highlight: [],
          action: Note
        }]
      });
    final finalResult:AssemblyPresentation = {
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
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Assembly presentation requires a definition";
    final displacements = Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    final installed = Map<String, Bool>();
    for (step in plan.steps) {
      for (id in step.memberIds) {
        if (installed.exists(id)) throw "Duplicate planned installation: " + id;
        installed.set(id, true);
        displacements.set(id, step.clearance);
      }
    }
    final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    // Reserved rendering reference, not a physical tooling installation.
    for (part in flat.occurrences) {
      if (part.id != "finished-casting"
        && !installed.exists(part.id)) {
        throw "Occurrence has no planned assembly operation: " + part.id;
      }
    }
    final offsets = ToolingExplode.presentation(definition, "assembly-plan", displacements).explode;
    final byPart = Map<String, ExplodeOffset>();
    for (offset in offsets) byPart.set(offset.select.occurrence, offset);
    final fingerprint = PresentationGeometry.fingerprint(artifact);
    final steps:Array<ProcedureStep> = [];
    for (planned in plan.steps) {
      final movements:Array<PartMotion> = [];
      for (id in planned.memberIds) {
        final offset = byPart.get(id);
        final clearance = offset == null ? AssemblyVector(0, 0, 0)
          : AssemblyVector(offset.direction.x * offset.distance,
          offset.direction.y * offset.distance,
          offset.direction.z * offset.distance);
        final evidence:MotionEvidence = switch planned.evidence.kind {
          case CheckedSweep:
            Checked("swept-removal", Passed, fingerprint, materia.project.CanonicalJson.write(planned.evidence));
          case ManualOperation:
            Illustrative;
          default:
            throw "Unknown planned assembly evidence";
        };
        movements.push({
          select: {occurrence: id, subtree: false},
          motion: {path: [AssemblyVector(0, 0, 0), clearance], evidence: evidence}
        });
      }
      final action:StepAction = if (movements.length == 0) Note else if (movements.length == 1)
        Install(movements[0].select,
        movements[0].motion) else InstallGroup(movements);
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
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Casting presentation requires an assembly definition";
    final result = planned(artifact,
      CastingMoldCad.presentation(plan, definition),
      {report: review.demolding, directions: review.demoldingMotions, groups: review.permanentGroups},
      {id: "demould", label: "Demould the casting mould", semantic: []});
    final procedure = result.procedures[0];
    final withdrawals = Map<String, ProcedureStep>();
    for (step in procedure.steps) withdrawals.set(step.id, step);
    final steps:Array<ProcedureStep> = [];
    // The planner has already ordered the semantic dependencies and withdrawals.
    for (plannedStep in review.demoldingSteps) {
      final withdrawal = withdrawals.get(plannedStep.id);
      if (withdrawal != null) {
        steps.push(withdrawal);
        continue;
      }
      final highlights:Array<PartSelector> = [];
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
        instruction: if (plannedStep.kind == CastingMoldCad.DemoldingStepKind.FlipToService)
          "Flip the cured casting using the qualified handling plan. This is a manual handling operation."
          else if (plannedStep.kind == CastingMoldCad.DemoldingStepKind.BreakoutEPS)
          "Break up and remove the sacrificial EPS through its declared opening after lifting the casting. This manual process requires qualification; no intact withdrawal is claimed."
          else if (plannedStep.kind == CastingMoldCad.DemoldingStepKind.ReleaseEPSBonds)
          "Release the declared EPS-to-bed or carrier bonds before rigid tooling withdrawal. Qualify this manual release process before pouring."
          else "Release the highlighted loose hardware and threaded protection before withdrawing tooling. This is a manual operation.",
        highlight: highlights,
        action: Note
      });
    }
    final updatedProcedure:Procedure = {
      id: procedure.id,
      label: procedure.label,
      kind: procedure.kind,
      start: procedure.start,
      steps: steps,
      source: procedure.source
    };
    final finalResult:AssemblyPresentation = {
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
