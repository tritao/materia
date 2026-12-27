package app.blueprint;

import app.blueprint.RecipeProject.RecipeProjection;
import machinekit.authoring.OuterFaces;
import machinekit.authoring.OuterFaces.OuterPlane;

/** One gesture, one immutable projection. All distances are in CadKit millimetres. */
class FaceAlignment {
  final view:RecipeProjection;
  final axis:Int;
  final moving:String;
  final planes:Map<String, Null<OuterPlane>> = [];
  final supports:Map<Int, Null<Float>> = [];

  public function new(view:RecipeProjection, moving:String, axis:Int, ?draft:PartInsertion, initial:Float = 0.0) {
    this.view = view;
    this.moving = moving;
    this.axis = axis;
    // Freeze both opposing planes at drag start, even when switching modes mid-drag.
    if (draft != null) {
      for (side in [-1, 1]) {
        final local = draft.support(axis, -side);
        supports.set(side, local == null ? null : initial + local);
      }
    }
  }

  public private(set) var parent:Null<String>;
  public private(set) var sign:Int = 0;

  public function translation(target:PlacementSnap, gap:Float):Null<Float> {
    if (view.isClosed() || gap < 0 || !Math.isFinite(gap) || target.face < 0) return null;
    final block = view.source.document.roots[0].children.find(b -> b.id != null
      && RecipeScene.objectId(b.id) == target.objectId);
    final id = block?.id;
    if (id == null || id == moving) return null;
    final key = id + ":" + target.face;
    if (!planes.exists(key)) planes.set(key, OuterFaces.at(view.shape(id), target.face, axis));
    final fixed = planes.get(key);
    if (fixed == null) return null;
    parent = id;
    sign = fixed.sign;
    if (!supports.exists(sign)) supports.set(sign, OuterFaces.support(view.shape(moving), axis, -sign));
    final from = supports.get(sign);
    return from == null ? null : fixed.position - from + fixed.sign * gap;
  }
}
