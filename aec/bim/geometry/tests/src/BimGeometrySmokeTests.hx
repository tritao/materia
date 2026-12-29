import materia.bim.BimError;
import materia.bim.BimSchema;
import materia.bim.IfcExporter;
import materia.bim.IfcExporter.IfcExportOptions;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.examples.BimBuildingFixture;
import materia.bim.examples.HostedWall;
import materia.bim.examples.RepeatedHostedWindows;
import materia.bim.geometry.LiveModel;
import materia.cad.parametric.DocumentCodec;
import std.test.Expect;

function near(actual:Float, expected:Float, message:String):Void
  Expect.that(Math.abs(actual - expected) <= 1.0, message + ": expected " + expected + ", got " + actual);

function propertyValue(element:materia.cad.parametric.Element, name:String):String {
  final property = element.property(name);
  if (property == null) throw Exception("missing property " + name);
  return property.value.asString();
}

@:test function hostedWallExample():Void {
  final live = HostedWall.build();
  defer live.close();
  final wall = live.element("wall-1");
  final window = live.element("win-1");
  final expectedWallVol = (6000.0 * 3000.0 - 1200.0 * 1500.0) * 200.0;
  near(wall.shape().volume(), expectedWallVol, "hosted wall boolean cut volume");
  Expect.that(window.shape().volume() > 0, "hosted window blueprint compiled solid");
  final ifc = live.exportIfc("2026-01-02T03:04:05");
  Expect.that(ifc.contains("=IFCWALL(") && ifc.contains("=IFCWINDOW(") && ifc.contains("=IFCOPENINGELEMENT(")
    && ifc.contains("=IFCRELVOIDSELEMENT(") && ifc.contains("=IFCRELFILLSELEMENT("),
    "IFC4 export emits wall, window, opening, voids, and fills");
  Expect.that(ifc.contains("'2026-01-02T03:04:05'"), "IFC4 export honors explicit timestamp");
}

@:test function repeatedWindowsExample():Void {
  scoped var repeated = RepeatedHostedWindows();
  Expect.equal(repeated.windows.length, 4);
  final firstDef = repeated.windows[0].definitionId.value;
  for (win in repeated.windows) Expect.equal(win.definitionId.value, firstDef);
  Expect.equal(repeated.live.openingsForWall(repeated.firstWall.id).length, 2);
  Expect.equal(repeated.live.openingsForWall(repeated.secondWall.id).length, 2);
  final expectedWallVol = (6000.0 * 3000.0 - 2.0 * 1000.0 * 1200.0) * 200.0;
  near(repeated.firstWall.shape().volume(), expectedWallVol, "first wall net volume");
  near(repeated.secondWall.shape().volume(), expectedWallVol, "second wall net volume");
  final restored = DocumentCodec.decode(DocumentCodec.encode(repeated.live.cad));
  defer restored.close();
  near(restored.element(repeated.firstWall.id).shape().volume(), expectedWallVol,
    "DocumentCodec roundtrip preserves cut wall solid");
}

@:test function twoStoreyFixtureAndIfc():Void {
  scoped var fixture = BimBuildingFixture();
  Expect.equal(propertyValue(fixture.project, "bim.class"), BimSchema.Project);
  Expect.equal(propertyValue(fixture.site, "bim.class"), BimSchema.Site);
  Expect.equal(propertyValue(fixture.building, "bim.class"), BimSchema.Building);
  Expect.equal(propertyValue(fixture.groundStorey, "bim.class"), BimSchema.Storey);
  Expect.equal(propertyValue(fixture.upperStorey, "bim.class"), BimSchema.Storey);
  Expect.equal(fixture.windows.length, 2);
  Expect.equal(fixture.doors.length, 2);
  Expect.equal(fixture.windows[0].definitionId.value, fixture.windows[1].definitionId.value);
  final ifc = fixture.live.exportIfc();
  Expect.equal(ifc.split("=IFCPROJECT(").length - 1, 1);
  Expect.equal(ifc.split("=IFCSITE(").length - 1, 1);
  Expect.equal(ifc.split("=IFCBUILDING(").length - 1, 1);
  Expect.equal(ifc.split("=IFCBUILDINGSTOREY(").length - 1, 2);
  Expect.equal(ifc.split("=IFCSPACE(").length - 1, 2);
  Expect.equal(ifc.split("=IFCWALL(").length - 1, 5);
  Expect.equal(ifc.split("=IFCSLAB(").length - 1, 2);
  Expect.equal(ifc.split("=IFCWINDOW(").length - 1, 2);
  Expect.equal(ifc.split("=IFCDOOR(").length - 1, 2);
  Expect.equal(ifc.split("=IFCWINDOWTYPE(").length - 1, 1);
  Expect.equal(ifc.split("=IFCDOORTYPE(").length - 1, 2);
  Expect.equal(ifc.split("=IFCOPENINGELEMENT(").length - 1, 4);
  Expect.equal(IfcExporter.encodeBuilding(fixture.live.building), ifc);

  var rejected = false;
  try IfcExporter.encodeBuilding(fixture.live.building, IfcExportOptions(timestamp: "not-a-timestamp"))
  catch (_:BimError) rejected = true;
  Expect.equal(rejected, true);
}

@:test function liveEditAndUndo():Void {
  function sample(winAlong:Int, winWidth:Int):Building {
    final asm = Assembly("a", "Wall", 200, [Layer("m", "Masonry", 200)]);
    final space = Space("s1", "Room", "work", {x: 0, y: 0, width: 5000, depth: 4000});
    final win = Opening("w1", "Window", "window", winAlong, winWidth, 1200, 900, 60);
    final wall = Wall("wall1", "South", "s1", "south", "", asm, 0, 0, false, 5000, [win], 0, 0);
    final storey = Storey("g", "Ground", 0, 3000, 3000, [space], [], [], [wall]);
    return Building.create("edit-smoke", "Edit Smoke", [storey]).unwrap();
  }
  final initial = sample(600, 1000);
  final live = LiveModel(initial);
  defer live.close();
  final beforeIfc = live.exportIfc();
  final wall = live.element("wall1");
  near(wall.shape().volume(), (5000.0 * 3000.0 - 1000.0 * 1200.0) * 200.0, "initial cut wall volume");

  live.apply(sample(1400, 1000));
  Expect.equal(live.relationship(live.element("w1").id).along, 1400.0);
  live.apply(sample(1400, 1400));
  near(wall.shape().volume(), (5000.0 * 3000.0 - 1400.0 * 1200.0) * 200.0, "resized cut wall volume");
  Expect.that(live.undo() && live.undo());
  Expect.that(live.building == initial && live.exportIfc() == beforeIfc);
  Expect.that(live.redo() && live.redo());
  near(wall.shape().volume(), (5000.0 * 3000.0 - 1400.0 * 1200.0) * 200.0, "redo restores resized cut wall");
}
