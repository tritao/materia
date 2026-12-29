package materia.stock.commands;

import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;

/** Why a stock command refused: a stable `code` for programs, and a `message` for people. */
@:wire struct StockCommandError {
  public final code:String;
  public final message:String;

  /** What a caller over JSON reads, such as `no_stock: Create a stock first`. */
  public function toString():String return '$code: $message';
}

/** A point in millimetres. */
@:wire struct StockPoint {
  @:min(-1000000) @:max(1000000) public final x:Float;
  @:min(-1000000) @:max(1000000) public final y:Float;
  @:min(-1000000) @:max(1000000) public final z:Float;
}

/** Two opposite corners in millimetres. */
@:wire struct StockBounds {
  public final minimum:StockPoint;
  public final maximum:StockPoint;
}

/** What is left on around a part, in millimetres. */
@:wire struct StockMargins {
  /** On each of the four sides. */
  @:min(0) @:max(1000) public final sides:Float = 0;
  @:min(0) @:max(1000) public final top:Float = 0;
  @:min(0) @:max(1000) public final bottom:Float = 0;
}

@:wire enum StockShape {
  /** A block between two corners. */
  Block(bounds:StockBounds);
  /** The block around the open CAD part. */
  AroundPart(margins:StockMargins);
}

@:wire struct CreateStockRequest {
  public final shape:StockShape;
  /**
   * The spacing in millimetres of the rays that measure the stock along each axis. Volumes come out as exact as it is fine
   * against the cuts, and the time and memory grow with its inverse square.
   */
  @:min(0.01) @:max(100) public final resolution:Float = 1;
}

@:wire struct StockSummary {
  /** The block before any cut. */
  public final block:StockBounds;
  /** Millimetres between rays. */
  public final resolution:Float;
  /** The bounds of what is left, to within the resolution across the rays; null when nothing is. */
  public final bounds:Null<StockBounds>;
  /** Cubic millimetres left. */
  public final volume:Float;
  /** Cubic millimetres cut away. */
  public final removedVolume:Float;
  /** Moves that have been cut. */
  public final moves:Int;
  /** How many separate pieces are left. */
  public final pieces:Int;
}

@:wire struct ToolRemoval {
  /** The tool's number. */
  public final tool:Int;
  public final moves:Int;
  /** Cubic millimetres. */
  public final removedVolume:Float;
}

@:wire(string) enum StockContactKind {
  /** A rapid move went through material. */
  Rapid;
  Shank;
  Holder;
}

/** A move that touched the stock with what should not. */
@:wire struct StockContact {
  public final kind:StockContactKind;
  /** The line of the program's source. */
  public final line:Int;
  public final tool:Int;
  /** Cubic millimetres of stock in the way. */
  public final volume:Float;
}

@:wire struct ProgramCutReport {
  /** Moves cut now, those that met no material included. */
  public final moves:Int;
  /** Cubic millimetres cut away now. */
  public final removedVolume:Float;
  /** By number. */
  public final tools:ReadonlyArray<ToolRemoval>;
  /** How many contacts there were, listed or not. None on a sound program. */
  public final contacts:Int;
  /** The first hundred, in program order. */
  public final firstContacts:ReadonlyArray<StockContact>;
  public final stock:StockSummary;
}

@:wire struct ComparePartRequest {
  /**
   * The least millimetres missing along a ray for the move that cut them to be listed. Curved faces of the part are met to a
   * tenth of the stock's resolution, so choose it above that.
   */
  @:min(0.0001) @:max(100) public final tolerance:Float = 0.1;
}

/** Cubic millimetres are of the axis that sees the most: rays across a wall see what rays along it miss. */
@:wire struct PartComparison {
  /** Cubic millimetres of stock left outside the part. */
  public final leftoverVolume:Float;
  /** Cubic millimetres of the part that are missing from the stock. */
  public final gougeVolume:Float;
  /** The moves that cut into the part further than the tolerance: lines of the program's source, in order. */
  public final gougingLines:ReadonlyArray<Int>;
}

/**
 * What can be asked of a block of stock and done to it, as the open CNC program would. The stock, the machine and the CAD part
 * share one coordinate system, so a work offset places the program on the part.
 */
interface StockCommandService {
  /** Starts an uncut stock in place of the current one. */
  @:mutating @:name("stock.create")
  function create(request:CreateStockRequest):Result<StockSummary, StockCommandError>;

  /** Measures what is left of the stock. */
  @:readOnly @:name("stock.inspect")
  function inspect():Result<StockSummary, StockCommandError>;

  /**
   * Cuts the open CNC program from the stock as it is, whole or not at all, and reports what each tool removed and what
   * touched the stock that should not have. Moves before the first tool change cut nothing. Its progress is in moves.
   */
  @:mutating @:name("stock.cut_program")
  function cutProgram(?progress:ProgressReporter):Result<ProgramCutReport, StockCommandError>;

  /** Compares what is left of the stock with the open CAD part. */
  @:readOnly @:name("stock.compare_part")
  function comparePart(request:ComparePartRequest):Result<PartComparison, StockCommandError>;

  /** Takes back every cut. */
  @:mutating @:name("stock.reset")
  function reset():Result<StockSummary, StockCommandError>;
}

/** The stock commands as a table for a registry of commands called by name. */
function stockCommands(service:StockCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<StockCommandService>(service);
