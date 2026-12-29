package materia.cad.sketch.edit;

import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SolvedSketch;

/** Putting a copy of an entity into a draft with its points already copied (mirror, paste, arrays). */
class SketchEntityCopy {
  /**
    A new entity like `entity` on the copied points `names` (old point id to new), with `radius` for a circle's, an ellipse's (the minor) or an
    arc's. `reflected` is a copy that turns the other way (a mirror image): arcs and elliptic arcs run the opposite sense. Returns the new id.
   */
  private static function copiedPoint(names:Map<String, String>, id:Null<String>):String {
    if (id == null)
      throw "entity is missing a point reference";
    final mapped = names.get(id);
    if (mapped == null)
      throw "point " + id + " was not copied";
    return mapped;
  }

  public static function make(w:SketchDraftWriter, entity:SketchEntity, names:Map<String, String>, radius:Float,
      reflected:Bool = false):String {
    final first = copiedPoint(names, entity.first);
    switch entity.kind {
      case "line": return w.line(first, copiedPoint(names, entity.second), entity.construction);
      case "circle": return w.circle(first, radius, entity.construction);
      case "spline":
        final id = w.fresh("spline");
        w.draft.addEntity(SketchEntity.spline(id, [for (control in entity.controls) copiedPoint(names, control)],
          entity.degree, entity.construction));
        return id;
      case "conic":
        final id = w.fresh("conic");
        w.draft.addEntity(SketchEntity.conic(id, first, copiedPoint(names, entity.second),
          copiedPoint(names, entity.third), radius, entity.construction));
        return id;
      case "ellipse": return w.ellipse(first, copiedPoint(names, entity.second), radius, entity.construction);
      case "ellipseArc":
        final id = w.fresh("ellipse");
        w.draft.addEntity(SketchEntity.ellipseArc(id, first, copiedPoint(names, entity.second), radius,
          copiedPoint(names, entity.third), copiedPoint(names, entity.fourth), {
            clockwise: reflected ? !entity.clockwise : entity.clockwise,
            construction: entity.construction
          }));
        return id;
      default: return w.arc(first, copiedPoint(names, entity.second), copiedPoint(names, entity.third),
        reflected ? !entity.clockwise : entity.clockwise, entity.construction);
    }
  }

  /** The solved radius a copy of `entity` should take (0 for a line, which has none). */
  public static function radiusIn(entity:SketchEntity, solved:SolvedSketch):Float
    return SketchEntity.hasRadius(entity.kind) ? solved.radius(entity.id) : 0;

  /** Whether the entity has a radius variable that a copy must hold equal to the original's (circles, ellipses and elliptic arcs; an arc's follows its points). */
  public static function needsEqualRadius(entity:SketchEntity):Bool
    return entity.kind == "circle" || entity.kind == "ellipse" || entity.kind == "ellipseArc" || entity.kind == "conic";
}
