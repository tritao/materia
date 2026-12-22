import bimkit.BimCodec;
import bimkit.BimHxdDocument;
import bimkit.BimHxdSchema;
import bimkit.BimHxdUnits;
import bimkit.BimSchema;
import cadkit.parametric.Element;
import cadkit.parametric.InstanceElement;
import std.document.StructureEdit;

class BimHxdTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("BimHxdTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.01):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('BimHxdTests failed ($message): expected $expected, got $actual');
  }

  static function elementClass(element:Element):String {
    final prop = element.property("bim.class");
    return prop == null ? "" : cast prop.value;
  }

  static function findByName(elements:Array<Element>, name:String):Element {
    for (element in elements) if (element.name == name) return element;
    throw new Exception('Missing element named "$name"');
  }

  static function studioSource():String return Embed.text("../../examples/studio.hxd");

  static function studioParityAndIfc():Void {
    final hxd = BimHxdDocument.parse(studioSource()).unwrap();
    final fixture = new BimBuildingFixture();
    try {
      final hxdModel = hxd.model;
      final fixModel = fixture.model;

      // Verify project -> site -> building -> storey hierarchy parity
      final hxdProject = hxd.elementByBlockId("0001");
      final hxdSite = hxd.elementByBlockId("0002");
      final hxdBuilding = hxd.elementByBlockId("0003");
      final hxdGround = hxd.elementByBlockId("0301");
      final hxdUpper = hxd.elementByBlockId("0302");
      check(hxdProject != null && hxdSite != null && hxdBuilding != null && hxdGround != null && hxdUpper != null,
        "all spatial container blocks compile and map by block ID");
      if (hxdProject == null || hxdSite == null || hxdBuilding == null || hxdGround == null || hxdUpper == null) {
        fixture.close();
        hxd.close();
        return;
      }

      check(hxdProject.name == fixture.project.name
        && hxdSite.name == fixture.site.name
        && hxdBuilding.name == fixture.building.name
        && hxdGround.name == fixture.groundStorey.name
        && hxdUpper.name == fixture.upperStorey.name,
        "spatial container names match BimBuildingFixture");

      check(hxdModel.aggregateChildren(hxdProject.id).length == 1
        && hxdModel.aggregateChildren(hxdProject.id)[0].id.value == hxdSite.id.value
        && hxdModel.aggregateChildren(hxdSite.id).length == 1
        && hxdModel.aggregateChildren(hxdSite.id)[0].id.value == hxdBuilding.id.value
        && hxdModel.aggregateChildren(hxdBuilding.id).length == 2,
        "spatial aggregation graph matches BimBuildingFixture");

      check(hxdModel.containedElements(hxdGround.id).length
        == fixModel.containedElements(fixture.groundStorey.id).length
        && hxdModel.containedElements(hxdGround.id).length == 9
        && hxdModel.containedElements(hxdUpper.id).length == fixModel.containedElements(fixture.upperStorey.id).length
        && hxdModel.containedElements(hxdUpper.id).length == 5,
        "storey containment counts match BimBuildingFixture (9 ground, 5 upper)");

      // Verify level elevations (including formula Roof Level = Upper Level + 3m)
      final hxdLevels = hxd.facility.site[0].building[0].level;
      near(hxdLevels[0].elevation.amount, 0.0, "ground level elevation");
      near(hxdLevels[1].elevation.amount, 3200.0, "upper level elevation");
      near(hxdLevels[2].elevation.amount, 6200.0, "roof level formula elevation");

      // Verify exact wall volume & placement parity across all 5 walls
      final hxdElements = hxdModel.cad.allElements();
      for (fixWall in fixture.groundWalls.concat(fixture.upperWalls)) {
        final hxdWall = findByName(hxdElements, fixWall.name);
        near(hxdWall.shape().volume(), fixWall.shape().volume(), 'wall volume ${fixWall.name}');
        final hxdRole = hxdModel.wallRole(hxdWall.id);
        final fixRole = fixModel.wallRole(fixWall.id);
        near(hxdRole.length, fixRole.length, 'wall length ${fixWall.name}');
        near(hxdRole.thickness, fixRole.thickness, 'wall thickness ${fixWall.name}');
        near(hxdRole.height, fixRole.height, 'wall height ${fixWall.name}');
        final hxdOrigin = hxdModel.cad.worldPlacement(hxdWall).location.plane.origin;
        final fixOrigin = fixModel.cad.worldPlacement(fixWall).location.plane.origin;
        near(hxdOrigin.x, fixOrigin.x, 'wall origin x ${fixWall.name}');
        near(hxdOrigin.y, fixOrigin.y, 'wall origin y ${fixWall.name}');
        near(hxdOrigin.z, fixOrigin.z, 'wall origin z ${fixWall.name}');
        check(hxdModel.openingsForWall(hxdWall.id).length == fixModel.openingsForWall(fixWall.id).length,
          'hosted opening count on ${fixWall.name}');
      }

      // Verify exact slab volume & placement parity
      for (fixSlab in fixture.slabs) {
        final hxdSlab = findByName(hxdElements, fixSlab.name);
        near(hxdSlab.shape().volume(), fixSlab.shape().volume(), 'slab volume ${fixSlab.name}');
        final hxdOrigin = hxdModel.cad.worldPlacement(hxdSlab).location.plane.origin;
        final fixOrigin = fixModel.cad.worldPlacement(fixSlab).location.plane.origin;
        near(hxdOrigin.x, fixOrigin.x, 'slab origin x ${fixSlab.name}');
        near(hxdOrigin.y, fixOrigin.y, 'slab origin y ${fixSlab.name}');
        near(hxdOrigin.z, fixOrigin.z, 'slab origin z ${fixSlab.name}');
      }

      // Verify exact opening volume & host coordinate parity
      for (fixWindow in fixture.windows) {
        final hxdWindow:InstanceElement = cast findByName(hxdElements, fixWindow.name);
        near(hxdWindow.shape().volume(), fixWindow.shape().volume(), 'window volume ${fixWindow.name}');
        final hxdRel = hxdModel.relationship(hxdWindow.id);
        final fixRel = fixModel.relationship(fixWindow.id);
        near(hxdRel.along, fixRel.along, 'window along ${fixWindow.name}');
        near(hxdRel.sill, fixRel.sill, 'window sill ${fixWindow.name}');
      }
      for (fixDoor in fixture.doors) {
        final hxdDoor:InstanceElement = cast findByName(hxdElements, fixDoor.name);
        near(hxdDoor.shape().volume(), fixDoor.shape().volume(), 'door volume ${fixDoor.name}');
        final hxdRel = hxdModel.relationship(hxdDoor.id);
        final fixRel = fixModel.relationship(fixDoor.id);
        near(hxdRel.along, fixRel.along, 'door along ${fixDoor.name}');
        near(hxdRel.sill, fixRel.sill, 'door sill ${fixDoor.name}');
      }

      // Verify deterministic IFC4 STEP export parity
      final hxdIfc = hxd.exportIfc("2026-01-01T00:00:00");
      final hxdIfcAgain = hxd.exportIfc("2026-01-01T00:00:00");
      final fixIfc = fixModel.exportIfc("2026-01-01T00:00:00");
      check(hxdIfc == hxdIfcAgain, "IFC4 export from HXD document is deterministic");
      for (entity in [
        "=IFCPROJECT(",
        "=IFCSITE(",
        "=IFCBUILDING(",
        "=IFCBUILDINGSTOREY(",
        "=IFCSPACE(",
        "=IFCWALL(",
        "=IFCSLAB(",
        "=IFCWINDOW(",
        "=IFCDOOR(",
        "=IFCWINDOWTYPE(",
        "=IFCDOORTYPE(",
        "=IFCOPENINGELEMENT(",
        "=IFCRELAGGREGATES(",
        "=IFCRELCONTAINEDINSPATIALSTRUCTURE(",
        "=IFCRELDEFINESBYTYPE(",
        "=IFCRELVOIDSELEMENT(",
        "=IFCRELFILLSELEMENT("
      ]) {
        final hxdCount = countOccurrences(hxdIfc, entity);
        final fixCount = countOccurrences(fixIfc, entity);
        check(hxdCount == fixCount && hxdCount > 0,
          'IFC4 entity count parity for $entity: hxd=$hxdCount vs fixture=$fixCount');
      }

      // Verify compiled BimDocument also round-trips cleanly through BimCodec
      final reopened = BimCodec.decode(BimCodec.encode(hxdModel));
      try {
        check(reopened.containedElements(hxdGround.id).length == 9
          && reopened.containedElements(hxdUpper.id).length == 5
          && reopened.allWallRoles().length == 5,
          "compiled HXD BimDocument survives BimCodec JSON round-trip");
      } catch (error:Dynamic) {
        reopened.close();
        throw error;
      }
      reopened.close();
    } catch (error:Dynamic) {
      fixture.close();
      hxd.close();
      throw error;
    }
    fixture.close();
    hxd.close();
  }

  static function losslessFieldEdits():Void {
    final originalSource = studioSource();
    final doc = BimHxdDocument.parse(originalSource).unwrap();
    var resized:Null<BimHxdDocument> = null;
    var withOptional:Null<BimHxdDocument> = null;
    try {
      // 1. Lossless edit via Binding.edit / editField on a dimensional value with inline comment
      //    North Exterior Wall (#0501): `length = 6m // primary building span` -> `length = 7m // primary building span`
      resized = doc.editField("0501", "length", BimHxdUnits.length(7000)).unwrap();

      // Comments, formatting, and untouched formulas must be preserved byte-for-byte
      final expectedSource = originalSource.replace("length = 6m // primary building span",
        "length = 7m // primary building span");
      check(resized.source == expectedSource,
        "Binding.edit preserves comments, formatting, and untouched expressions byte-for-byte");

      // Dependent walls, slabs, and hosted openings recompute from the updated driving length
      final northWall = resized.elementByBlockId("0501");
      final southWall = resized.elementByBlockId("0502");
      final interiorWall = resized.elementByBlockId("0503");
      final groundSlab = resized.elementByBlockId("0701");
      final win02 = resized.elementByBlockId("0602");
      check(northWall != null && southWall != null && interiorWall != null && groundSlab != null && win02 != null,
        "recompiled elements exist after lossless length edit");
      if (northWall != null && southWall != null && interiorWall != null && groundSlab != null && win02 != null) {
        near(resized.model.wallRole(northWall.id).length, 7000.0, "north wall resized to 7m");
        near(resized.model.wallRole(southWall.id).length, 7000.0, "south wall follows north wall formula");
        near(resized.model.wallRole(interiorWall.id).length, 3500.0, "interior wall follows half-length formula");
        near(groundSlab.shape().volume(), 7000.0 * 5000.0 * 200.0, "ground slab width follows north wall formula");
        near(resized.model.relationship(win02.id).along, 4600.0, "window 02 along formula updates to 7m - 2.4m");
      }

      // Editing a formula field directly must be rejected, leaving the original snapshot intact
      final formulaError = doc.editField("0502", "length", BimHxdUnits.length(5000));
      check(formulaError.isErr(), "Binding.edit rejects editing a formula field directly");
      check(doc.source == originalSource, "failed edit preserves original source snapshot");

      // 2. Lossless field insertion/update via Document.setField (unset optional field `load_bearing`)
      withOptional = resized.setField("0501", "load_bearing", "true").unwrap();
      check(withOptional.source.contains("// primary building span")
        && withOptional.source.contains("along = wall.north_exterior_wall.length - 2.4m")
        && withOptional.source.contains("load_bearing = true"),
        "Document.setField inserts optional field while preserving comments and formulas");
      final updatedNorth = withOptional.elementByBlockId("0501");
      check(updatedNorth != null, "updated north wall exists after setField");
      if (updatedNorth != null) {
        final lb = updatedNorth.property("bim.loadBearing");
        check(lb != null && lb.value == true, "setField load_bearing compiles to BIM property");
      }

      // 3. Invalid geometric edit (shrinking window wall too small for hosted windows) fails cleanly
      final invalidShrink = doc.editField("0501", "length", BimHxdUnits.length(1000));
      check(invalidShrink.isErr(), "wall resize violating hosted opening bounds fails compilation cleanly");
    } catch (error:Dynamic) {
      if (withOptional != null) withOptional.close();
      if (resized != null) resized.close();
      doc.close();
      throw error;
    }
    if (withOptional != null) withOptional.close();
    if (resized != null) resized.close();
    doc.close();
  }

  static function structuralRenameAndMove():Void {
    final doc = BimHxdDocument.parse(studioSource()).unwrap();
    var renamed:Null<BimHxdDocument> = null;
    var moved:Null<BimHxdDocument> = null;
    var movedSpace:Null<BimHxdDocument> = null;
    try {
      // 1. StructureTransaction Rename on a 2-segment block path:
      //    Rename wall "North Exterior Wall" (#0501) -> "North Main Wall"
      //    Every formula referencing `wall.north_exterior_wall.*` must be rewritten to `wall.north_main_wall.*`!
      final refCountBefore = countOccurrences(doc.source, "wall.north_exterior_wall.length");
      check(refCountBefore == 7, "studio.hxd has 7 references to wall.north_exterior_wall.length");
      renamed = doc.renameBlock("0501", "North Main Wall").unwrap();
      check(!renamed.source.contains("wall.north_exterior_wall"),
        "Rename rewrites all old 2-segment references to wall.north_exterior_wall");
      check(countOccurrences(renamed.source, "wall.north_main_wall.length") == refCountBefore,
        "all 7 formula references rewrite cleanly to wall.north_main_wall.length");
      check(renamed.source.contains("// primary building span"),
        "Rename preserves inline comments");

      final renamedWall = renamed.elementByBlockId("0501");
      check(renamedWall != null && renamedWall.name == "North Main Wall",
        "renamed wall recompiles with updated name");
      if (renamedWall != null) {
        check(renamed.model.openingsForWall(renamedWall.id).length == 2,
          "renamed wall retains both hosted windows");
      }
      final renamedIfc = renamed.exportIfc("2026-01-01T00:00:00");
      check(renamedIfc.contains("'North Main Wall'"), "renamed wall exports cleanly to IFC4");

      // 2. StructureTransaction Move: rehost `door "Lobby Door"` (#0603) from
      //    `wall "Ground Interior Wall"` (#0503) to `wall "South Exterior Wall"` (#0502)!
      moved = renamed.moveBlock("0603", "0502").unwrap();
      final movedDoor = moved.elementByBlockId("0603");
      final oldHost = moved.elementByBlockId("0503");
      final newHost = moved.elementByBlockId("0502");
      check(movedDoor != null && oldHost != null && newHost != null,
        "moved door and both walls exist after StructureTransaction.Move");
      if (movedDoor != null && oldHost != null && newHost != null) {
        check(moved.model.openingsForWall(oldHost.id).length == 0
          && moved.model.openingsForWall(newHost.id).length == 1
          && moved.model.relationship(movedDoor.id).wallId.value == newHost.id.value,
          "StructureTransaction.Move rehosts Lobby Door to South Exterior Wall with updated wall cuts");

        // Check that South Exterior Wall now has the door opening cut from its volume!
        near(newHost.shape().volume(), 6000.0 * 200.0 * 3200.0 - 900.0 * 200.0 * 2100.0,
          "new host wall volume reflects moved door cut");
        near(oldHost.shape().volume(), 3000.0 * 100.0 * 3200.0,
          "old host wall volume is restored after door moves away");
      }

      // 3. StructureTransaction Move across storeys: move `space "Workshop"` (#0402)
      //    from `Ground Storey` (#0301) to `Upper Storey` (#0302)
      final workshopBlock = moved.blockById("0402");
      final upperStoreyBlock = moved.blockById("0302");
      check(workshopBlock != null && upperStoreyBlock != null, "workshop and upper storey blocks exist");
      if (workshopBlock != null && upperStoreyBlock != null) {
        movedSpace = moved.restructure([StructureEdit.Move(workshopBlock, upperStoreyBlock)]).unwrap();
        final groundAfter = movedSpace.elementByBlockId("0301");
        final upperAfter = movedSpace.elementByBlockId("0302");
        check(groundAfter != null && upperAfter != null, "storeys exist after space move");
        if (groundAfter != null && upperAfter != null) {
          check(movedSpace.model.containedElements(groundAfter.id).length == 8
            && movedSpace.model.containedElements(upperAfter.id).length == 6,
            "moving space between storeys updates BIM containment counts (8 ground, 6 upper)");
        }
        check(movedSpace.exportIfc("2026-01-01T00:00:00").contains("IFCSPACE("),
          "recompiled model after Rename + Move exports cleanly to IFC4");
      }
    } catch (error:Dynamic) {
      if (movedSpace != null) movedSpace.close();
      if (moved != null) moved.close();
      if (renamed != null) renamed.close();
      doc.close();
      throw error;
    }
    if (movedSpace != null) movedSpace.close();
    if (moved != null) moved.close();
    if (renamed != null) renamed.close();
    doc.close();
  }

  static function unitsRoofsAndFixtures():Void {
    final source = '
// Facility exercising cm/in/ft/deg/rad units, fixed-height walls, roofs, and fixtures
facility "Workshop Annex" #a001 {
  global_id = "0abcdefghijklmnopqrstu"
  site "North Yard" #a002 {
    building "Annex" #a003 {
      level "Base" #a101 { elevation = 0ft }
      level "Eave" #a102 { elevation = 10ft }

      window_type "Casement" #a201 {
        width = 100cm
        height = 120cm
        frame_thickness = 50mm
        depth = 200mm
      }

      storey "Main" #a301 {
        base_level = "Base"
        top_level = "Eave"

        wall "East Wall" #a401 {
          length = 400cm
          thickness = 20cm
          rotation = 90deg
          load_bearing = true

          window "East Window" #a501 {
            type = "Casement"
            along = 50in
            sill = 900mm
            width = 110cm
          }

          fixture "Wall Outlet" #a601 {
            category = "electrical"
            x = 2m
            z = 30cm
          }
        }

        roof "Main Roof" #a701 {
          width = 4m
          depth = 3m
          thickness = 250mm
          z = level.eave.elevation
          pitch = 15deg
        }

        fixture "Workbench" #a602 {
          category = "furniture"
          x = 1m
          y = 1m
          rotation = 0.5rad
        }
      }

      roof "Canopy Roof" #a702 {
        width = 2m
        depth = 1m
        thickness = 100mm
        z = 2.5m
        pitch = 5deg
      }
    }
  }
}
';
    final doc = BimHxdDocument.parse(source).unwrap();
    try {
      final levels = doc.facility.site[0].building[0].level;
      near(levels[1].elevation.amount, 3048.0, "10ft converts to 3048mm");

      final wall = doc.elementByBlockId("a401");
      final win = doc.elementByBlockId("a501");
      final roof = doc.elementByBlockId("a701");
      final canopy = doc.elementByBlockId("a702");
      final outlet = doc.elementByBlockId("a601");
      final bench = doc.elementByBlockId("a602");
      check(wall != null && win != null && roof != null && canopy != null && outlet != null && bench != null,
        "all annex elements compile");
      if (wall != null && win != null && roof != null && canopy != null && outlet != null && bench != null) {
        near(doc.model.wallRole(wall.id).length, 4000.0, "400cm converts to 4000mm");
        near(doc.model.wallRole(wall.id).thickness, 200.0, "20cm converts to 200mm");
        final xDir = doc.model.cad.worldPlacement(wall).location.plane.xDirection;
        near(xDir.x, 0.0, "90deg wall xDirection.x", 1e-6);
        near(xDir.y, 1.0, "90deg wall xDirection.y", 1e-6);

        near(doc.model.relationship(win.id).along, 50.0 * 25.4, "50in converts to 1270mm");
        final winInst:InstanceElement = cast win;
        near(winInst.resolved("width"), 1100.0, "instance width override 110cm -> 1100mm");

        check(elementClass(roof) == BimSchema.Slab, "storey roof compiles to BIM slab geometry");
        final pitchProp = roof.property("bim.roofPitch");
        check(pitchProp != null, "roof retains pitch property");
        if (pitchProp != null) near(cast pitchProp.value, 15.0 * Math.PI / 180.0, "15deg pitch in rad", 1e-6);
        near(canopy.shape().volume(), 2000.0 * 1000.0 * 100.0, "building-level roof compiles geometry");

        final outletParent = outlet.placementParent;
        check(outletParent != null && outletParent.elementId.value == wall.id.value,
          "wall-mounted fixture parents its placement to the host wall");
        final benchCat = bench.property("bim.fixtureCategory");
        check(benchCat != null && benchCat.value == "furniture", "fixture category preserved");
      }

      // Check IFC4 export succeeds cleanly with custom GlobalId, roofs, and fixtures present
      final ifc = doc.exportIfc("2026-01-01T00:00:00");
      check(ifc.contains("IFCPROJECT('0abcdefghijklmnopqrstu'") && ifc.contains("IFCSLAB("),
        "annex with roof and fixtures exports cleanly to IFC4");

      // Verify fixed 2-segment slug helper on edge-case names
      check(BimHxdSchema.slug("2nd Floor - North!") == "_2nd_floor_north",
        "slug normalizes leading digits and punctuation into valid identifiers");
    } catch (error:Dynamic) {
      doc.close();
      throw error;
    }
    doc.close();
  }

  static function countOccurrences(text:String, needle:String):Int {
    var count = 0;
    var index = 0;
    while (true) {
      final found = text.indexOf(needle, index);
      if (found < 0) break;
      count++;
      index = found + needle.length;
    }
    return count;
  }

  public static function run():Void {
    studioParityAndIfc();
    losslessFieldEdits();
    structuralRenameAndMove();
    unitsRoofsAndFixtures();
  }

  public static function main():Void {
    run();
    println("BimHxdTests passed");
  }
}
