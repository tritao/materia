package app.workbench;

import app.editor.commands.AssemblyCommands;
import app.editor.extrusion.ExtrusionObjectKind;

/** Built-in Assembly workbench: mates, interference checks, exports, and extrusion framing. */
class AssemblyWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("assembly", "Assembly", Assembly,
      "Join parts and mount extrusion accessories", true, [
        "assembly.mate-planar",
        "assembly.mate-coaxial",
        "assembly.mate-parallel",
        "assembly.mate-perpendicular",
        "assembly.check-interference",
        "assembly.convert-to-joint",
        "assembly.export-step",
        "assembly.export-stl",
        "assembly.export-bom-json",
        "assembly.export-bom-csv",
        "assembly.export-mjcf",
        "assembly.export-drawing-pdf",
        "assembly.export-drawing-svg",
        "assembly.export-drawing-dxf",
        "assembly.export-bundle",
        "extrusion.browse",
        "extrusion.frame-edit",
        "extrusion.mount-selected",
        "extrusion.detach",
        "motedis.browse"
      ]), AssemblyCommands.register, [ExtrusionObjectKind.KIND]);
  }
}
