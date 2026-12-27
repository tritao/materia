package collisionkit;

/**
 * Whole-member interfaces on one completed query description. Isolated body
 * margin rows preserve every unrelated pair; shared mechanism bodies retain
 * exact object exceptions instead. Authored object rules/margins keep precedence
 * over this uniform default. Collect geometry before using this helper;
 * build/project this query afterwards, rather than appending another query or
 * assigning new margin classes. Transfer-capable source descriptions stay separate.
 */
class UniformContactPolicy {
  final description:CollisionDescription;
  final isolated:Map<Int, Int> = [];

  public function new(description:CollisionDescription) {
    if (description == null) throw "Uniform contacts need a completed query description";
    this.description = description;
  }

  function marginGroup(body:Int):Int {
    var known = isolated.get(body);
    if (known != null) return known;
    var previous = description.bodies[body], air = description.margins, contact = description.contactMargins;
    var next = description.groupCount();
    for (group in 0...next) {
      description.setGroupMargins(next,
        group,
        air.between(previous.group, group),
        contact.between(previous.group, group));
    }
    description.setGroupMargins(next,
      next,
      air.between(previous.group, previous.group),
      contact.between(previous.group, previous.group));
    description.bodies[body] = new DescribedBody(previous.name, next, previous.fixed, previous.pose);
    isolated.set(body, next);
    return next;
  }

  /** False means an optional named member is absent; no policy changes occur. */
  public function pair(first:String,
      second:String,
      rule:CollisionPairRule,
      reason:CollisionPairStatus,
      margin:Float = 0):Bool {
    if (first == null || second == null || first == second || !Math.isFinite(margin) || margin < 0)
      throw "Uniform contacts need distinct member identities and a finite nonnegative margin";
    var a = [for (i in 0...description.objects.length) if (description.objects[i].member == first) i];
    var b = [for (i in 0...description.objects.length) if (description.objects[i].member == second) i];
    if (a.length == 0 || b.length == 0) return false;
    var x = description.objects[a[0]].body, y = description.objects[b[0]].body, shared = x < 0 || y < 0 || x == y;
    for (i in a) {
      if (description.objects[i].body != x) shared = true;
    }
    for (j in b) {
      if (description.objects[j].body != y) shared = true;
    }
    for (object in description.objects) {
      if ((object.body == x && object.member != first) || (object.body == y && object.member != second)) {
        shared = true;
        break;
      }
    }
    if (shared) {
      for (i in a) {
        for (j in b) {
          var authored = description.objectRule(i, j);
          if (authored == null || authored.rule == CollisionPairRule.Default) {
            description.setObjectRule(i, j, rule,
              reason);
          }
          var air = description.objectMargin(i, j), contact = description.objectMargin(i, j, true);
          description.setObjectMargins(i, j, air ?? margin, contact ?? margin);
        }
      }
    } else {
      description.setBodyRule(x, y, rule, reason);
      description.setGroupMargins(marginGroup(x), marginGroup(y), margin, margin);
    }
    return true;
  }
}
