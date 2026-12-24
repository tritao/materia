package bimkit;

import bimkit.BimHxonSchema.HxonBuilding;
import bimkit.BimHxonSchema.HxonDoor;
import bimkit.BimHxonSchema.HxonFacility;
import bimkit.BimHxonSchema.HxonFixture;
import bimkit.BimHxonSchema.HxonRoof;
import bimkit.BimHxonSchema.HxonSlab;
import bimkit.BimHxonSchema.HxonStorey;
import bimkit.BimHxonSchema.HxonWall;
import bimkit.BimHxonSchema.HxonWindow;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Definition;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.ElementReference;
import cadkit.parametric.Placement;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxonDocument;
import std.schema.HxonPath;
import std.schema.Schema;

private typedef CompileOutput = {
  final model:BimDocument;
  final elementsById:Map<String, Element>;
  final definitionsById:Map<String, Definition>;
}

/** Bound HXON BIM facility compiled to a live BimDocument with lossless editing and round-trip support. */
class BimHxonDocument implements std.Disposable {
  public final hxon:HxonDocument<HxonFacility>;
  public final model:BimDocument;
  final elementsById:Map<String, Element>;
  final definitionsById:Map<String, Definition>;

  function new(hxon:HxonDocument<HxonFacility>,
      model:BimDocument,
      elementsById:Map<String, Element>,
      definitionsById:Map<String, Definition>) {
    this.hxon = hxon;
    this.model = model;
    this.elementsById = elementsById;
    this.definitionsById = definitionsById;
  }

  public var binding:Binding<HxonFacility> {
    get return hxon.binding;
  }

  public var source:String {
    get return hxon.source;
  }

  public var facility:HxonFacility {
    get return hxon.value;
  }

  /** Parse an HXON facility source string and compile it to a live BimDocument. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<BimHxonDocument, String> {
    final resolvedContext = context ?? Units.metricMm();
    final doc = schema == null
      ? try BimHxonSchema.open(source, resolvedContext)
      : try HxonDocument.open<HxonFacility>(source, schema, resolvedContext);
    return fromHxonDocument(doc);
  }

  /** Compile an already-bound `HxonDocument<HxonFacility>` into a live BimDocument. */
  public static function fromHxonDocument(hxon:HxonDocument<HxonFacility>):Result<BimHxonDocument, String> {
    final compiled = try compile(hxon.value);
    return Ok(new BimHxonDocument(hxon, compiled.model, compiled.elementsById, compiled.definitionsById));
  }

  /** Load an HXON facility file from disk and compile it to a live BimDocument. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<BimHxonDocument, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  /** Look up an authored HXON block by its `#id`. */
  public function blockById(id:String):Null<Block> return hxon.blockById(id);

  /** Look up the compiled CadKit/BIM element corresponding to an HXON block `#id`. */
  public function elementByBlockId(id:String):Null<Element> return elementsById.get(id);

  /** Look up the compiled opening definition corresponding to an HXON type block `#id`. */
  public function definitionByBlockId(id:String):Null<Definition> return definitionsById.get(id);

