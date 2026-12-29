package materia.process;

import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.robot.CompiledProgram;
import materia.process.WeldCorner.WristLimits;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.skill.WeldPlan;
import materia.robot.manipulation.ClearanceWorld;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** How the torch comes in to the start of a weld: a joint move to `joints`, then straight moves through `moves` (the last is the approach pose). */
class WeldEntry {

  public function new(public final name:String, public final joints:Array<Float>,
      public final moves:Array<Transform3>) {}
}

/** Construction specification for `PlannedWeld`. */
typedef PlannedWeldSpec = {
  plan:WeldPlan,
  rolls:Array<Float>,
  styles:ReadonlyArray<Int>,
  entry:WeldEntry,
  retreat:Transform3,
  exitName:String,
  checked:Int,
  endJoints:Array<Float>,
  ?selected:Bool
}

/** A weld planned for an arm: the plan with the torch's rolls chosen, and how it comes in and leaves. */
class PlannedWeld {
  public final plan:WeldPlan;
  public final entry:WeldEntry;
  public final exitName:String;
  /** Continuous joint selection has no single constant roll per segment. */
  public final selected:Bool;
  /** The roll of the torch about its wire chosen for each segment, in radians. */
  public final rolls:Array<Float>;
  /** Where the torch ends up after the weld, and how it gets there. */
  public final retreat:Transform3;
  /** How the torch turns into each segment (`WeldCorner.AROUND` and the like); the first segment has no turn. */
  public final styles:ReadonlyArray<Int>;
  /** How many poses of the motion were checked for reach, and for clearance. */
  public final checked:Int;
  /** Verified joint configuration after retreat, for planning the next motion on the same branch. */
  public final endJoints:Array<Float>;

  public function new(spec:PlannedWeldSpec) {
    this.plan = spec.plan;
    this.selected = spec.selected ?? false;
    this.styles = spec.styles;
    this.rolls = spec.rolls;
    this.entry = spec.entry;
    this.retreat = spec.retreat;
    this.exitName = spec.exitName;
    this.checked = spec.checked;
    this.endJoints = spec.endJoints.copy();
  }
}

/** A pose of the planned motion, and whether the torch is working the seam there (within the contact zone). */
private struct Step {
  public final pose:Transform3;
  public final contact:Bool;
}

private struct Chained {
  public final q:Null<Array<Float>>;
  public final reason:Null<String>;
  public final collision:Bool;
}

private struct Way {
  public final name:String;
  /** Out along the open side of the corner rather than the wire. */
  public final open:Bool;
  public final scale:Float;
  /** Over the work first, then down. */
  public final high:Bool;
}

/**
 * Plans a weld for an arm before it runs: which roll of the torch about its wire each segment is welded at, and how the
 * torch comes in and leaves, so that every pose of the motion is reachable and the torch and arm are clear of the work.
 *
 * A seam's frame fixes the wire (the work and travel angles) and, by its +X along the travel, also the torch's roll about
 * the wire: the swan neck leads. That roll does not matter to the weld, but it decides whether the arm can hold the pose
 * and what the neck and the arm come near, and the sides of a tube, with the travel turning a quarter at each corner, ask
 * for four different ones. So each segment is tried at the rolls in `ROLLS`, the one nearest the previous segment's first,
 * and also tries a roll derived from the previous orientation to avoid extra wrist twist. It takes the first at which
 * the arm can follow the corner into it and the segment, every `STEP` metres, without leaving
 * its branch, and at which `clearance` finds nothing near. If the segments after cannot be done from where that leaves the
 * arm, the search goes back and tries the next roll (at most `BUDGET` segment tries per entry configuration).
 *
 * The first segment is entered, and the last left, along the first of these that is reachable and clear: out along the wire
 * by the plan's approach distance, along the open side of the corner by that distance, and both again at twice the
 * distance. If a joint move from where the arm stands to the entry would sweep the arm through the work, the entry is made
 * from over it: a joint move to `VIA_HEIGHT` above the approach pose, then straight down.
 *
 * The search checks a joint-space sweep to the entry, the straight moves, the segments with their corner turns, the lift
 * and the retreat, sampled every `STEP` metres of the tip (and every 0.02 rad of a joint in the joint move). Where the tip is
 * within `CONTACT_ZONE` of the weld path the torch is held to the contact margin of the clearance, elsewhere to its margin.
 * `compileMotion`, when supplied, then validates the complete program and its actual joint trajectories before a candidate
 * is accepted. A weld no roll and no entry can do fails with the reasons: the part, its neighbour, the distance and where the tip was.
 */
