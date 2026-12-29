package materia.cnc;

import materia.toolpath.path.ToolpathProgram;

/**
 * Writes a milling program for GRBL: the LinuxCNC program without the words GRBL refuses. It has no tool changer, so a
 * tool change stops the spindle and pauses for the operator, and it has no path blending or tool length table.
 */
class CncGrblWriter {
  public static function write(program:ToolpathProgram, controller:CncController):String {
    final lines:Array<String> = [];
    for (line in CncWriter.write(program, controller).split("\n")) {
      if (line.startsWith("T") && line.endsWith(" M6")) {
        lines.push("M5");
        lines.push('M0 (load tool ${line.removeSuffix(" M6")})');
      } else if (line.startsWith("G43 ")) {
        throw "GRBL has no tool length table: touch off each tool instead of using G43";
      } else if (!line.startsWith("G64 ")) {
        lines.push(line);
      }
    }
    return lines.join("\n");
  }
}
