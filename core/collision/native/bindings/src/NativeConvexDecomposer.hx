package materia.collision.native;

import CollisionKitNative;
import materia.collision.ConvexDecomposer;
import materia.collision.ConvexDecomposition;

/** V-HACD 4 through materia-collision's C ABI (`ck_decompose`), with the enclosure measured natively (CL-D11). */
class NativeConvexDecomposer implements ConvexDecomposer {
  /** V-HACD's voxel resolution. */
  public final resolution:Int;

  public function new(resolution:Int = 100000) {
    this.resolution = resolution;
  }

  public function decompose(vertices:Array<Float>,
      indices:Array<Int>, maxPieces:Int, sampleSpacing:Float):ConvexDecomposition {
    final created = CollisionKitNative.ck_decompose(vertices, indices, maxPieces, resolution, 64, sampleSpacing);
    if (created.status
      != CollisionKitNativeConstants.CK_OK) {
      throw 'Convex decomposition failed with error ${created.status}';
    }
    final handle = created.out_decomposition;
    defer handle.close();
    final info = CollisionKitNative.ck_decomposition_info(handle.borrow(), 3);
    if (info.status
      != CollisionKitNativeConstants.CK_OK) {
      throw 'Convex decomposition info failed with error ${info.status}';
    }
    final pieces:Array<Array<Float>> = [];
    for (piece in 0...info.out_pieces) {
      final result = CollisionKitNative.ck_decomposition_piece(handle.borrow(), piece, 192);
      if (result.status
        != CollisionKitNativeConstants.CK_OK) {
        throw 'Convex decomposition piece failed with error ${result.status}';
      }
      pieces.push(result.out_points.slice(0, result.out_count));
    }
    final values = info.out_values;
    return ConvexDecomposition(pieces, values[0], values[1], values[2]);
  }
}
