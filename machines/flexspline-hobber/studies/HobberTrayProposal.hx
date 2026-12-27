import materia.casting.CastingRecordCodec as R;
import materia.project.FileAccess;
import std.json.JsonValue;

/** The reviewed floor-tray proposal the tray studies share (`studies/data/tray-mounting-proposal.json`); lengths in mm. */
class HobberTrayProposal {
  /** The hobber's folder in this checkout. */
  public final folder:String;
  public final revision:String;
  public final blankMm:Array<Float>;
  /** Lower X, lower Y, upper X, upper Y. */
  public final openingBoundsMm:Array<Float>;
  public final outlineLoopsMm:Array<Array<Array<Float>>>;
  public final socketCount:Int;
  public final socketPositionsMm:Array<Array<Float>>;
  public final gasketPurchaseLengthM:Float;
  /** Heights above the casting top. */
  public final trayUndersideMm:Float;
  public final trayTopMm:Float;
  public final socketMouthMm:Float;

  public function new() {
    folder = findFolder();
    final record = R.parseJsonObject(readData(folder, "tray-mounting-proposal.json"));
    revision = R.jsonString(record, "revision");
    final tray = R.requireFieldObject(record, "tray", "tray proposal");
    blankMm = numbers(R.jsonArray(tray, "blankMm"));
    openingBoundsMm = numbers(R.jsonArray(tray, "openingBoundsMm"));
    outlineLoopsMm = [for (loop in R.jsonArray(tray, "outlineLoopsMm")) points(R.requireArray(loop, "tray outline"))];
    final sockets = R.requireFieldObject(record, "sockets", "tray proposal");
    socketCount = R.jsonInteger(sockets, "count");
    socketPositionsMm = points(R.jsonArray(sockets, "positionsMm"));
    gasketPurchaseLengthM =
      R.jsonNumber(R.requireFieldObject(record, "gasket", "tray proposal"), "suggestedPurchaseLengthM");
    final stack = R.requireFieldObject(record, "stackZMm", "tray proposal");
    trayUndersideMm = R.jsonNumber(stack, "trayUnderside");
    trayTopMm = R.jsonNumber(stack, "trayTop");
    socketMouthMm = R.jsonNumber(stack, "socketMouthAndSeat");
  }

  /** The text of a file beside the proposal. */
  public function read(name:String):String return readData(folder, name);

  static function readData(folder:String, name:String):String
    return FileAccess.readText(folder + "/studies/data/" + name);

  static function points(rows:Array<JsonValue>):Array<Array<Float>>
    return [for (row in rows) numbers(R.requireArray(row, "tray point"))];

  static function numbers(values:Array<JsonValue>):Array<Float> return [for (value in values) {
    final number = value.asNumber();
    if (number == null) throw "Invalid tray proposal number";
    number;
  }];

  static function findFolder():String {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machines/flexspline-hobber/studies/data/tray-mounting-proposal.json").isOk())
      {
      final path = std.fs.Path.of(root).parent();
      final parent = path?.toString() ?? "";
      if (parent == root || parent == "") throw "Cannot find tray proposal";
      root = parent;
    }
    return root + "/machines/flexspline-hobber";
  }
}
