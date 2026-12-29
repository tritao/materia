package tests;

import app.project.ProjectDocumentSession;
import materia.bim.ui.ArchitectureSession;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.TypedProperty;

class BimEditorProjectionTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  /** A rectangular room, a polygon room above it, and runs that are on the grid, on a wall, and in each room. */
  static final SERVICES = 'Building "House" #1 {
  exterior = "e0" partition = "e0"
  assembly "Wall" #e0 { layer "Core" #e01 { thickness = 100mm } }
  assembly "Lining" #e2 { layer "Board" #e21 { thickness = 20mm } }
  wall "East" #b9 { owner = "a0" face = "east" assembly = "e0" }
  level "Ground" #10 { elevation = 0mm height = 3m slab = 200mm
    space "Kitchen" #a0 { use = "room" x = 0m y = 0m width = 4m depth = 3m ceilingAssembly = "e2" ceilingHeight = 2500mm }
  }
  level "Upper" #11 { elevation = 3200mm height = 3m slab = 200mm
    polygonRoom "Studio" #a1 { thickness = 200mm ceilingAssembly = "e2" ceilingHeight = 2400mm
      corner "South" #b1 { x = 10m y = 0m }
      corner "East" #b2 { x = 14m y = 0m }
      corner "Slant" #b3 { x = 14m y = 3m }
      corner "North" #b4 { x = 12m y = 5m }
      corner "West" #b5 { x = 10m y = 5m }
    }
  }
  servicePoint "Board" #p0 { level = "10" device = "board" x = 1m y = 1m z = 1500mm }
  servicePoint "Lamp" #p1 { level = "10" device = "light" circuit = "01" x = 1m y = 1m z = 2300mm }
  serviceRun "Lighting" #r0 { system = "electrical" diameter = 20mm path = [#p0, #p1] }
  servicePoint "Riser" #p2 { wall = #b9 along = 1m offset = 50mm height = 500mm }
  servicePoint "Under ceiling" #p3 { wall = #b9 along = 1m offset = 50mm drop = 100mm }
  servicePoint "Over the sink" #p4 { from = #p3 dx = -1m dy = 1m }
  serviceRun "Kitchen hot" #r1 { system = "hot" diameter = 25mm path = [#p2, #p3, #p4] }
  servicePoint "Studio duct" #p5 { space = #a1 x = 1m y = 1m drop = 200mm }
  servicePoint "Studio outlet" #p6 { space = #a1 x = 1m y = 4m drop = 200mm }
  serviceRun "Studio air" #r2 { system = "extract" diameter = 100mm path = [#p5, #p6] }
  servicePoint "Spare" #p7 { level = "10" x = 2m y = 2m z = 300mm }
}';

  static function serviceRoutes():Void {
    scoped var temp = std.fs.TempDir.create().unwrap();
    final path = temp.path.join("services.hxon").toString();
    std.fs.Files.writeText(path, SERVICES).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("Missing building");
    final scene = session.scene;
    function at(id:String):materia.project.scene.SceneObjectData
      return scene.records().find(r -> r.id == id) ?? throw Exception("Missing 3D object " + id);
    function count():Int
      return scene.records().count(r -> r.id.contains(":derived:segment/") || r.id.startsWith("hxon:p"));
    function placed(id:String, x:Float, y:Float, z:Float, message:String):Void {
      final item = at(id);
      check(Math.abs(item.x - x) + Math.abs(item.y - y) + Math.abs(item.z - z) < 1e-6,
        '$message: ${item.x}, ${item.y}, ${item.z}');
    }
    check(count() == 12, "four segments and eight points: " + count());

    // Each segment is a tube between its points, in the colour of the sheets.
    placed("hxon:r0:derived:segment/1", 1, 1, 1.9, "a run on the grid");
    placed("hxon:r1:derived:segment/1", 3.9, 1, 1.45, "a run on a wall");
    placed("hxon:r1:derived:segment/2", 3.4, 1.5, 2.4, "a run from another point");
    placed("hxon:r2:derived:segment/1", 11, 2.5, 5.4, "a run in a polygon room");
    final riser = at("hxon:r1:derived:segment/1");
    final slanted = at("hxon:r1:derived:segment/2");
    check(Math.abs(riser.width - 0.025) + Math.abs(riser.height - 0.025) + Math.abs(riser.depth - 1.9) < 1e-6,
      "the riser has the run's diameter and length");
    check(slanted.width > 1 && slanted.width < 1.025 && Math.abs(slanted.depth - 0.025) < 1e-6, "a run can be oblique");
    for (route in materia.arch.ServiceLayout.resolve(editing.plan).unwrap()) {
      final item = at("hxon:" + route.id + ":derived:segment/" + route.index);
      function byte(v:Float):Int return Math.round(v * 255);
      final ink = "#" + std.text.Format.hex(byte(item.red) << 16 | byte(item.green) << 8 | byte(item.blue), 6)
        .toLowerCase();
      check(ink == route.ink(), route.system + " is " + ink + " here and " + route.ink() + " on the sheets");
    }
    check(at("hxon:p0").type == "rectangle" && at("hxon:p3").type == "cad-preview" && at("hxon:p7").type == "rectangle",
      "devices and unused points are cubes, bends are not");
    check(at("hxon:p3").red == riser.red && at("hxon:p7").red != riser.red, "a point has the colour of its run");
    check(scene.records().all(r -> !r.id.contains("segment/") || (!r.collisionEnabled && !r.dynamicBody)),
      "routes take no part in a simulation");

    // They follow the wall and the ceilings, also while an edit is only previewed.
    check(editing.previewGeometry(editing.plan.setLength("a0", "width", 3600).unwrap()), "preview a moved wall");
    placed("hxon:p3", 3.5, 1, 2.4, "the preview moves the point");
    placed("hxon:p0", 1, 1, 1.5, "a point on the grid stays");
    check(editing.refreshView(), "drop the preview");
    placed("hxon:p3", 3.9, 1, 2.4, "the accepted plan is back");
    check(editing.create(editing.plan.setLength("a0", "width", 3600)), "move the wall");
    placed("hxon:r1:derived:segment/2", 3, 1.5, 2.4, "the run follows the wall");
    check(editing.create(editing.plan.setLength("a0", "ceilingHeight", 2300)), "lower the ceiling");
    placed("hxon:r1:derived:segment/2", 3, 1.5, 2.2, "the run follows the ceiling");
    check(Math.abs(at("hxon:r1:derived:segment/1").depth - 1.7) < 1e-6, "the riser is shorter");
    check(editing.create(editing.plan.setLength("a1", "ceilingHeight", 2200)), "lower the polygon room's ceiling");
    placed("hxon:r2:derived:segment/1", 11, 2.5, 5.2, "the run follows the polygon room's ceiling");
    final shifted = editing.accepted.replace('corner "South" #b1 { x = 10m', 'corner "South" #b1 { x = 9500mm')
      .replace('corner "West" #b5 { x = 10m', 'corner "West" #b5 { x = 9500mm');
    editing.input(shifted);
    editing.submit();
    check(editing.accepted == shifted, "move the polygon room's west wall: " + editing.message);
    placed("hxon:r2:derived:segment/1", 10.5, 2.5, 5.2, "the run follows the polygon room's corners");
    check(session.document.undo(), "undo the move");
    placed("hxon:r2:derived:segment/1", 11, 2.5, 5.2, "undo moves the run back");

    // The tree lists every run with its points, and a point can be inspected.
    final ids = [for (r in scene.records()) r.id];
    final tree = materia.bim.ui.ArchitectureHierarchy(() -> editing.plan.building, () -> editing.shownServices())
      .build(ids, id -> at(id).label) ?? throw Exception("Missing tree");
    check(tree.children["arch:service:r1"]?.join(",")
      == "hxon:p2,hxon:r1:derived:segment/1,hxon:p3,hxon:r1:derived:segment/2,hxon:p4",
      "a run lists its points in order");
    check(tree.parents["hxon:p7"] == "arch:services", "a point without a run is under Services");
    for (id in ["hxon:p0", "hxon:p5", "hxon:r1:derived:segment/2"]) {
      _ = scene.select(id);
      editing.followSelection(id);
      check(materia.bim.ui.ArchitectureInspector.properties(editing, id).length > 0, "inspect " + id);
    }

    // Hiding them leaves the building, the plan and the file alone.
    final before = scene.records().length;
    final source = editing.accepted;
    editing.toggleServices();
    check(count() == 0 && scene.records().length == before - 12, "hide the routes");
    check(editing.create(editing.plan.setLength("a0", "width", 3800)) && count() == 0,
      "they stay hidden after an edit");
    editing.toggleServices();
    check(count() == 12, "show the routes again");
    placed("hxon:p3", 3.7, 1, 2.2, "where they are now");
    check(session.document.undo() && editing.accepted == source, "showing them is not an edit");

    session.newBuilding("Empty");
    check(session.extensions.get(ArchitectureSession.DOC_KEY)?.hasServices() == false
      && session.extensions.get(ArchitectureSession.DOC_KEY)?.shownServices() == null,
      "a building without services shows none");
  }

  @:allow(tests.AppTests) static function main():Int {
    serviceRoutes();
    return 0;
  }
}