  /** Apply lossless literal field edits via `HxonDocument.edit` and recompile the BIM model. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.edit(changes));
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.editField(blockId, fieldName, value));
  }

  /** Losslessly insert or replace a field expression via `HxonDocument.setField` and recompile. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.setField(blockId, fieldName, expressionText, replace));
  }

  /** Losslessly remove an optional field assignment via `HxonDocument.removeField` and recompile. */
  public function removeField(blockId:String, fieldName:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.removeField(blockId, fieldName));
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the BIM model. */
  public function restructure(changes:Array<StructureEdit>):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.restructure(changes));
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.renameBlock(blockId, newLabel));
  }

  /** Move a block to a new parent block losslessly, preserving its `#id`, comments, and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.moveBlock(blockId, targetParentId));
  }

  /** Insert a child block fragment into `parentBlockId` losslessly and recompile. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.insertBlock(parentBlockId, blockSource));
  }

  /** Delete an unreferenced block losslessly and recompile. */
  public function deleteBlock(blockId:String):Result<BimHxonDocument, String> {
    return fromHxonDocument(try hxon.deleteBlock(blockId));
  }

  /** Export the compiled BIM document as an IFC4 STEP file. */
  public function exportIfc(?timestamp:String):String return model.exportIfc(timestamp);

  /** Release the underlying CadKit/BIM document resources. */
  public function close():Void model.close();

  public function dispose():Void {
    close();
  }

  static function compile(facility:HxonFacility):Result<CompileOutput, String> {
    final model = new BimDocument();
    final elementsById = new Map<String, Element>();
    final definitionsById = new Map<String, Definition>();
    try {
      final projectName = labelOf(facility.header);
      final project = model.createProject(projectName);
      applyGlobalId(project, facility.global_id);
      recordElement(elementsById, facility.header, project);

      for (siteData in facility.site) {
        final site = model.createSite(labelOf(siteData.header), project.id);
        applyGlobalId(site, siteData.global_id);
        recordElement(elementsById, siteData.header, site);

        for (buildingData in siteData.building) {
          compileBuilding(model, site.id, buildingData, elementsById, definitionsById);
        }
      }
      model.cad.recompute();
      return Ok({model: model, elementsById: elementsById, definitionsById: definitionsById});
    } catch (error:Exception) {
      model.close();
      return Err(error.message);
    }
  }

  static function compileBuilding(model:BimDocument,
      siteId:ElementId,
      buildingData:HxonBuilding,
      elementsById:Map<String, Element>,
      definitionsById:Map<String, Definition>):Void {
    final building = model.createBuilding(labelOf(buildingData.header), siteId);
    applyGlobalId(building, buildingData.global_id);
    recordElement(elementsById, buildingData.header, building);

    final levels = new Map<String, ElementReference>();
    for (levelData in buildingData.level) {
      final levelName = labelOf(levelData.header);
      final level = model.cad.createLevel(levelName, levelData.elevation.value);
      recordElement(elementsById, levelData.header, level);
      final ref = new ElementReference(model.cad.id, level.id);
      indexLookup(levels, levelData.header, ref);
    }

    final windowTypes = new Map<String, Definition>();
    for (wtData in buildingData.window_type) {
      final def = model.createWindowDefinition(labelOf(wtData.header),
        wtData.width.value,
        wtData.height.value,
        wtData.frame_thickness.value,
        wtData.depth.value);
      recordDefinition(definitionsById, wtData.header, def);
      indexLookup(windowTypes, wtData.header, def);
    }

    final doorTypes = new Map<String, Definition>();
    for (dtData in buildingData.door_type) {
      final def = model.createDoorDefinition(labelOf(dtData.header),
        dtData.width.value,
        dtData.height.value,
        dtData.depth.value);
      recordDefinition(definitionsById, dtData.header, def);
      indexLookup(doorTypes, dtData.header, def);
    }

    for (storeyData in buildingData.storey) {
      compileStorey(model, building.id, storeyData, levels, windowTypes, doorTypes, elementsById);
    }

    for (roofData in buildingData.roof) {
      compileRoof(model, null, roofData, elementsById);
    }
  }

  static function compileStorey(model:BimDocument,
      buildingId:ElementId,
      storeyData:HxonStorey,
      levels:Map<String, ElementReference>,
      windowTypes:Map<String, Definition>,
      doorTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final baseRef = resolveOptionalLevel(storeyData.base_level, levels);
    final topRef = resolveOptionalLevel(storeyData.top_level, levels);
    final storey = model.createStorey(labelOf(storeyData.header), buildingId, baseRef, topRef);
    applyGlobalId(storey, storeyData.global_id);
    recordElement(elementsById, storeyData.header, storey);

    for (spaceData in storeyData.space) {
      final space = model.createSpace(labelOf(spaceData.header), storey.id);
      applyGlobalId(space, spaceData.global_id);
      recordElement(elementsById, spaceData.header, space);
    }

    for (wallData in storeyData.wall) {
      compileWall(model, storey.id, baseRef, topRef, wallData, levels, windowTypes, doorTypes, elementsById);
    }

    for (slabData in storeyData.slab) {
      compileSlab(model, storey.id, slabData, elementsById);
    }

    for (roofData in storeyData.roof) {
      compileRoof(model, storey.id, roofData, elementsById);
    }

    for (fixtureData in storeyData.fixture) {
      compileFixture(model, null, fixtureData, elementsById);
    }
  }

  static function compileWall(model:BimDocument,
      storeyId:ElementId,
      storeyBase:Null<ElementReference>,
      storeyTop:Null<ElementReference>,
      wallData:HxonWall,
      levels:Map<String, ElementReference>,
      windowTypes:Map<String, Definition>,
      doorTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final wallName = labelOf(wallData.header);
    final wallHeight = wallData.height;
    final wall = if (wallHeight != null) {
      model.createWall(wallName, wallData.length.value, wallData.thickness.value, wallHeight.value);
    } else {
      final baseRef = wallData.base_level != null ? resolveRequiredLevel(wallData.base_level, levels) : storeyBase;
      final topRef = wallData.top_level != null ? resolveRequiredLevel(wallData.top_level, levels) : storeyTop;
      if (baseRef == null || topRef == null)
        throw new BimError('Wall "$wallName" requires either height or base_level and top_level');
      model.createLevelWall(wallName,
        wallData.length.value,
        wallData.thickness.value,
        baseRef,
        topRef,
        wallData.base_offset.value,
        wallData.top_offset.value);
    };
    wall.setPlacement(makePlacement(wallData.x.value, wallData.y.value, wallData.z.value, wallData.rotation.value));
    model.addToStorey(storeyId, wall.id);
    if (wallData.load_bearing != null)
      wall.setProperty(TypedProperty.boolean("bim.loadBearing", wallData.load_bearing));
    applyGlobalId(wall, wallData.global_id);
    recordElement(elementsById, wallData.header, wall);

    for (winData in wallData.window) {
      compileWindow(model, storeyId, wall.id, winData, windowTypes, elementsById);
    }
    for (doorData in wallData.door) {
      compileDoor(model, storeyId, wall.id, doorData, doorTypes, elementsById);
    }
    for (fixtureData in wallData.fixture) {
      compileFixture(model, wall.id, fixtureData, elementsById);
    }
  }

  static function compileWindow(model:BimDocument,
      storeyId:ElementId,
      wallId:ElementId,
      winData:HxonWindow,
      windowTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final def = resolveLookup(windowTypes, winData.type, "window_type");
    final window = model.createWindow(labelOf(winData.header), def);
    final widthOverride = winData.width;
    if (widthOverride != null) window.setOverride("width", widthOverride.value);
    final heightOverride = winData.height;
    if (heightOverride != null) window.setOverride("height", heightOverride.value);
    final frameOverride = winData.frame_thickness;
    if (frameOverride != null) window.setOverride("frameThickness", frameOverride.value);
    applyGlobalId(window, winData.global_id);
    model.addToStorey(storeyId, window.id);
    model.hostOpening(window, wallId, winData.along.value, winData.sill.value);
    recordElement(elementsById, winData.header, window);
  }

  static function compileDoor(model:BimDocument,
      storeyId:ElementId,
      wallId:ElementId,
      doorData:HxonDoor,
      doorTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final def = resolveLookup(doorTypes, doorData.type, "door_type");
    final door = model.createDoor(labelOf(doorData.header), def);
    final widthOverride = doorData.width;
    if (widthOverride != null) door.setOverride("width", widthOverride.value);
    final heightOverride = doorData.height;
    if (heightOverride != null) door.setOverride("height", heightOverride.value);
    applyGlobalId(door, doorData.global_id);
    model.addToStorey(storeyId, door.id);
    model.hostOpening(door, wallId, doorData.along.value, doorData.sill.value);
    recordElement(elementsById, doorData.header, door);
  }

  static function compileSlab(model:BimDocument,
      storeyId:ElementId,
      slabData:HxonSlab,
      elementsById:Map<String, Element>):Void {
    final slab = model.createSlab(labelOf(slabData.header),
      slabData.width.value,
      slabData.depth.value,
      slabData.thickness.value);
    slab.setPlacement(makePlacement(slabData.x.value, slabData.y.value, slabData.z.value, 0));
    model.addToStorey(storeyId, slab.id);
    applyGlobalId(slab, slabData.global_id);
    recordElement(elementsById, slabData.header, slab);
  }

  static function compileRoof(model:BimDocument,
      storeyId:Null<ElementId>,
      roofData:HxonRoof,
      elementsById:Map<String, Element>):Void {
    final name = labelOf(roofData.header);
    final roof = storeyId != null
      ? createStoreyRoof(model, storeyId, name, roofData)
      : createBuildingRoof(model, name, roofData);
    roof.setProperty(TypedProperty.text("bim.roofRole", "roof"));
    roof.setProperty(TypedProperty.quantity("bim.roofPitch", QuantityKind.Angle, roofData.pitch.value, "rad"));
    applyGlobalId(roof, roofData.global_id);
    recordElement(elementsById, roofData.header, roof);
  }

  static function createStoreyRoof(model:BimDocument, storeyId:ElementId, name:String, roofData:HxonRoof):Element {
    final slab = model.createSlab(name, roofData.width.value, roofData.depth.value, roofData.thickness.value);
    slab.setPlacement(makePlacement(roofData.x.value, roofData.y.value, roofData.z.value, 0));
    model.addToStorey(storeyId, slab.id);
    return slab;
  }

  static function createBuildingRoof(model:BimDocument, name:String, roofData:HxonRoof):Element {
    final transaction = model.cad.beginTransaction();
    try {
      final body = model.cad.add(BlockFeature.corner(roofData.width.value,
        roofData.depth.value,
        roofData.thickness.value));
      model.cad.trackFeatureCreation(body);
      final element = model.cad.createElement(name, body);
      element.setPlacement(makePlacement(roofData.x.value, roofData.y.value, roofData.z.value, 0));
      transaction.commit();
      return element;
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  static function compileFixture(model:BimDocument,
      hostWallId:Null<ElementId>,
      fixtureData:HxonFixture,
      elementsById:Map<String, Element>):Void {
    final fixture = model.cad.createObject(labelOf(fixtureData.header));
    final placement = makePlacement(fixtureData.x.value,
      fixtureData.y.value,
      fixtureData.z.value,
      fixtureData.rotation.value);
    if (hostWallId != null) {
      fixture.reparent(new ElementReference(model.cad.id, hostWallId), false);
    }
    fixture.setPlacement(placement);
    fixture.setProperty(TypedProperty.text("bim.fixtureCategory", fixtureData.category));
    applyGlobalId(fixture, fixtureData.global_id);
    recordElement(elementsById, fixtureData.header, fixture);
  }

  static function makePlacement(x:Float, y:Float, z:Float, rotationRad:Float):Placement {
    final xAxis = Math.abs(rotationRad) < 1e-12 ? Vector.X() : new Vector(Math.cos(rotationRad),
      Math.sin(rotationRad),
      0);
    return new Placement(new Plane(new Vector(x, y, z), xAxis, Vector.Z()));
  }

  static function labelOf(header:BlockHeader):String {
    if (header.labels.length == 0) throw new BimError('Block ${header.kind} is missing its label');
    return header.labels[0];
  }

  static function applyGlobalId(element:Element, globalId:Null<String>):Void {
    if (globalId != null) element.setProperty(TypedProperty.text(BimSchema.GlobalId, globalId));
  }

  static function recordElement(map:Map<String, Element>, header:BlockHeader, element:Element):Void {
    final id = header.id;
    if (id != null) map.set(id, element);
  }

  static function recordDefinition(map:Map<String, Definition>, header:BlockHeader, definition:Definition):Void {
    final id = header.id;
    if (id != null) map.set(id, definition);
  }

  static function indexLookup<T>(map:Map<String, T>, header:BlockHeader, value:T):Void {
    final label = labelOf(header);
    map.set(label, value);
    map.set(HxonPath.slug(label), value);
    final id = header.id;
    if (id != null) map.set(id, value);
  }

  static function resolveLookup<T>(map:Map<String, T>, key:String, kind:String):T {
    final exact = map.get(key);
    if (exact != null) return exact;
    final bySlug = map.get(HxonPath.slug(key));
    if (bySlug != null) return bySlug;
    throw new BimError('Unknown $kind reference "$key"');
  }

  static function resolveOptionalLevel(name:Null<String>,
      levels:Map<String, ElementReference>):Null<ElementReference> {
    if (name == null) return null;
    return resolveRequiredLevel(name, levels);
  }

  static function resolveRequiredLevel(name:String, levels:Map<String, ElementReference>):ElementReference {
    return resolveLookup(levels, name, "level");
  }
}
