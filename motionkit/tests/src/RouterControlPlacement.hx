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
      var text = sys.io.File.getContent(path), raw:Dynamic = haxe.Json.parse(text);
      var point:Dynamic = Reflect.field(raw, "originM");
      if (!Std.isOfType(point, Array)) throw "Router placement needs originM";
      var values:Array<Dynamic> = cast point;
      if (values.length != 3) throw "Router placement needs three origin coordinates";
      origin = [for (value in values) finite(value)];
      xSign = finite(Reflect.field(raw, "xSign"));
      ySign = finite(Reflect.field(raw, "ySign"));
      var value:Dynamic = Reflect.field(raw, "entry");
      if (value != "none" && value != "rapid-x") throw "Router placement needs an explicit entry";
      entry = value;
      sourceSha256 = haxe.crypto.Sha256.encode(text);
      if ((xSign != 1 && xSign != -1) || (ySign != 1 && ySign != -1)) throw "Router placement signs must be +/-1";
      for (value in origin) if (value < -0.5
        || value > 3.5) throw "Router placement exceeds the existing fixture travel";
    }
  }

  public function xOffset():Float return origin[0] + xSign * (entry == "rapid-x" ? 0.29 : -0.01);
  public function onFirstArc(position:Array<Float>):Bool {
    var x = (position[0] - xOffset()) * xSign, y = (position[1] - origin[1]) * ySign;
    return x > 0.29 && x < 0.301 && y > 0.002 && y < 0.01;
  }
  public function describe():Dynamic return {
    originM: origin.copy(),
    xSign: xSign,
    ySign: ySign,
    entry: entry,
    sourceSha256: sourceSha256
  };

  static function finite(value:Dynamic):Float {
    if (!Std.isOfType(value, Int) && !Std.isOfType(value, Float)) throw "Router placement needs finite numbers";
    var number:Float = value;
    if (!Math.isFinite(number)) throw "Router placement needs finite numbers";
    return number;
  }
}