class WeldPathPlanner {
  /** Spacing of the poses checked along a straight stretch, in metres. */
  public static inline final STEP:Float = 0.002;
  /** The tip is working the seam within this distance of the weld path, in metres. */
  public static inline final CONTACT_ZONE:Float = 0.025;
  /** How far over the approach pose a high entry comes from, in metres. */
  public static inline final VIA_HEIGHT:Float = 0.10;
  /** How far the torch lifts while the arc burns back, in metres. */
  public static inline final LIFT:Float = 0.005;
  /** The most segment tries from each reachable entry configuration. */
  public static inline final BUDGET:Int = 1024;
  /** The welding cell's margin for arm and air motions, in metres. */
  public static inline final AIR_MARGIN:Float = 0.003;
  /** How far a revolute arm joint prefers to stay from its stops while welding, in radians: a radian
   * leaves the torch room to reorient through corners and recoveries without reaching a stop. */
  public static inline final LIMIT_CLEARANCE:Float = 1.0;
  static inline final AIR_STEP:Float = 0.02;
  /** How many distinct IK branches are useful before sweeping each around the wrist. */
  static inline final GOALS:Int = 4;
  /** The rolls about the wire tried for a segment, in radians: a quarter turns, and the eighths between. */
  public static final ROLLS:ReadonlyArray<Float> = [
    0.0,
    Math.PI / 4,
    -Math.PI / 4,
    Math.PI / 2,
    -Math.PI / 2,
    3 * Math.PI / 4,
    -3 * Math.PI / 4,
    Math.PI
  ];

  /** `LIMIT_CLEARANCE` on each revolute arm joint of `group` (`q` order); prismatic and external axes have none. */
  public static function limitClearance(group:materia.robot.manipulation.KinematicGroup):Array<Float> {
    final ids = group.group.jointIds;
    return [for (joint in 0...group.group.count()) {
      var revolute = false;
      for (record in group.pathJoints()) {
        if (record.id == ids[joint]) {
          switch record.type {
            case Revolute | Continuous:
              revolute = true;
            default:
          }
        }
      }
      revolute && !group.external[joint] ? LIMIT_CLEARANCE : 0.0;
    }];
  }

  final clearance:Null<ClearanceWorld>;
  final maxJointJump:Array<Float>;
  final compileMotion:Null<(PlannedWeld, Array<Float>) -> CompiledProgram>;
  var checked:Int = 0;
  var budget:Int = 0;
  var attempts:Int = 0;
  /** The compiled entry moves are shared by every downstream roll from this entry. */
  var entryMotionBlocked:Bool = false;
  /** The weld path of the plan being planned: where the torch works. */
  var path:Array<Segment3> = [];
  final collisions:Array<String> = [];
  final unreachable:Array<String> = [];

  /**
   * `velocity` weighs the joints when the joint move to the entry picks among the arm's configurations (the nearest to
   * where it stands); `wrist` limits the corner turns (`WeldCorner`); `clearance` is null for a cell without hulls.
   * `maxJointJump` is the compiler's continuity bound; `compileMotion` returns validated plans without robot submission.
   */
  public function new(final solver:KinematicsSolver,
      final tolerance:IkTolerance,
      final velocity:Array<Float>,
      final wrist:WristLimits,
      ?clearance:ClearanceWorld,
      ?maxJointJump:Array<Float>,
      ?compileMotion:(PlannedWeld, Array<Float>) -> CompiledProgram) {
    if (solver == null || tolerance == null || velocity == null
      || wrist == null) {
      throw "A weld planner needs a solver, tolerances, joint speeds and the wrist's limits";
    }
    this.clearance = clearance;
    this.compileMotion = compileMotion;
    this.maxJointJump = maxJointJump == null ? [for (_ in 0...solver.jointCount()) 0.2] : maxJointJump.copy();
    if (this.maxJointJump.length != solver.jointCount()) throw "A weld planner needs one continuity bound per joint";
    for (jump in this.maxJointJump) {
      if (!(jump > 0.0)
        || !Math.isFinite(jump)) {
        throw "Weld continuity bounds must be finite and positive";
      }
    }
  }

