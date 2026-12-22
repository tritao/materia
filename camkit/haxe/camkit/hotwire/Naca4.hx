package camkit.hotwire;

/**
 * A NACA 4-digit aerofoil: maximum camber `camber` at `camberPosition` along the chord and maximum thickness
 * `thickness`, each a share of the chord ("2412": 2 % camber at 40 %, 12 % thick). Sections use the closed trailing
 * edge form (its last thickness coefficient -0.1036 instead of -0.1015), so the outline meets itself there.
 */
class Naca4 {
  public final camber:Float;
  public final camberPosition:Float;
  public final thickness:Float;

  public function new(camber:Float, camberPosition:Float, thickness:Float) {
    if (!(camber >= 0) || !(camber < 0.1) || !(thickness > 0) || !(thickness < 0.4)
      || (camber > 0 && !(camberPosition > 0 && camberPosition < 1))) {
      throw "A NACA 4-digit section needs a camber under 10 %, its position inside the chord and a thickness under 40 %";
    }
    this.camber = camber;
    this.camberPosition = camberPosition;
    this.thickness = thickness;
  }

  /** The aerofoil a 4-digit code names, "2412" or "0012". */
  public static function parse(code:String):Naca4 {
    if (code.length != 4) throw 'A NACA 4-digit code has four digits, not "$code"';
    var digits:Array<Int> = [];
    for (i in 0...4) {
      var charCode = code.charCodeAt(i);
      if (charCode == null) throw 'A NACA 4-digit code has four digits, not "$code"';
      var digit = charCode - "0".code;
      if (digit < 0 || digit > 9) throw 'A NACA 4-digit code has four digits, not "$code"';
      digits.push(digit);
    }
    return new Naca4(digits[0] / 100, digits[1] / 10, (digits[2] * 10 + digits[3]) / 100);
  }

  /** Half thickness at `x` (a share of the chord), as a share of the chord. */
  public function halfThickness(x:Float):Float
    return 5 * thickness * (0.2969 * Math.sqrt(x) - 0.1260 * x - 0.3516 * x * x + 0.2843 * x * x * x
      - 0.1036 * x * x * x * x);

  /** The mean camber line's height and slope at `x`. */
  public function camberLine(x:Float):{height:Float, slope:Float} {
    if (camber == 0) return {height: 0.0, slope: 0.0};
    var m = camber;
    var p = camberPosition;
    return x < p ? {height: m / (p * p) * (2 * p * x - x * x), slope: 2 * m / (p * p) * (p - x)}
      : {
        height: m / ((1 - p) * (1 - p)) * (1 - 2 * p + 2 * p * x - x * x),
        slope: 2 * m / ((1 - p) * (1 - p)) * (p - x)
      };
  }

  /**
   * The closed outline of a section `chord` long: the leading edge at the origin, the chord along +X, thickness along +Y.
   * It runs from the trailing edge over the upper surface to the leading edge and back under the lower one, each point
   * once (`perSide` intervals a surface, cosine spaced so they gather at both edges).
   */
  public function section(chord:Float, perSide:Int = 60):Array<{x:Float, y:Float}> {
    if (!(chord > 0) || perSide < 4) throw "A NACA section needs a positive chord and at least four intervals a side";
    function surface(x:Float, upper:Bool):{x:Float, y:Float} {
      var line = camberLine(x);
      var half = halfThickness(x);
      var angle = Math.atan(line.slope);
      var side = upper ? 1.0 : -1.0;
      return {
        x: chord * (x - side * half * Math.sin(angle)),
        y: chord * (line.height + side * half * Math.cos(angle))
      };
    }
    var points:Array<{x:Float, y:Float}> = [];
    // Upper surface from the trailing edge (beta = pi) to the leading edge (beta = 0), then the lower one back.
    for (i in 0...perSide + 1) points.push(surface((1 + Math.cos(Math.PI * i / perSide)) / 2, true));
    for (i in 1...perSide) points.push(surface((1 - Math.cos(Math.PI * i / perSide)) / 2, false));
    return points;
  }
}
