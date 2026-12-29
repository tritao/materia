package materia.cad.sketch.edit;

/** A tool that reports the outcome of a sketch operation to its host. */
interface SketchOperationTool extends SketchTool {
  public var lastResult:Null<SketchActionResult>;
}
