package materia.kinematics;

/** How a compiled joint moves its child: not at all, about its axis, or along it. */
enum abstract JointKind(Int) to Int {
  var Fixed = 0;
  var Revolute = 1;
  var Prismatic = 2;
}
