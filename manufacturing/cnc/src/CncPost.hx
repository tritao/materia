package materia.cnc;

import materia.toolpath.path.ToolpathProgram;
import std.Result;

/** The post a program is written with. */
enum CncPostDialect implements Equatable {
  LinuxCnc;
  Grbl;
  /** Fanuc-style ISO tape program (`%`, `Oxxxx`, `M30`, `%`). */
  Fanuc;
  /** LinuxCNC lathe; `diameterMode` writes `X` words as diameters. */
  Lathe(diameterMode:Bool);
}

/** Chooses the post for a program's dialect. */
class CncPost {
  /**
    The dialect called `name`: `linuxcnc`, `grbl`, `fanuc`, `lathe` (`X` as diameters) or `lathe-radius`, ignoring
    case. A turning program takes the lathe post when `name` is absent or `linuxcnc`, and milling-only posts (`grbl`,
    `fanuc`) refuse it.
   **/
  public static function parseDialect(name:Null<String>, ?turning:Bool):Result<CncPostDialect, String> {
    final lathe = turning == true;
    return switch (name ?? "").trim().toLowerCase() {
      case "", "linuxcnc": Ok(lathe ? Lathe(true) : LinuxCnc);
      case "grbl": lathe ? Err("GRBL cannot post a turning program") : Ok(Grbl);
      case "fanuc": lathe ? Err("Fanuc milling post cannot post a turning program") : Ok(Fanuc);
      case "lathe": Ok(Lathe(true));
      case "lathe-radius": Ok(Lathe(false));
      default: Err('Unknown post dialect "$name" (linuxcnc, grbl, fanuc, lathe, lathe-radius)');
    };
  }

  /** Writes `program`. A milling post without a `controller` uses a default one holding the program's tools. */
  public static function write(program:ToolpathProgram, dialect:CncPostDialect, ?controller:CncController,
      programNumber:Int = 1, programComment:String = ""):String {
    if (program == null) throw "G-code export needs a program";
    return switch dialect {
      case LinuxCnc: CncWriter.write(program,
        controller ?? CncController(materia.cnc.CncDialect.LinuxCnc, program.tools));
      case Grbl: CncGrblWriter.write(program,
        controller ?? CncController(materia.cnc.CncDialect.LinuxCnc, program.tools));
      case Fanuc:
        CncFanucWriter.write(program, controller ?? CncController(materia.cnc.CncDialect.LinuxCnc, program.tools),
          programNumber, programComment);
      case Lathe(diameterMode): CncLatheWriter.write(program, {diameterMode: diameterMode});
    };
  }
}
