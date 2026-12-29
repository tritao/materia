package materia.cad.parametric;

import materia.cad.Shape;

/** Reads committed shapes and staged results during recompute. */
class EvaluationContext {
  private final staged:Map<Int, Shape>;
  public private(set) var sketchSolveSeconds:Float = 0;
  public private(set) var sketchSolveCount:Int = 0;
  public private(set) var sketchProfileSeconds:Float = 0;

  public function new(private final document:Document) {
    this.staged = Map<Int, Shape>();
  }

  public function stage(feature:Feature, result:EvaluationResult):Void {
    staged.set(feature.id.toInt(), result.getShape());
  }

  @:borrowed public function shape(feature:Feature):Shape {
    final stagedShape = staged.get(feature.id.toInt());
    if (stagedShape != null) return stagedShape;

    final committed = feature.currentShape();
    if (committed == null) throw ParametricError("feature " + feature.id.toInt() + " has not been evaluated");
    return committed;
  }
  public function owner():Document return document;

  public function isCancelled():Bool return document.isEvaluationCancelled();

  public function checkCancelled():Void {
    if (isCancelled()) throw EvaluationCancelled();
  }

  public function recordSketchSolve(seconds:Float):Void {
    sketchSolveSeconds += seconds;
    sketchSolveCount++;
  }

  public function recordSketchProfile(seconds:Float):Void {
    sketchProfileSeconds += seconds;
  }
}
