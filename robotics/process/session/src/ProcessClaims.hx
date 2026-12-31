package materia.process.session;

import materia.sim.runtime.SessionClaim.SessionClaimKind;

/** The robotics and manufacturing programs a session can run, and which of them exclude each other. */
class ProcessClaims {
  static inline final CNC_ID = "process.cnc";
  static inline final PRINT_ID = "process.print";
  static inline final PRESS_ID = "process.press";
  static inline final AXIS_PROGRAM_ID = "process.axis-program";
  static inline final DIGITAL_PROGRAM_ID = "process.digital-program";
  static inline final MOTION_TRACK_ID = "process.motion-track";
  static inline final MISSION_ID = "process.mission";
  static inline final WELD_ID = "process.weld";
  static inline final WIRE_CUTTING_ID = "process.wire-cutting";

  public static final CNC = SessionClaimKind(CNC_ID, "CNC job", "a", [PRINT_ID]);
  public static final PRINT = SessionClaimKind(PRINT_ID, "print job", "a");
  public static final PRESS = SessionClaimKind(PRESS_ID, "press program", "a", [CNC_ID, MOTION_TRACK_ID]);
  public static final AXIS_PROGRAM = SessionClaimKind(AXIS_PROGRAM_ID, "axis program", "an", [CNC_ID, PRESS_ID]);
  public static final DIGITAL_PROGRAM = SessionClaimKind(DIGITAL_PROGRAM_ID, "machine digital program", "a",
    [MOTION_TRACK_ID, CNC_ID, AXIS_PROGRAM_ID, MISSION_ID, DIGITAL_PROGRAM_ID]);
  public static final MOTION_TRACK = SessionClaimKind(MOTION_TRACK_ID, "robot motion track", "a");
  public static final MISSION = SessionClaimKind(MISSION_ID, "mission", "a");
  public static final WELD = SessionClaimKind(WELD_ID, "welding program", "a");
  public static final WIRE_CUTTING = SessionClaimKind(WIRE_CUTTING_ID, "wire-cutting job", "a",
    [CNC_ID, PRINT_ID, PRESS_ID, AXIS_PROGRAM_ID, DIGITAL_PROGRAM_ID]);
}
