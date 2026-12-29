package materia.cad.parametric;

class NamedParameterChange implements DocumentChange {

  public function new(private final parameter:NamedParameter, private final oldValue:Float,
      private final newValue:Float) {}

  public function undo():Void {
    parameter.restoreStored(oldValue);
  }

  public function redo():Void {
    parameter.restoreStored(newValue);
  }
}
