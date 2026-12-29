package cnckit;

import std.Result;
import toolpathkit.path.ToolpathProgram;

/** The post a program is written with. */
enum CncPostDialect {
  LinuxCnc;
  Grbl;
  /** LinuxCNC lathe; `diameterMode` writes `X` words as diameters. */
  Lathe(diameterMode:Bool);
}

/** Chooses the post for a program's dialect. */
class CncPost {
  /**
    The dialect called `name`: `linuxcnc`, `grbl`, `lathe` (`X` as diameters) or `lathe-radius`, ignoring case. A
    turning program takes the lathe post when `name` is absent or `linuxcnc`, and GRBL cannot post it.
   **/
  public static function parseDialect(name:Null<String>, ?turning:Bool):Result<CncPostDialect, String> {
    final lathe = turning == true;
    return switch (name ?? "").trim().toLowerCase() {
      case "", "linuxcnc": Ok(lathe ? Lathe(true) : LinuxCnc);
      case "grbl": lathe ? Err("GRBL cannot post a turning program") : Ok(Grbl);
      case "lathe": Ok(Lathe(true));
      case "lathe-radius": Ok(Lathe(false));
      default: Err('Unknown post dialect "$name" (linuxcnc, grbl, lathe, lathe-radius)');
    };
  }

  /** Writes `program`. A milling post without a `controller` uses a default one holding the program's tools. */
  public static function write(program:ToolpathProgram, dialect:CncPostDialect, ?controller:CncController):String {
    if (program == null) throw "G-code export needs a program";
    return switch dialect {
      case LinuxCnc: CncWriter.write(program, controller ?? CncController(cnckit.CncDialect.LinuxCnc, program.tools));
      case Grbl: CncGrblWriter.write(program, controller ?? CncController(cnckit.CncDialect.LinuxCnc, program.tools));
      case Lathe(diameterMode): CncLatheWriter.write(program, {diameterMode: diameterMode});
    };
  }
}
