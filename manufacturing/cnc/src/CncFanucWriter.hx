package materia.cnc;

import materia.toolpath.path.ToolpathProgram;
import std.text.StringBuilder;

/**
 * Writes a Fanuc-style ISO G-code tape program (`%`, `Oxxxx` header, `M30` program end, `%`)
 * from a `ToolpathProgram` via `CncWriter`.
 */
class CncFanucWriter {
  public static function write(program:ToolpathProgram, controller:CncController, programNumber:Int = 1,
      programComment:String = ""):String {
    final base = CncWriter.write(program, controller);
    final rawNum = if (programNumber < 1) 1 else if (programNumber > 9999) programNumber % 10000 else programNumber;
    final progNum = '${rawNum == 0 ? 1 : rawNum}'.padStart(4, "0");
    final cleanComment = sanitizeComment(programComment);
    final header = cleanComment == "" ? 'O$progNum' : 'O$progNum ($cleanComment)';
    final out:Array<String> = ["%", header];
    for (line in base.split("\n")) {
      if (line == "") continue;
      if (line == "M2") {
        out.push("M30");
      } else {
        out.push(line);
      }
    }
    out.push("%");
    return out.join("\n") + "\n";
  }

  static function sanitizeComment(text:String):String {
    final out = StringBuilder();
    for (cp in text.toUpperCase().codePoints()) {
      final ok = (cp >= "A".code && cp <= "Z".code) || (cp >= "0".code && cp <= "9".code) || cp == " ".code
        || cp == "-".code || cp == "_".code || cp == ".".code;
      out.appendChar(ok ? cp : " ".code);
    }
    return out.toString().trim();
  }
}
