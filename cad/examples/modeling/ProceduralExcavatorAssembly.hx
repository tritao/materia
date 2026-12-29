import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;

private typedef PlanarPoint = {
  x:Float,
  z:Float
}

private typedef PinRef = {
  part:String,
  pin:String
}

private typedef CylinderSpec = {
  label:String,
  support:PinRef,
  target:PinRef,
  outer:String,
  inner:String,
  outerPin:PlanarPoint,
  outerEnd:PlanarPoint,
  innerPin:PlanarPoint,
  innerEnd:PlanarPoint
}

private typedef AimedMateSpec = {
  joint:String,
  parent:String,
  parentConnector:String,
  child:String,
  childConnector:String,
  localStart:PlanarPoint,
  localEnd:PlanarPoint,
  target:PlanarPoint
}

/** A posed excavator mechanism. Coordinates are millimetres in each part's CAD frame. */
class ProceduralExcavatorAssembly {
  static inline final DEG:Float = Math.PI / 180;

  public static function buildDefinition():AssemblyDefinition return buildModel().definition("excavator");

  public static function buildState():AssemblyStateRecord {
    final state = buildModel().initialState("excavator");
    // The three hinges are driven; the links and cylinders on their loops are dependent. Start near the
    // authored pose to choose the same linkage branch, then let the closure solver restore pin
    // coincidence and cylinder lengths.
    for (joint in state.dependentJoints()) {
      state.setJoint(joint,
        state.joint(joint) + (joint.endsWith("-slide") ? 0.1 : 0.002));
    }
    final result = state.solveClosures();
    if (!result.converged) throw 'Excavator closure solve failed: ${result.message} (${result.closureIds.join(", ")})';
    return state.record();
  }

  static function buildModel():AssemblyModel {
    final model = AssemblyModel();
    for (name in [
      "Base",
      "BasePin",
      "Boom",
      "Stick",
      "Bucket",
      "BucketLink1",
      "BucketLink2",
      "BoomCylinderOuter",
      "BoomCylinderInner",
      "StickCylinderOuter",
      "StickCylinderInner",
      "BucketCylinderOuter",
      "BucketCylinderInner"
    ]) {
      model.add(id(name));
    }

    point(model, "Base", "boom", -1, 85);
    point(model, "Base", "pin", -1, 85);
    point(model, "Base", "boomCylinder", -14, 53);
    point(model, "BasePin", "center", -1, 85);
    point(model, "Boom", "base", -1, 85);
    point(model, "Boom", "tip", 225.84, 228.85);
    point(model, "Boom", "boomCylinder", 114.56, 149.39);
    point(model, "Boom", "stickCylinder", 187.32, 202.82);
    point(model, "Stick", "base", 49, 184);
    point(model, "Stick", "tip", 373.9, 99.4);
    point(model, "Stick", "stickCylinder", 172.12, 145.93);
    point(model, "Stick", "bucketCylinder", 290, 116);
    point(model, "Stick", "link", 320, 108);
    point(model, "Bucket", "base", 137, 119);
    point(model, "Bucket", "link", 186, 78.12);
    point(model, "Bucket", "bucketCylinder", 186, 78.12);

    model.mate("base-pin", "fixed", id("Base"), "pin", id("BasePin"), "center");
    model.mate("boom-hinge", "revolute", id("Base"), "boom", id("Boom"), "base", -20 * DEG);
    model.mate("stick-hinge", "revolute", id("Boom"), "tip", id("Stick"), "base", 0);
    model.mate("bucket-hinge", "revolute", id("Stick"), "tip", id("Bucket"), "base", 35 * DEG);
    for (hinge in ["boom-hinge", "stick-hinge", "bucket-hinge"]) model.drive(hinge);

    // Two links close the bucket linkage between its bored pin and a stick datum.
    final link1Root = {x: 119.78, z: 110.05};
    final link1Tip = {x: 139.22, z: 152.95};
    final link2Root = {x: 114.11, z: 104.205};
    final link2Tip = {x: 144.89, z: 158.795};
    point(model, "BucketLink1", "root", link1Root.x, link1Root.z);
    point(model, "BucketLink1", "tip", link1Tip.x, link1Tip.z);
    point(model, "BucketLink2", "root", link2Root.x, link2Root.z);
    point(model, "BucketLink2", "tip", link2Tip.x, link2Tip.z);
    final start = model.worldPoint(id("Stick"), "link");
    final end = model.worldPoint(id("Bucket"), "link");
    final length1 = distance(link1Root.x, link1Root.z, link1Tip.x, link1Tip.z);
    final length2 = distance(link2Root.x, link2Root.z, link2Tip.x, link2Tip.z);
    final middle = circleIntersection(start.x, start.z, end.x, end.z, length1, length2);
    mateAimed(model, {
      joint: "link-one-hinge",
      parent: id("Stick"),
      parentConnector: "link",
      child: id("BucketLink1"),
      childConnector: "root",
      localStart: link1Root,
      localEnd: link1Tip,
      target: middle
    });
    mateAimed(model, {
      joint: "link-two-hinge",
      parent: id("BucketLink1"),
      parentConnector: "tip",
      child: id("BucketLink2"),
      childConnector: "root",
      localStart: link2Root,
      localEnd: link2Tip,
      target: {x: end.x, z: end.z}
    });
    model.constrain("bucket-link-closure", "revolute", id("Bucket"), "link", id("BucketLink2"), "tip");

    cylinder(model, {
      label: "Boom",
      support: {part: "Base", pin: "boomCylinder"},
      target: {part: "Boom", pin: "boomCylinder"},
      outer: "BoomCylinderOuter",
      inner: "BoomCylinderInner",
      outerPin: {x: -14, z: 53},
      outerEnd: {x: 39.75, z: 214.25},
      innerPin: {x: 11, z: 128},
      innerEnd: {x: 77, z: 295}
    });
    cylinder(model, {
      label: "Stick",
      support: {part: "Boom", pin: "stickCylinder"},
      target: {part: "Stick", pin: "stickCylinder"},
      outer: "StickCylinderOuter",
      inner: "StickCylinderInner",
      outerPin: {x: 39, z: 174},
      outerEnd: {x: 209, z: 134},
      innerPin: {x: 84, z: 132},
      innerEnd: {x: 257, z: 92}
    });
    cylinder(model, {
      label: "Bucket",
      support: {part: "Stick", pin: "bucketCylinder"},
      target: {part: "Bucket", pin: "bucketCylinder"},
      outer: "BucketCylinderOuter",
      inner: "BucketCylinderInner",
      outerPin: {x: 87, z: 150},
      outerEnd: {x: 245, z: 83},
      innerPin: {x: 128, z: 119},
      innerEnd: {x: 291, z: 52}
    });

    return model;
  }

