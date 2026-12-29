package materia.bim.geometry;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.Wall;
import materia.bim.core.WallHead;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.PolygonFeature;

/** Local wall X follows the baseline. For northbound walls local Y points west. */
internal class WallHeadSolid {
  public static function replace(cad:Document, member:Element, wall:Wall, elevation:Int,
      head:Null<WallHead>):Void {
    final prior = CadProjection.wallRole(cad, member.id).extension;
    if (head == null && prior == null) return;
    final replacement = head == null ? null : build(cad, wall, elevation, head);
    CadProjection.stageWallExtension(cad, member.id, replacement);
    if (prior != null) retire(cad, prior);
  }

  static function retire(cad:Document, feature:Feature):Void {
    cad.setFeatureActive(feature, false);
    for (child in feature.dependencyFeatures()) retire(cad, child);
  }

  static function build(cad:Document, wall:Wall, elevation:Int, head:WallHead):Feature {
    function track(feature:Feature):Feature {
      cad.add(feature);
      cad.trackFeatureCreation(feature);
      return feature;
    }
    final patches = head.patches;
    if (patches != null) {
      // Intersect each roof facet with the wall footprint in core. Sweep
      // down into the existing wall so valley folds remain exact.
      final solids:Array<Feature> = [];
      final drop = patches.peak - head.base + 0.5;
      for (face in patches.faces) {
        final points = [for (p in face) wall.vertical
          ? Vector(p.y - wall.bottom(), wall.right() - p.x, p.z - elevation)
          : Vector(p.x - wall.left(), p.y - wall.bottom(), p.z - elevation)];
        solids.push(Materialize.verticalPanel(cad, points, -drop));
      }
      final joined = solids.length == 1
        ? solids[0] : track(materia.cad.parametric.features.UnionAllFeature(solids, true));
      if (drop < head.base - elevation) return joined;
      final bounds = track(materia.cad.parametric.features.BlockFeature.corner(wall.span(), wall.assembly.thickness,
        patches.peak - elevation + 1));
      return track(BooleanFeature(joined, bounds, Common));
    }
    function sweep(path:Array<ProfilePoint>, lengthwise:Bool):Feature {
      final reverse = wall.vertical && !lengthwise;
      final span = lengthwise ? wall.span() : wall.assembly.thickness * 1.0;
      // Overlap the body by 0.5 mm so an eave never creates a zero-height end.
      final bottom = head.base - elevation - 0.5;
      final points = [Vector(0, bottom), Vector(span, bottom)];
      for (i in 0...path.length) {
        final p = path[reverse ? i : path.length - 1 - i];
        final u = p.u - path[0].u;
        points.push(Vector(reverse ? span - u : u, p.z - elevation));
      }
      final plane = lengthwise ? Plane.XZ() : Plane.YZ();
      final polygon = track(PolygonFeature(points, plane));
      return track(ExtrudeFeature(polygon, lengthwise ? 0 : wall.span(),
        lengthwise ? wall.assembly.thickness : 0, 0));
    }
    final length = wall.vertical ? head.y : head.x;
    final depth = wall.vertical ? head.x : head.y;
    if (!depth.exists(p -> p.z != depth[0].z)) return sweep(length, true);
    if (!length.exists(p -> p.z != length[0].z)) return sweep(depth, false);
    return track(BooleanFeature(sweep(length, true), sweep(depth, false), Common));
  }
}
