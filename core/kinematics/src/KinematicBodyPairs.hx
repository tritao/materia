package materia.kinematics;

/**
 * The body pairs of a model that a collision world should not check, with
 * their reasons (COLLISION.md CL-D1, CL-D3): rigid, adjacent and closure
 * pairs. They follow from the model's structure alone; the caller turns
 * them into its collision world's rules. Overlap at a reference
 * configuration is the world's to find, since it needs the geometry.
 */
class KinematicBodyPairs {
  /** Every related pair of `model`'s bodies, once each, in body order; a pair takes its first reason of rigid, adjacent, closure. */
  public static function of(model:KinematicModel):Array<BodyPair> {
    final group = rigidGroups(model);
    final count = model.bodyCount();
    final relation:Array<Null<BodyPairRelation>> = [for (_ in 0...count * count) null];
    function mark(a:Int, b:Int, kind:BodyPairRelation):Void {
      if (a == b) return;
      final i = a < b ? a * count + b : b * count + a;
      final known = relation[i];
      if (known == null || (known:Int) > (kind:Int)) relation[i] = kind;
    }
    // Groups joined by one movable joint, and groups meeting through a closure.
    final groupAdjacent:Array<Array<Int>> = [];
    for (joint in 0...model.jointCount()) {
      if (model.jointKind[joint] == JointKind.Fixed) continue;
      groupAdjacent.push([group[model.jointParent[joint]], group[model.jointChild[joint]]]);
    }
    final groupClosure:Array<Array<Int>> = [];
    for (closure in 0...model.closureCount()) {
      groupClosure.push([
        group[model.frameBody[model.closureFrameA[closure]]],
        group[model.frameBody[model.closureFrameB[closure]]]
      ]);
    }
    // Mechanically coupled joints sharing one rigid group (screw/nut, rack/pinion,
    // meshing gears) form a drive closure between their other two rigid groups.
    for (joint in 0...model.jointCount()) {
      if (model.jointKind[joint] == JointKind.Fixed) continue;
      if (model.jointSource[joint] == -1) continue;
      final fP = group[model.jointParent[joint]];
      final fC = group[model.jointChild[joint]];
      function coupleWith(leader:Int):Void {
        if (leader < 0 || leader == joint || model.jointKind[leader] == JointKind.Fixed) return;
        final lP = group[model.jointParent[leader]];
        final lC = group[model.jointChild[leader]];
        if (fP == lP && fC != lC) groupClosure.push([fC, lC]);
        else if (fP == lC && fC != lP) groupClosure.push([fC, lP]);
        else if (fC == lP && fP != lC) groupClosure.push([fP, lC]);
        else if (fC == lC && fP != lP) groupClosure.push([fP, lP]);
      }
      if (model.jointSource[joint] >= 0) coupleWith(model.jointSource[joint]);
      for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
        coupleWith(model.dofJoint[model.jointTermDof[term]]);
      }
    }
    for (a in 0...count) {
      for (b in a + 1...count) {
        if (group[a] == group[b]) {
          mark(a, b, Rigid);
          continue;
        }
        for (link in groupAdjacent) {
          if (sameGroups(link, group[a], group[b])) mark(a, b, Adjacent);
        }
        for (link in groupClosure) {
          if (sameGroups(link, group[a], group[b])) mark(a, b, Closure);
        }
      }
    }
    final pairs:Array<BodyPair> = [];
    for (a in 0...count) {
      for (b in a + 1...count) {
        final kind = relation[a * count + b];
        if (kind != null) pairs.push(BodyPair(a, b, kind));
      }
    }
    return pairs;
  }

  /** Per body: the top body of the group it is rigidly fixed to (through fixed joints). */
  public static function rigidGroups(model:KinematicModel):Array<Int> {
    final group = [for (body in 0...model.bodyCount()) body];
    for (body in model.bodyOrder) {
      final joint = model.bodyParentJoint[body];
      if (joint >= 0 && model.jointKind[joint] == JointKind.Fixed) group[body] = group[model.jointParent[joint]];
    }
    return group;
  }

  static function sameGroups(link:Array<Int>,
      g:Int, h:Int):Bool return (link[0] == g && link[1] == h) || (link[0] == h && link[1] == g);
}
