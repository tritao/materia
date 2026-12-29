package materia.machine.tooling;

import materia.project.FileAccess;
import materia.tooling.casting.CastingMoldPlanner;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.PosedParts;
import materia.machine.component.Solids;
import materia.machine.tooling.CastingMoldCad.CastingMoldReview;
import materia.machine.tooling.CastingMoldCad.DemoldingStepKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CoreSupport.SupportHardwareKind;

enum abstract MoldPlaybackPhase(String) to String {
  var Assembly = "assembly";
  var Demolding = "demolding";
}

enum abstract MoldPlaybackAction(String) to String {
  var Install = "install";
  var Confirm = "confirm";
  var FitLooseHardware = "fit-loose-hardware";
  var ReleaseLooseHardware = "release-hardware";
  var WithdrawMember = "withdraw";
  var ReorientCasting = "flip-to-service";
  var ReleaseCoreBonds = "release-eps-bonds";
  var BreakoutCore = "breakout-eps";
}

typedef MoldPlaybackFrame = {
  var phase:MoldPlaybackPhase;
  var stepId:String;
  var action:MoldPlaybackAction;
  var activeMemberIds:Array<String>;
  var visibleMemberIds:Array<String>;
  var castingPose:AssemblyFrame;
  var status:ToolingCheckStatus;
}

/** Static snapshots of checked steps, never a new motion/adhesion/flip simulation. */
class MoldPlayback {
  public static function frames(p:CastingMoldPlan,
      review:CastingMoldReview, memberIds:Array<String>):Array<MoldPlaybackFrame> {
    if (review.fingerprint != CastingMoldPlanner.fingerprint(p)) throw "Stale playback review";
    final ids = memberIds.copy();
    std.Comparison.sort(ids);
    final groups = Map<String, Array<String>>();
    for (group in review.permanentGroups.concat(review.assemblyGroups)) {
      if (groups.exists(group.id)) throw "Duplicate playback group";
      groups.set(group.id, group.members.copy());
    }
    // Assembly steps already name their leaf parts, so an assembly-only group may never reach expand().
    // Validate the complete group graph before playback, including groups absent from demolding steps.
    final checkedGroups = Map<String, Bool>();
    function validateGroup(id:String, path:Array<String>):Void {
      if (path.contains(id)) throw "Cyclic playback group: " + path.concat([id]).join(" -> ");
      if (checkedGroups.exists(id)) return;
      final members = groups.get(id);
      if (members == null) return;
      for (child in members) validateGroup(child, path.concat([id]));
      checkedGroups.set(id, true);
    }
    for (id in groups.keys()) validateGroup(id, []);
    final hardware = [for (h in p.hardware) h.id];
    function expand(id:String, path:Array<String>):Array<String> {
      if (path.contains(id)) throw "Cyclic playback group: " + path.concat([id]).join(" -> ");
      if (id == "cured-casting") return [id];
      final group = groups.get(id);
      final out:Array<String> = [];
      if (group != null) {
        for (child in group) {
          for (part in expand(child, path.concat([id]))) {
            if (!out.contains(part)) out.push(part);
          }
        }
      } else if (hardware.contains(id)) {
        for (part in ids) {
          if (part == id || part.startsWith(id + "-")) out.push(part);
        }
      } else if (ids.contains(id)) out.push(id);
      if (out.length == 0) throw "Unknown playback member: " + id;
      std.Comparison.sort(out);
      return out;
    }
    final visible = Map<String, Bool>();
    final result:Array<MoldPlaybackFrame> = [];
    var pose = F.identity();
    function snapshot(phase:MoldPlaybackPhase,
        step:String,
        action:MoldPlaybackAction,
        active:Array<String>,
        status:ToolingCheckStatus):Void {
      final present = [for (id in visible.keys()) id];
      std.Comparison.sort(present);
      active = active.copy();
      std.Comparison.sort(active);
      result.push({
        phase: phase,
        stepId: step,
        action: action,
        activeMemberIds: active,
        visibleMemberIds: present,
        castingPose: F.compose(F.identity(), pose),
        status: status
      });
    }
    for (step in review.assemblyPlan.steps) {
      final active = step.memberIds.copy();
      for (part in active) {
        if (!ids.contains(part)) throw "Unknown playback member: " + part;
        if (visible.exists(part)) throw "Assembly playback installs a member twice: " + part;
        visible.set(part, true);
      }
      final checked = step.evidence.kind
        == materia.tooling.casting.MoldAssemblyPlanner.MoldAssemblyEvidenceKind.CheckedSweep;
      final action = if (active.length
        == 0) MoldPlaybackAction.Confirm else if (checked) MoldPlaybackAction.Install
        else MoldPlaybackAction.FitLooseHardware;
      snapshot(MoldPlaybackPhase.Assembly,
        step.id,
        action,
        active,
        checked ? ToolingCheckStatus.Pass : ToolingCheckStatus.Pending);
    }
    for (id in ids) {
      if (!visible.exists(id)) throw "Assembly playback has no installation step for " + id;
    }
    // Steel is now represented by the single cured resin/steel solid.
    for (i in p.document.input.inserts) visible.remove(materia.tooling.casting.DatumFixtures.memberId(p, i.id));
    for (anchor in CastingMoldCad.anchorComponents(p)) visible.remove(anchor.id);
    visible.set("cured-casting", true);
    for (step in review.demoldingSteps) {
      final active:Array<String> = [];
      for (id in step.memberIds) {
        for (part in expand(id, [])) {
          if (!active.contains(part)) active.push(part);
        }
      }
      if (step.kind == DemoldingStepKind.FlipToService) pose = F.compose(pose, p.handling.moldToService);
      else if (step.kind == DemoldingStepKind.Withdraw && active.contains("cured-casting")) {
        final motion = review.demoldingMotions.filter(m -> m.id == "cured-casting");
        if (motion.length != 1) throw "Missing cured-casting playback motion";
        final v = motion[0];
        final travel = review.demolding.travelMm;
        pose = F.translation(v.x * travel, v.y * travel, v.z * travel);
      } else if (step.kind != DemoldingStepKind.ReleaseEPSBonds) {
        for (id in active) {
          if (!visible.exists(id)) throw "Demolding playback withdraws a missing member: " + id;
          visible.remove(id);
        }
      }
      final action:MoldPlaybackAction = switch (step.kind) {
        case DemoldingStepKind.ReleaseHardware:
          MoldPlaybackAction.ReleaseLooseHardware;
        case DemoldingStepKind.Withdraw:
          MoldPlaybackAction.WithdrawMember;
        case DemoldingStepKind.FlipToService:
          MoldPlaybackAction.ReorientCasting;
        case DemoldingStepKind.ReleaseEPSBonds:
          MoldPlaybackAction.ReleaseCoreBonds;
        case DemoldingStepKind.BreakoutEPS:
          MoldPlaybackAction.BreakoutCore;
        default:
          throw "Unsupported demolding playback step";
      };
      snapshot(MoldPlaybackPhase.Demolding, step.id, action, active, step.status);
    }
    return result;
  }

