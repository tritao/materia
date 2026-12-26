import bimkit.BimError;
import bimkit.BimSchema;
import bimkit.IfcExporter;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.examples.BimBuildingFixture;
import bimkit.examples.HostedWall;
import bimkit.examples.RepeatedHostedWindows;
import bimkit.geometry.LiveModel;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.InstanceElement;

class BimKitSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void {
    if (Math.abs(actual - expected) > 1.0) throw message + ": expected " + expected + ", got " + actual;
  }

  static function propertyValue(element:cadkit.parametric.Element, name:String):String {
    final property = element.property(name);
    if (property == null) throw "missing property " + name;
    return property.value.asString();
  }

  static function hostedWallExample():Void {
    final live = HostedWall.build();
    defer live.close();
    final wall = live.element("wall-1");
    final window = live.element("win-1");
    final expectedWallVol = (6000.0 * 3000.0 - 1200.0 * 1500.0) * 200.0;
    near(wall.shape().volume(), expectedWallVol, "hosted wall boolean cut volume");
    check(window.shape().volume() > 0, "hosted window blueprint compiled solid");
    final ifc = live.exportIfc("2026-01-02T03:04:05");
    check(ifc.contains("=IFCWALL(") && ifc.contains("=IFCWINDOW(") && ifc.contains("=IFCOPENINGELEMENT(")
      && ifc.contains("=IFCRELVOIDSELEMENT(") && ifc.contains("=IFCRELFILLSELEMENT("),
      "IFC4 export emits wall, window, opening, voids, and fills");
    check(ifc.contains("'2026-01-02T03:04:05'"), "IFC4 export honors explicit timestamp");
  }

  static function repeatedWindowsExample():Void {
    scoped var repeated = new RepeatedHostedWindows();
    check(repeated.windows.length == 4, "four hosted windows created");
    final firstDef = repeated.windows[0].definitionId.value;
    for (win in repeated.windows) check(win.definitionId.value == firstDef, "shared blueprint definition reused");
    check(repeated.live.openingsForWall(repeated.firstWall.id).length == 2
      && repeated.live.openingsForWall(repeated.secondWall.id).length == 2,
      "each wall hosts two openings");
    final expectedWallVol = (6000.0 * 3000.0 - 2.0 * 1000.0 * 1200.0) * 200.0;
    near(repeated.firstWall.shape().volume(), expectedWallVol, "first wall net volume");
    near(repeated.secondWall.shape().volume(), expectedWallVol, "second wall net volume");
    final restored = DocumentCodec.decode(DocumentCodec.encode(repeated.live.cad));
    defer restored.close();
    near(restored.element(repeated.firstWall.id).shape().volume(), expectedWallVol,
      "DocumentCodec roundtrip preserves cut wall solid");
  }

  static function twoStoreyFixtureAndIfc():Void {
    scoped var fixture = new BimBuildingFixture();
    check(propertyValue(fixture.project, "bim.class") == BimSchema.Project
      && propertyValue(fixture.site, "bim.class") == BimSchema.Site
      && propertyValue(fixture.building, "bim.class") == BimSchema.Building
      && propertyValue(fixture.groundStorey, "bim.class") == BimSchema.Storey
      && propertyValue(fixture.upperStorey, "bim.class") == BimSchema.Storey,
      "spatial hierarchy carries BIM schema classes");
    check(fixture.windows.length == 2 && fixture.doors.length == 2, "two windows and two doors materialized");
    check(fixture.windows[0].definitionId.value == fixture.windows[1].definitionId.value,
      "identical windows share one blueprint definition");
    final ifc = IfcExporter.encode(fixture.live.cad);
    check(ifc.split("=IFCPROJECT(").length - 1 == 1, "one IfcProject");
    check(ifc.split("=IFCSITE(").length - 1 == 1, "one IfcSite");
    check(ifc.split("=IFCBUILDING(").length - 1 == 1, "one IfcBuilding");
    check(ifc.split("=IFCBUILDINGSTOREY(").length - 1 == 2, "two IfcBuildingStoreys");
    check(ifc.split("=IFCSPACE(").length - 1 == 2, "two IfcSpaces");
    check(ifc.split("=IFCWALL(").length - 1 == 5, "five IfcWalls");
    check(ifc.split("=IFCSLAB(").length - 1 == 2, "two IfcSlabs");
    check(ifc.split("=IFCWINDOW(").length - 1 == 2, "two IfcWindows");
    check(ifc.split("=IFCDOOR(").length - 1 == 2, "two IfcDoors");
    check(ifc.split("=IFCWINDOWTYPE(").length - 1 == 1, "one IfcWindowType");
    check(ifc.split("=IFCDOORTYPE(").length - 1 == 2, "two IfcDoorTypes for 100mm and 200mm walls");
    check(ifc.split("=IFCOPENINGELEMENT(").length - 1 == 4, "four IfcOpeningElements");
    check(IfcExporter.encode(fixture.live.cad) == ifc, "IFC4 export is deterministic");

    // Verify invalid IFC timestamp rejected cleanly.
    var rejected = false;
    try IfcExporter.encode(fixture.live.cad, "not-a-timestamp") catch (_:BimError) rejected = true;
    check(rejected, "invalid IFC timestamp throws BimError");
  }

  static function liveEditAndUndo():Void {
    function sample(winAlong:Int, winWidth:Int):Building {
      final asm = new Assembly("a", "Wall", 200, [new Layer("m", "Masonry", 200)]);
      final space = new Space("s1", "Room", "work", 0, 0, 5000, 4000);
      final win = new Opening("w1", "Window", "window", winAlong, winWidth, 1200, 900, 60);
      final wall = new Wall("wall1", "South", "s1", "south", "", asm, 0, 0, false, 5000, [win], 0, 0);
      final storey = new Storey("g", "Ground", 0, 3000, 3000, [space], [], [], [wall]);
      return Building.create("edit-smoke", "Edit Smoke", [storey]).unwrap();
    }
    final initial = sample(600, 1000);
    final live = new LiveModel(initial);
    defer live.close();
    final beforeIfc = live.exportIfc();
    final wall = live.element("wall1");
    near(wall.shape().volume(), (5000.0 * 3000.0 - 1000.0 * 1200.0) * 200.0, "initial cut wall volume");

    // Move opening in place.
    live.apply(sample(1400, 1000));
    check(live.relationship(live.element("w1").id).along == 1400.0, "opening moved in place");
    // Resize opening via BlueprintCompiler rebuild.
    live.apply(sample(1400, 1400));
    near(wall.shape().volume(), (5000.0 * 3000.0 - 1400.0 * 1200.0) * 200.0, "resized cut wall volume");
    check(live.undo() && live.undo(), "two undos succeed");
    check(live.building == initial && live.exportIfc() == beforeIfc, "undo restores exact building and IFC");
    check(live.redo() && live.redo(), "two redos succeed");
    near(wall.shape().volume(), (5000.0 * 3000.0 - 1400.0 * 1200.0) * 200.0, "redo restores resized cut wall");
  }

  public static function main():Void {
    hostedWallExample();
    repeatedWindowsExample();
    twoStoreyFixtureAndIfc();
    liveEditAndUndo();
    println("BimKitSmoke passed");
  }
}
