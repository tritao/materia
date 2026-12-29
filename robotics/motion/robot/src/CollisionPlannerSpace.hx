package materia.motion.robot;

import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionMargins;
import materia.collision.kinematics.ModelBodies;
import materia.kinematics.MotionReach;
import materia.motion.planner.BoxClearanceSpace;

private struct PendingCollisionEdge {
  public final edge:Int;
  public final a:Array<Float>;
  public final b:Array<Float>;
  public final depth:Int;
}

/**
 * A `PlannerSpace` over a materia-collision world (COLLISION.md CL-D5, CL-D7):
 * a model's bodies in a built description, checked against the world with
 * `margins` (the safety margins plus the planner's slack).
 *
 * An edge is clear when its midpoint is clear with each body inflated by its
 * `MotionReach` bound over half the edge's per-joint travel: then no point
 * of any body comes closer along the whole edge. Otherwise it is halved, to
 * `depthLimit`; an edge whose midpoint collides as it is, or that is still
 * open at the limit, is blocked. Each bounded batch of pending intervals
 * uses one native call for the inflated checks and one for flagged
 * midpoints as they are.
 *
 * The same inflated check proves a whole box of configurations clear: every
 * configuration within the per-joint travel of the centre stays inside the
 * inflated bodies (`boxesClear`).
 */
class CollisionPlannerSpace implements BoxClearanceSpace {
  /** Bound world-pose buffers and visit deep halves before expanding every edge. */
  static inline final EDGE_BATCH_STATES:Int = 64;
  static inline final MAX_BATCH_POSES = 8388608;
  public final reach:MotionReach;
  public var depthLimit:Int = 14;
  /** Preserve the independent-bound path for diagnostics and backends without rigid interval queries. */
  public var certifyRigidMotion:Bool = true;
  final rigidGroups:Array<Int>;
  final rigidWorld:Null<materia.collision.RigidMotionCollisionWorld>;
  /** Remove common ancestor motion only with the model's conservative pair certificate. */
  public var certifyRelativeMotion:Bool = true;
  final relativeWorld:Null<materia.collision.RelativeMotionCollisionWorld>;
  final relativePairs:Array<Int> = [];
  final relativeCoefficients:Array<Array<Float>> = [];
  final relativeBuffer:Array<Float> = [];
  final bodyLower:Array<Float>;
  final bodyUpper:Array<Float>;
  /** Per described body of the model (`bodies.all()` order): its model body and radius about its frame. */
  final modelBody:Array<Int> = [];
  final radius:Array<Float> = [];
  // Native queries consume these synchronously. Retain their capacity across
  // RRT edges instead of reallocating full-world pose arrays at every halving.
  final poseBuffer:Array<Float> = [];
  final inflationBuffer:Array<Float> = [];
  final exactBuffer:Array<Float> = [];
  final stateScratch:materia.kinematics.KinematicState;
  final modelPoses:Array<Float> = [];
  /** Halvings run for the edges checked so far (diagnostics). */
  public private(set) var queries:Int = 0;

  public function new(public final description:CollisionDescription,
      public final build:CollisionBuild,
      public final bodies:ModelBodies,
      public final margins:CollisionMargins) {
    stateScratch = materia.kinematics.KinematicState(bodies.model);
    reach = MotionReach(bodies.model);
    final model = bodies.model;
    bodyLower = [for (dof in 0...model.dofCount()) model.dofLower[dof]];
    bodyUpper = [for (dof in 0...model.dofCount()) model.dofUpper[dof]];
    for (d in 0...build.bodies.length) {
      if (build.bodies[d]
        != d) {
        throw "A collision planner space needs a world built from its description alone";
      }
    }
    rigidWorld = build.world as? materia.collision.RigidMotionCollisionWorld;
    relativeWorld = build.world as? materia.collision.RelativeMotionCollisionWorld;
    rigidGroups = [for (_ in 0...build.bodies.length) 0];
    final fixedGroups = materia.kinematics.KinematicBodyPairs.rigidGroups(model);
    final all = bodies.all();
    for (i in 0...all.length) {
      modelBody.push(bodies.carrier(all[i]));
      radius.push(description.bodyRadius(all[i]));
      // Followers use the same model carrier's rigid group, including a held payload.
      rigidGroups[build.bodies[all[i]]] = fixedGroups[modelBody[i]] + 1;
    }
    if (relativeWorld != null) {
      final relative = materia.kinematics.RelativeMotionReach(model);
      final n = model.dofCount();
      for (i in 0...all.length) {
        for (j in i + 1...all.length) {
          final a = build.bodies[all[i]];
          final b = build.bodies[all[j]];
          final row = rigidGroups[a] == rigidGroups[b]
            ? [for (_ in 0...n) 0.0]
            : relative.coefficients(modelBody[i], radius[i], modelBody[j], radius[j]);
          var useful = false;
          for (k in 0...n) {
            final independent = reach.distance[modelBody[i] * n + k] + reach.angular[modelBody[i] * n + k] * radius[i]
              + reach.distance[modelBody[j] * n + k] + reach.angular[modelBody[j] * n + k] * radius[j];
            if (row[k] < independent) useful = true;
          }
          if (useful) {
            relativePairs.push(a);
            relativePairs.push(b);
            relativeCoefficients.push(row);
          }
        }
      }
    }
    // Bodies outside the model (the environment, other articulations) do not move: no inflation.
  }

