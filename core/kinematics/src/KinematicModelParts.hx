package materia.kinematics;

import materia.spatial.Transform3;

/** The arrays `KinematicModelBuilder` compiles, handed to `KinematicModel` in one piece. */
internal class KinematicModelParts {
  internal var bodyIds:Array<String> = [];
  internal var bodyParentJoint:Array<Int> = [];
  internal var bodyRootPoses:Array<Transform3> = [];
  internal var bodyOrder:Array<Int> = [];
  internal var bodyChain:Array<Array<Int>> = [];
  internal var bodyRoot:Array<Int> = [];
  internal var jointIds:Array<String> = [];
  internal var jointKind:Array<JointKind> = [];
  internal var jointParent:Array<Int> = [];
  internal var jointChild:Array<Int> = [];
  internal var jointParentTJoint:Array<Float> = [];
  internal var jointJointTChild:Array<Float> = [];
  internal var jointAxis:Array<Float> = [];
  internal var jointOrder:Array<Int> = [];
  internal var jointValueOrder:Array<Int> = [];
  internal var jointDof:Array<Int> = [];
  internal var jointSource:Array<Int> = [];
  internal var jointRatio:Array<Float> = [];
  internal var jointOffset:Array<Float> = [];
  internal var jointScale:Array<Float> = [];
  internal var jointTermStart:Array<Int> = [];
  internal var jointTermDof:Array<Int> = [];
  internal var jointTermScale:Array<Float> = [];
  internal var jointConstant:Array<Float> = [];
  internal var jointLower:Array<Float> = [];
  internal var jointUpper:Array<Float> = [];
  internal var jointDefault:Array<Float> = [];
  internal var dofJoint:Array<Int> = [];
  internal var dofLower:Array<Float> = [];
  internal var dofUpper:Array<Float> = [];
  internal var frameIds:Array<String> = [];
  internal var frameBody:Array<Int> = [];
  internal var frameOffset:Array<Float> = [];
  internal var closureIds:Array<String> = [];
  internal var closureKind:Array<ClosureKind> = [];
  internal var closureFrameA:Array<Int> = [];
  internal var closureFrameB:Array<Int> = [];
  internal var closureAxis:Array<Float> = [];
  internal var closureTolerance:Array<Null<Float>> = [];
  /** Planar offset, distance or angle of each closure (0 when the kind has none). */
  internal var closureValue:Array<Float> = [];
  /** Optional oriented axis alignment sign (+1 same direction, -1 opposite, 0 unsigned). */
  internal var closureAxisSign:Array<Float> = [];

  internal function new() {}
}
