import RackScenario.RackLayout;
import materia.human.HumanBodyProxy;
import materia.human.HumanTargetBox;

/**
 * Diagnostic: the whole body against the rack and the table. For each layout the rack-to-table job runs and every body capsule
 * is measured against both boxes each tick, in three dimensions; the deepest any capsule sank into a box is reported by capsule.
 * HUMANKIT_BODYCLEAR=1 (HUMANKIT_CHARACTER picks the character). Hands are listed apart: a hand lays the part on the table.
 */
class BodyClearanceProbe {
  public static function run():Void {
    final character = std.process.Environment.variable("HUMANKIT_CHARACTER") != null
      ? std.process.Environment.variable("HUMANKIT_CHARACTER")
      : "quaternius/worker-ual.glb";
    for (hand in ["right", "left"]) {
      for (surface in [1.06, 0.7, 0.4, 0.35]) {
        for (half in [0.2, 0.4]) {
          final layout:RackLayout = {hand: hand, surface: surface, yaw: 0.0, surfaceHalf: half, character: character};
          final scenario = RackScenario.build(true, layout);
          final body = scenario.worker.body;
          final proxy = HumanBodyProxy.standard(body.character.pose, body.description);
          final worst:Map<String, {depth:Float, tick:Int, phase:String}> = Map();
          var ticks = 0;
          while (!scenario.worker.currentJobDone() && ticks++ < 1500) {
            scenario.tick();
            final placed = proxy.place(body.character.pose, body.rootTransform());
            for (index in 0...proxy.capsules.length) {
              final capsule = proxy.capsules[index];
              final at = placed[index];
              final axis = rotate(at.rotation, [0.0, 0.0, 1.0]);
              final halfLen = capsule.length * 0.5;
              for (box in [scenario.rack, scenario.table]) {
                for (step in 0...9) {
                  final k = -halfLen + capsule.length * step / 8.0;
                  final point = [at.center[0] + axis[0] * k, at.center[1] + axis[1] * k, at.center[2] + axis[2] * k];
                  final depth = capsule.radius - distance(point, box);
                  final known = worst.get(capsule.name);
                  if (depth > 0.0 && (known == null || depth > known.depth)) {
                    worst.set(capsule.name, {
                      depth: depth,
                      tick: ticks,
                      phase: scenario.worker.currentActionLabel() + (body.walker.isWalking() ? "+walking" : "")
                        + (body.kneelAmount() > 0.02 ? "+kneeling" : "") + (body.crouchAmount() > 0.02
                        ? "+crouched" : "")
                    });
                  }
                }
              }
            }
          }
          final lines:Array<String> = [];
          for (name => entry in worst)
            lines.push('$name ${Math.round(entry.depth * 1000)} mm at ${entry.tick} (${entry.phase})');
          lines.sort((a, b) -> std.Comparison.compare(a, b));
          println('CLEAR hand=$hand surface=$surface half=$half: ' + (lines.length
            == 0 ? "no capsule inside a box" : lines.join("; ")));
        }
      }
    }
  }

  /** Distance from a point to a box (negative inside, by how far in), the box turned about Z by its yaw. */
  static function distance(point:Array<Float>, box:HumanTargetBox):Float {
    final c = Math.cos(box.yaw);
    final s = Math.sin(box.yaw);
    final dx = point[0] - box.center[0];
    final dy = point[1] - box.center[1];
    final dz = point[2] - box.center[2];
    final q = [
      Math.abs(c * dx + s * dy) - box.halfExtents[0],
      Math.abs(-s * dx + c * dy) - box.halfExtents[1],
      Math.abs(dz) - box.halfExtents[2]
    ];
    final outside = Math.sqrt(Math.pow(Math.max(q[0], 0.0),
      2) + Math.pow(Math.max(q[1], 0.0), 2) + Math.pow(Math.max(q[2], 0.0), 2));
    return outside > 0.0 ? outside : Math.max(q[0], Math.max(q[1], q[2]));
  }

  static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    final tx = 2 * (y * v[2] - z * v[1]);
    final ty = 2 * (z * v[0] - x * v[2]);
    final tz = 2 * (x * v[1] - y * v[0]);
    return [
      v[0] + w * tx + y * tz - z * ty,
      v[1] + w * ty + z * tx - x * tz,
      v[2] + w * tz + x * ty - y * tx
    ];
  }
}