  /**
   * The weld `requested` planned for an arm standing at joints `start`; throws the reasons when it cannot be. The planner
   * can be used again for another weld.
   */
  public function plan(requested:WeldPlan, start:Array<Float>):PlannedWeld {
    checked = 0;
    budget = BUDGET;
    attempts = 0;
    entryMotionBlocked = false;
    collisions.splice(0, collisions.length);
    unreachable.splice(0, unreachable.length);
    path = [for (item in requested.segments)({from: item.start.translation(), to: item.stop.translation()}:Segment3)];
    var found = searchFromStart(requested, start);
    // A closed run has no required starting corner. The CAD tour's nearest corner may strand the wrist later in the run.
    if (found == null && requested.segments.length > 1
      && requested.stop().translation().sub(requested.start().translation()).norm() <= WeldPlan.JOIN) {
      for (corner in 1...requested.segments.length) {
        final segments = requested.segments.slice(corner).concat(requested.segments.slice(0, corner));
        final rotated = WeldPlan(segments, requested.parameters);
        budget = BUDGET;
        found = searchFromStart(rotated, start);
        if (found != null) break;
      }
    }
    if (found == null) {
      final reversed = requested.reversed();
      budget = BUDGET;
      found = searchFromStart(reversed, start);
      if (found == null && reversed.segments.length > 1
        && reversed.stop().translation().sub(reversed.start().translation()).norm() <= WeldPlan.JOIN) {
        for (corner in 1...reversed.segments.length) {
          final rotated = WeldPlan(reversed.segments.slice(corner).concat(reversed.segments.slice(0, corner)),
            reversed.parameters);
          budget = BUDGET;
          found = searchFromStart(rotated, start);
          if (found != null) break;
        }
      }
    }
    if (found == null) {
      final names:Array<String> = [];
      for (segment in requested.segments) {
        if (segment.name != ""
          && !names.contains(segment.name)) {
          names.push(segment.name);
        }
      }
      final label = names.length == 0 ? "the weld" : 'the weld of ${names.join(", ")}';
      // Keep both kinds of failure visible; a large number of collisions must not hide the reach failures.
      final all:Array<String> = [];
      for (index in 0...Math.max(collisions.length, unreachable.length).toInt()) {
        if (index < collisions.length) all.push(collisions[index]);
        if (index < unreachable.length) all.push(unreachable[index]);
      }
      final reasons:Array<String> = [];
      for (reason in all) {
        if (!reasons.contains(reason)) reasons.push(reason);
      }
      final shown = reasons.slice(0, 80);
      throw 'Cannot plan $label: no roll of the torch is both reachable and clear of the work ($attempts tries); '
        + shown.join("; ") + (reasons.length > shown.length ? '; and ${reasons.length - shown.length} more' : "");
    }
    return found;
  }

  function searchFromStart(requested:WeldPlan, start:Array<Float>):Null<PlannedWeld> {
    return search({
      requested: requested,
      start: start,
      index: 0,
      rolled: [],
      rolls: [],
      styles: [],
      carry: null,
      previous: 0.0,
      entry: null
    });
  }

  /** The search over segment `state.index` and the ones after: null when no choice of rolls gets through them. */
  function search(state:WeldSearchState):Null<PlannedWeld> {
    final requested = state.requested;
    final start = state.start;
    final index = state.index;
    final rolled = state.rolled;
    final carry = state.carry;
    final previous = state.previous;
    final entry = state.entry;
    final segments = requested.segments;
    final segment = segments[index];
    var candidates = ROLLS.copy();
    candidates.sort((x, y) -> std.Comparison.compare(Math.abs(x - previous), Math.abs(y - previous)));
    if (index > 0) {
      final continued = WeldCorner.continuationRoll(rolled[index - 1].stop.rotation(), segment.start.rotation());
      candidates = [continued].concat([for (roll in candidates) if (Math.abs(roll - continued) > 1e-6) roll]);
    }
    for (roll in candidates) {
      if (index > 0 && entryMotionBlocked) return null;
      if (index > 0 && budget <= 0) return null;
      if (index > 0) budget--;
      attempts++;
      final spin = Quat.fromAxisAngle(Vec3(0.0, 0.0, 1.0), roll);
      final turned = WeldSegment(Transform3.from(segment.start.translation(),
        segment.start.rotation().multiply(spin)),
        Transform3.from(segment.stop.translation(), segment.stop.rotation().multiply(spin)),
        segment.name,
        segment.open,
        segment.joint);
      final label =
        '${segment.name == "" ? 'segment $index' : segment.name} at roll ${Math.round(roll * 180 / Math.PI)} degrees';
      if (index == 0) {
        final found = enter(requested, turned, start, label, (chosen, q) -> {
          // A reachable approach can lead into an IK branch that cannot finish the chain. Try each entry against
          // the whole weld; no earlier entry consumes the budget of the configurations that follow it.
          budget = BUDGET;
          attempts++;
          return follow(state, turned, q, roll, chosen, label);
        });
        if (found != null) return found;
      } else {
        final activeCarry = carry;
        final activeEntry = entry;
        if (activeCarry == null || activeEntry == null) return null;
        final found = follow(state, turned, activeCarry, roll, activeEntry, label);
        if (found != null) return found;
      }
    }
    return null;
  }

