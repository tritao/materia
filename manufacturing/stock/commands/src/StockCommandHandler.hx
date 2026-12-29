package materia.stock.commands;

import materia.spatial.Vec3;
import materia.stock.commands.StockCommandService;
import materia.toolpath.path.ToolpathProgram;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch.ProgressReporter;

/** A part as a closed triangle mesh, with xyz triples in `positions`, and its exact bounds. Metres. */
struct PartSolid {
  public final minimum:Vec3;
  public final maximum:Vec3;
  public final positions:Array<Float>;
  public final indices:Array<Int>;
}

/** What is open beside the stock: the program that cuts it and the part it is to become. */
interface StockSurroundings {
  function program():Null<ToolpathProgram>;
  /** The part, its mesh within `deflection` metres of its faces; null when none with a shape is open. */
  function part(deflection:Float):Null<PartSolid>;
}

/** A stock with the block it was, which it owns. */
private class BlockStock implements std.Disposable {
  public final stock:Stock;
  public final volume:Float;
  final uncut:StockSnapshot;

  public function new(public final minimum:Vec3, public final maximum:Vec3, lattice:StockLattice) {
    stock = Stock.box(lattice, minimum.x, minimum.y, minimum.z, maximum.x, maximum.y, maximum.z);
    volume = stock.volume();
    uncut = stock.snapshot();
  }

  public function reset():Void stock.restore(uncut);

  public function dispose():Void {
    uncut.dispose();
    stock.dispose();
  }
}

/** Holds a stock and carries out the stock commands on it. */
class StockCommandHandler implements StockCommandService implements std.Disposable {
  /** The most rays a stock may have: a comparison reads each of them. */
  static inline final MAX_RAYS = 2000000.0;
  static inline final LISTED_CONTACTS = 100;
  /** The most reports of progress one cut makes. */
  static inline final MAX_REPORTS = 100;
  /** Cubic metres of contact that are only a move ending at a surface. */
  static inline final CONTACT_VOLUME = 1e-12;

  final beside:StockSurroundings;
  var open:Null<BlockStock>;

  public function new(beside:StockSurroundings) this.beside = beside;

  public function dispose():Void {
    open?.dispose();
    open = null;
  }

  function current():Result<BlockStock, StockCommandError> {
    final block = open;
    return block == null ? Err(StockCommandError("no_stock", "Create a stock first")) : Ok(block);
  }

  public function create(request:CreateStockRequest):Result<StockSummary, StockCommandError> {
    final spacing = metres(request.resolution);
    var low:Vec3;
    var high:Vec3;
    switch request.shape {
      case Block(bounds):
        low = position(bounds.minimum);
        high = position(bounds.maximum);
      case AroundPart(margins):
        final part = try solidPart(spacing);
        final sides = metres(margins.sides);
        low = Vec3(part.minimum.x - sides, part.minimum.y - sides, part.minimum.z - metres(margins.bottom));
        high = Vec3(part.maximum.x + sides, part.maximum.y + sides, part.maximum.z + metres(margins.top));
    }
    final x = high.x - low.x;
    final y = high.y - low.y;
    final z = high.z - low.z;
    if (!(x > 0 && y > 0 && z > 0))
      return Err(StockCommandError("invalid_block", "The maximum of a block is beyond its minimum on every axis"));
    if ((x * y + y * z + z * x) / (spacing * spacing) > MAX_RAYS) {
      return Err(StockCommandError("too_fine",
        'A resolution of ${request.resolution} mm is too fine for a stock this large'));
    }
    final made = try attempt("invalid_block",
      () -> BlockStock(low, high, StockLattice.covering(low.x, low.y, low.z, high.x, high.y, high.z, spacing)));
    dispose();
    open = made;
    return Ok(summarize(made));
  }

  public function inspect():Result<StockSummary, StockCommandError> return Ok(summarize(try current()));

  public function cutProgram(?progress:ProgressReporter):Result<ProgramCutReport, StockCommandError> {
    final block = try current();
    final stock = block.stock;
    final program = beside.program();
    if (program == null) return Err(StockCommandError("no_program", "Open a CNC program first"));
    final moves = try attempt("invalid_program", () -> CutMoves.fromProgram(program));
    if (moves.length == 0)
      return Err(StockCommandError("nothing_to_cut", "The program moves no tool: load one with M6 before its moves"));
    final before = stock.snapshot();
    defer before.dispose();
    final cut = switch attempt("cut_failed", () -> cutMoves(stock, moves, progress)) {
      case Ok(report): report;
      case Err(error):
        stock.restore(before);
        return Err(error);
    };
    final tools = Map<Int, ToolRemoval>();
    final contacts:Array<StockContact> = [];
    for (outcome in cut.moves) {
      final tool = outcome.move.toolId;
      final line = outcome.move.provenance.line;
      final removed = outcome.removed;
      final total = tools.get(tool) ?? ToolRemoval(tool, 0, 0);
      tools.set(tool, ToolRemoval(tool, total.moves + 1, total.removedVolume + cubicMillimetres(removed)));
      for (kind => volume in [
        StockContactKind.Rapid => outcome.move.rapid ? removed : 0.0,
        Shank => outcome.shankContact,
        Holder => outcome.holderContact
      ]) {
        if (volume > CONTACT_VOLUME) contacts.push(StockContact(kind, line, tool, cubicMillimetres(volume)));
      }
    }
    final byNumber = tools.valueArray();
    byNumber.sort((a, b) -> std.Comparison.compare(a.tool, b.tool));
    return Ok(ProgramCutReport(moves.length, cubicMillimetres(cut.removedVolume()), byNumber, contacts.length,
      contacts.slice(0, LISTED_CONTACTS), summarize(block)));
  }

