package materia.machine.process.screwdriving;

import materia.cad.modeling.Vector;
import materia.machine.assembly.Diagnostics;
import materia.machine.screwdriving.Fastening;
import materia.machine.screwdriving.Fastenings;
import materia.machine.screwdriving.Fastenings.FasteningsResult;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;

/** The cell owns reach and clearance; the generator asks about every named connection. */
interface ScrewAccess {
  /** Why the bit and arm cannot approach, drive and retract at this connection, or null. */
  function problem(fastening:Fastening):Null<String>;
}

/** Fresh connections become presenter trips; a proved bolt circle is driven in cross order. */
class ScrewdrivingMission {

  function new(public final steps:Array<SceneArtifactMissionStep>, public final fastenings:Array<Fastening>,
      public final diagnostics:Diagnostics) {}
  public function require():Array<SceneArtifactMissionStep> {
    diagnostics.throwIfErrors();
    return steps;
  }

  /** The cell derives each qualified job and binds its actual supply; access failures prevent partial missions. */
  public static function generate(found:FasteningsResult,
      job:(Fastening) -> SceneScrew,
      ?access:ScrewAccess,
      ?snugSlot:(Fastening) -> Int):ScrewdrivingMission {
    if (found == null || job == null) throw "Screw mission needs current CAD connections and a qualified job author";
    final diagnostics = Diagnostics();
    for (item in found.diagnostics.items) diagnostics.add(item.severity, item.code, item.subject, item.message);
    final ordered = order(found.fastenings);
    final steps:Array<SceneArtifactMissionStep> = [];
    final identities:Map<String, Bool> = [];
    final screws:Map<String, Bool> = [];
    for (fastening in ordered) {
      final name = fastening.name();
      if (identities.exists(name)) {
        diagnostics.error("screw.duplicate",
          name, 'Fastening "$name" occurs more than once');
      }
      identities.set(name, true);
      if (access != null) {
        try {
          final problem = access.problem(fastening);
          if (problem != null) {
            diagnostics.error("screw.inaccessible",
              name,
              'Fastening "$name" cannot be driven: $problem');
          }
        } catch (error:Exception) diagnostics.error("screw.access",
          name, 'Fastening "$name" access check failed: $error');
      }
      try {
        final request = job(fastening);
        if (request == null || request.fastening != name) throw "Qualified job does not identify its source fastening";
        final supplies = [request.screw];
        final recovery = request.recovery;
        if (recovery != null) supplies.push(recovery.replacement.screw);
        for (body in supplies) {
          if (screws.exists(body)) throw 'Screw occurrence "$body" supplies more than one attempt or fastening';
          screws.set(body, true);
        }
        if (snugSlot == null) {
          steps.push({kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(request))]});
        }
        else {
          if (recovery == null) throw "Staged fastening needs an explicit replacement and reject policy";
          final slot = snugSlot(fastening);
          if (slot <= 0 || slot == request.slot) throw "Snug and final need distinct positive program slots";
          steps.push({kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Snug(request, slot))]});
        }
      } catch (error:Exception) diagnostics.error("screw.qualification",
        name,
        'Fastening "$name" has no qualified job: $error');
    }
    if (ordered.length == 0 && !diagnostics.hasErrors()) {
      diagnostics.error("screw.empty",
        "assembly",
        "The assembly has no driven fastenings");
    }
    if (snugSlot != null && !diagnostics.hasErrors()) {
      for (fastening in ordered) {
        steps.push({
          kind: "screw",
          extensions: [ScrewdrivingArtifact.screwExtension(Final(fastening.name()))]
        });
      }
    }
    return ScrewdrivingMission(diagnostics.hasErrors() ? [] : steps, ordered, diagnostics);
  }

  /** Stable source order outside circles; group only common members, direction and seat plane. */
  public static function order(found:Array<Fastening>):Array<Fastening> {
    final sorted = found.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.screw.member, b.screw.member));
    final groups:Array<Array<Fastening>> = [];
    for (fastening in sorted) {
      var group:Null<Array<Fastening>> = null;
      for (candidate in groups) {
        if (samePlane(candidate[0], fastening)) {
          group = candidate;
          break;
        }
      }
      if (group == null) {
        group = [];
        groups.push(group);
      }
      group.push(fastening);
    }
    final result:Array<Fastening> = [];
    for (group in groups) {
      for (fastening in crossOrder(group)) result.push(fastening);
    }
    return result;
  }
  static function samePlane(a:Fastening, b:Fastening):Bool {
    return a.clamped.member == b.clamped.member
      && a.threaded.member == b.threaded.member && a.frame.normal.dot(b.frame.normal) > 1 - 1e-9
      && Math.abs(b.frame.origin.subtract(a.frame.origin).dot(a.frame.normal)) <= Fastenings.TOLERANCE;
  }
  static function crossOrder(group:Array<Fastening>):Array<Fastening> {
    if (group.length < 4 || group.length % 2 != 0) return group;
    var center = Vector();
    for (fastening in group) center = center.add(fastening.frame.origin);
    center = center.scale(1.0 / group.length);
    final radius = group[0].frame.origin.subtract(center).length();
    if (radius <= Fastenings.TOLERANCE) return group;
    for (fastening in group) {
      if (Math.abs(fastening.frame.origin.subtract(center).length() - radius)
        > Fastenings.TOLERANCE) {
        return group;
      }
    }
    // Prove one opposite partner for every point. Equal radii alone do not
    // establish a cross pattern, and repeated points do not form a circle.
    final partners:Array<Int> = [];
    for (i in 0...group.length) {
      final a = group[i].frame.origin.subtract(center);
      var partner = -1;
      for (j in 0...group.length) {
        if (i != j) {
          final b = group[j].frame.origin.subtract(center);
          if (a.subtract(b).length() <= Fastenings.TOLERANCE) return group;
          if (a.add(b).length() <= Fastenings.TOLERANCE) {
            if (partner >= 0) return group;
            partner = j;
          }
        }
      }
      if (partner < 0) return group;
      partners.push(partner);
    }
    // Choose the lowest remaining member, then its proved opposite. Face
    // orientation cannot reverse this stable convention between rebuilds.
    final visited:Array<Bool> = [for (_ in group) false];
    final result:Array<Fastening> = [];
    for (i in 0...group.length) {
      if (!visited[i]) {
        final partner = partners[i];
        result.push(group[i]);
        result.push(group[partner]);
        visited[i] = true;
        visited[partner] = true;
      }
    }
    return result;
  }
}
