package materia.cad.parametric;

import materia.cad.Operation;
import materia.cad.Shape;

/** Staged feature result; ownership transfers to the feature on commit. */
class EvaluationResult implements std.Disposable {
  private var ownsResources:Bool;

  /** Whether the shape's names are already stamped. */
  final isNamed:Bool;

  public function new(public final shape:Shape, public final operation:Null<Operation>, isNamed:Bool = false) {
    this.isNamed = isNamed;
    ownsResources = true;
  }

  public function getShape():Shape {
    return shape;
  }

  public function getOperation():Null<Operation> {
    return operation;
  }

  /** Transfer staged resources to the feature that is publishing this result. */
  public function transferOwnership():Void {
    ownsResources = false;
  }

  /**
    This result with its names stamped `tag:` where no input has them (plans/TOPOLOGICAL_NAMING.md, TN-D5): what
    the feature created, as opposed to carried through. This result's shape is released; its operation moves over.
   */
  public function stamped(tag:String, inputs:Array<Shape>):EvaluationResult {
    if (isNamed) return this;
    final tagged = shape.stamped(tag, inputs);
    ownsResources = false;
    shape.close();
    return EvaluationResult(tagged, operation);
  }

  public static function fromShape(shape:Shape):EvaluationResult {
    return EvaluationResult(shape, null);
  }

  /** A shape whose new names already carry the feature's tag. */
  public static function named(shape:Shape):EvaluationResult {
    return EvaluationResult(shape, null, true);
  }

  public static function fromOperation(operation:Operation):EvaluationResult {
    try {
      return EvaluationResult(operation.resultShape(), operation);
    } catch (error:Exception) {
      operation.close();
      throw error;
    }
  }

  public function dispose():Void {
    if (!ownsResources) return;
    ownsResources = false;
    shape.close();
    operation?.close();
  }
}
