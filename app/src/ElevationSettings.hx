package app;

import app.drawing.DrawingCamera;
import archkit.NamedElevation;
import archkit.Plan;
import bimkit.core.Boundary.Face;
import std.Observable;

class ElevationSettings implements Observable {
  public final camera = new DrawingCamera();
  public var active(default, null):Null<String>;
  public var side(default, null):Face = South;
  public var name = "";
  public var error(default, null) = "";

  public function new() camera.grid = false;

  public function orient(value:Face):Void {
    if (value != side) camera.fit();
    side = value;
    error = "";
  }

  public function open(view:Null<NamedElevation>):Void {
    active = view == null ? null : view.id;
    name = view == null ? "" : view.name;
    if (view != null) orient(view.side);
    error = "";
  }

  public function reconcile(old:Plan, next:Plan):Void {
    final id = active;
    if (id == null) return;
    final before = NamedElevation.find(old, id);
    final after = NamedElevation.find(next, id);
    if (after == null || before == null || before.name != after.name || before.side != after.side) open(after);
  }

  public function save(editor:ArchitectureSession):Void {
    final title = name.trim();
    switch NamedElevation.save(editor.plan, active, title, side) {
      case Err(problem): error = problem;
      case Ok(next):
        if (next != editor.plan && !editor.create(Ok(next))) error = editor.message;
        else open(NamedElevation.list(next).find(v -> v.name == title));
    }
  }

  public function remove(editor:ArchitectureSession):Void {
    final id = active;
    if (id != null && !editor.create(NamedElevation.remove(editor.plan, id))) error = editor.message;
  }
}
