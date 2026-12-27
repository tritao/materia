package cadkit.scene;

import CadKit;
import cadkit.Shape;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyResolver;

class CadModelTopology {
  public static function faceFingerprint(source:Shape, index:Int):TopologyFingerprint {
    final face = source.faces().at(index);
    try {
      final shape = face.cloneShape();
      try {
        final result = TopologyFingerprint.capture(shape);
        shape.close();
        face.close();
        return result;
      } catch (error:Exception) {
        shape.close();
        throw error;
      }
    } catch (error:Exception) {
      face.close();
      throw error;
    }
  }

  public static function remapFace(source:Shape, fingerprint:TopologyFingerprint):Int {
    final resolution = TopologyResolver.resolve(source, fingerprint, CadKit.ShapeKind.Face);
    return resolution.state == ReferenceState.Resolved ? resolution.index : -1;
  }
}
