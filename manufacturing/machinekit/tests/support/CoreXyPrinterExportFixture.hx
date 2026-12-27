package machinekit.testing;

import camkit.additive.Slicer;
import camkit.additive.SlicerSettings;
import cnckit.CncController;
import cnckit.printer.PrinterFlavour;
import cnckit.printer.PrinterWriter;
import machinekit.motion.NemaStepper;
import machinekit.printing.KlipperConfig;
import machinekit.testing.CoreXyPrinterKlipperFixture.PrinterAxisLimit;
import materia.project.SceneArtifact.SceneArtifactPrinting;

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
    var bracket = new NemaMountBracketFixture(NemaStepper.frame(17));
    var part = bracket.geometry();
    var sliced = Slicer.slice(part, new SlicerSettings(), null, "bracket");
    part.close();
    var diameter = job?.filamentDiameter ?? machinekit.printing.PrintMaterialSpec.assumedPla175().filamentDiameter;
    return PrinterWriter.write(sliced.program,
      new CncController(Printer, null, new cnckit.PrinterSettings(diameter)),
      Klipper);
  }

  /** Writes the config, the pin report and the bracket's G-code into `directory`; returns the paths. */
  public static function write(directory:String,
      source:CoreXyPrinterFixture,
      job:SceneArtifactPrinting,
      x:PrinterAxisLimit,
      y:PrinterAxisLimit,
      z:PrinterAxisLimit,
      cartesianSpeed:Float,
      cartesianAcceleration:Float):Array<String> {
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    var model = CoreXyPrinterKlipperFixture.printer(source, job, x, y, z, cartesianSpeed, cartesianAcceleration);
    var written:Array<String> = [];
    function save(name:String, text:String):Void {
      var path = directory + "/" + name;
      std.fs.Files.writeText(path, text).unwrap();
      written.push(path);
    }
    save(CONFIG, KlipperConfig.render(model));
    save(PINS, KlipperConfig.pinReport(model));
    save(BRACKET, bracketProgram(job));
    return written;
  }
}
