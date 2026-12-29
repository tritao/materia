package materia.machine.assembly;

import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.design.DesignRequirement;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Shared assembly, state, tolerance, and clearance context for `ServiceChecks.run`. */
typedef ServiceCheckContext = {
  flat:FlatAssembly,
  state:AssemblyState,
  posed:PosedParts,
  diagnostics:Diagnostics,
  overlapLimit:Float,
  runningGap:Null<Float>,
  rest:Map<String, Float>,
  ?allowed:(String, String) -> Float
}

private typedef ServiceRemovalSpec = {
  var id:String;
  var members:Array<String>;
  var steps:Array<ServiceStep>;
  var prerequisites:Array<String>;
  var pose:Array<{joint:String, value:Float}>;
}

/**
 * The service checks `AssemblyIntegrity` runs on the assembly's declared requirements:
 *
 * - `integrity.service.<id>` (`ServiceRemoval`): the removed members, taken along their steps with the prerequisites
 *   already off, clear every member that stays. The screws that hold the removed and the prerequisite members come off with
 *   them. The path is sampled every `STEP` mm (and at its end), with the running gap (at most `MAX_GAP`) against any member that is farther than
 *   the gap when the removal starts; members already in contact at the start (a flange on its seat) only may not interpenetrate.
 *   A sampled sweep: a sliver thinner than `STEP` can be missed.
 * - `integrity.drain.<id>` (`GuardedChannel`): a channel a cover protects states how it drains: the floor falls at least
 *   `MIN_FALL` and the bore the design names exists in the member that carries it, in material.
 */
class ServiceChecks {
  /** Distance between the sampled poses of a removal, mm. */
  public static inline final STEP:Float = 2.0;
  /**
   * The most clearance a removal path keeps from the members that were farther away when it starts, mm: a part is slid out of a fit (a cartridge out of
   * its clamp, a belt off its pulleys), so the running gap of the machine in operation does not apply: the path may touch what it passes, but not enter it.
   * Raise it to hold removal paths to a clearance (at most the check's running gap).
   */
  public static inline final MAX_GAP:Float = 0.0;
  /** Least fall of a channel floor toward its drain, mm per mm. */
  public static inline final MIN_FALL:Float = 0.01;

  public static function run(context:ServiceCheckContext, ?procedures:Array<String>):Void {
    final flat = context.flat;
    final diagnostics = context.diagnostics;
    if (procedures != null) {
      final known = Map<String, Bool>();
      for (requirement in flat.designRequirements) {
        if (requirement is ServiceRemoval(id, _, _, _, _)) {
          known.set(id, true);
        }
      }
      for (id in procedures) {
        if (!known.exists(id)) {
          diagnostics.error("integrity.service.selection", id,
            'Unknown service removal "$id"');
        }
      }
    }
    for (requirement in flat.designRequirements) {
      switch requirement {
        case ServiceRemoval(id, members, steps, prerequisites,
          pose) if (procedures == null || procedures.contains(id)):
          try removal(context, {
            id: id,
            members: members,
            steps: steps,
            prerequisites: prerequisites,
            pose: pose
          }) catch (error:Exception)
            diagnostics.error("integrity.service." + id, id,
            'Service removal "$id" could not be checked: ' + '$error');
        case GuardedChannel(id, channel, covers, drain):
          try channelDrain(context, id, channel, covers, drain) catch (error:Exception)
            diagnostics.error("integrity.drain." + id, id,
            'Guarded channel "$id" could not be checked: ' + '$error');
        case _:
      }
    }
  }

