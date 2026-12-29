package materia.human.job;

import materia.human.HumanBody;
import materia.human.HumanLimb;
import materia.human.HumanTargetBox;
import materia.human.action.ApproachFor;
import materia.human.action.Pick;
import materia.human.action.Place;
import materia.human.action.PlayClip;
import materia.human.action.Press;
import materia.human.action.ReleaseLimb;
import materia.human.action.Wait;
import materia.human.action.WalkTo;

/** Resolves a portable job spec into world-space HumanKit actions. */
class HumanJobBuilder {
  public static function build(spec:HumanJobSpec, targets:HumanJobTargets, body:HumanBody):HumanJobBuildResult {
    final job = HumanJob(body);
    final obstacles = targets.obstacles();
    final holds:Array<HumanJobHold> = [];
    final heldByHand:Map<Int, String> = Map();
    final actionSteps:Array<Int> = [];
    for (stepIndex in 0...spec.steps.length) {
      final step = spec.steps[stepIndex];
      final action = step.action;
      switch action {
        case "walkTo":
          final target = step.target;
          if (target == null) throw "walkTo step needs target";
          final id = target.object;
          final point = id == null ? target.point : null;
          final via = step.via;
          if (id != null) {
            final destination = box(targets, id);
            if (via == null || via.length == 0) {
              job.add(WalkTo.deferred(() -> stopAt(destination, body),
                1.0).avoiding(obstacles));
            }
            else {
              job.add(WalkTo.along(via.copy(), 1.0, () -> stopAt(destination, body)).avoiding(obstacles));
            }
          } else {
            if (point == null) throw "walkTo target needs object or point";
            if (via == null || via.length == 0) job.add(WalkTo(point, 1.0).avoiding(obstacles));
            else job.add(WalkTo.along(via.concat([point]), 1.0).avoiding(obstacles));
          }
        case "pick":
          final id = step.object;
          if (id == null) throw "pick step needs object";
          final b = box(targets, id);
          final point = [b.center[0], b.center[1], b.center[2] + b.halfExtents[2] + 0.01];
          final hands = limbs(step.hand ?? "right");
          final fromId = step.from;
          final restingOn = fromId == null ? null : box(targets, fromId);
          job.add(ApproachFor(point, hands[0], 1.0, hands.length == 2, null, restingOn).avoiding(obstacles));
          final pick = Pick(point, hands, 0.35, b);
          job.add(pick);
          for (hand in hands) holds.push({action: pick, objectId: id, grasp: point.copy(), hand: hand});
          for (hand in hands) heldByHand.set(hand, id);
        case "place":
          final heldHands = limbs(step.hand ?? "right");
          final heldId = heldByHand.get(heldHands[0]);
          if (heldId == null) throw "Place needs a preceding pick";
          final supportId = step.onto;
          if (supportId == null) throw "place step needs onto";
          final support = box(targets, supportId);
          final held = box(targets, heldId);
          var offset = step.offset;
          if (offset == null) offset = [0.0, 0.0];
          final c = Math.cos(support.yaw);
          final s = Math.sin(support.yaw);
          final point = [
            support.center[0] + c * offset[0] - s * offset[1],
            support.center[1] + s * offset[0] + c * offset[1],
            support.center[2] + support.halfExtents[2] + held.halfExtents[2]
          ];
          job.add(ApproachFor(point, heldHands[0], 1.0, heldHands.length == 2, null, support).avoiding(obstacles));
          final place = Place(point, heldHands);
          job.add(place);
          for (hand in heldHands) holds.push({action: place, objectId: heldId, grasp: point.copy(), hand: hand});
          job.add(WalkTo.deferred(() -> {
            final root = body.rootTransform();
            var dx = root[12] - point[0], dy = root[13] - point[1];
            var length = Math.sqrt(dx * dx + dy * dy);
            if (length < 0.000001) {
              dx = -root[0];
              dy = -root[1];
              length = 1.0;
            }
            if (Math.abs(dx) >= Math.abs(dy)) return [point[0] + (dx >= 0 ? 0.8 : -0.8), root[13]];
            return [root[12], point[1] + (dy >= 0 ? 0.8 : -0.8)];
          }, 1.0, step.retreat == "backward"));
          for (hand in heldHands) job.add(ReleaseLimb(hand, 0.2));
          job.add(WalkTo.deferred(() -> {
            final root = body.rootTransform();
            final dx = root[12] - point[0], dy = root[13] - point[1];
            final candidates = Math.abs(dx) >= Math.abs(dy)
              ? [[root[12], root[13] + 0.8], [root[12], root[13] - 0.8]] : [
                [root[12] + 0.8, root[13]],
                [root[12] - 0.8, root[13]]
              ];
            final a = Math.pow(candidates[0][0] - held.center[0], 2) + Math.pow(candidates[0][1] - held.center[1], 2);
            final b = Math.pow(candidates[1][0] - held.center[0], 2) + Math.pow(candidates[1][1] - held.center[1], 2);
            return a >= b ? candidates[0] : candidates[1];
          }, 1.0).avoiding(obstacles));
          for (hand in heldHands) heldByHand.remove(hand);
        case "press":
          final target = step.target;
          if (target == null) throw "press step needs target";
          final id = target.object;
          var point:Array<Float>;
          if (id == null) {
            final targetPoint = target.point;
            if (targetPoint == null) throw "press target needs object or point";
            point = targetPoint;
          } else {
            point = anchor(box(targets, id), target.anchor, body);
          }
          final hands = limbs(step.hand ?? "right");
          if (id != null && target.anchor == "front") {
            final button = box(targets, id);
            var resolved:Null<Array<Float>> = null;
            final resolve = () -> {
              if (resolved == null) resolved = anchor(button, "front", body);
              return resolved;
            };
            job.add(ApproachFor(point, hands[0], 1.0, hands.length == 2, resolve).avoiding(obstacles));
            job.add(Press(point, hands[0], 0.2, 0.15, resolve));
          } else {
            job.add(ApproachFor(point, hands[0], 1.0, hands.length == 2).avoiding(obstacles));
            job.add(Press(point, hands[0]));
          }
        case "wait":
          final seconds = step.seconds;
          if (seconds == null) throw "wait step needs seconds";
          job.add(Wait(seconds));
        case "playClip":
          final clip = step.clip;
          final seconds = step.seconds;
          if (clip == null || seconds == null) throw "playClip step needs clip and seconds";
          job.add(PlayClip(clip, seconds));
      }
      while (actionSteps.length < job.orderedActions().length) actionSteps.push(stepIndex);
    }
    return {job: job, holds: holds, actionSteps: actionSteps};
  }

