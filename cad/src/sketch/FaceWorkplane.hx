package materia.cad.sketch;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.TopologyResolver;

/** Derives an oriented workplane from exactly one selected planar face. */
class FaceWorkplane {
  public static function xForNormal(normal:Vector):Vector
    return Math.abs(normal.dot(Vector.X())) > 0.99 ? Vector.Y() : Vector.X();

  /** Only offer a persistent query when it uniquely selects the picked face. */
  public static function selectionForFace(support:Shape, face:Shape, normal:Vector):Null<SelectionRecipe> {
    final recipe = SelectionRecipe("face", "plane", normal, "max", normal);
    try {
      final match = recipe.resolve(support)[0];
      defer match.close();
      return match.sameAs(face) ? recipe : null;
    } catch (_:ParametricError) {
      return null;
    }
  }

  public static function resolve(shape:Shape,
      selection:SelectionRecipe,
      xDirection:Vector,
      offset:Float = 0,
      flip:Bool = false,
      ?context:EvaluationContext):Plane {
    return resolveOn(shape, selection, xDirection, offset, flip, context == null ? null : tag -> {
      final creator = context.owner().featureByTag(tag);
      creator == null ? null : context.shape(creator);
    });
  }

  /** `resolve` where `creatorShape` gives the shape of the feature with a tag. */
  public static function resolveOn(shape:Shape,
      selection:SelectionRecipe,
      xDirection:Vector,
      offset:Float,
      flip:Bool,
      creatorShape:Null<(String) -> Null<Shape>>):Plane {
    if (selection.kind != "face" || selection.geometry != "plane" || selection.expectedCount
      != 1) {
      throw ParametricError("an attached sketch requires a selection for exactly one planar face");
    }
    if (!Math.isFinite(offset)) throw ParametricError("attached sketch offset must be finite");
    final matches = selection.resolve(shape);
    final face = matches[0];
    defer face.close();
    final plane = fromFace(face, xDirection, offset, flip);
    final name = selection.elementName;
    if (name == null) return plane;
    if (creatorShape == null) throw ParametricError("A named support needs its document");
    // A later trim changes the remaining face's centroid. Anchor X/Y on the creator's
    // untrimmed face, but keep the support's current plane and outward normal (cuts flip it).
    final original = creatorShape(materia.cad.ElementNames.creatorTag(name))
      ?? throw ParametricError("The support feature is missing", ReferenceState.Unresolved);
    if (original == shape) return plane;
    final found = TopologyResolver.resolveName(original, CadKit.ShapeKind.Face, name);
    if (found.state != ReferenceState.Resolved)
      throw ParametricError("Cannot identify the original support face", found.state);
    final source = original.subshape(CadKit.ShapeKind.Face, found.index);
    defer source.close();
    final center = Vector.fromNative(source.center());
    final distance = plane.origin.subtract(center).dot(plane.normal);
    return Plane(center.add(plane.normal.scale(distance)), plane.xDirection, plane.normal);
  }

  /** Derive a workplane from one already-resolved face without taking its ownership. */
  public static function fromFace(face:Shape, xDirection:Vector, offset:Float = 0, flip:Bool = false):Plane {
    if (face.kind() != CadKit.ShapeKind.Face || face.surfaceKind()
      != CadKit.SurfaceKind.Plane) {
      throw ParametricError("attached sketch support must be a planar face");
    }
    if (!Math.isFinite(offset)) throw ParametricError("attached sketch offset must be finite");
    var normal = Vector.fromNative(face.faceNormal());
    if (flip) normal = normal.scale(-1);
    final projectedX = xDirection.subtract(normal.scale(xDirection.dot(normal)));
    if (projectedX.length()
      < 1e-10) {
      throw ParametricError("attached sketch X direction must not be parallel to the face normal");
    }
    final origin = Vector.fromNative(face.center()).add(normal.scale(offset));
    return Plane(origin, projectedX, normal);
  }
}
