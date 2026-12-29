package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.material.sheetmetal.SheetDiagnosis;

/** A document feature whose graph and folded solid publish together after successful recompute. */
class SheetFeature extends Feature {
  static function __init__():Void SheetFeatureTypes.register();

  var committedSheet:Null<Sheet>;
  var stagedSheet:Null<Sheet>;
  var stagedContext:Null<EvaluationContext>;
  var evaluator:Null<SheetGraphEvaluator>;

  /** Concrete features bind themselves with `setEvaluator(this)` after initializing their fields; the root owns the ledger, chained features share their source's. */
  function new(final identities:SheetIdentityLedger) {
    super();
    committedSheet = null;
    stagedSheet = null;
    stagedContext = null;
    evaluator = null;
  }
  function setEvaluator(evaluator:SheetGraphEvaluator):Void {
    this.evaluator = evaluator;
  }
  public function identityLedger():SheetIdentityLedger {
    return identities;
  }

  /** An isolated copy of the last committed graph; edits cannot bypass document parameters. */
  public function sheet():Sheet {
    if (committedSheet == null) {
      throw SheetDiagnosis("sheet.feature-not-evaluated",
        "Sheet feature has no committed graph",
        ["feature:" + id.toInt()]);
    }
    return committedSheet.copy();
  }

  /** Downstream features consume the graph corresponding to the context's staged or committed solid. */
  public function sheetForEvaluation(context:EvaluationContext):Sheet {
    if (document != context.owner()) {
      throw SheetDiagnosis("sheet.feature-owner",
        "Sheet feature belongs to a different document",
        ["feature:" + id.toInt()]);
    }
    context.shape(this);
    if (stagedContext == context && stagedSheet != null) return stagedSheet.copy();
    return sheet();
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final graph = stageSheet(context);
    return EvaluationResult.fromShape(SheetSolid.build(graph, graph.folded()));
  }

  override public function stageCheckpoint(context:EvaluationContext):Void _ = stageSheet(context);

  function stageSheet(context:EvaluationContext):Sheet {
    final ev = evaluator;
    if (ev == null) {
      throw SheetDiagnosis("sheet.missing-evaluator",
        "Sheet feature has no graph evaluator",
        ["feature:" + id.toInt()]);
    }
    final graph = ev.buildSheet(context);
    stagedSheet = graph;
    stagedContext = context;
    return graph;
  }

  override public function commitEvaluation():Void {
    committedSheet = stagedSheet;
    stagedSheet = null;
    stagedContext = null;
  }

  override public function discardEvaluation():Void {
    stagedSheet = null;
    stagedContext = null;
  }

  override public function onClose():Void {
    committedSheet = null;
    discardEvaluation();
  }
}