  static function point(model:AssemblyModel, part:String, name:String, x:Float, z:Float):Void model.connector(id(part),
    name,
    AssemblyFrames.translation(x, 0, z));

  static function cylinder(model:AssemblyModel, spec:CylinderSpec):Void {
    final outerId = id(spec.outer);
    final innerId = id(spec.inner);
    point(model, spec.outer, "hinge", spec.outerPin.x, spec.outerPin.z);
    final outerSlide = planarSlide(spec.outerPin.x, spec.outerPin.z,
      spec.outerEnd.x - spec.outerPin.x, spec.outerEnd.z - spec.outerPin.z);
    model.connector(outerId, "slide", outerSlide);
    model.connector(innerId, "slide",
      planarSlide(spec.innerEnd.x, spec.innerEnd.z,
      spec.innerEnd.x - spec.innerPin.x, spec.innerEnd.z - spec.innerPin.z));
    point(model, spec.inner, "eye", spec.innerEnd.x, spec.innerEnd.z);
    final end = model.worldPoint(id(spec.target.part), spec.target.pin);
    mateAimed(model, {
      joint: spec.label + "-cylinder-hinge",
      parent: id(spec.support.part),
      parentConnector: spec.support.pin,
      child: outerId,
      childConnector: "hinge",
      localStart: spec.outerPin,
      localEnd: spec.outerEnd,
      target: {x: end.x, z: end.z}
    });
    final slideWorld = AssemblyFrames.compose(model.pose(outerId), outerSlide);
    final slideAxis = AssemblyFrames.transformPoint(slideWorld, 0, 1, 0);
    final travel = (end.x
      - slideWorld.x) * (slideAxis.x - slideWorld.x) + (end.z - slideWorld.z) * (slideAxis.z - slideWorld.z);
    model.mate(spec.label + "-cylinder-slide", "prismatic", outerId, "slide", innerId, "slide", travel);
    model.constrain(spec.label + "-cylinder-rod-pin", "revolute", id(spec.target.part), spec.target.pin, innerId,
      "eye");
  }

  /** Shared slide frame twist keeps both eye axes parallel to the pin axes. */
  static function planarSlide(x:Float, z:Float, dx:Float, dz:Float):materia.assembly.AssemblyRecord.AssemblyFrame {
    if (distance(0, 0, dx, dz) < 1e-9) throw "Cylinder slide has zero length";
    final base = AssemblyFrames.alongY(0, 0, 0, 1, 0, 0);
    final rotation = AssemblyFrames.compose(AssemblyFrames.turnY(-Math.atan2(dz, dx)), base);
    return AssemblyFrames.compose(AssemblyFrames.translation(x, 0, z), rotation);
  }

  static function mateAimed(model:AssemblyModel, spec:AimedMateSpec):Void {
    final start = model.worldPoint(spec.parent, spec.parentConnector);
    final localAngle = Math.atan2(spec.localEnd.z - spec.localStart.z, spec.localEnd.x - spec.localStart.x);
    final worldAngle = Math.atan2(spec.target.z - start.z, spec.target.x - start.x);
    final parentPose = model.pose(spec.parent);
    final parentYaw = 2 * Math.atan2(parentPose.qy, parentPose.qw);
    model.mate(spec.joint, "revolute", spec.parent, spec.parentConnector, spec.child, spec.childConnector,
      localAngle - worldAngle - parentYaw);
  }

  static function circleIntersection(ax:Float, az:Float, bx:Float, bz:Float, firstRadius:Float, secondRadius:Float):{
    x:Float,
    z:Float
  } {
    final dx = bx - ax, dz = bz - az, length = Math.sqrt(dx * dx + dz * dz);
    if (length < 1e-9 || length > firstRadius + secondRadius
      || length < Math.abs(firstRadius - secondRadius)) {
      throw "Bucket linkage cannot reach its two pins";
    }
    final ux = dx / length, uz = dz / length;
    final along = (firstRadius * firstRadius - secondRadius * secondRadius + length * length) / (2 * length);
    final height = Math.sqrt(Math.max(0, firstRadius * firstRadius - along * along));
    final one = {x: ax + along * ux - height * uz, z: az + along * uz + height * ux};
    final two = {x: ax + along * ux + height * uz, z: az + along * uz - height * ux};
    return one.z > two.z ? one : two;
  }

  static function distance(ax:Float, az:Float, bx:Float, bz:Float):Float {
    final dx = bx - ax;
    final dz = bz - az;
    return Math.sqrt(dx * dx + dz * dz);
  }

  static function id(name:String):String return "excavator/" + name;
}
