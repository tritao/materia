package materia.stock;

/** Removal and contact summed over the moves of one source operation. */
class OperationTotals {
  public final opIndex:Int;
  public final operationId:Null<String>;
  public final toolId:Int;
  public private(set) var moves = 0;
  public private(set) var removed = 0.0;
  public private(set) var shankContact = 0.0;
  public private(set) var holderContact = 0.0;

  public function new(move:CutMove) {
    this.opIndex = move.opIndex;
    this.operationId = move.operationId;
    this.toolId = move.toolId;
  }

  public function add(outcome:MoveOutcome):Void {
    moves++;
    removed += outcome.removed;
    shankContact += outcome.shankContact;
    holderContact += outcome.holderContact;
  }
}