  /** Follow a segment and the rest of the chain from this entry or the preceding segment's IK branch. */
  function follow(state:WeldSearchState,
      turned:WeldSegment,
      q:Array<Float>,
      roll:Float,
      entry:WeldEntry,
      label:String):Null<PlannedWeld> {
    final requested = state.requested;
    final start = state.start;
    final index = state.index;
    final rolled = state.rolled;
    final rolls = state.rolls;
    final styles = state.styles;
    for (style in 0...(index == 0 ? 1 : WeldCorner.STYLES)) {
      if (entryMotionBlocked) return null;
      if (budget <= 0) return null;
      if (style > 0) {
        budget--;
        attempts++;
      }
      final steps = weldSteps(requested, index, turned, rolled, style);
      final done = chain(steps, [q], label + (index == 0 ? "" : ", turning " + styleName(style)));
      if (done.q == null) continue;
      final finished = rolled.concat([turned]);
      final rollsNow = rolls.concat([roll]);
      final stylesNow = styles.concat([style]);
      if (index == requested.segments.length - 1) {
        final out = leave(requested, turned, done.q, label);
        if (out == null) continue;
        final candidate = PlannedWeld({
          plan: WeldPlan(finished, requested.parameters),
          rolls: rollsNow,
          styles: stylesNow,
          entry: entry,
          retreat: out.retreat,
          exitName: out.name,
          checked: checked,
          endJoints: out.q
        });
        final end = verify(candidate, start, label);
        if (end == null) continue;
        return PlannedWeld({
          plan: candidate.plan,
          rolls: rollsNow,
          styles: stylesNow,
          entry: entry,
          retreat: out.retreat,
          exitName: out.name,
          checked: checked,
          endJoints: end
        });
      }
      final rest = search({
        requested: requested,
        start: start,
        index: index + 1,
        rolled: finished,
        rolls: rollsNow,
        styles: stylesNow,
        carry: done.q,
        previous: roll,
        entry: entry
      });
      if (rest != null) return rest;
    }
    return null;
  }

  /** Check the compiler's actual trajectories before accepting a sampled path, without sending anything to the robot. */
  function verify(candidate:PlannedWeld, start:Array<Float>, label:String):Null<Array<Float>> {
    final compile = compileMotion;
    if (compile == null) return candidate.endJoints.copy();
    var compiled:Null<CompiledProgram> = null;
    try {
      compiled = compile(candidate, start);
      var speed = 0.0;
      for (limit in velocity) speed = Math.max(speed, limit);
      final interval = AIR_STEP / speed;
      if (clearance != null) {
        for (block in compiled.blocks) {
          for (index in 0...block.plans.length) {
            final trajectory = block.plans[index];
            final samples = Math.max(1.0, Math.ceil(trajectory.durationSeconds / interval)).toInt();
            for (sample in 0...samples + 1) {
              final q = trajectory.evaluate(trajectory.durationSeconds * sample / samples).positions;
              final tip = solver.forward(q);
              final contact = block.opIndices[index] != 0 && near(Vec3(tip.x, tip.y, tip.z));
              final hit = clearance.violation(q, contact);
              checked++;
              if (hit != null) {
                // Later seam rolls cannot change the same entry or approach. Try
                // another entry rather than rechecking this blocked trajectory.
                if (block.opIndices[index] <= candidate.entry.moves.length + 1) entryMotionBlocked = true;
                throw describe(hit,
                  tip) + ' in operation ${block.opIndices[index]} at ${trajectory.durationSeconds * sample / samples}s';
              }
            }
          }
        }
      }
      var end = candidate.endJoints.copy();
      for (block in compiled.blocks) {
        for (trajectory in block.plans) {
          end =
            trajectory.evaluate(trajectory.durationSeconds).positions.copy();
        }
      }
      compiled.dispose();
      return end;
    } catch (error:Exception) {
      compiled?.dispose();
      unreachable.push('$label, compiled motion: $error');
      return null;
    }
  }

