package materia.cad.parametric;

class ParameterExpressionChange implements DocumentChange {

  public function new(private final parameter:NamedParameter,
      private final oldExpression:Null<ParameterExpression>,
      private final newExpression:Null<ParameterExpression>,
      private final oldValue:Float,
      private final newValue:Float) {}

  public function undo():Void {
    parameter.replaceExpression(oldExpression);
    parameter.synchronize(oldValue);
  }

  public function redo():Void {
    parameter.replaceExpression(newExpression);
    parameter.synchronize(newValue);
  }
}
