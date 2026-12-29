package materia.bim.ui;

import materia.arch.NamedSection;
import materia.arch.Plan;
import materia.project.drawing.DrawingCamera;
import std.Observable;

/** Working plane and camera. Only an explicit save writes a named view. */
class SectionSettings implements Observable {
  public final camera = DrawingCamera();
  public private(set) var alongX = true;
  public var picking = true;
  public private(set) var offset:Int = 0;
  public var input = "0";
  public private(set) var error = "";

  public function new() camera.grid = false;

  public private(set) var active:Null<String>;
  public var name = "";

  public function open(cut:NamedSection):Void {
    active = cut.id;
    name = cut.name;
    alongX = cut.alongX;
    show(cut.offset);
  }

  public function detach():Void {
    active = null;
    name = "";
    error = "";
  }

  /** Follow changes to the saved definition without discarding unrelated drafts. */
  public function reconcile(old:Plan, next:Plan):Void {
    final id = active;
    if (id == null) return;
    final before = NamedSection.find(old, id);
    final after = NamedSection.find(next, id);
    if (after == null) detach();
    else if (before == null || before.name != after.name || before.alongX != after.alongX
      || before.offset != after.offset) {
      final wasPicking = picking;
      open(after);
      picking = wasPicking;
    }
  }

  public function save(editor:ArchitectureSession):Void {
    if (picking) return;
    final title = name.trim();
    final id = active;
    if (input != '${offset}') {
      apply();
      if (error != "") return;
    }
    switch NamedSection.save(editor.plan, id, title, alongX, offset) {
      case Err(problem): error = problem;
      case Ok(next):
        if (next != editor.plan && !editor.create(Ok(next))) {
          error = editor.message;
          return;
        }
        final saved = NamedSection.list(next).find(s -> s.name == title);
        if (saved != null) open(saved);
    }
  }

  public function remove(editor:ArchitectureSession):Void {
    final id = active;
    if (id != null && !editor.create(NamedSection.remove(editor.plan, id))) error = editor.message;
  }

  public function turn():Void {
    alongX = !alongX;
    picking = true;
    error = "";
  }

  public function show(at:Int):Void {
    offset = at;
    input = '${at}';
    error = "";
    picking = false;
    camera.fit();
  }

  public function apply():Void {
    final text = input.trim();
    final value = (switch Int.parse(text) {
      case Ok(n): n;
      case Err(_): null;
    });
    if (value == null || '${value}' != text) {
      error = "Enter a whole number of millimetres";
      return;
    }
    show(value);
  }

  public function coordinate(x:Float, y:Float, snap:Bool):Int
    return Math.round(DrawingCamera.quantize(alongX ? y : x, snap ? 100 : 1));

  public function plane(at:Int):String
    return (alongX ? "X–Z   ·   Y = " : "Y–Z   ·   X = ") + at + " mm";
}