  /**
   * How the first segment is entered: the first way in that the arm can follow, from a joint move to the entry's first pose
   * (goals nearest to where it stands) to the segment's start. `accept` checks whether the whole weld can be finished
   * from that entry. Null, noting the reasons, when none can.
   */
  function enter(requested:WeldPlan,
      segment:WeldSegment,
      start:Array<Float>,
      label:String,
      accept:(WeldEntry, Array<Float>) -> Null<PlannedWeld>):Null<PlannedWeld> {
    final wireIn = segment.start.rotation().rotate(Vec3(0.0, 0.0, 1.0));
    final distance = requested.parameters.approach;
    for (way in ways()) {
      final out = way.open ? segment.open : wireIn.negate();
      if (out == null) continue;
      final approach = segment.start.translation().add(out.scale(distance * way.scale));
      final upright = Vec3(0.0, 0.0, VIA_HEIGHT);
      final waypoints = way.high ? [approach.add(upright), approach] : [approach];
      final poses = [for (point in waypoints) Transform3.from(point, segment.start.rotation())];
      final continued = solver.solvePose(poses[0], start, tolerance,
        materia.motion.path.OrientationPolicy.FreeAboutTool);
      // Prove the current branch before paying for global discovery. Failed continuations retain every other sampled goal.
      for (discovery in [false, true]) {
        final goals:Array<Array<Float>> = [];
        if (!discovery) {
          if (continued != null) goals.push(continued);
        } else {
          for (goal in solver.sampleCandidates(poses[0],
            GOALS,
            tolerance,
            materia.motion.path.OrientationPolicy.FreeAboutTool)) {
            var duplicate = false;
            if (continued != null) {
              var separation = 0.0;
              for (joint in 0...goal.length) {
                separation += (goal[joint]
                  - continued[joint]) * (goal[joint] - continued[joint]);
              }
              duplicate = separation < tolerance.candidateSeparation * tolerance.candidateSeparation;
            }
            if (!duplicate) goals.push(goal);
          }
        }
        if (discovery && continued == null && goals.length
          == 0) {
          unreachable.push('$label, ${way.name}: no entry IK configuration at ' + where(poses[0]));
        }
        goals.sort((a, b) -> std.Comparison.compare(cost(a, start), cost(b, start)));
        for (goal in goals) {
          final air = clearance?.sweep(start, goal, false, AIR_STEP);
          if (air != null) {
            collisions.push('$label, ${way.name}: the joint move to the entry (tip bound for '
              + where(poses[0]) + ') ' + describeHit(air));
            continue;
          }
          final steps:Array<Step> = [Step(pose: poses[0], contact: false)];
          var from = waypoints[0];
          for (index in 1...waypoints.length) {
            line(from, segment.start.rotation(), waypoints[index], segment.start.rotation(), steps, true);
            from = waypoints[index];
          }
          line(from, segment.start.rotation(), segment.start.translation(), segment.start.rotation(), steps, true);
          final done = chain(steps, [goal], '$label, ${way.name}');
          final doneQ = done.q;
          if (doneQ != null) {
            entryMotionBlocked = false;
            final accepted = accept(WeldEntry(way.name, goal, poses.slice(1)), doneQ);
            if (accepted != null) return accepted;
          }
        }
      }
    }
    return null;
  }

  /** The ways the torch comes in or leaves, in the order they are tried. */
  function ways():Array<Way> {
    return [
      Way(name: "along the wire", open: false, scale: 1.0, high: false),
      Way(name: "along the open side", open: true, scale: 1.0, high: false),
      Way(name: "along the wire from twice as far", open: false, scale: 2.0, high: false),
      Way(name: "along the open side from twice as far", open: true, scale: 2.0, high: false),
      Way(name: "over the work, then along the wire", open: false, scale: 1.0, high: true),
      Way(name: "over the work, then along the open side", open: true, scale: 1.0, high: true)
    ];
  }