  public function dimension():Int return bodies.model.dofCount();
  public function lower():Array<Float> return bodyLower.copy();
  public function upper():Array<Float> return bodyUpper.copy();

  /** A selected chain cannot move other DOFs; their observed positions still set its reach bounds. */
  internal function holdOtherDofs(reference:Array<Float>,
      active:Array<Int>):Void {
    if (reference.length != dimension()) throw "Held collision state has the wrong model dimension";
    for (i in 0...reference.length) {
      if (!Math.isFinite(reference[i])) throw "Held collision state must be finite";
      if (!active.contains(i)) {
        bodyLower[i] = reference[i];
        bodyUpper[i] = reference[i];
      }
    }
  }

  public function invalid(q:Array<Float>):Null<String> {
    final found = violation(q);
    if (found == null) return null;
    return '${name(found.a)} / ${name(found.b)} (${found.distance} m, needs ${found.required} m)';
  }

  /** Structured diagnostics for callers that need the actual contact pair. */
  public function violation(q:Array<Float>):Null<materia.collision.CollisionViolation> {
    bodies.place(build, bodies.stateInto(q, stateScratch));
    lastViolation = build.world.violation(margins);
    return lastViolation;
  }

  function name(worldObject:Int):String {
    final described = build.objectOf(worldObject);
    return described < 0 ? 'object $worldObject' : description.objects[described].name;
  }

