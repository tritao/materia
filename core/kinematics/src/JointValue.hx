package materia.kinematics;

import std.units.Angle;
import std.units.Length;

/**
 * A typed joint coordinate paired with its physical dimension: an `Angle` for a
 * revolute joint or a `Length` for a prismatic joint.
 */
enum JointValue {
  Revolute(angle:Angle);
  Prismatic(travel:Length);
}
