package materia.motion.kinematics;

/** Geometric configuration and physical joint turn counts.
 * EAIK's normalized geometric bits: shoulder 2, elbow 1, wrist 4.
 * Labels are derived from compiled geometry, independently of solution order.
 */
class SixAxisConfiguration {
  /** Null on a geometric-only pin; six values on every labelled IK result. */
  public final turns:Null<Array<Int>>;

  public function new(public final shoulder:String, public final elbow:String, public final wrist:String,
      ?turns:Array<Int>) {
    if ((shoulder != "front" && shoulder != "back") || (elbow != "up"
      && elbow != "down") || (wrist != "no-flip" && wrist != "flip")) {
      throw "Invalid six-axis configuration label";
    }
    if (turns != null && turns.length != 6) throw "Configuration turns require six arm joints";
    this.turns = turns?.copy();
  }

  public static function of(family:String, branch:Int, q:Array<Float>):SixAxisConfiguration {
    if (branch < 0
      || branch >= 8 || q == null || q.length != 6) {
      throw "Six-axis configuration requires a branch and six arm joints";
    }
    var shoulderBit:Int;
    var wristBit:Int;
    switch family {
      case "EAIK":
        shoulderBit = 2;
        wristBit = 4;
      default:
        throw 'No six-axis convention mapping for "$family"';
    }
    final turns:Array<Int> = [];
    for (value in q) {
      if (!Math.isFinite(value)) throw "Configuration joint coordinates must be finite";
      // Principal physical coordinates use [-pi,pi). pi belongs to turn 1.
      final turn = Math.floor((value + Math.PI) / (2 * Math.PI));
      if (turn < -2147483647 || turn > 2147483647) throw "Configuration turn count exceeds integer range";
      turns.push(turn);
    }
    return SixAxisConfiguration((branch & shoulderBit) == 0 ? "front" : "back",
      (branch & 1) == 0 ? "up" : "down",
      (branch & wristBit) == 0 ? "no-flip" : "flip",
      turns);
  }

  public function accepts(actual:Null<SixAxisConfiguration>):Bool {
    if (actual == null) return false;
    final value = actual;
    if (shoulder != value.shoulder || elbow != value.elbow || wrist != value.wrist) return false;
    final wanted = turns;
    final found = value.turns;
    if (wanted == null) return true;
    if (found == null) return false;
    for (i in 0...6) {
      if (wanted[i] != found[i]) return false;
    }
    return true;
  }

  public function label():String {
    final text = shoulder + "/" + elbow + "/" + wrist;
    return turns == null ? text : text + " turns=[" + turns.join(",") + "]";
  }
}