  /** Complete-model state at a rejected interval, for local geometry refinement. */
  public private(set) var blockedState:Null<Array<Float>>;
  public private(set) var lastViolation:Null<materia.collision.CollisionViolation>;

  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    blockedState = null;
    lastViolation = null;
    final n = dimension();
    final result = [for (_ in 0...count) true];
    // Pending halves: edge index, start, end, depth.
    final pending:Array<PendingCollisionEdge> = [];
    for (e in 0...count) {
      pending.push(PendingCollisionEdge(edge: e,
        a: edges.slice(2 * e * n, (2 * e + 1) * n),
        b: edges.slice((2 * e + 1) * n, (2 * e + 2) * n),
        depth: 0));
    }
    final worldBodies = build.bodies.length;
    final all = bodies.all();
    // Respect the native per-array limit even for unusually large worlds.
    final batchLimit = Math.max(1, Math.min(EDGE_BATCH_STATES, MAX_BATCH_POSES / (7 * worldBodies))).toInt();
    while (pending.length > 0) {
      final live:Array<PendingCollisionEdge> = [];
      while (pending.length > 0 && live.length < batchLimit) {
        final p = pending.pop();
        if (p == null) throw "Missing pending collision edge";
        if (result[p.edge]) live.push(p);
      }
      if (live.length == 0) break;
      final poses = poseBuffer;
      final inflation = inflationBuffer;
      final middles:Array<Array<Float>> = [];
      poses.truncate(0);
      inflation.truncate(0);
      relativeBuffer.truncate(0);
      for (p in live) {
        final middle = [for (k in 0...n) 0.5 * (p.a[k] + p.b[k])];
        middles.push(middle);
        final travel = [for (k in 0...n) 0.5 * Math.abs(p.b[k] - p.a[k]) * (1 + 1e-9) + 1e-12];
        appendWorld(middle, poses);
        final offset = inflation.length;
        for (_ in 0...worldBodies) inflation.push(0.0);
        for (i in 0...all.length) {
          inflation[offset + build.bodies[all[i]]] = reach.bound(modelBody[i],
            radius[i],
            travel);
        }
        appendRelative(travel);
      }
      queries += live.length;
      final inflated = sweptViolations(poses, inflation);
      final flagged = [for (k in 0...live.length) if (inflated[k]) k];
      if (flagged.length == 0) continue;
      final exact = exactBuffer;
      exact.truncate(0);
      for (k in flagged) appendWorld(middles[k], exact);
      final real = build.world.violations(exact, margins);
      for (i in 0...flagged.length) {
        final p = live[flagged[i]];
        if (real[i] || p.depth >= depthLimit) {
          final state = middles[flagged[i]].copy();
          blockedState = state;
          violation(state);
          if (!real[i]) {
            lastViolation = build.world.violation(margins,
              inflation.slice(flagged[i] * worldBodies, (flagged[i] + 1) * worldBodies));
          }
          result[p.edge] = false;
          continue;
        }
        pending.push(p with {b: middles[flagged[i]], depth: p.depth + 1});
        pending.push(p with {a: middles[flagged[i]], depth: p.depth + 1});
      }
    }
    return result;
  }

  public function boxesClear(centres:Array<Float>, halfWidths:Array<Float>, count:Int):Array<Bool> {
    final n = dimension();
    if (centres == null || halfWidths == null || centres.length != count * n
      || halfWidths.length != count * n) {
      throw "Collision planner boxes have the wrong dimension";
    }
    if (count == 0) return [];
    final worldBodies = build.bodies.length;
    final all = bodies.all();
    final poses = poseBuffer;
    final inflation = inflationBuffer;
    poses.truncate(0);
    inflation.truncate(0);
    relativeBuffer.truncate(0);
    for (box in 0...count) {
      final travel = [for (k in 0...n) {
        final half = halfWidths[box * n + k];
        if (!(half >= 0.0)
          || !Math.isFinite(half)) {
          throw "Collision planner box half widths must be finite and nonnegative";
        }
        half * (1 + 1e-9) + 1e-12;
      }];
      appendWorld(centres.slice(box * n, (box + 1) * n), poses);
      final offset = inflation.length;
      for (_ in 0...worldBodies) inflation.push(0.0);
      for (i in 0...all.length) inflation[offset + build.bodies[all[i]]] = reach.bound(modelBody[i], radius[i], travel);
      appendRelative(travel);
    }
    queries += count;
    final blocked = sweptViolations(poses, inflation);
    return [for (box in 0...count) !blocked[box]];
  }

  function appendRelative(travel:Array<Float>):Void {
    for (row in relativeCoefficients) {
      var value = 0.0;
      for (k in 0...travel.length) {
        if (travel[k] != 0) value += row[k] * travel[k];
      }
      relativeBuffer.push(value);
    }
  }

  function sweptViolations(poses:Array<Float>, inflation:Array<Float>):Array<Bool> {
    final relative = relativeWorld;
    if (certifyRigidMotion && certifyRelativeMotion && relative != null && relativePairs.length > 0)
      return relative.relativeViolations(poses, margins, relativePairs, relativeBuffer, inflation);
    final world = rigidWorld;
    return certifyRigidMotion && world != null
      ? world.rigidViolations(poses, margins, rigidGroups, inflation)
      : build.world.violations(poses, margins, inflation);
  }

  /**
   * Every world body's pose (seven numbers each, in world body order) with
   * the model at `q`: the other bodies where the description has them.
   */
  function appendWorld(q:Array<Float>, out:Array<Float>):Void {
    bodies.posesInto(bodies.stateInto(q, stateScratch), modelPoses);
    final model = modelPoses;
    final all = bodies.all();
    final start = out.length;
    for (body in 0...build.bodies.length) {
      final pose = description.bodies[body].pose;
      out.push(pose.x);
      out.push(pose.y);
      out.push(pose.z);
      out.push(pose.qx);
      out.push(pose.qy);
      out.push(pose.qz);
      out.push(pose.qw);
    }
    for (i in 0...all.length) {
      final o = start + 7 * build.bodies[all[i]];
      for (k in 0...7) out[o + k] = model[7 * i + k];
    }
  }
}
