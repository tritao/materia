package motionkit.robot;

import collisionkit.CollisionDescription;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.DescribedObject;
import collisionkit.kinematics.ModelBodies;

/** A query-only projection of immutable geometry. Shapes sharing a kinematic
 * frame can use one collision body, so their relative motion inflation is zero.
 * Every original object/body pair rule is retained explicitly where remapping
 * changes its meaning: internal collisions are still checked at full margin.
 * Object ids, members, geometry and sparse margins stay unchanged. Do not use
 * this projected description for independent body transfers; rebuild from the
 * source description after any ownership/configuration change.
 */
class RigidCollisionQuery {
  public static function project(source:CollisionDescription,mapping:ModelBodies):CollisionDescription {
    var result=source.copy(),representative=[for (i in 0...source.bodies.length) i];
    var air=source.margins,contact=source.contactMargins;
    function equivalent(a:Int,b:Int):Bool {
      for (g in 0...air.groups) if (air.between(a,g)!=air.between(b,g)) return false;
      for (g in 0...contact.groups) if (contact.between(a,g)!=contact.between(b,g)) return false;
      return true;
    }
    var all=mapping.all();
    for (i in 0...all.length) {
      var body=all[i],carrier=mapping.carrier(body),pose=source.bodies[body].pose;
      for (j in 0...i) {
        var other=all[j],target=source.bodies[other],p=target.pose;
        if (mapping.carrier(other)!=carrier || source.bodies[body].fixed!=target.fixed ||
          !equivalent(source.bodies[body].group,target.group)) continue;
        if (pose.x!=p.x || pose.y!=p.y || pose.z!=p.z || pose.qx!=p.qx || pose.qy!=p.qy || pose.qz!=p.qz || pose.qw!=p.qw) continue;
        representative[body]=representative[other];break;
      }
    }
    function fixed(body:Int):Bool return body<0 || source.bodies[body].fixed;
    function mapped(body:Int):Int return body<0 ? body : representative[body];
    function rule(a:Int,b:Int):{rule:CollisionPairRule,reason:CollisionPairStatus} {
      if (a==b) return {rule:CollisionPairRule.Allow,reason:fixed(a) ? CollisionPairStatus.Static : CollisionPairStatus.Rigid};
      var authored=source.bodyRule(a,b);
      if (authored!=null && authored.rule!=CollisionPairRule.Default) return {rule:authored.rule,reason:authored.reason};
      if (fixed(a) && fixed(b)) return {rule:CollisionPairRule.Allow,reason:CollisionPairStatus.Static};
      return {rule:CollisionPairRule.Check,reason:CollisionPairStatus.Checked};
    }
    // Only pairs incident to remapped shapes can change policy. A typical cell
    // has many fixture hulls and only a few carried hulls; avoid scanning every
    // fixture/fixture pair on each scene revision.
    var changed=[for (i in 0...source.objects.length) if (mapped(source.objects[i].body)!=source.objects[i].body) i];
    var moved:Map<Int,Bool> = [];for (i in changed) moved.set(i,true);
    for (i in changed) for (j in 0...source.objects.length) {
      if (j==i || (j<i && moved.exists(j))) continue;
      var a=source.objects[i].body,b=source.objects[j].body;
      var authored=source.objectRule(i,j);
      if (authored!=null && authored.rule!=CollisionPairRule.Default) continue;
      var before=rule(a,b),after=rule(mapped(a),mapped(b));
      if (before.rule!=after.rule || before.reason!=after.reason) result.setObjectRule(i,j,before.rule,before.reason);
    }
    for (i in 0...source.objects.length) {
      var shape=source.objects[i];if (shape.body<0 || representative[shape.body]==shape.body) continue;
      result.objects[i]=new DescribedObject(shape.name,representative[shape.body],shape.offset,shape.geometry,shape.inflation,shape.source,shape.member,shape.tool);
    }
    return result;
  }
}