  /** Cuts the moves in batches when someone hears of the progress: the material left is the same as in one. */
  static function cutMoves(stock:Stock, moves:Array<CutMove>, ?progress:ProgressReporter):CutReport {
    if (progress == null || !progress.isObserved()) return stock.cut(moves);
    final outcomes:Array<MoveOutcome> = [];
    final batch = Math.ceil(moves.length / MAX_REPORTS);
    while (outcomes.length < moves.length) {
      final next = moves.slice(outcomes.length, outcomes.length + batch);
      for (outcome in stock.cut(next).moves) outcomes.push(outcome);
      progress.report(outcomes.length, moves.length, 'line ${next[next.length - 1].provenance.line}');
    }
    return CutReport(outcomes);
  }

  public function comparePart(request:ComparePartRequest):Result<PartComparison, StockCommandError> {
    final stock = (try current()).stock;
    final part = try solidPart(stock.lattice.spacing);
    // The lattice ends just beyond the block, so what a larger part has outside it would go uncounted.
    final block = try current();
    final slack = stock.lattice.spacing / 10;
    if (part.minimum.x < block.minimum.x - slack || part.minimum.y < block.minimum.y - slack
      || part.minimum.z < block.minimum.z - slack || part.maximum.x > block.maximum.x + slack
      || part.maximum.y > block.maximum.y + slack || part.maximum.z > block.maximum.z + slack) {
      return Err(StockCommandError("part_outside_stock", "The part does not fit in the block the stock was"));
    }
    final target = try attempt("invalid_part",
      () -> Stock.fromTriangles(stock.lattice, part.positions, part.indices));
    defer target.dispose();
    var leftover = 0.0;
    var gouge = 0.0;
    final lines:Array<Int> = [];
    for (seen in try attempt("compare_failed", () -> stock.compareAll(target))) {
      leftover = Math.max(leftover, seen.leftoverVolume());
      gouge = Math.max(gouge, seen.gougeVolume());
      for (source in seen.gougingMoves(metres(request.tolerance))) {
        final line = stock.history[source].provenance.line;
        if (!lines.contains(line)) lines.push(line);
      }
    }
    lines.sort((a, b) -> std.Comparison.compare(a, b));
    return Ok(PartComparison(cubicMillimetres(leftover), cubicMillimetres(gouge), lines));
  }

  public function reset():Result<StockSummary, StockCommandError> {
    final block = try current();
    block.reset();
    return Ok(summarize(block));
  }

  function solidPart(spacing:Float):Result<PartSolid, StockCommandError> {
    final part = try attempt("invalid_part", () -> beside.part(spacing / 10));
    return part == null ? Err(StockCommandError("no_part", "No CAD part with a shape is open")) : Ok(part);
  }

  /** The kits' classes throw at what they cannot take. */
  static function attempt<T>(code:String, call:() -> T):Result<T, StockCommandError> {
    try return Ok(call()) catch (error:Exception) return Err(StockCommandError(code, error.message));
  }

  static function summarize(block:BlockStock):StockSummary {
    final stock = block.stock;
    final volume = stock.volume();
    // A piece without volume is a fringe between rays.
    final pieces = stock.components().filter(piece -> piece.volume > 0);
    var bounds:Null<StockBounds> = null;
    for (piece in pieces) {
      final low = point(piece.min);
      final high = point(piece.max);
      bounds = bounds == null ? StockBounds(low, high) : StockBounds(StockPoint(Math.min(bounds.minimum.x, low.x),
        Math.min(bounds.minimum.y, low.y), Math.min(bounds.minimum.z, low.z)),
        StockPoint(Math.max(bounds.maximum.x, high.x), Math.max(bounds.maximum.y, high.y),
        Math.max(bounds.maximum.z, high.z)));
    }
    return StockSummary(StockBounds(point(block.minimum), point(block.maximum)),
      stock.lattice.spacing * 1000, bounds, cubicMillimetres(volume), cubicMillimetres(block.volume - volume),
      stock.history.length, pieces.length);
  }

  static function metres(millimetres:Float):Float return millimetres / 1000;
  static function cubicMillimetres(cubicMetres:Float):Float return cubicMetres * 1e9;
  static function position(at:StockPoint):Vec3 return Vec3(metres(at.x), metres(at.y), metres(at.z));
  static function point(at:Vec3):StockPoint return StockPoint(at.x * 1000, at.y * 1000, at.z * 1000);
}
