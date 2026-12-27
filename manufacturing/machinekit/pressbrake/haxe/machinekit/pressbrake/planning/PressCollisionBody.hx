package machinekit.pressbrake.planning;

import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Material pieces belonging to one physical body, with bounded boundary deformation in mm.
 * The authored-material correspondence must preserve interior ownership: points farther than
 * error from every piece face remain material. A Hausdorff bound without that correspondence
 * is insufficient. Wall chord, bend mapping and tool-profile builders supply this contract.
 */
class PressCollisionBody {
  public final owner:PressCollisionOwner;
  public final error:Float;
  final solids:Array<ConvexPrism>;
  public function new(owner:PressCollisionOwner, pieces:ReadonlyArray<ConvexPrism>, error:Float) {
    if (owner == null || pieces == null || !Math.isFinite(error)
      || error < 0) {
      throw new SheetDiagnosis("press.collision-body",
        "Collision ownership, pieces and finite nonnegative error are required");
    }
    for (piece in pieces) {
      if (piece == null) {
        throw new SheetDiagnosis("press.collision-body",
          "Collision body has a null material piece");
      }
    }
    this.owner = owner;
    this.error = error;
    solids = pieces.copy();
  }
  public function pieces():ReadonlyArray<ConvexPrism> return solids;

  /**
   * Axis-aligned bounds [lowX, lowY, lowZ, highX, highY, highZ] containing the physical material: the pieces
   * lie within `error` of it, so their bounds grown by `error` contain it. Computed once.
   */
  public function materialBounds():Array<Float> {
    var cached = bounds;
    if (cached != null) return cached;
    var b = [
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (piece in pieces()) {
      for (point in piece.vertices()) {
        b[0] = Math.min(b[0], point.x);
        b[1] = Math.min(b[1], point.y);
        b[2] = Math.min(b[2], point.z);
        b[3] = Math.max(b[3], point.x);
        b[4] = Math.max(b[4], point.y);
        b[5] = Math.max(b[5], point.z);
      }
    }
    for (axis in 0...3) {
      b[axis] -= error;
      b[axis + 3] += error;
    }
    bounds = b;
    return b;
  }

  var bounds:Null<Array<Float>> = null;

  /** A positive gap on any axis between two material bounds certifies clearance. */
  public static function apart(a:Array<Float>, b:Array<Float>):Bool {
    for (axis in 0...3) {
      if (b[axis] - a[axis + 3] > 0 || a[axis] - b[axis + 3] > 0) return true;
    }
    return false;
  }
}
