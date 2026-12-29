package materia.cnc.hotwire;

/** Contracts documented in cnc/HOT_WIRE_CONTROLLERS.md. */
enum HotWireFlavour {
  Mach3;
  LinuxCnc;
  /** All mapped tower axes configured linear; lathe UVW disabled. */
  GrblHal;
  /** XYZ/UVW linear axes; ABC are fixed rotary letters. */
  FluidNc;
  MarlinFoam;
}