  static function removal(context:ServiceCheckContext, spec:ServiceRemovalSpec):Void {
    final flat = context.flat;
    final state = context.state;
    final posed = context.posed;
    final diagnostics = context.diagnostics;
    final overlapLimit = context.overlapLimit;
    final runningGap = context.runningGap;
    final rest = context.rest;
    final allowed = context.allowed;
    final id = spec.id;
    final members = spec.members;
    final steps = spec.steps;
    final prerequisites = spec.prerequisites;
    final pose = spec.pose;
    final code = "integrity.service." + id;
    if (members.length == 0 || steps.length == 0) throw "a removal needs members and at least one step";
    final known = Map<String, Bool>();
    for (member in flat.members) known.set(member.id, true);
    for (name in members.concat(prerequisites)) {
      if (!known.exists(name)) throw 'unknown member "$name"';
    }
    for (jointId => value in rest) state.setJoint(jointId, value);
    for (j in pose) state.setJoint(j.joint, j.value);
    state.forwardKinematics();
    // Members that are off: the prerequisites and every screw that holds a removed or prerequisite member.
    final away = Map<String, Bool>();
    for (name in prerequisites) away.set(name, true);
    final moving = Map<String, Bool>();
    for (name in members) moving.set(name, true);
    for (joint in flat.definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && joint.type == AssemblyJointType.Fixed) {
        final parentScrew = (flat.member(joint.parent) is materia.machine.standard.ScrewFastener);
        final childScrew = (flat.member(joint.child) is materia.machine.standard.ScrewFastener);
        if (childScrew && (away.exists(joint.parent) || moving.exists(joint.parent))) away.set(joint.child, true);
        if (parentScrew && (away.exists(joint.child) || moving.exists(joint.child))) away.set(joint.parent, true);
      }
    }
    for (name in members) away.remove(name);
    // Screws that hold a removed member to a member that stays are unscrewed: they were marked above via the removed member.
    final movers:Array<{id:String, part:Part, unnamed:materia.cad.Shape, box:PartBox, base:AssemblyFrame}> = [];
    final obstacles:Array<{id:String, part:Part, box:PartBox}> = [];
    final owned:Array<Part> = [];
    final ownedShapes:Array<materia.cad.Shape> = [];
    try {
      // Pre-compute step unit vectors and cumulative swept bounds so we only pose obstacles
      // that can possibly come near any mover along the entire removal path.
      final stepMeta:Array<{unit:Array<Float>, distance:Float, count:Int, origin:Array<Float>, end:Array<Float>}> = [];
      var curOff = [0.0, 0.0, 0.0];
      final minOff = [0.0, 0.0, 0.0];
      final maxOff = [0.0, 0.0, 0.0];
      for (step in steps) {
        final length = Math.sqrt(step.direction[0] * step.direction[0] + step.direction[1] * step.direction[1]
          + step.direction[2] * step.direction[2]);
        if (!(length > 1e-9) || !(step.distance > 0)) throw "a step needs a direction and a positive distance";
        final unit = [for (c in step.direction) c / length];
        final origin = curOff.copy();
        final end = [
          origin[0] + unit[0] * step.distance,
          origin[1] + unit[1] * step.distance,
          origin[2] + unit[2] * step.distance
        ];
        for (a in 0...3) {
          minOff[a] = Math.min(minOff[a], Math.min(origin[a], end[a]));
          maxOff[a] = Math.max(maxOff[a], Math.max(origin[a], end[a]));
        }
        stepMeta.push({
          unit: unit,
          distance: step.distance,
          count: Math.ceil(step.distance / STEP),
          origin: origin,
          end: end
        });
        curOff = end;
      }
      final gap = runningGap == null ? 0.0 : Math.min(runningGap, MAX_GAP);
      final pathMargin = Math.max(gap, 0.0) + PosedParts.APART_MARGIN;
      for (member in flat.members) {
        if (!moving.exists(member.id)) continue;
        final world = state.worldPose(member.id);
        final part = posed.posed(member.component, world);
        owned.push(part);
        final stripped = part.shape.cloneShape();
        stripped.setThreadedFaces([]);
        final unnamed = GeometryNamingPolicy.applyToShape(stripped, DisplayOnly);
        unnamed.key = null;
        ownedShapes.push(unnamed);
        movers.push({id: member.id, part: part, unnamed: unnamed, box: PosedParts.boxOf(part), base: world});
      }
      final moverFullSwept = [for (mover in movers) PartBox(mover.box.minX + minOff[0], mover.box.minY + minOff[1],
        mover.box.minZ + minOff[2],
        mover.box.maxX + maxOff[0], mover.box.maxY + maxOff[1], mover.box.maxZ + maxOff[2])];
      for (member in flat.members) {
        if (away.exists(member.id) || moving.exists(member.id)) continue;
        final world = state.worldPose(member.id);
        final approxBox = posed.box(member.component, world);
        var relevant = false;
        for (swept in moverFullSwept) {
          if (!PosedParts.apart(swept, approxBox, pathMargin)) {
            relevant = true;
            break;
          }
        }
        if (!relevant) continue;
        final part = posed.posed(member.component, world);
        owned.push(part);
        obstacles.push({id: member.id, part: part, box: PosedParts.boxOf(part)});
      }
      // Contacts at the start: those pairs are not held to the running gap.
      final touching = Map<String, Bool>();
      if (gap > 0) {
        for (mover in movers) {
          for (other in obstacles) {
            if (PosedParts.apart(mover.box, other.box, gap)) continue;
            if (mover.part.distance(other.part) < gap) touching.set(mover.id + "|" + other.id, true);
          }
        }
      }
      final blocked = Map<String, Bool>();
      var travelled = 0.0;
      for (sm in stepMeta) {
        final stepMargin = Math.max(gap, 0.0) + 1e-3;
        final moverObstacles:Array<Array<Int>> = [];
        for (mover in movers) {
          final swept = PartBox(mover.box.minX + Math.min(sm.origin[0], sm.end[0]),
            mover.box.minY + Math.min(sm.origin[1], sm.end[1]),
            mover.box.minZ + Math.min(sm.origin[2], sm.end[2]),
            mover.box.maxX + Math.max(sm.origin[0], sm.end[0]),
            mover.box.maxY + Math.max(sm.origin[1], sm.end[1]),
            mover.box.maxZ + Math.max(sm.origin[2], sm.end[2]));
          moverObstacles.push([for (oIdx in 0...obstacles.length)
            if (!PosedParts.apart(swept, obstacles[oIdx].box, stepMargin)) oIdx]);
        }
        // Build all candidate (shifted, obstacle) pairs for this step and evaluate volumes in one parallel batch.
        final batchShapes:Array<materia.cad.Shape> = [for (o in obstacles) o.part.shape];
        final stepOwned:Array<Part> = [];
        final checks:Array<{
          k:Int, d:Float, now:Array<Float>, moverId:String, otherId:String,
          otherIdx:Int, shiftedIdx:Int, margin:Float
        }> = [];
        final pairIndices:Array<Int> = [];
        {
          defer for (sp in stepOwned) sp.close();
          for (k in 1...sm.count + 1) {
            final d = Math.min(sm.distance, k * STEP);
            final now = [sm.origin[0] + sm.unit[0] * d, sm.origin[1] + sm.unit[1] * d, sm.origin[2] + sm.unit[2] * d];
            for (mIdx => mover in movers) {
              final candidates = moverObstacles[mIdx];
              if (candidates.length == 0) continue;
              final box = PartBox(mover.box.minX + now[0], mover.box.minY + now[1], mover.box.minZ + now[2],
                mover.box.maxX + now[0], mover.box.maxY + now[1], mover.box.maxZ + now[2]);
              var shiftedIdx = -1;
              for (oIdx in candidates) {
                final other = obstacles[oIdx];
                final key = mover.id + "|" + other.id;
                if (blocked.exists(key)) continue;
                final margin = touching.exists(key) ? 0.0 : gap;
                if (PosedParts.apart(box, other.box, Math.max(margin, 0.0))) continue;
                if (margin <= 0.0) {
                  final ox = Math.min(box.maxX, other.box.maxX) - Math.max(box.minX, other.box.minX);
                  final oy = Math.min(box.maxY, other.box.maxY) - Math.max(box.minY, other.box.minY);
                  final oz = Math.min(box.maxZ, other.box.maxZ) - Math.max(box.minZ, other.box.minZ);
                  if (ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8) continue;
                }
                if (shiftedIdx < 0) {
                  final s = mover.unnamed.translate(materia.cad.modeling.Vector(now[0], now[1], now[2]).native());
                  s.key = null;
                  final sp = Part(s);
                  stepOwned.push(sp);
                  shiftedIdx = batchShapes.length;
                  batchShapes.push(sp.shape);
                }
                pairIndices.push(shiftedIdx);
                pairIndices.push(oIdx);
                checks.push({
                  k: k, d: d, now: now, moverId: mover.id, otherId: other.id,
                  otherIdx: oIdx, shiftedIdx: shiftedIdx, margin: margin
                });
              }
            }
          }
          final vols = materia.cad.Shape.commonVolumeBatch(batchShapes, pairIndices);
          for (cIdx => c in checks) {
            final key = c.moverId + "|" + c.otherId;
            if (blocked.exists(key)) continue;
            final shared = vols[cIdx];
            final limit = allowed == null ? overlapLimit : allowed(c.moverId, c.otherId);
            var close = shared > limit;
            var measured = 0.0;
            if (!close && c.margin > 0) {
              measured = batchShapes[c.shiftedIdx].distance(batchShapes[c.otherIdx]);
              close = measured < c.margin;
            }
            if (!close) continue;
            blocked.set(key, true);
            diagnostics.error(code, c.otherId,
              'Removing ${c.moverId} (' + members.join(", ") + ') is blocked by ${c.otherId}: '
              + (shared > limit
              ? 'they share ${round(shared)} mm3'
              : 'only ${round(measured)} mm apart (running gap ${round(c.margin)} mm)')
              + ' after ${round(travelled + c.d)} mm of the path, at ${round(c.now[0])}, ${round(c.now[1])}, ${round(c.now[2])} from the installed position'
              + (prerequisites.length > 0 ? '; prerequisites off: ' + prerequisites.join(", ") : ""));
          }
        }
        travelled += sm.distance;
      }
    } catch (error:Exception) {
      for (shape in ownedShapes) shape.close();
      for (part in owned) part.close();
      for (jointId => value in rest) state.setJoint(jointId, value);
      throw error;
    }
    for (shape in ownedShapes) shape.close();
    for (part in owned) part.close();
    for (jointId => value in rest) state.setJoint(jointId, value);
    state.forwardKinematics();
  }

  static function channelDrain(context:ServiceCheckContext,
      id:String,
      channel:String, covers:Array<String>, drain:Array<ChannelDrain>):Void {
    final flat = context.flat;
    final state = context.state;
    final posed = context.posed;
    final diagnostics = context.diagnostics;
    final code = "integrity.drain." + id;
    final known = Map<String, Bool>();
    for (member in flat.members) known.set(member.id, true);
    if (!known.exists(channel)) throw 'unknown channel member "$channel"';
    for (cover in covers) {
      if (!known.exists(cover)) throw 'unknown cover member "$cover"';
    }
    if (drain.length == 0) {
      diagnostics.error(code, channel,
        'Channel $channel is guarded by ${covers.join(", ")} but declares no drain path to a chip/coolant drain');
      return;
    }
    for (path in drain) {
      final dx = path.low[0] - path.high[0];
      final dy = path.low[1] - path.high[1];
      final run = Math.sqrt(dx * dx + dy * dy);
      final fall = path.high[2] - path.low[2];
      if (!(fall > 0) || (run > 1e-9 && fall / run < MIN_FALL - 1e-12)) {
        diagnostics.error(code, channel,
          'The floor of $channel falls ${round(fall)} mm over ${round(run)} mm (${round(run > 0 ? 100 * fall / run : 0)} %): at least ${round(100 * MIN_FALL)} % is needed to carry chips and coolant to the drain');
      }
      if (!known.exists(path.drain)) throw 'unknown drain member "${path.drain}"';
      if (!(path.diameter > 0)
        || !(path.outletZ < path.low[2])) {
        throw "the drain needs a diameter and an outlet below the floor";
      }
      final drainPart = posed.posed(flat.member(path.drain), state.worldPose(path.drain));
      final box = PosedParts.boxOf(drainPart);
      final radius = path.diameter / 2;
      final bore = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(radius - 0.1, path.outletZ,
        path.low[2] - 0.2, path.low[0], path.low[1]));
      final wall = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(radius + 4, path.outletZ + 1,
        path.low[2] - 3, path.low[0], path.low[1]));
      final clear = PosedParts.commonVolume(bore, PosedParts.boxOf(bore), drainPart, box);
      final around = PosedParts.commonVolume(wall, PosedParts.boxOf(wall), drainPart, box);
      bore.close();
      wall.close();
      drainPart.close();
      if (clear > overlapLimitForBore()) {
        diagnostics.error(code, path.drain,
          'The drain bore (diameter ${round(path.diameter)} mm from z ${round(path.low[2])} down to ${round(path.outletZ)}) is blocked: ${round(clear)} mm3 of ${path.drain} stands in it');
      }
      else if (!(around > 1.0)) {
        diagnostics.error(code, path.drain,
          'No drain bore exists at (${round(path.low[0])}, ${round(path.low[1])}): ${path.drain} has no material around that axis, so there is no hole through it');
      }
    }
  }

  static inline function overlapLimitForBore():Float return 1.0;

  static function round(value:Float):Float return value.roundTo(3);
}
