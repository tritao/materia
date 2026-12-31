package materia.process.session;

import materia.sim.runtime.SessionSlot;
import materia.sim.runtime.SessionSlot.SessionClearPhase;
import materia.sim.runtime.SessionSlot.SessionReplacePhase;

/**
 * The lifecycle slots of the robotics and manufacturing session members: the one place their feed order and
 * retirement orders are declared. Order 18 and clear order 0 belong to the people working in the cell.
 */
class ProcessSessionOrder {
  /** Servo gravity compensation of every simulated robot's drives. */
  public static final GRAVITY = SessionSlot(0);
  /** Independent removable CAD tool runtimes and their initial mounts. */
  public static final TOOL_RUNTIMES = SessionSlot(1);
  /** The cell's wired controller signals. */
  public static final SIGNALS = SessionSlot(2);
  /** The document's robot motion tracks. */
  public static final MOTIONS = SessionSlot(3);
  /** The simulated tools on the robots. */
  public static final TOOLS = SessionSlot(4);
  /** Physical sheet-metal stock bodies. */
  public static final SHEETS = SessionSlot(5, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants, 10,
    true);
  /** A mobile power system's battery. */
  public static final POWER = SessionSlot(6);
  /** CNC jobs. */
  public static final CNC = SessionSlot(7, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants, 20);
  /** Enclosure guards. */
  public static final GUARD = SessionSlot(8, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants, 30);
  /** Gear hobbing. */
  public static final HOBBING = SessionSlot(9, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants,
    40, true);
  /** Print jobs. */
  public static final PRINT = SessionSlot(10, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants,
    50);
  /** Wire-cutting jobs. */
  public static final WIRE_CUTTING = SessionSlot(11, SessionReplacePhase.AfterInstall,
    SessionClearPhase.AfterParticipants, 60, true);
  /** A machine's axis program. */
  public static final MACHINE_PROGRAM = SessionSlot(12, SessionReplacePhase.AfterInstall,
    SessionClearPhase.AfterParticipants, 90);
  /** A machine's digital program. */
  public static final DIGITAL_PROGRAM = SessionSlot(13, SessionReplacePhase.AfterInstall,
    SessionClearPhase.AfterParticipants, 100);
  /** Press programs. */
  public static final PRESS = SessionSlot(14, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants,
    110);
  /** One program per robot controller. A mission finishes its planning while its native worlds still exist. */
  public static final MISSIONS = SessionSlot(15, SessionReplacePhase.BeforeWorld, SessionClearPhase.BeforeParticipants,
    0);
  /** The weld metal a welding program lays. */
  public static final BEADS = SessionSlot(16, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants,
    70);
  /** Rendered laser profilers that observe the plant after beads publish geometry. */
  public static final LASERS = SessionSlot(17, SessionReplacePhase.AfterInstall, SessionClearPhase.AfterParticipants,
    80, true);
}
