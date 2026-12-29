package materia.cad.modeling;

/** Explicit resource scope for fluent modeling. own() registers a model; release() transfers it out. */
class Scope implements std.Disposable {
  private final models:Array<Model>;
  private var closed:Bool;

  public function new() {
    models = [];
    closed = false;
  }

  @:borrowed public function own<T:Model>(model:T):T {
    if (closed) {
      model.close();
      throw "scope is closed";
    }
    if (!models.contains(model)) models.push(model);
    return model;
  }

  public function release<T:Model>(model:T):T {
    models.remove(model);
    return model;
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    var i = models.length;
    while (i > 0) {
      i--;
      models[i].close();
    }
    models.truncate(0);
  }

  public function dispose():Void {
    close();
  }

  public static function run<T:Model>(callback:(Scope) -> T):T {
    final scope = Scope();
    defer scope.close();
    final result = callback(scope);
    scope.release(result);
    return result;
  }
}
