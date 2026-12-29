package materia.cad;

/** Immutable index-stream range belonging to one CAD face. */
struct MeshFaceRange implements Hashable {

  public function new(public final faceIndex:Int, public final firstIndex:Int, public final indexCount:Int) {}

  public function endIndex():Int {
    return firstIndex + indexCount;
  }
}
