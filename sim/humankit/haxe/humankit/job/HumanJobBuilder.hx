package humankit.job;

import humankit.HumanBody;
import humankit.HumanLimb;
import humankit.HumanTargetBox;
import humankit.action.ApproachFor;
import humankit.action.Pick;
import humankit.action.Place;
import humankit.action.PlayClip;
import humankit.action.Press;
import humankit.action.ReleaseLimb;
import humankit.action.Wait;
import humankit.action.WalkTo;

/** Resolves a portable job spec into world-space HumanKit actions. */
class HumanJobBuilder {
  public static function build(spec:HumanJobSpec, targets:HumanJobTargets, body:HumanBody):HumanJobBuildResult {
    var job = new HumanJob(body);
    var obstacles = targets.obstacles();
    var holds:Array<HumanJobHold> = [];
    var heldByHand:Map<Int, String> = new Map();
    var actionSteps:Array<Int> = [];
    for (stepIndex in 0...spec.steps.length) {
      var step = spec.steps[stepIndex];
      var action = step.action;
      switch action {
        case "walkTo":
          var target = step.target;
          if (target == null) throw "walkTo step needs target";
          var id = target.object;
          var point = id == null ? target.point : null;
          var via = step.via;
          if (id != null) {
            var destination = box(targets, id);
            if (via == null || via.length == 0) {
              job.add(WalkTo.deferred(() -> stopAt(destination, body),
                1.0).avoiding(obstacles));
            }
            else {
              job.add(WalkTo.along(via.copy(), 1.0, () -> stopAt(destination, body)).avoiding(obstacles));
            }
          } else {
            if (point == null) throw "walkTo target needs object or point";
            if (via == null || via.length == 0) job.add(new WalkTo(point, 1.0).avoiding(obstacles));
            else job.add(WalkTo.along(via.concat([point]), 1.0).avoiding(obstacles));
          }
        case "pick":
          var id = step.object;
          if (id == null) throw "pick step needs object";
          var b = box(targets, id);
          var point = [b.center[0], b.center[1], b.center[2] + b.halfExtents[2] + 0.01];
          var hands = limbs(step.hand ?? "right");
          var fromId = step.from;
          var restingOn = fromId == null ? null : box(targets, fromId);
          job.add(new ApproachFor(point, hands[0], 1.0, hands.length == 2, null, restingOn).avoiding(obstacles));
          var pick = new Pick(point, hands, 0.35, b);
          job.add(pick);
          for (hand in hands) holds.push({action: pick, objectId: id, grasp: point.copy(), hand: hand});
          for (hand in hands) heldByHand.set(hand, id);
        case "place":
          var heldHands = limbs(step.hand ?? "right");
          var heldId = heldByHand.get(heldHands[0]);
          if (heldId == null) throw "Place needs a preceding pick";
          var supportId = step.onto;
          if (supportId == null) throw "place step needs onto";
          var support = box(targets, supportId);
          var held = box(targets, heldId);
          var offset = step.offset;
          if (offset == null) offset = [0.0, 0.0];
          var c = Math.cos(support.yaw), s = Math.sin(support.yaw);
          var point = [
            support.center[0] + c * offset[0] - s * offset[1],
            support.center[1] + s * offset[0] + c * offset[1],
            support.center[2] + support.halfExtents[2] + held.halfExtents[2]
          ];
          job.add(new ApproachFor(point, heldHands[0], 1.0, heldHands.length == 2, null, support).avoiding(obstacles));
          var place = new Place(point, heldHands);
          job.add(place);
          for (hand in heldHands) holds.push({action: place, objectId: heldId, grasp: point.copy(), hand: hand});
          job.add(WalkTo.deferred(() -> {
            var root = body.rootTransform();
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
          for (hand in heldHands) job.add(new ReleaseLimb(hand, 0.2));
          job.add(WalkTo.deferred(() -> {
            var root = body.rootTransform();
            var dx = root[12] - point[0], dy = root[13] - point[1];
            var candidates = Math.abs(dx) >= Math.abs(dy) ? [[root[12], root[13] + 0.8], [root[12], root[13] - 0.8]] : [
              [root[12] + 0.8, root[13]],
              [root[12] - 0.8, root[13]]
            ];
            var a = Math.pow(candidates[0][0] - held.center[0], 2) + Math.pow(candidates[0][1] - held.center[1], 2);
            var b = Math.pow(candidates[1][0] - held.center[0], 2) + Math.pow(candidates[1][1] - held.center[1], 2);
            return a >= b ? candidates[0] : candidates[1];
          }, 1.0).avoiding(obstacles));
          for (hand in heldHands) heldByHand.remove(hand);
        case "press":
          var target = step.target;
          if (target == null) throw "press step needs target";
          var id = target.object;
          var point:Array<Float>;
          if (id == null) {
            var targetPoint = target.point;
            if (targetPoint == null) throw "press target needs object or point";
            point = targetPoint;
          } else {
            point = anchor(box(targets, id), target.anchor, body);
          }
          var hands = limbs(step.hand ?? "right");
          if (id != null && target.anchor == "front") {
            var button = box(targets, id);
            var resolved:Null<Array<Float>> = null;
            var resolve = () -> {
              if (resolved == null) resolved = anchor(button, "front", body);
              return resolved;
            };
            job.add(new ApproachFor(point, hands[0], 1.0, hands.length == 2, resolve).avoiding(obstacles));
            job.add(new Press(point, hands[0], 0.2, 0.15, resolve));
          } else {
            job.add(new ApproachFor(point, hands[0], 1.0, hands.length == 2).avoiding(obstacles));
            job.add(new Press(point, hands[0]));
          }
        case "wait":
          var seconds = step.seconds;
          if (seconds == null) throw "wait step needs seconds";
          job.add(new Wait(seconds));
        case "playClip":
          var clip = step.clip;
          var seconds = step.seconds;
          if (clip == null || seconds == null) throw "playClip step needs clip and seconds";
          job.add(new PlayClip(clip, seconds));
      }
      while (actionSteps.length < job.orderedActions().length) actionSteps.push(stepIndex);
    }
    return {job: job, holds: holds, actionSteps: actionSteps};
  }

  static function box(targets:HumanJobTargets, id:String):HumanTargetBox {
    var result = targets.box(id);
    if (result == null) throw 'Unknown job object "$id"';
    return result;
  }

  static function limbs(hand:String):Array<HumanLimb> return hand == "both" ? [ArmL,
    ArmR] : hand == "left" ? [ArmL] : [ArmR];

  /** Nearest point outside the oriented footprint, half a metre clear. */
  static function stopAt(box:HumanTargetBox, body:HumanBody):Array<Float> {
    var root = body.rootTransform();
    var c = Math.cos(box.yaw), s = Math.sin(box.yaw);
    var dx = root[12] - box.center[0], dy = root[13] - box.center[1];
    var lx = c * dx + s * dy, ly = -s * dx + c * dy;
    var px = Math.max(-box.halfExtents[0], Math.min(box.halfExtents[0], lx));
    var py = Math.max(-box.halfExtents[1], Math.min(box.halfExtents[1], ly));
    var nx = lx - px, ny = ly - py;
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
      var root = body.rootTransform();
      var dx = root[12] - box.center[0], dy = root[13] - box.center[1];
      var c = Math.cos(box.yaw), s = Math.sin(box.yaw);
      var lx = c * dx + s * dy, ly = -s * dx + c * dy;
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
