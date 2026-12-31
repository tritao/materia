package materia.component;

import materia.spatial.Vec3;

/** Axis-aligned bounds of a part, in millimetres. */
typedef PartBoundsMm = {
  final low:Vec3;
  final high:Vec3;
}

/**
 * What the component model needs from the format its part documents are written in. The composition root gives one to
 * `ComponentRegistry`, so that the packages working with a registry need not know the format or its geometry model.
 */
interface PartFormatProvider {
  /** The component a part document declares. `sourcePath` is the file it was read from. */
  function describe(documentId:String, source:String, version:String,
      ?sourcePath:String):Result<ComponentDescriptor, String>;

  /** The component that a `"<component>#<body>"` reference into `registry` names. */
  function resolveReference(registry:ComponentRegistry, reference:String,
      ?version:String):Result<ComponentDescriptor, String>;

  /** Bounds of a single part estimated from its geometry, or null when they cannot be. */
  function partBoundsMm(part:Blueprint):Null<PartBoundsMm>;
}
