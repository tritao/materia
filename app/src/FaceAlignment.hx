package app;

import CadKit;
import app.RecipeProject.RecipeProjection;

private typedef OuterPlane = {position:Float, sign:Int}

/** One gesture, one immutable projection. All distances are in CadKit millimetres. */
class FaceAlignment {
  final view:RecipeProjection;
  final axis:Int;
  final moving:String;
  final planes:Map<String, Null<OuterPlane>> = [];
  final supports:Map<Int, Null<Float>> = [];

  public function new(view:RecipeProjection, moving:String, axis:Int) {
    this.view = view;
    this.moving = moving;
    this.axis = axis;
  }

  function component(v:CadKit.Vec3):Float return axis == 0 ? v.get_x() : axis == 1 ? v.get_y() : v.get_z();

  /** Internal ledges and curved extremes cannot establish a separating plane. */
  function plane(id:String, index:Int):Null<OuterPlane> {
    final key = id + ":" + index;
    if (planes.exists(key)) return planes.get(key);
    final shape = view.shape(id);
    final faces = shape.faces();
    if (index < 0 || index >= faces.count()) return null;
    final face = faces.at(index);
    defer face.close();
    var result:Null<OuterPlane> = null;
    if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
      final normal = component(face.normal());
      if (Math.abs(normal) > 1 - 1e-10) {
        final bounds = shape.bounds();
        final limit = component(normal > 0 ? bounds.get_max() : bounds.get_min());
        final position = component(face.center());
        if (Math.abs(position - limit) < 0.00001) result = {position: position, sign: normal > 0 ? 1 : -1};
      }
    }
    planes.set(key, result);
    return result;
  }

  function support(sign:Int):Null<Float> {
    if (!supports.exists(sign)) {
      var position:Null<Float> = null;
      for (i in 0...view.shape(moving).faces().count()) {
        final candidate = plane(moving, i);
        if (candidate != null && candidate.sign == sign) {
          position = candidate.position;
          break;
        }
      }
      supports.set(sign, position);
    }
    return supports.get(sign);
  }

  public function translation(target:PlacementSnap, gap:Float):Null<Float> {
    if (view.isClosed() || gap < 0 || !Math.isFinite(gap) || target.face < 0) return null;
    final block = view.source.document.roots[0].children.find(b -> b.id != null
      && RecipeScene.objectId(b.id) == target.objectId);
    final id = block?.id;
    if (id == null || id == moving) return null;
    final fixed = plane(id, target.face);
    if (fixed == null) return null;
    final from = support(-fixed.sign);
    return from == null ? null : fixed.position - from + fixed.sign * gap;
  }
}
