package stockkit;

/**
  Scrubs through a program: the stock after any number of its moves. Cuts
  the whole program once, keeping a snapshot every `interval` moves; seeking
  restores the nearest snapshot at or before the position and cuts forward.
**/
class StockTimeline implements std.Disposable {
  public final stock:Stock;
  public final moves:Array<CutMove>;
  public final interval:Int;
  /** Moves cut into the stock so far. */
  public var position(default, null):Int;
  /** What each move did when the whole program was first cut, in program order. */
  public final outcomes:Array<MoveOutcome> = [];
  final snapshots:Array<StockSnapshot> = [];

  /** `stock` must be fresh (no history); it ends at the program's end. */
  public function new(stock:Stock, moves:Array<CutMove>, interval:Int = 2000) {
    if (interval < 1) throw "timeline snapshot interval must be positive";
    if (stock.history.length != 0) throw "timeline needs a stock no move has cut yet";
    this.stock = stock;
    this.moves = moves;
    this.interval = interval;
    snapshots.push(stock.snapshot());
    var at = 0;
    while (at < moves.length) {
      var end = Math.min(moves.length, at + interval).toInt();
      for (outcome in stock.cut(moves.slice(at, end)).moves) outcomes.push(outcome);
      at = end;
      if (at % interval == 0 && at < moves.length) snapshots.push(stock.snapshot());
    }
    position = moves.length;
  }

  /** Shows the stock after the first `target` moves. */
  public function seek(target:Int):Void {
    if (target < 0 || target > moves.length) throw "timeline position is outside the program";
    if (target == position) return;
    if (target < position || (target / interval).toInt() > (position / interval).toInt()) {
      var snapshot = Math.min(snapshots.length - 1, target / interval).toInt();
      stock.restore(snapshots[snapshot]);
      position = snapshot * interval;
    }
    if (target > position) stock.cut(moves.slice(position, target));
    position = target;
  }

  public function dispose():Void {
    for (snapshot in snapshots) snapshot.dispose();
  }
}
