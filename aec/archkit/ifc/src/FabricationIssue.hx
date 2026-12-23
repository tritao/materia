import bimkit.geometry.LiveModel;
import drawingkit.SheetPdf;
import framingkit.FabricationSheets;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.WallSheathing;
import std.fs.Files;
import std.fs.TempDir;
import std.process.Command;

/** Publish the complete issue from one accepted building snapshot. */
class FabricationIssue {
  public static function write(live:LiveModel, destination:String):Void {
    final building = live.building;
    final framing = new ResolvedFraming(building);
    final sheets = FabricationSheets.pages(building, framing);
    if (sheets.length == 0) throw new Exception("The building has no steel framing to issue");
    final dir = switch TempDir.create("materia-fabrication-") {
      case Ok(created): created;
      case Err(error): throw new Exception('Could not create a temporary directory: ${error.describe()}');
    };
    defer dir.dispose();

    switch SheetPdf.write(sheets, dir.path.join("elevations.pdf").toString()) {
      case Ok(_):
      case Err(error): throw new Exception('Could not write elevations.pdf: $error');
    }
    save(dir, "cut-list.csv", SteelFraming.cutList(building, framing));
    save(dir, "machining.csv", SteelFraming.machiningSchedule(building, framing));
    save(dir, "material-takeoff.csv", WallSheathing.takeoff(building, framing));
    save(dir, "building.ifc", BuildingIfc.encode(live, framing));

    save(dir, "connection-audit.csv", new framingkit.ConnectionAudit(framing).csv());
    final archive = "issue.zip";
    final command = [
      "run",
      "--no-project",
      "python",
      "-m",
      "zipfile",
      "-c",
      archive,
      "elevations.pdf",
      "connection-audit.csv",
      "cut-list.csv",
      "machining.csv",
      "material-takeoff.csv",
      "building.ifc"
    ];
    if (framing.bearings.length > 0 || framing.anchors.length > 0
      || framing.floors.exists(f -> f.foundations.length > 0)) {
      save(dir, "anchors.csv",
        framingkit.BaseAnchor.report(framing.anchors, framing.floors, framing.bearings));
      command.push("anchors.csv");
    }
    if (framing.dowels.length > 0) {
      save(dir, "dowels.csv", framingkit.ConcreteJoint.report(framing.dowels));
      command.push("dowels.csv");
    }
    if (framing.cassettes.length > 0) {
      save(dir, "cassettes.csv", framingkit.RoofCassette.report(framing.cassettes));
      command.push("cassettes.csv");
      if (framing.cassettes.exists(u -> u.cuts.length > 0)) {
        save(dir, "roof-openings.csv",
          framingkit.CassetteOpening.report(framing.cassettes));
        command.push("roof-openings.csv");
      }
    }
    final zip = switch new Command("uv").args(command).directory(dir.path).output(60) {
      case Ok(output): output;
      case Err(error): throw new Exception('Could not run uv to assemble the fabrication ZIP: $error');
    };
    if (!zip.succeeded()) throw new Exception("Could not assemble fabrication ZIP: " + zip.stderrText().trim());
    final content = switch Files.read(dir.path.join(archive)) {
      case Ok(bytes): bytes;
      case Err(error): throw new Exception('Could not read $archive: ${error.describe()}');
    };
    switch Files.writeAtomic(destination, content) {
      case Ok(_):
      case Err(error): throw new Exception('Could not write $destination: ${error.describe()}');
    }
  }

  static function save(dir:TempDir, name:String, text:String):Void
    switch Files.writeText(dir.path.join(name), text) {
      case Ok(_):
      case Err(error): throw new Exception('Could not write $name: ${error.describe()}');
    }
}
