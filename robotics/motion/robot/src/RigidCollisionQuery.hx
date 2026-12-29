package materia.motion.robot;

import materia.collision.CollisionDescription;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.DescribedObject;
import materia.collision.kinematics.ModelBodies;

/**
 * A query-only projection of immutable geometry. Shapes sharing a kinematic
 * frame can use one collision body, so their relative motion inflation is zero.
 * Every original object/body pair rule is retained explicitly where remapping
 * changes its meaning: internal collisions are still checked at full margin.
 * Object ids, members, geometry and sparse margins stay unchanged. Do not use
 * this projected description for independent body transfers; rebuild from the
 * source description after any ownership/configuration change.
 */
class RigidCollisionQuery {
  public static function project(source:CollisionDescription, mapping:ModelBodies):CollisionDescription {
    final result = source.copy();
    final representative = [for (i in 0...source.bodies.length) i];
    final air = source.margins;
    final contact = source.contactMargins;
    function equivalent(a:Int, b:Int):Bool {
      for (g in 0...air.groups) {
        if (air.between(a, g) != air.between(b, g)) return false;
      }
      for (g in 0...contact.groups) {
        if (contact.between(a, g) != contact.between(b, g)) return false;
      }
      return true;
    }
    final all = mapping.all();
    // Keep a qualified fixed payload assembly distinct from the carrier's
    // structural assembly. Folding only some of its children into the robot
    // can turn uniform rigid/check body rules into huge shape exception sets.
    // Singleton loose payloads retain the previous compact projection.
    final parents = [for (i in 0...source.bodies.length) i];
    final sizes = [for (_ in source.bodies) 1];
    final carriers = [for (i in 0...source.bodies.length) mapping.carrier(i)];
    function root(body:Int):Int {
      while (parents[body] != body) body = parents[body];
      return body;
    }
    function sameFrame(a:Int, b:Int):Bool {
      final first = source.bodies[a];
      final second = source.bodies[b];
      final p = first.pose;
      final q = second.pose;
      return carriers[a] >= 0 && carriers[a] == carriers[b] && first.fixed == second.fixed && p.x == q.x && p.y == q.y
        && p.z == q.z && p.qx == q.qx && p.qy == q.qy && p.qz == q.qz && p.qw == q.qw;
    }
    for (rule in source.bodyRules) {
      if (rule.a >= 0 && rule.b >= 0 && rule.rule == CollisionPairRule.Allow
        && rule.reason == CollisionPairStatus.Rigid && sameFrame(rule.a, rule.b)) {
        final a = root(rule.a);
        final b = root(rule.b);
        if (a != b) {
          parents[b] = a;
          sizes[a] += sizes[b];
        }
      }
    }
    for (i in 0...all.length) {
      final body = all[i];
      final carrier = mapping.carrier(body);
      final pose = source.bodies[body].pose;
      for (j in 0...i) {
        final other = all[j];
        final target = source.bodies[other];
        final p = target.pose;
        if (sizes[root(body)] > 1 && root(body) != root(other)) continue;
        if (mapping.carrier(other) != carrier || source.bodies[body].fixed != target.fixed
          || !equivalent(source.bodies[body].group, target.group)) {
          continue;
        }
        if (pose.x != p.x || pose.y != p.y || pose.z != p.z || pose.qx != p.qx || pose.qy != p.qy || pose.qz != p.qz
          || pose.qw != p.qw) {
          continue;
        }
        representative[body] = representative[other];
        break;
      }
    }
    function fixed(body:Int):Bool return body < 0 || source.bodies[body].fixed;
    function mapped(body:Int):Int return body < 0 ? body : representative[body];
    function rule(a:Int, b:Int):{rule:CollisionPairRule, reason:CollisionPairStatus} {
      if (a == b) {
        return {
          rule: CollisionPairRule.Allow,
          reason: fixed(a) ? CollisionPairStatus.Static : CollisionPairStatus.Rigid
        };
      }
      final authored = source.bodyRule(a, b);
      if (authored != null && authored.rule != CollisionPairRule.Default)
        return {rule: authored.rule, reason: authored.reason};
      if (fixed(a) && fixed(b)) return {rule: CollisionPairRule.Allow, reason: CollisionPairStatus.Static};
      return {rule: CollisionPairRule.Check, reason: CollisionPairStatus.Checked};
    }
    // Ownership rules are body-wide. Decide whether a remapped body pair
    // changes before visiting its shapes; most panel/environment pairs keep
    // Check and most fixed payload children keep Rigid. This avoids a full
    // compound-hull/environment product merely to rediscover the same policy.
    final shapes:Map<Int, Array<Int>> = [];
    for (i in 0...source.objects.length) {
      final body = source.objects[i].body;
      var list = shapes.get(body);
      if (list == null) {
        list = [];
        shapes.set(body, list);
      }
      list.push(i);
    }
    final changed = [for (body in shapes.keys()) if (mapped(body) != body) body];
    final moved:Map<Int, Bool> = [];
    for (body in changed) moved.set(body, true);
    for (a in changed) {
      for (b => value in shapes) {
        if (a == b || (b < a && moved.exists(b))) continue;
        final before = rule(a, b);
        final after = rule(mapped(a), mapped(b));
        if (before.rule == after.rule && before.reason == after.reason) continue;
        final first = shapes.get(a);
        final second = value;
        if (first == null || second == null) throw "Rigid projection lost its indexed shapes";
        for (i in first) {
          for (j in second) {
            final authored = source.objectRule(i, j);
            if (authored != null && authored.rule != CollisionPairRule.Default) continue;
            result.setObjectRule(i, j, before.rule, before.reason);
          }
        }
      }
    }
    for (i in 0...source.objects.length) {
      final shape = source.objects[i];
      if (shape.body < 0 || representative[shape.body] == shape.body) continue;
      result.objects[i] = DescribedObject(shape.name,
        representative[shape.body],
        shape.offset,
        shape.geometry,
        {
          inflation: shape.inflation,
          source: shape.source,
          member: shape.member,
          tool: shape.tool
        });
    }
    return result;
  }
}
