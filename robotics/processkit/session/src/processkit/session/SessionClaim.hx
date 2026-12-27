package processkit.session;

/** What a provider runs on a robot, or once in the cell. */
enum SessionClaimKind {
  Cnc;
  Print;
  Press;
  AxisProgram;
  DigitalProgram;
  MotionTrack;
  Mission;
  Weld;
  WireCutting;
}

/** Two claims that cannot hold together on one owner. */
class SessionClaimConflict extends Exception {
  /** The robot (one per controller) both claims are on, or `SessionClaims.CELL` for the cell as a whole. */
  public final owner:String;
  public final held:SessionClaimKind;
  public final claimed:SessionClaimKind;

  public function new(owner:String, held:SessionClaimKind, claimed:SessionClaimKind) {
    this.owner = owner;
    this.held = held;
    this.claimed = claimed;
    super(owner == SessionClaims.CELL
      ? 'A project simulation can run only one ${SessionClaims.name(claimed)}'
      : 'Robot "$owner" cannot run ${SessionClaims.noun(claimed)} together with ${SessionClaims.noun(held)}');
  }
}

/** Which claims exclude each other. */
class SessionClaims {
  /** The owner of a claim the cell can hold once. */
  public static inline final CELL = "";

  /** Whether `claimed` cannot join `held` on one robot (or, for `CELL`, whether a kind may be held once only). */
  public static function conflicts(owner:String, held:SessionClaimKind, claimed:SessionClaimKind):Bool {
    if (owner == CELL) return held == claimed;
    return pair(held, claimed) || pair(claimed, held);
  }

  /** The kind with its article: "a CNC job". */
  public static function noun(kind:SessionClaimKind):String return (kind == AxisProgram ? "an " : "a ") + name(kind);

  /** The kind's name: "CNC job". */
  public static function name(kind:SessionClaimKind):String return switch kind {
    case Cnc: "CNC job";
    case Print: "print job";
    case Press: "press program";
    case AxisProgram: "axis program";
    case DigitalProgram: "machine digital program";
    case MotionTrack: "robot motion track";
    case Mission: "mission";
    case Weld: "welding program";
    case WireCutting: "wire-cutting job";
  }

  static function pair(a:SessionClaimKind, b:SessionClaimKind):Bool return switch [a, b] {
    case [Press, Cnc] | [Cnc, Print] | [AxisProgram, Cnc] | [AxisProgram, Press] | [Press, MotionTrack]: true;
    case [WireCutting, Cnc] | [WireCutting, Print] | [WireCutting, Press] | [WireCutting, AxisProgram]
      | [WireCutting, DigitalProgram]: true;
    case [DigitalProgram, MotionTrack] | [DigitalProgram, Cnc] | [DigitalProgram, AxisProgram] | [
      DigitalProgram,
      Mission
    ] | [
      DigitalProgram,
      DigitalProgram
    ]: true;
    case _: false;
  }
}
