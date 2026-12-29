import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Explicit initial pose and inward panel orientation for the router grid.
 * Initial positions are installed with Simulation.setJointPositions while
 * stopped; neither calibration nor physical limits change.
 */
class RouterControlPlacement {
  public final origin:Array<Float>;
  public final xSign:Float;
  public final ySign:Float;
  public final entry:String;
  public final sourceSha256:Null<String>;

  public function new(?path:String) {
    if (path == null) {
      origin = [0, 0, 0];
      xSign = 1;
      ySign = 1;
      entry = "rapid-x";
      sourceSha256 = null;
    } else {
      final text = Files.readText(path).unwrap();
      final raw = Json.parse(text).unwrap().asObject();
      if (raw == null) throw "Router placement must be a JSON object";
      final values = raw.array("originM");
      if (values == null) throw "Router placement needs originM";
      if (values.length != 3) throw "Router placement needs three origin coordinates";
      origin = [for (value in values) finite(value)];
      xSign = finite(raw.field("xSign"));
      ySign = finite(raw.field("ySign"));
      final value = raw.string("entry");
      if (value == null || (value != "none" && value != "rapid-x")) throw "Router placement needs an explicit entry";
      entry = value;
      sourceSha256 = Sha256.digest(Bytes.ofString(text)).toHex();
      if ((xSign != 1 && xSign != -1) || (ySign != 1 && ySign != -1)) throw "Router placement signs must be +/-1";
      for (coord in origin) {
        if (coord < -0.5
          || coord > 3.5) {
          throw "Router placement exceeds the existing fixture travel";
        }
      }
    }
  }

  public function xOffset():Float return origin[0] + xSign * (entry == "rapid-x" ? 0.29 : -0.01);
  public function onFirstArc(position:Array<Float>):Bool {
    final x = (position[0] - xOffset()) * xSign;
    final y = (position[1] - origin[1]) * ySign;
    return x > 0.29 && x < 0.301 && y > 0.002 && y < 0.01;
  }
  public function describe():JsonValue return JsonValue.Object(JsonObject.of([
    JsonField("originM", JsonValue.List([for (value in origin) JsonValue.Number(value)])),
    JsonField("xSign", JsonValue.Number(xSign)),
    JsonField("ySign", JsonValue.Number(ySign)),
    JsonField("entry", JsonValue.Text(entry)),
    JsonField("sourceSha256", sourceSha256 == null ? JsonValue.Null : JsonValue.Text(sourceSha256))
  ]));

  static function finite(value:Null<JsonValue>):Float {
    final number = value?.asNumber();
    if (number == null || !Math.isFinite(number)) throw "Router placement needs finite numbers";
    return number;
  }
}
