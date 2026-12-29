package materia.process;

import materia.collision.CollisionGeometry;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.LinkId;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** CAD wire dimensions, attachment link, tip pose, and collision pairing rules for `ProbeWire.describe`. */
typedef ProbeWireSpec = {
  link:LinkId,
  tip:Transform3,
  diameter:Float,
  stickout:Float,
  toolObjects:Array<Int>,
  workObjects:Array<Int>,
  ?airMargin:Float
}

/** The probe's wire in the shared collision description, with dimensions for stopping bounds. */
class ProbeWire {
  public static inline final NAME:String = "contact sensing wire";
  final extent:Float;

  function new(public final arm:Manipulator, final link:LinkId, final centre:Vec3, radius:Float, halfLength:Float,
      public final object:Int) {
    extent = Math.sqrt(halfLength * halfLength + radius * radius);
  }

  /** The welder cuts a flat end; cylinder length and diameter equal the declared CAD wire. */
  public static function describe(scene:CollisionSceneBuilder,
      arm:Manipulator,
      spec:ProbeWireSpec):ProbeWire {
    final link = spec.link;
    final tip = spec.tip;
    final diameter = spec.diameter;
    final stickout = spec.stickout;
    final toolObjects = spec.toolObjects;
    final workObjects = spec.workObjects;
    final airMargin = spec.airMargin ?? WeldPathPlanner.AIR_MARGIN;
    if (arm == null || scene.arm != arm || tip == null || !Math.isFinite(diameter)
      || diameter <= 0 || !Math.isFinite(stickout) || stickout <= 0 || !Math.isFinite(airMargin)
      || airMargin <= 0) {
      throw "Probe wire needs a matching description, CAD dimensions and its link-local tip";
    }
    final radius = diameter / 2;
    final halfLength = stickout / 2;
    final offset = tip.compose(Transform3.from(Vec3(0, 0, -stickout / 2), Quat.identity()));
    final name = NAME;
    scene.addGeometry(name, Mechanism(scene.owner, link), CollisionGeometry.Cylinder(radius, halfLength), offset, true);
    final index = scene.object(name);
    for (tool in toolObjects) {
      scene.pair(name,
        scene.description.objects[tool].name,
        CollisionPairRule.Allow,
        CollisionPairStatus.Rigid);
    }
    for (work in workObjects) {
      scene.pair(name,
        scene.description.objects[work].name,
        CollisionPairRule.Touch,
        CollisionPairStatus.Checked,
        airMargin,
        0.0);
    }
    scene.description
      .note("Contact sensing wire: exact flat-ended cylinder matches the cut wire diameter and stickout, including the distal rim; no rounded-end assumption or box approximation");
    return ProbeWire(arm, link, offset.translation(), radius, halfLength, index);
  }

  /** Distal lever bound of the same flat-ended cylinder used by native point and continuous collision queries. */
  public function extentFrom(q:Array<Float>, origin:Vec3):Float {
    final pose = arm.linkPoses(q, [link])[0];
    return pose.transformPointVec(centre).sub(origin).norm() + extent;
  }
}