  static function cured(p:CastingMoldPlan, pose:AssemblyFrame):Part {
    final owned:Array<Part> = [];
    return Solids.building(owned, parts -> {
      parts.push(CastingMoldCad.source(p));
      for (i in p.document.input.inserts) parts.push(CastingMoldCad.steel(p, i.id));
      final body = Solids.union(parts);
      parts.push(body);
      final world = PosedParts.moved(body, pose);
      body.close();
      return world;
    });
  }

  /** Static presentation scenes have no collision proxies or dynamics. Exact validation
   * lives in the fingerprint-bound CAD review, not approximate viewer boxes.
   */
  public static function scene(parts:Array<SceneArtifactPart>,
      id:String,
      frame:MoldPlaybackFrame,
      liftedEPS:Array<String>):materia.project.SceneArtifact.SceneArtifactData {
    return {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: {
        schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
        id: id,
        lengthUnit: "mm",
        definitions: [for (part in parts) {
          id: part.id, connectors: [], collisionHulls: []
        }],
        occurrences: [for (part in parts) {
          id: part.id,
          definition: part.id,
          initialPose: frame.phase == Demolding && liftedEPS.contains(part.id) ? F.compose(F.identity(),
            frame.castingPose) : F.identity(), grounded: true
        }],
        joints: []
      }
    };
  }

