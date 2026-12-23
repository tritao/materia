package bimkit.geometry;

import bimkit.BimDocument;
import bimkit.core.Roof.ProfilePoint;
import bimkit.core.Wall;
import bimkit.core.WallHead;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Element;
import cadkit.parametric.Feature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.PolygonFeature;

/** Local wall X follows the baseline. For northbound walls local Y points west. */
internal class WallHeadSolid {
  public static function replace(model:BimDocument, member:Element, wall:Wall, elevation:Int,
      head:Null<WallHead>):Void {
    final prior = model.wallRole(member.id).extension;
    if (head == null && prior == null) return;
    final replacement = head == null ? null : build(model, wall, elevation, head);
    model.stageWallExtension(member.id, replacement);
    if (prior != null) retire(model, prior);
  }

  static function retire(model:BimDocument, feature:Feature):Void {
    model.cad.setFeatureActive(feature, false);
    for (child in feature.dependencyFeatures()) retire(model, child);
  }

  static function build(model:BimDocument, wall:Wall, elevation:Int, head:WallHead):Feature {
    function track(feature:Feature):Feature {
      model.cad.add(feature);
      model.cad.trackFeatureCreation(feature);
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
          ? new Vector(p.y - wall.bottom(), wall.right() - p.x, p.z - elevation)
          : new Vector(p.x - wall.left(), p.y - wall.bottom(), p.z - elevation)];
        solids.push(Materialize.verticalPanel(model, points, -drop));
      }
      final joined = solids.length == 1
        ? solids[0] : track(new cadkit.parametric.features.UnionAllFeature(solids, true));
      if (drop < head.base - elevation) return joined;
      final bounds = track(cadkit.parametric.features.BlockFeature.corner(wall.span(), wall.assembly.thickness,
        patches.peak - elevation + 1));
      return track(new BooleanFeature(joined, bounds, Common));
    }
    function sweep(path:Array<ProfilePoint>, lengthwise:Bool):Feature {
      final reverse = wall.vertical && !lengthwise;
      final span = lengthwise ? wall.span() : wall.assembly.thickness * 1.0;
      // Overlap the body by 0.5 mm so an eave never creates a zero-height end.
      final bottom = head.base - elevation - 0.5;
      final points = [new Vector(0, bottom), new Vector(span, bottom)];
      for (i in 0...path.length) {
        final p = path[reverse ? i : path.length - 1 - i];
        final u = p.u - path[0].u;
        points.push(new Vector(reverse ? span - u : u, p.z - elevation));
      }
      final plane = lengthwise ? Plane.XZ() : Plane.YZ();
      final polygon = track(new PolygonFeature(points, plane));
      return track(new ExtrudeFeature(polygon, lengthwise ? 0 : wall.span(),
        lengthwise ? wall.assembly.thickness : 0, 0));
    }
    final length = wall.vertical ? head.y : head.x;
    final depth = wall.vertical ? head.x : head.y;
    if (!depth.exists(p -> p.z != depth[0].z)) return sweep(length, true);
    if (!length.exists(p -> p.z != length[0].z)) return sweep(depth, false);
    return track(new BooleanFeature(sweep(length, true), sweep(depth, false), Common));
  }
}
