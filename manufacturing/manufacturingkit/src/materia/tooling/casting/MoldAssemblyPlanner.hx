package materia.tooling.casting;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CoreSupport.SupportHardwareKind;

enum abstract MoldAssemblyStepKind(String) to String {
  var Base = "base";
  var Panel = "panel";
  var Tooling = "tooling";
  var Steel = "steel";
  var Fastening = "fastening";
  var Protection = "protection";
  var Preparation = "preparation";
  var Ready = "ready";
}

enum abstract MoldAssemblyEvidenceKind(String) to String {
  var CheckedSweep = "checked-assembly-sweep";
  var ManualOperation = "manual-operation";
}

typedef MoldAssemblyEvidence = {
  var kind:MoldAssemblyEvidenceKind;
  var checkedMember:Null<String>;
  var blockers:Array<String>;
  var travelMm:Float;
  var toleranceMm3:Float;
}

typedef MoldAssemblyStep = {
  var id:String;
  var kind:MoldAssemblyStepKind;
  var title:String;
  var instruction:String;
  var memberIds:Array<String>;
  var highlightIds:Array<String>;
  var dependsOn:Array<String>;
  /** World displacement from the fitted position to the approach position. Manual steps have no invented path. */
  var clearance:AssemblyVector;
  var evidence:MoldAssemblyEvidence;
}

typedef MoldAssemblyPlan = {
  var steps:Array<MoldAssemblyStep>;
}

