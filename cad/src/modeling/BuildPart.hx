package materia.cad.modeling;

import CadKit;
import materia.cad.Shape;

class BuildPart implements std.Disposable {
  private var current:Null<Part>;
  private var closed:Bool;

  public function new() {
    current = null;
    closed = false;
  }

  private function check():Void {
    if (closed) throw "builder is closed";
  }

  public function add(part:Part, mode:Mode = Add):Void {
    check();
    final prev = current;
    if (prev == null) {
      if (mode != Add) throw "first part operation must add";
      current = Part(part.shape.cloneShape());
      return;
    }
    final next = prev.combine(part, mode);
    prev.close();
    current = next;
  }

  private function temporary(part:Part, mode:Mode):Void {
    defer part.close();
    add(part, mode);
  }

  public function box(width:Float, depth:Float, height:Float, mode:Mode = Add):Void {
    temporary(Part.box(width, depth, height), mode);
  }

  public function extrude(sketch:Sketch, amount:Float, mode:Mode = Add):Void {
    check();
    final part = sketch.extrude(amount);
    // Preserve extrusion history when it is the first operation.
    if (current == null && mode == Add) {
      current = part;
      return;
    }
    temporary(part, mode);
  }

  public function pattern(part:Part, locations:Array<Location>, mode:Mode = Add):Void {
    for (location in locations) temporary(part.placed(location), mode);
  }

  public function edges():Selection {
    check();
    if (current == null) return Selection([]);
    return current.edges();
  }

  public function faces():Selection {
    check();
    if (current == null) return Selection([]);
    return current.faces();
  }

  public function generated(kind:CadKit.ShapeKind):Selection {
    check();
    if (current == null) return Selection([]);
    return current.generated(kind);
  }

  public function fillet(selection:Selection, radius:Float):Void {
    check();
    final prev = current;
    if (prev == null) throw "fillet requires a part";
    final next = prev.fillet(selection, radius);
    prev.close();
    current = next;
  }

  public function chamfer(selection:Selection, distance:Float):Void {
    check();
    final prev = current;
    if (prev == null) throw "chamfer requires a part";
    final next = prev.chamfer(selection, distance);
    prev.close();
    current = next;
  }

  public function finish():Part {
    check();
    if (current == null) return Part(Shape.fromOwnedHandle(CadKit.compoundChecked([])));
    final result = current;
    current = null;
    return result;
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    current?.close();
    current = null;
  }

  public function dispose():Void {
    close();
  }

  public static function build(callback:(BuildPart) -> Void):Part {
    final builder = BuildPart();
    defer builder.close();
    callback(builder);
    final result = builder.finish();
    return result;
  }
}
