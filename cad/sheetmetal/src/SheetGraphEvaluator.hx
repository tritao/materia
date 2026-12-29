package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;

/** The contract of every concrete sheet feature: a fresh graph from authored data and the source feature's graph. */
interface SheetGraphEvaluator {
  function buildSheet(context:EvaluationContext):Sheet;
}
