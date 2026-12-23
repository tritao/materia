package machinekit.authoring;

import cadkit.Shape;

enum FaceMateEdit {
  SetGap(mm:Float);
  SetParent(id:String);
  SetSide(side:String);
  SetAxis(axis:String, previousCoordinate:Float);
}

/** An independent translation constraint. A parent's outward plane drives the opposite child plane. */
class FaceMate {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final axis:String;
  public final sign:Int;
  public final gap:Float;

  internal function new(id:String, parent:String, child:String, axis:String, sign:Int, gap:Float) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.axis = axis;
    this.sign = sign;
    this.gap = gap;
  }

  internal function driver():AxisDriver return new AxisDriver(id, parent, child, axis, translation);

  function translation(fixedShape:Shape, movingShape:Shape, index:Int):Float {
    final fixed = OuterFaces.support(fixedShape, index, sign);
    final from = OuterFaces.support(movingShape, index, -sign);
    if (fixed == null || from == null) {
      final missing = fixed == null ? parent : child;
      final direction = fixed == null ? sign : -sign;
      final side = direction > 0 ? "maximum" : "minimum";
      throw new RecipeFailure("directed.support", id,
        '#$missing has no flat $side ${axis.toUpperCase()} face. Choose another side or axis.');
    }
    return fixed - from + sign * gap;
  }
}
