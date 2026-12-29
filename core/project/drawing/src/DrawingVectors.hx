package materia.project.drawing;

/** A model-space point or direction. */
internal typedef Point3 = {
  var x:Float;
  var y:Float;
  var z:Float;
}

/** A point in view millimetres, and its depth towards the viewer. */
internal typedef Point2 = {
  var x:Float;
  var y:Float;
  var depth:Float;
}

/** A model-space segment. */
internal typedef Segment3 = {
  var a:Point3;
  var b:Point3;
}

/** A section plane; `sign` is 1 to keep the side its normal points to, or else -1. */
internal typedef SectionPlane = {
  origin:Point3,
  normal:Point3,
  sign:Float
} internal function point(values:Array<Float>, label:String):Point3 {
  if (values == null || values.length != 3) throw '$label must contain three coordinates';
  for (value in values) {
    if (!Math.isFinite(value)) throw '$label must be finite';
  }
  return {x: values[0], y: values[1], z: values[2]};
}

internal function normalized(value:Point3, label:String):Point3 {
  final length = Math.sqrt(dot(value, value));
  if (!Math.isFinite(length) || length <= 1e-9) throw '$label must be nonzero';
  return scale(value, 1 / length);
}

internal function unit(values:Array<Float>, label:String):Point3 {
  return unitPoint(point(values, label), label);
}

internal function unitPoint(value:Point3, label:String):Point3 {
  final length = Math.sqrt(dot(value, value));
  if (!Math.isFinite(length) || length <= 1e-12) throw '$label must be nonzero';
  if (Math.abs(length - 1) > 1e-6) throw '$label must be normalized';
  return scale(value, 1 / length);
}

internal function add(a:Point3, b:Point3):Point3 {
  return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
}

internal function sub(a:Point3, b:Point3):Point3 return {x:a.x - b.x, y:a.y - b.y, z:a.z - b.z};

internal function scale(a:Point3, factor:Float):Point3 return {x: a.x * factor, y: a.y * factor, z: a.z * factor};

internal function dot(a:Point3, b:Point3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

internal function cross(a:Point3, b:Point3):Point3 return {
  x: a.y * b.z - a.z * b.y,
  y: a.z * b.x - a.x * b.z,
  z: a.x * b.y - a.y * b.x
};

internal function lerp(a:Point3, b:Point3, t:Float):Point3 return add(a, scale(sub(b, a), t));

internal function distanceSquared(a:Point3, b:Point3):Float return dot(sub(a, b), sub(a, b));
