package materia.bim.ifc;

import materia.bim.geometry.LiveModel;
import materia.drawing.SheetPdf;
import materia.framing.FabricationSheets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import std.fs.Files;
import std.fs.TempDir;
import std.process.Command;

/** Publish the complete issue from one accepted building snapshot. */
class FabricationIssue {
  public static function write(live:LiveModel, destination:String):Void {
    final building = live.building;
    final framing = ResolvedFraming(building);
    final sheets = FabricationSheets.pages(building, framing);
    if (sheets.length == 0) throw Exception("The building has no steel framing to issue");
    final dir = switch TempDir.create("materia-fabrication-") {
      case Ok(created): created;
      case Err(error): throw Exception('Could not create a temporary directory: ${error.describe()}');
    };
    defer dir.dispose();

    if (SheetPdf.write(sheets, dir.path.join("elevations.pdf").toString()) is Err(error)) {
      throw Exception('Could not write elevations.pdf: $error');
    }
    save(dir, "cut-list.csv", SteelFraming.cutList(building, framing));
    save(dir, "machining.csv", SteelFraming.machiningSchedule(building, framing));
    save(dir, "material-takeoff.csv", WallSheathing.takeoff(building, framing));
    save(dir, "building.ifc", BuildingIfc.encode(live, framing));

    save(dir, "connection-audit.csv", materia.framing.ConnectionAudit(framing).csv());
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
        materia.framing.BaseAnchor.report(framing.anchors, framing.floors, framing.bearings));
      command.push("anchors.csv");
    }
    if (framing.dowels.length > 0) {
      save(dir, "dowels.csv", materia.framing.ConcreteJoint.report(framing.dowels));
      command.push("dowels.csv");
    }
    if (framing.cassettes.length > 0) {
      save(dir, "cassettes.csv", materia.framing.RoofCassette.report(framing.cassettes));
      command.push("cassettes.csv");
      if (framing.cassettes.exists(u -> u.cuts.length > 0)) {
        save(dir, "roof-openings.csv",
          materia.framing.CassetteOpening.report(framing.cassettes));
        command.push("roof-openings.csv");
      }
    }
    final zip = switch Command("uv").args(command).directory(dir.path).output(60) {
      case Ok(output): output;
      case Err(error): throw Exception('Could not run uv to assemble the fabrication ZIP: $error');
    };
    if (!zip.succeeded()) throw Exception("Could not assemble fabrication ZIP: " + zip.stderrText().trim());
    final content = switch Files.read(dir.path.join(archive)) {
      case Ok(bytes): bytes;
      case Err(error): throw Exception('Could not read $archive: ${error.describe()}');
    };
    if (Files.writeAtomic(destination, content) is Err(error)) {
      throw Exception('Could not write $destination: ${error.describe()}');
    }
  }

  static function save(dir:TempDir, name:String, text:String):Void
    switch Files.writeText(dir.path.join(name), text) {
      case Ok(_):
      case Err(error): throw Exception('Could not write $name: ${error.describe()}');
    }
}