  public static function write(p:CastingMoldPlan, review:CastingMoldReview, dir:String):Array<MoldPlaybackFrame> {
    if (review.fingerprint != CastingMoldPlanner.fingerprint(p)) throw "Stale playback review";
    final assembly = CastingMoldCad.assembly(p);
    final members = assembly.components();
    final poses = assembly.solvedPoses();
    final sequence = frames(p, review, [for (m in members) m.id]);
    final cache = Map<String, SceneArtifactPart>();
    final posed = PosedParts();
    defer posed.close();
    for (m in members) {
      final pose = poses.get(m.id);
      if (pose == null) throw 'Missing solved pose for "${m.id}"';
      final world = posed.posed(m.component, pose);
      cache.set(m.id, AssemblyPreview.part(m.id, m.component.designation, world, m.component.materialId));
    }
    final liftedEPS = [for (core in p.cores) if (core.support.breakoutAfterLift)
      for (id in materia.tooling.casting.MoldCores.assemblyMembers(core)) id];
    final castCache = Map<String, SceneArtifactPart>();
    final folder = dir + "/sequence";
    ToolingFiles.directory(folder);
    final records:Array<{file:String, frame:MoldPlaybackFrame}> = [];
    var index = 0;
    final instructions = [
      "# Assembly and demolding playback",
      "",
      "Visual-only snapshots of checked orders. Collision proxies/dynamics are disabled; exact collision and removal evidence is in review.json. These scenes do not simulate glue release, EPS breakup, handling or flip trajectories.",
      "Loose fixing installation/release and lifting qualifications retain their pending status. Casting withdrawal is shown at the checked clearance distance.",
      ""
    ];
    for (frame in sequence) {
      final parts:Array<SceneArtifactPart> = [];
      for (id in frame.visibleMemberIds) {
        if (id != "cured-casting") {
          final cached = cache.get(id);
          if (cached != null) parts.push(cached);
          continue;
        }
        final key = ToolingCodec.canonical(frame.castingPose);
        var part = castCache.get(key);
        if (part == null) {
          final center = p.handling.centerOfMassMoldMm;
          final worldCenter = F.transformPoint(frame.castingPose, center.x, center.y, center.z);
          final mass = materia.machine.component.MassProperties(p.handling.castingMassKg,
            materia.cad.modeling.Vector(worldCenter.x, worldCenter.y, worldCenter.z),
            materia.machine.component.MassProperties.MassSource.Declared);
          final basePart = AssemblyPreview.part(id,
            "Cured casting and embedded steel",
            cured(p, frame.castingPose),
            "mineral-cast",
            {massProperties: mass});
          // Composite inertia is not inferred from uniform-density display geometry.
          part = {
            id: basePart.id,
            name: basePart.name,
            closed: basePart.closed,
            comparisonTarget: basePart.comparisonTarget,
            red: basePart.red,
            green: basePart.green,
            blue: basePart.blue,
            appearance: basePart.appearance,
            materialId: basePart.materialId,
            materialDensity: basePart.materialDensity,
            materialSpec: basePart.materialSpec,
            volume: basePart.volume,
            centerOfMass: basePart.centerOfMass,
            inertia: null,
            physicalMassKg: basePart.physicalMassKg,
            physicalMassDeclared: basePart.physicalMassDeclared,
            physicalInertiaKgM2: null,
            vertexCount: basePart.vertexCount,
            indexCount: basePart.indexCount,
            vertices: basePart.vertices,
            normals: basePart.normals,
            indices: basePart.indices,
            edgeSegments: basePart.edgeSegments,
            edgeIds: basePart.edgeIds,
            faceRanges: basePart.faceRanges,
            faceDescriptors: basePart.faceDescriptors,
            threads: basePart.threads,
            details: basePart.details
          };
          castCache.set(key, part);
        }
        parts.push(part);
      }
      final filename = (frame.phase:String) + "-" + '${++index}'.padStart(3, "0") + ".mtrg";
      FileAccess.write(folder + "/" + filename,
        SceneArtifact.encode(scene(parts, "playback-" + index, frame, liftedEPS)));
      records.push({file: "sequence/" + filename, frame: frame});
      instructions.push("- [" + filename + "](" + filename + "): " + frame.stepId + " (" + frame.status + ")");
    }
    FileAccess.writeText(dir + "/sequence-playback.json",
      ToolingCodec.canonical({
        version: 1,
        sourceFingerprint: review.fingerprint,
        limitation: "Static checked-order snapshots. Loose hardware, bond release, EPS breakup and lifting/flip qualification remain manual/pending. No new trajectory simulation.",
        frames: records
      }) + "\n");
    FileAccess.writeText(folder + "/README.md", instructions.join("\n") + "\n");
    return sequence;
  }
}