  static function box(targets:HumanJobTargets, id:String):HumanTargetBox {
    final result = targets.box(id);
    if (result == null) throw 'Unknown job object "$id"';
    return result;
  }

  static function limbs(hand:String):Array<HumanLimb> return if (hand == "both") [ArmL,
    ArmR] else if (hand == "left") [ArmL] else [ArmR];

  /** Nearest point outside the oriented footprint, half a metre clear. */
  static function stopAt(box:HumanTargetBox, body:HumanBody):Array<Float> {
    final root = body.rootTransform();
    final c = Math.cos(box.yaw);
    final s = Math.sin(box.yaw);
    final dx = root[12] - box.center[0];
    final dy = root[13] - box.center[1];
    final lx = c * dx + s * dy;
    final ly = -s * dx + c * dy;
    var px = Math.max(-box.halfExtents[0], Math.min(box.halfExtents[0], lx));
    var py = Math.max(-box.halfExtents[1], Math.min(box.halfExtents[1], ly));
    var nx = lx - px;
    var ny = ly - py;
    var length = Math.sqrt(nx * nx + ny * ny);
    if (length < 0.000001) {
      nx = lx >= 0 ? 1.0 : -1.0;
      ny = 0.0;
      length = 1.0;
    }
    px += nx / length * 0.5;
    py += ny / length * 0.5;
    return [box.center[0] + c * px - s * py, box.center[1] + s * px + c * py];
  }

  static function anchor(box:HumanTargetBox, name:Null<String>, body:HumanBody):Array<Float> {
    if (name == "top") return [box.center[0], box.center[1], box.center[2] + box.halfExtents[2]];
    if (name == "front") {
      final root = body.rootTransform();
      final dx = root[12] - box.center[0];
      final dy = root[13] - box.center[1];
      final c = Math.cos(box.yaw);
      final s = Math.sin(box.yaw);
      final lx = c * dx + s * dy;
      final ly = -s * dx + c * dy;
      if (Math.abs(lx / box.halfExtents[0]) >= Math.abs(ly / box.halfExtents[1])) {
        return [
          box.center[0] + c * box.halfExtents[0] * (lx >= 0 ? 1 : -1),
          box.center[1] + s * box.halfExtents[0] * (lx >= 0 ? 1 : -1),
          box.center[2]
        ];
      }
      return [
        box.center[0] - s * box.halfExtents[1] * (ly >= 0 ? 1 : -1),
        box.center[1] + c * box.halfExtents[1] * (ly >= 0 ? 1 : -1),
        box.center[2]
      ];
    }
    return box.center.copy();
  }
}