  /** How the torch leaves the end of the last segment: the first way that is reachable and clear from the weld's end. */
  function leave(requested:WeldPlan, segment:WeldSegment, from:Array<Float>, label:String):Null<{
    retreat:Transform3,
    name:String,
    q:Array<Float>
  }> {
    final wireOut = segment.stop.rotation().rotate(Vec3(0.0, 0.0, 1.0));
    final distance = requested.parameters.approach;
    final end = segment.stop.translation();
    for (way in ways()) {
      if (way.high) continue;
      final out = way.open ? segment.open : wireOut.negate();
      if (out == null) continue;
      final away = end.add(out.scale(distance * way.scale));
      final steps:Array<Step> = [];
      final lift = end.sub(wireOut.scale(LIFT));
      line(end, segment.stop.rotation(), lift, segment.stop.rotation(), steps, false);
      line(lift, segment.stop.rotation(), away, segment.stop.rotation(), steps, true);
      final done = chain(steps, [from], '$label, leaving ${way.name}');
      final doneQ = done.q;
      if (doneQ != null) return {retreat: Transform3.from(away, segment.stop.rotation()), name: way.name, q: doneQ};
    }
    return null;
  }

  /**
   * The poses of segment `index` (already rolled as `segment`) that the arm must follow: for any but the first, the turn at
   * the corner from the segment before (`rolled` ends with it), then the segment itself up to where the turn to the next
   * begins (the last segment, to its end).
   */
  function weldSteps(requested:WeldPlan,
      index:Int, segment:WeldSegment, rolled:Array<WeldSegment>, style:Int):Array<Step> {
    final steps:Array<Step> = [];
    final a = segment.start.translation();
    final b = segment.stop.translation();
    final length = segment.length();
    final forward = b.sub(a).scale(1.0 / length);
    final last = index == requested.segments.length - 1;
    final travel = requested.parameters.travelSpeed;
    var from = a;
    final rotation = segment.start.rotation();
    if (index > 0) {
      final before = rolled[index - 1];
      final beforeLength = before.length();
      final back = before.stop.translation().sub(before.start.translation()).scale(1.0 / beforeLength);
      final angle = before.stop.rotation().angularDistance(segment.start.rotation());
      final turnLength = WeldCorner.turnLength(angle, travel, wrist);
      final outer = WeldCorner.given(turnLength, beforeLength);
      final inner = WeldCorner.given(turnLength, length);
      // The part of the segment before that the corner covers, and what of it is turning.
      final covered = Math.min(WeldCorner.MAX_TURN, WeldCorner.SHARE * beforeLength);
      final corner = before.stop.translation();
      line(corner.sub(back.scale(covered)),
        before.stop.rotation(),
        corner.sub(back.scale(outer)),
        before.stop.rotation(),
        steps,
        false);
      // The two halves of the turn, the wire swinging along the shortest arc (`WeldCorner.orientationAt`).
      final cornerTurn:CornerTurn = {
        r1: before.stop.rotation(),
        r2: segment.start.rotation(),
        travelA: back,
        travelB: forward,
        style: style
      };
      if (outer > 0.0) {
        turn(corner.sub(back.scale(outer)), corner, cornerTurn, 0.0, 0.5, steps, true);
      }
      if (inner > 0.0) {
        turn(a, a.add(forward.scale(inner)), cornerTurn, 0.5, 1.0, steps, true);
        from = a.add(forward.scale(inner));
      }
    }
    final until = last ? b : b.sub(forward.scale(Math.min(WeldCorner.MAX_TURN, WeldCorner.SHARE * length)));
    if (until.sub(from).norm() > 1e-6) line(from, rotation, until, segment.stop.rotation(), steps, steps.length > 0);
    return steps;
  }

  /** The poses along a stretch of a turn at a corner, from fraction `s0` of it to `s1`. */
  function turn(from:Vec3,
      to:Vec3,
      corner:CornerTurn,
      s0:Float,
      s1:Float,
      into:Array<Step>,
      skipFirst:Bool):Void {
    final steps = Math.max(1.0, Math.ceil(to.sub(from).norm() / STEP)).toInt();
    for (step in (skipFirst ? 1 : 0)...steps + 1) {
      final fraction = step / steps;
      final at = from.add(to.sub(from).scale(fraction));
      into.push(Step(pose: Transform3.from(at,
        WeldCorner.orientationAt(corner.r1,
        corner.r2,
        s0 + (s1 - s0) * fraction,
        corner.travelA,
        corner.travelB,
        corner.style)),
        contact: near(at)));
    }
  }

