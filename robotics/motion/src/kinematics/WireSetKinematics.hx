package materia.motion.kinematics;

import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/**
 * Parallel installed wires share four tower axes. The selected base wire
 * defines authored station coordinates; every wire independently certifies
 * its own spring, including the interior of a straight joint span.
 */
class WireSetKinematics implements RuledKinematics {
  public final wires:Array<WireKinematics>;
  public final base:WireKinematics;

  public function new(wires:Array<WireKinematics>, baseIndex:Int = 0) {
    if (wires == null || wires.length == 0 || baseIndex < 0
      || baseIndex >= wires.length) {
      throw "Wire set needs installed wires and a valid base index";
    }
    this.wires = wires.copy();
    for (wire in wires) {
      if (wire == null) throw "Wire set contains missing geometry";
    }
    base = wires[baseIndex];
    final names = Map<String, Bool>();
    for (wire in wires) {
      if (wire.left.plane != base.left.plane || wire.right.plane != base.right.plane
        || wire.stationA != base.stationA || wire.stationB != base.stationB) {
        throw "Installed wire set must share tower and material station planes";
      }
      if (names.exists(wire.springId)) throw "Installed wires need distinct spring identifiers";
      names.set(wire.springId, true);
    }
  }

  public function jointCount():Int return 4;
  public function fork():KinematicsSolver return this;
  public function affineMap():Null<AffineJointMap> return base.affineMap();
  public function forward(q:Array<Float>):Transform3 return base.forward(q);
  public function stationPoints(q:Array<Float>):Array<Float> return base.stationPoints(q);
  public function allStationPoints(q:Array<Float>):Array<Array<Float>> return [for (wire in wires)
    wire.stationPoints(q)];
  public function ruledProblem(q:Array<Float>):Null<String> {
    for (wire in wires) {
      final problem = wire.springProblem(q);
      if (problem != null) return problem;
    }
    return null;
  }
  public function linearSpanProblem(start:Array<Float>, end:Array<Float>):Null<String> {
    for (wire in wires) {
      final problem = wire.linearSpanProblem(start, end);
      if (problem != null) return problem;
    }
    return null;
  }
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    final q = base.solvePose(target, seed, tolerance, freedom);
    return q == null || ruledProblem(q) != null ? null : q;
  }
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    return [for (q in base.sampleCandidates(target, maxCount, tolerance, freedom)) if (ruledProblem(q) == null) q];
  }
  public function solveDifferential(q:Array<Float>,
      twist:Twist6, ?redundancyRate:Array<Float>, ?freedom:OrientationPolicy):Null<Array<Float>>
    return ruledProblem(q) == null ? base.solveDifferential(q, twist, redundancyRate, freedom) : null;
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> return request.followPointByPoint(this);
}