/** Neutral manufacturing plan. CAD supplies checked sweeps; presentations only adapt this explicit record. */
class MoldAssemblyPlanner {
  public static function build(p:CastingMoldPlan,
      sweep:ToolingSweepReport,
      motions:Array<{id:String, x:Float, y:Float, z:Float}>,
      groups:Array<{id:String, members:Array<String>}>):MoldAssemblyPlan {
    final steps:Array<MoldAssemblyStep> = [], owner = Map<String, MoldAssemblyStep>();
    final groupMap = Map<String, Array<String>>();
    for (group in groups) {
      if (groupMap.exists(group.id)) throw "Duplicate assembly group: " + group.id;
      groupMap.set(group.id, group.members);
    }
    function leaves(id:String, visiting:Array<String>):Array<String> {
      if (visiting.contains(id)) throw "Cyclic assembly group: " + id;
      final members = groupMap.get(id);
      if (members == null) return [id];
      var result:Array<String> = [];
      for (member in members) result = result.concat(leaves(member, visiting.concat([id])));
      return result;
    }
    function add(step:MoldAssemblyStep):Void {
      for (member in step.memberIds) {
        if (owner.exists(member)) throw "Duplicate assembly operation: " + member;
        owner.set(member, step);
      }
      steps.push(step);
    }
    function manual(id:String,
        kind:MoldAssemblyStepKind, members:Array<String>, title:String, instruction:String):MoldAssemblyStep {
      final step:MoldAssemblyStep = {
        id: id,
        kind: kind,
        title: title,
        instruction: instruction,
        memberIds: members,
        highlightIds: members.copy(),
        dependsOn: [],
        clearance: AssemblyVector(0, 0, 0),
        evidence: {kind: ManualOperation, checkedMember: null, blockers: [], travelMm: 0, toleranceMm3: 0}
      };
      add(step);
      return step;
    }
    function operation(member:String):MoldAssemblyStep {
      final step = owner.get(member);
      if (step == null) throw "Missing explicit assembly operation: " + member;
      return step;
    }
    function requires(step:MoldAssemblyStep, dependency:MoldAssemblyStep):Void {
      if (step != dependency && !step.dependsOn.contains(dependency.id)) step.dependsOn.push(dependency.id);
    }
    function after(member:String, support:String):Void requires(operation(member), operation(support));
    function replaceStep(old:MoldAssemblyStep, next:MoldAssemblyStep):MoldAssemblyStep {
      final index = steps.indexOf(old);
      if (index >= 0) steps[index] = next;
      for (member in next.memberIds) owner.set(member, next);
      return next;
    }
    final byMotion = Map<String, MoldAssemblyStep>();
    for (id in sweep.assemblyOrder) {
      final matches = motions.filter(m -> m.id == id);
      if (matches.length != 1) throw "Missing or duplicate checked assembly motion: " + id;
      final motion = matches[0], members = leaves(id, []);
      if (members.length == 0) throw "Empty assembly movement: " + id;
      final step:MoldAssemblyStep = {
        id: "install-" + id,
        kind: Tooling,
        title: "Install " + id,
        instruction: "Install the highlighted tooling along its checked assembly approach.",
        memberIds: members,
        highlightIds: members.copy(),
        dependsOn: [],
        clearance: AssemblyVector(motion.x * sweep.travelMm, motion.y * sweep.travelMm, motion.z * sweep.travelMm),
        evidence: {
          kind: CheckedSweep,
          checkedMember: id,
          blockers: [for (edge in sweep.blocking) if (edge.movingId == id) edge.blockerId],
          travelMm: sweep.travelMm,
          toleranceMm3: sweep.contactVolumeToleranceMm3
        }
      };
      add(step);
      byMotion.set(id, step);
    }
    for (edge in sweep.blocking) {
      final before = byMotion.get(edge.movingId), later = byMotion.get(edge.blockerId);
      if (before == null || later == null) throw "Unknown checked assembly dependency";
      requires(later, before);
    }
    final base = p.panels.members[0].panel.id;
    for (panel in p.panels.members.concat(p.supportPanels)) {
      final current = operation(panel.panel.id);
      replaceStep(current, {
        id: current.id,
        kind: Panel,
        title: current.title,
        instruction: current.instruction,
        memberIds: current.memberIds,
        highlightIds: current.highlightIds,
        dependsOn: current.dependsOn,
        clearance: current.clearance,
        evidence: current.evidence
      });
    }
    final baseStep = operation(base);
    replaceStep(baseStep, {
      id: baseStep.id,
      kind: Base,
      title: baseStep.title,
      instruction: baseStep.instruction,
      memberIds: baseStep.memberIds,
      highlightIds: baseStep.highlightIds,
      dependsOn: baseStep.dependsOn,
      clearance: baseStep.clearance,
      evidence: baseStep.evidence
    });
    final prepare = manual("prepare-base",
      Preparation,
      [],
      "Prepare the mould base",
      "Prepare the locating tooling and apply the specified release system. Keep insert bonding faces uncoated.");
    requires(prepare, operation(base));
    for (step in steps) {
      if (step != prepare && step != operation(base)) requires(step, prepare);
    }
    // The CAD producer expands these declared fasteners using the same occurrence contract.
    for (hardware in p.hardware) {
      if (!owner.exists(hardware.id)) {
        final protection = hardware.kind == BoreMask || hardware.kind == BorePlug;
        manual("fit-" + hardware.id,
          protection ? Protection : Fastening,
          ToolingHardwareMembers.of(hardware.id, hardware.kind),
          (protection ? "Protect bore with " : "Fit and secure ") + hardware.id,
          protection ? "Fit the declared bore protection using the tooling instructions. This is a manual operation."
          : "Fit and secure this fastener set after its joined members are located. This is a manual operation.");
      }
    }
    final attachments = Map<String, Array<String>>();
    function attach(id:String, parts:Array<String>):Void {
      var known = attachments.get(id);
      if (known == null) {
        known = [];
        attachments.set(id, known);
      }
      for (part in parts) {
        if (!known.contains(part)) known.push(part);
      }
    }
    for (hardware in p.hardware) {
      if (hardware.attachmentIds != null) attach(hardware.id, hardware.attachmentIds);
    }
    for (fixture in p.fixtures) {
      final insert = DatumFixtures.memberId(p, fixture.insertId), steel = operation(insert);
      final support = switch fixture.support {
        case OnPanel(id):
          id;
        case OnDatum(volume, _, _):
          volume.id;
      };
      final steelStep = replaceStep(steel, {
        id: steel.id,
        kind: Steel,
        title: "Place steel insert " + fixture.insertId,
        instruction: "Locate the steel insert on its highlighted support and align its receiving holes before securing it.",
        memberIds: steel.memberIds,
        highlightIds: steel.highlightIds,
        dependsOn: steel.dependsOn,
        clearance: steel.clearance,
        evidence: steel.evidence
      });
      steelStep.highlightIds.push(support);
      after(insert, support);
      if (fixture.support is OnDatum(volume, _, location)) {
        for (pin in [location.primaryId, location.secondaryId]) {
          attach(pin, [base, volume.id]);
          after(insert, pin);
        }
      }
      for (fixing in fixture.fixings) {
        attach(fixing.hardwareId, [insert, fixing.panelId]);
        final plug = DatumFixtures.plugId(p, fixture.insertId, fixing.sourceHoleId);
        if (owner.exists(plug)) attach(plug, [insert]);
      }
      for (mask in fixture.boreMasks) {
        attach(mask.hardwareId, [insert]);
        if (mask.farEndId != null) attach(mask.farEndId, [insert]);
      }
    }
    for (hardware in p.hardware) {
      final joined = attachments.get(hardware.id);
      if (joined == null || joined.length == 0) throw "Missing hardware attachment relationship: " + hardware.id;
      final step = operation(hardware.id);
      for (part in joined) {
        after(hardware.id, part);
        if (!step.highlightIds.contains(part)) step.highlightIds.push(part);
      }
    }
    for (core in p.cores) {
      operation(core.id);
      for (panel in core.support.panelIds) after(core.id, panel);
      if (core.support.foot != null) {
        final foot = materia.tooling.ToolingIds.derive("", core.id, "-foot");
        if (!owner.exists(foot)) {
          manual("bond-" + foot,
            Tooling,
            [foot],
            "Bond the locating foot",
            "Bond and locate the declared EPS foot before installing its core. This is a manual operation.");
        }
        after(foot, base);
        after(core.id, foot);
      }
    }
    for (former in p.formers) operation(former.volume.id);
    for (insert in p.document.input.inserts) operation(DatumFixtures.memberId(p, insert.id));
    for (hardware in p.hardware) {
      for (member in ToolingHardwareMembers.of(hardware.id,
        hardware.kind)) {
        operation(member);
      }
    }
    // Every operation starts from the supported base, rather than a floating initial scene.
    for (step in steps) {
      if (step != prepare && step != operation(base)) requires(step, prepare);
    }
    final ready = manual("ready-to-pour",
      Ready,
      [],
      "Confirm tooling readiness",
      "Verify insert locations, fixings, bore protection and completed box closure before pouring.");
    for (step in steps) {
      if (step != ready) requires(ready, step);
    }
    return {steps: order(steps)};
  }