  /** The poses along a straight stretch, the orientation turning from one end's to the other's. */
  function line(from:Vec3, fromRotation:Quat, to:Vec3, toRotation:Quat, into:Array<Step>, skipFirst:Bool):Void {
    final steps = Math.max(1.0, Math.ceil(to.sub(from).norm() / STEP)).toInt();
    for (step in (skipFirst ? 1 : 0)...steps + 1) {
      final fraction = step / steps;
      final at = from.add(to.sub(from).scale(fraction));
      into.push(Step(pose: Transform3.from(at, fromRotation.slerp(toRotation, fraction)), contact: near(at)));
    }
  }

  /**
   * Whether the arm can follow `steps` in turn, from one of `seeds`, within reach and clear; the configuration it ends in.
   * Otherwise the reason, noted for the failure message.
   */
  function chain(steps:Array<Step>, seeds:Array<Array<Float>>, label:String):Chained {
    var reason:Null<String> = null;
    var collided = false;
    for (seed in seeds) {
      var q:Null<Array<Float>> = seed;
      var failure:Null<String> = null;
      var blocked = false;
      for (index in 0...steps.length) {
        final step = steps[index];
        final currentQ = q;
        if (currentQ == null) break;
        final previous = currentQ.copy();
        q = solver.solvePose(step.pose, currentQ, tolerance, materia.motion.path.OrientationPolicy.FreeAboutTool);
        if (q == null) {
          failure = 'unreachable at ' + where(step.pose);
          break;
        }
        var jump = false;
        for (joint in 0...q.length) {
          if (Math.abs(q[joint] - previous[joint]) > maxJointJump[joint]) jump = true;
        }
        if (jump) {
          failure = 'IK branch discontinuity at ' + where(step.pose);
          q = null;
          break;
        }
        final hit = clearance?.violation(q, step.contact);
        checked++;
        if (hit != null) {
          failure = describe(hit, step.pose);
          blocked = true;
          q = null;
          break;
        }
      }
      if (failure == null) return Chained(q:, reason: null, collision: false);
      if (reason == null || blocked) {
        reason = failure;
        collided = blocked;
      }
    }
    if (reason != null)(collided ? collisions : unreachable).push('$label: $reason');
    return Chained(q: null, reason:, collision: collided);
  }

  static function styleName(style:Int):String return if (style
    == WeldCorner.AROUND) "around the corner" else if (style == WeldCorner.ARC) "along the wire's arc"
    else "by rotation";

  static function describeHit(hit:materia.robot
    .manipulation.ClearanceViolation):String return '${hit.a} is ${Math.fround(hit.distance * 10000.0) / 10.0} mm from ${hit.b} (needs ${Math.fround(hit.required * 10000.0) / 10.0} mm)';

  static function describe(hit:materia.robot.manipulation.ClearanceViolation,
      pose:Transform3):String return describeHit(hit) + ' with the tip at ' + where(pose);

  static function where(pose:Transform3):String return '(${Math.fround(pose.x * 10000.0) / 10.0}, ${Math.fround(pose.y * 10000.0) / 10.0}, ${Math.fround(pose.z * 10000.0) / 10.0}) mm';

  function cost(q:Array<Float>, from:Array<Float>):Float {
    var sum = 0.0;
    for (joint in 0...from.length) {
      final d = (q[joint] - from[joint]) / velocity[joint];
      sum += d * d;
    }
    return sum;
  }

  /** Whether `point` is within the contact zone of the weld path. */
  function near(point:Vec3):Bool {
    for (segment in path) {
      final along = segment.to.sub(segment.from);
      final length2 = along.dot(along);
      final t = length2 > 0.0 ? Math.max(0.0, Math.min(1.0, point.sub(segment.from).dot(along) / length2)) : 0.0;
      if (point.sub(segment.from.add(along.scale(t))).norm() <= CONTACT_ZONE) return true;
    }
    return false;
  }
}

private typedef Segment3 = {
  var from:Vec3;
  var to:Vec3;
}

private typedef WeldSearchState = {
  var requested:WeldPlan;
  var start:Array<Float>;
  var index:Int;
  var rolled:Array<WeldSegment>;
  var rolls:Array<Float>;
  var styles:Array<Int>;
  var carry:Null<Array<Float>>;
  var previous:Float;
  var entry:Null<WeldEntry>;
}

private typedef CornerTurn = {
  var r1:Quat;
  var r2:Quat;
  var travelA:Vec3;
  var travelB:Vec3;
  var style:Int;
}
