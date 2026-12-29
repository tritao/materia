package materia.process.session;

import std.collections.ReadonlyArray;

/**
 * Where each kind of session member stands in its session's lifecycle: the order members are fed and
 * presented in, and when each is retired as its session is replaced, cleared or abandoned half built.
 * This is the one place those orders are declared; providers add their members under these kinds.
 */
class SessionOrder {
  /** Servo gravity compensation of every simulated robot's drives. */
  public static inline final GRAVITY = 0;
  /** Independent removable CAD tool runtimes and their initial mounts. */
  public static inline final TOOL_RUNTIMES = 1;
  /** The cell's wired controller signals. */
  public static inline final SIGNALS = 2;
  /** The document's robot motion tracks. */
  public static inline final MOTIONS = 3;
  /** The simulated tools on the robots. */
  public static inline final TOOLS = 4;
  /** Physical sheet-metal stock bodies. */
  public static inline final SHEETS = 5;
  /** A mobile power system's battery. */
  public static inline final POWER = 6;
  public static inline final CNC = 7;
  public static inline final GUARD = 8;
  public static inline final HOBBING = 9;
  public static inline final PRINT = 10;
  public static inline final WIRE_CUTTING = 11;
  /** A machine's axis program. */
  public static inline final MACHINE_PROGRAM = 12;
  public static inline final DIGITAL_PROGRAM = 13;
  public static inline final PRESS = 14;
  /** One program per robot controller. */
  public static inline final MISSIONS = 15;
  /** The weld metal a welding program lays. */
  public static inline final BEADS = 16;
  /** Rendered laser profilers that observe the plant after beads publish geometry. */
  public static inline final LASERS = 17;
  public static inline final WORKFORCE = 18;

  /**
   * Retired on replace before the old robots leave the world: a mission finishes its planning while the
   * native worlds it plans in are still there.
   */
  public static final REPLACE_BEFORE_WORLD:ReadonlyArray<Int> = [MISSIONS];

  /** Retired on replace once the new session is installed, in this order. */
  public static final REPLACE_AFTER_INSTALL:ReadonlyArray<Int> = [
    SHEETS,
    CNC,
    GUARD,
    HOBBING,
    PRINT,
    WIRE_CUTTING,
    MACHINE_PROGRAM,
    DIGITAL_PROGRAM,
    PRESS,
    BEADS,
    LASERS
  ];

  /** Retired on replace after the scene's worker visuals are hidden again, before the old space is released. */
  public static final REPLACE_AFTER_VISUALS:ReadonlyArray<Int> = [WORKFORCE];

  /** Retired first when the session is cleared, before its participants leave. */
  public static final CLEAR_FIRST:ReadonlyArray<Int> = [MISSIONS];

  /** Retired after the participants have left a cleared session, in this order. */
  public static final CLEAR_AFTER:ReadonlyArray<Int> = [
    WORKFORCE,
    SHEETS,
    CNC,
    GUARD,
    HOBBING,
    PRINT,
    WIRE_CUTTING,
    BEADS,
    LASERS,
    MACHINE_PROGRAM,
    DIGITAL_PROGRAM,
    PRESS
  ];

  /** Retired when a build fails after creating them: those that hold native resources of their own. */
  public static final FAILED_BUILD:ReadonlyArray<Int> = [SHEETS, HOBBING, WIRE_CUTTING, LASERS, WORKFORCE];
}