  /** Deterministic dependency order, preferring accessible box construction and promptly securing located parts. */
  public static function order(steps:Array<MoldAssemblyStep>):Array<MoldAssemblyStep> {
    final byId = Map<String, MoldAssemblyStep>();
    for (step in steps) {
      if (byId.exists(step.id)) throw "Duplicate assembly step: " + step.id;
      byId.set(step.id, step);
    }
    for (step in steps) {
      for (id in step.dependsOn) {
        if (!byId.exists(id)) throw "Unknown assembly dependency: " + id;
      }
    }
    function rank(kind:MoldAssemblyStepKind):Int return switch kind {
      case Base, Preparation:
        0;
      case Fastening, Protection:
        1;
      case Panel:
        2;
      case Tooling:
        3;
      case Steel:
        4;
      case Ready:
        5;
      default:
        throw "Unknown assembly step kind";
    };
    final pending = steps.copy();
    pending.sort((a, b) -> {
      final difference = rank(a.kind) - rank(b.kind);
      return difference == 0 ? std.Comparison.compare(a.id, b.id) : difference;
    });
    final done = Map<String, Bool>();
    final result:Array<MoldAssemblyStep> = [];
    while (result.length < steps.length) {
      var next:Null<MoldAssemblyStep> = null;
      for (step in pending) {
        if (!done.exists(step.id)) {
          var ready = true;
          for (id in step.dependsOn) {
            if (!done.exists(id)) ready = false;
          }
          if (ready) {
            next = step;
            break;
          }
        }
      }
      if (next == null) {
        throw "Cyclic assembly dependencies: "
          + [for (step in pending) if (!done.exists(step.id)) step.id].join(", ");
      }
      done.set(next.id, true);
      result.push(next);
    }
    return result;
  }
}
