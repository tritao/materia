package materia.bim.ui.tests;

import materia.bim.IfcExporter;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.ui.IfcSession;
import materia.material.MaterialLibrary;

/** Reading an exported model into an `IfcSession`, and the scene it makes. */
class IfcSessionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("IfcSessionTests failed: " + message);
  }

  static function building():Building {
    final shell = Assembly("ext", "Exterior Wall", 200, [Layer("block", "Concrete Block", 200)]);
    final floor = Assembly("slab-asm", "Concrete Floor", 200, [Layer("conc", "Concrete", 200)]);
    final lobby = Space("lobby", "Lobby", "entry", {x: 0, y: 0, width: 6000, depth: 5000});
    final office = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 5000});
    final window = Opening("win-1", "North Window", "window", 900, 1200, 1400, 900, 80);
    final door = Opening("door-1", "Main Door", "door", 900, 900, 2100, 0, 55);
    final north = Wall("g-north", "North Wall", "lobby", "north", "", shell, 0, 4800, false, 6000, [window], 0, 0);
    final south = Wall("g-south", "South Wall", "lobby", "south", "", shell, 0, 0, false, 6000, [door], 0, 0);
    final upperNorth = Wall("u-north", "Upper Wall", "office", "north", "", shell, 0, 4800, false, 6000, [], 0, 0);
    final ground = Storey("ground", "Ground Storey", 0, 3200, 3000, [lobby], [],
      [Slab("g-slab", lobby, 200, null, floor)], [north, south]);
    final upper = Storey("upper", "Upper Storey", 3200, 3000, 3000, [office], [],
      [Slab("u-slab", office, 200, null, floor)], [upperNorth]);
    return Building.create("ifc-session", "Studio Building", [ground, upper]).unwrap();
  }

  static function parsing(source:String):Void {
    final ifc = IfcSession.fromSource(source, "/tmp/studio.ifc").unwrap();
    check(ifc.path == "/tmp/studio.ifc" && ifc.fileSizeBytes == source.byteLength(), "path and size are kept");
    check(ifc.summary().startsWith("IFC4 · 2 storeys · "), "summary: " + ifc.summary());
    check(ifc.errorCount == 0, 'an exported model has no errors, got ${ifc.errorCount}');
    check(IfcSession.fromSource("{}").isErr(), "text that is not STEP is an error");

    final wall = ifc.document.walls()[0];
    check(ifc.selectEntity(wall.entityId) && ifc.selectedStorey == wall.storeyName, "selecting a wall sets its storey");
    check(!ifc.selectEntity(-1) && ifc.selectedEntityId == wall.entityId, "an unknown id keeps the selection");
    final slab = ifc.document.slabs()[0];
    ifc.followSelection(IfcSession.keyOf(slab.entityId));
    check(ifc.selectedEntityId == slab.entityId, "the scene's selection is followed");
    _ = ifc.selectEntity(wall.entityId);
    ifc.followSelection(IfcSession.keyOf(slab.entityId));
    check(ifc.selectedEntityId == wall.entityId, "an unchanged scene selection keeps the inspector's");
  }

  static function geometry(source:String):Void {
    final ifc = IfcSession.fromSource(source).unwrap();
    final scene = ifc.prepareScene();
    final byId = [for (record in scene.records) record.id => record];
    check(byId.size() == scene.records.length
      && scene.records.length == ifc.spatialNodes().length + ifc.document.elements.length,
      "every entity has one scene object");
    final solid = ifc.document.walls().concat(ifc.document.slabs()).concat(ifc.document.doors())
      .concat(ifc.document.windows());
    check(solid.length == 7, 'the building has 7 solid elements, got ${solid.length}');
    for (element in solid) {
      final record = byId.get(IfcSession.keyOf(element.entityId));
      final mesh = record?.meshSnapshot == null ? null : scene.meshes.get(record?.meshSnapshot ?? "");
      check(record != null && record.visible && record.type == "cad-preview", element.name + " is a visible mesh");
      check(mesh != null && mesh.triangleCount() >= 12, element.name + " has triangles");
      if (record != null) check(Math.max(record.width, record.height) > 0.5, element.name + " is in metres");
    }

    final wall = byId.get(IfcSession.keyOf(ifc.document.walls()[0].entityId));
    if (wall == null) return;
    check(Math.abs(wall.width - 6) < 1e-6 && Math.abs(wall.height - 0.2) < 1e-6 && Math.abs(wall.depth - 3) < 1e-6,
      'the wall is 6 x 0.2 x 3 m, got ${wall.width} x ${wall.height} x ${wall.depth}');
    check(Math.abs(wall.x - 3) < 1e-6 && Math.abs(wall.z - 1.5) < 1e-6, "the wall is placed by its centre");
    final window = byId.get(IfcSession.keyOf(ifc.document.windows()[0].entityId));
    check(window != null && (MaterialLibrary.get(window.appearance?.finish ?? "neutral")?.visual?.alpha ?? 1.0) < 1,
      "windows are translucent");
    final slabs = [for (slab in ifc.document.slabs()) byId.get(IfcSession.keyOf(slab.entityId))?.meshSnapshot];
    check(slabs[0] == slabs[1], "equal shapes share a mesh");

    // Spaces and openings are not solids, and storeys have no shape.
    for (id in [
      ifc.document.storeys[0].entityId,
      ifc.document.spaces()[0].entityId,
      ifc.document.openings()[0].entityId
    ]) {
      final record = byId.get(IfcSession.keyOf(id));
      check(record != null && !record.visible && record.meshSnapshot == null, '#$id is only for selection');
    }
  }

  public static function run():Void {
    final source = IfcExporter.exportBuilding(building()).unwrap();
    parsing(source);
    geometry(source);
  }
}

@:test function ifcSession():Void IfcSessionTests.run();
