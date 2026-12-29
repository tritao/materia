package materia.motion.robot;

import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** Geometric branch enumeration, independent of timing and process runners. */
interface AnalyticIk {
  function family():String;
  function jointCount():Int;
  function forward(q:Array<Float>):Transform3;
  function branches(target:Transform3, seed:Array<Float>, ?freedom:OrientationPolicy):Array<AnalyticBranch>;
}

/** A geometric branch and its legal periodic lift; singularities stay explicit. */
class AnalyticBranch {
  public final q:Array<Float>;
  /** Numeric fallback cannot classify geometric singularities. */
  public final singularityKnown:Bool;
  public final configuration:Null<SixAxisConfiguration>;

  public function new(q:Array<Float>,
      public final branch:Int,
      public final singular:Bool,
      singularityKnown:Bool = true,
      ?configuration:SixAxisConfiguration) {
    this.q = q.copy();
    this.singularityKnown = singularityKnown;
    this.configuration = configuration;
  }
}
