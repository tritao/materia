package materia.machine.testing;

import materia.cam.additive.Slicer;
import materia.cam.additive.SlicerSettings;
import materia.cnc.CncController;
import materia.cnc.printer.PrinterFlavour;
import materia.cnc.printer.PrinterWriter;
import materia.machine.motion.NemaStepper;
import materia.machine.printing.KlipperConfig;
import materia.machine.testing.CoreXyPrinterKlipperFixture.PrinterAxisLimit;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Axis and inscribed Cartesian motion limits for exporting a CoreXY printer configuration. */
typedef CoreXyPrinterLimits = {
  x:PrinterAxisLimit,
  y:PrinterAxisLimit,
  z:PrinterAxisLimit,
  cartesianSpeed:Float,
  cartesianAcceleration:Float
}

/**
 * What the printer example hands to a real Klipper machine: its `printer.cfg`, the list of pins the board must supply,
 * and the demo print (a bracket for a NEMA 17) sliced for it as Klipper G-code, written together in one directory.
 */
class CoreXyPrinterExportFixture {
  public static inline final CONFIG:String = "printer.cfg";
  public static inline final PINS:String = "pins.txt";
  public static inline final BRACKET:String = "nema17-mount-bracket.gcode";

  /** The demo bracket sliced with the default settings, as Klipper G-code. */
  public static function bracketProgram(?job:SceneArtifactPrinting):String {
    final bracket = NemaMountBracketFixture(NemaStepper.frame(17));
    final part = bracket.geometry();
    final sliced = Slicer.slice(part, SlicerSettings(), null, "bracket");
    part.close();
    final diameter = job?.filamentDiameter
      ?? materia.machine.printing.PrintMaterialSpec.assumedPla175().filamentDiameter;
    return PrinterWriter.write(sliced.program,
      CncController(Printer, null, materia.cnc.PrinterSettings(diameter)),
      Klipper);
  }

  /** Writes the config, the pin report and the bracket's G-code into `directory`; returns the paths. */
  public static function write(directory:String,
      source:CoreXyPrinterFixture,
      job:SceneArtifactPrinting,
      limits:CoreXyPrinterLimits):Array<String> {
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    final model = CoreXyPrinterKlipperFixture.printer(source,
      job,
      limits.x,
      limits.y,
      limits.z,
      limits.cartesianSpeed,
      limits.cartesianAcceleration);
    final written:Array<String> = [];
    function save(name:String, text:String):Void {
      final path = directory + "/" + name;
      std.fs.Files.writeText(path, text).unwrap();
      written.push(path);
    }
    save(CONFIG, KlipperConfig.render(model));
    save(PINS, KlipperConfig.pinReport(model));
    save(BRACKET, bracketProgram(job));
    return written;
  }
}
