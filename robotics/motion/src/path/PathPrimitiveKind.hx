package materia.motion.path;

/** Stable type dispatch for primitives stored through PathPrimitive. */
enum PathPrimitiveKind {
  Line;
  Arc;
  Circular;
  Blend;
}
