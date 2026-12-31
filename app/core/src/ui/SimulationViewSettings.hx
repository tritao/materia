package app.core.ui;

/** Preference paths of the viewport's inspection aids, shared by the shell's view commands and their owner. */
class SimulationViewSettings {
  public static inline final COLLISION_DETAILS:String = "editors/3d/annotations/collision_details";
  public static inline final SENSOR_MOUNTS:String = "editors/3d/annotations/sensors";
  public static inline final SENSOR_READINGS:String = "editors/3d/annotations/readings";
  public static inline final LINK_FRAMES:String = "editors/3d/annotations/link_frames";
  public static inline final ANNOTATIONS_THROUGH_GEOMETRY:String = "editors/3d/annotations/through_geometry";
  /** Master visibility of viewport inspection aids and live mission overlays. */
  public static inline final SIMULATION_OVERLAYS:String = "editors/3d/simulation/show_overlays";
  /** Whether the viewport tints and joins objects that collide or come near while editing (COLLISION.md CL8b). */
  public static inline final COLLISIONS_VISIBLE:String = "editors/3d/collision/show";
  /** How close two objects count as near, in millimetres. */
  public static inline final COLLISION_NEAR:String = "editors/3d/collision/near_mm";
}
