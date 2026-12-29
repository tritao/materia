package materia.robot.model;

import materia.robot.model.CollisionShape;
import materia.robot.model.CollisionShape.ContactSurface;

/**
 * An explicit contact between two collision shapes on different links, named
 * by link ID and index into that link's collisionShapes, with its own surface.
 * It applies whatever the shapes' own contact modes say.
 */
class ContactPair {
  public var surface:ContactSurface;

  public function new(public var linkA:LinkId, public var shapeA:Int, public var linkB:LinkId, public var shapeB:Int,
      ?surface:ContactSurface) {
    this.surface = surface ?? ContactSurface();
  }
}
