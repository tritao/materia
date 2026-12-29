package materia.machine.component;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.project.FileAccess;
import std.text.StringBuilder;

/** Local, hash-pinned supplier geometry. Has no inferred mounting connectors or mechanical ratings.
 * Prefer an existing parametric recipe when one describes the required part.
 * Caller owns this import and must close it; each geometry() result is independently owned.
 */
class SupplierCadComponent extends MachineComponent implements std.Disposable {
  final source:Shape;
  var closed = false;
  public final sha256:String;

  public function new(path:String,
      expectedSha256:String,
      partNumber:String,
      description:String,
      material:String = "unspecified") {
    super(partNumber, description, material, true);
    sha256 = expectedSha256;
    source = imported(path, expectedSha256);
    addFacet(ProcurementIntent(Buy(null, null, null)));
  }

  /**
   * Checked imports by file and pinned digest. A pinned asset never changes, and supplier parts are drawn many times
   * per process (each `geometry()` of a support or mount reads its asset), so each file is hashed and parsed once.
   * Each component gets its own copy.
   */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final imports = materia.machine.cache.Memos.shapes("supplier-step-imports", 32);

  static function imported(path:String, expectedSha256:String):Shape return imports.get(path + "|" + expectedSha256,
    () -> importChecked(path, expectedSha256));

  static function importChecked(path:String, expectedSha256:String):Shape {
    final bytes = FileAccess.read(path);
    final digest = std.crypto.Sha256.digest(bytes);
    final hex = StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    if (hex.toString() != expectedSha256) throw "Supplier STEP hash differs from pinned asset";
    final shape = materia.machine.cache.Parallel.serialized(() -> Shape.importStep(path));
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0) {
      shape.close();
      throw "Supplier CAD requires valid solids";
    }
    return shape;
  }

  override public function hasGeometry():Bool return !closed;
  override public function geometryFidelity():GeometryFidelity return GeometryFidelity.Supplier;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (closed) throw "Supplier CAD component is closed";
    if (detail == Envelope) {
      // Purchased units may contain disconnected bearings and hardware.
      // Keep their complete imported geometry for Preview and a single
      // conservative solid for callers requesting a collision envelope.
      return Solids.envelope(Part(source.cloneShape()));
    }
    return Part(source.cloneShape());
  }

  public function close():Void {
    if (!closed) {
      closed = true;
      source.close();
    }
  }

  public function dispose():Void {
    close();
  }
}
