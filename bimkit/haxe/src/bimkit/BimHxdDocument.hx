package bimkit;

import bimkit.BimHxdSchema.HxdBuilding;
import bimkit.BimHxdSchema.HxdDoor;
import bimkit.BimHxdSchema.HxdFacility;
import bimkit.BimHxdSchema.HxdFixture;
import bimkit.BimHxdSchema.HxdRoof;
import bimkit.BimHxdSchema.HxdSlab;
import bimkit.BimHxdSchema.HxdStorey;
import bimkit.BimHxdSchema.HxdWall;
import bimkit.BimHxdSchema.HxdWindow;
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
import std.expression.Value;
import std.fs.Files;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.Hxd;
import std.schema.Schema;

private typedef CompileOutput = {
  final model:BimDocument;
  final elementsById:Map<String, Element>;
  final definitionsById:Map<String, Definition>;
}

/** Bound HXD BIM facility compiled to a live BimDocument with lossless editing and round-trip support. */
class BimHxdDocument {
  public final binding:Binding<HxdFacility>;
  public final model:BimDocument;
  final schema:Schema;
  final context:Context;
  final elementsById:Map<String, Element>;
  final definitionsById:Map<String, Definition>;

  function new(binding:Binding<HxdFacility>,
      model:BimDocument,
      schema:Schema,
      context:Context,
      elementsById:Map<String, Element>,
      definitionsById:Map<String, Definition>) {
    this.binding = binding;
    this.model = model;
    this.schema = schema;
    this.context = context;
    this.elementsById = elementsById;
    this.definitionsById = definitionsById;
  }

  public var source(get, never):String;

  function get_source():String return binding.document.source;

  public var facility(get, never):HxdFacility;

  function get_facility():HxdFacility return binding.value;

  /** Parse an HXD facility source string and compile it to a live BimDocument. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<BimHxdDocument, String> {
    final resolvedSchema = schema == null ? try BimHxdSchema.load() : schema;
    final resolvedContext = context ?? BimHxdUnits.cadContext();
    final bound = try Hxd.bind<HxdFacility>(source, resolvedSchema, resolvedContext, BimHxdSchema.blockPath);
    return build(bound, resolvedSchema, resolvedContext);
  }

  /** Load an HXD facility file from disk and compile it to a live BimDocument. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<BimHxdDocument, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  static function build(binding:Binding<HxdFacility>,
      schema:Schema, context:Context):Result<BimHxdDocument, String> {
    final compiled = try compile(binding.value);
    return Ok(new BimHxdDocument(binding,
      compiled.model,
      schema,
      context,
      compiled.elementsById,
      compiled.definitionsById));
  }

  /** Look up an authored HXD block by its `#id`. */
  public function blockById(id:String):Null<Block> return binding.document.byId(id);

  /** Look up the compiled CadKit/BIM element corresponding to an HXD block `#id`. */
  public function elementByBlockId(id:String):Null<Element> return elementsById.get(id);

  /** Look up the compiled opening definition corresponding to an HXD type block `#id`. */
  public function definitionByBlockId(id:String):Null<Definition> return definitionsById.get(id);

  /** Apply lossless literal field edits via `Binding.edit` and recompile the BIM model. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<BimHxdDocument, String> {
    final nextBinding = try binding.edit(changes);
    return build(nextBinding, schema, context);
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<BimHxdDocument, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final field = block.field(fieldName);
    if (field == null) return Err('Missing field $fieldName on block #$blockId');
    return edit([{field: field, value: value}]);
  }

  /** Losslessly insert or replace a field expression via `Document.setField` and rebind. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<BimHxdDocument, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final nextDoc = switch binding.document.setField(block, fieldName, expressionText, replace) {
      case Ok(doc): doc;
      case Err(problem): return Err(problem.describe(binding.document.source));
    };
    final nextBinding = try Hxd.bind<HxdFacility>(nextDoc.source, schema, context, BimHxdSchema.blockPath);
    return build(nextBinding, schema, context);
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the BIM model. */
  public function restructure(changes:Array<StructureEdit>):Result<BimHxdDocument, String> {
    final nextBinding = try binding.restructure(changes);
    return build(nextBinding, schema, context);
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<BimHxdDocument, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    return restructure([StructureEdit.Rename(block, 0, newLabel)]);
  }

  /** Move a block to a new parent block losslessly, preserving its `#id`, comments, and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<BimHxdDocument, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final targetParent = binding.document.byId(targetParentId);
    if (targetParent == null) return Err('Unknown target parent block ID #$targetParentId');
    return restructure([StructureEdit.Move(block, targetParent)]);
  }

  /** Export the compiled BIM document as an IFC4 STEP file. */
  public function exportIfc(?timestamp:String):String return model.exportIfc(timestamp);

  /** Release the underlying CadKit/BIM document resources. */
  public function close():Void model.close();

  static function compile(facility:HxdFacility):Result<CompileOutput, String> {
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
    } catch (error:Dynamic) {
      model.close();
      return Err(describeError(error));
    }
  }

  static function compileBuilding(model:BimDocument,
      siteId:ElementId,
      buildingData:HxdBuilding,
      elementsById:Map<String, Element>,
      definitionsById:Map<String, Definition>):Void {
    final building = model.createBuilding(labelOf(buildingData.header), siteId);
    applyGlobalId(building, buildingData.global_id);
    recordElement(elementsById, buildingData.header, building);

    final levels = new Map<String, ElementReference>();
    for (levelData in buildingData.level) {
      final levelName = labelOf(levelData.header);
      final level = model.cad.createLevel(levelName, levelData.elevation.amount);
      recordElement(elementsById, levelData.header, level);
      final ref = new ElementReference(model.cad.id, level.id);
      indexLookup(levels, levelData.header, ref);
    }

    final windowTypes = new Map<String, Definition>();
    for (wtData in buildingData.window_type) {
      final def = model.createWindowDefinition(labelOf(wtData.header),
        wtData.width.amount,
        wtData.height.amount,
        wtData.frame_thickness.amount,
        wtData.depth.amount);
      recordDefinition(definitionsById, wtData.header, def);
      indexLookup(windowTypes, wtData.header, def);
    }

    final doorTypes = new Map<String, Definition>();
    for (dtData in buildingData.door_type) {
      final def = model.createDoorDefinition(labelOf(dtData.header),
        dtData.width.amount,
        dtData.height.amount,
        dtData.depth.amount);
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
      storeyData:HxdStorey,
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
      wallData:HxdWall,
      levels:Map<String, ElementReference>,
      windowTypes:Map<String, Definition>,
      doorTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final wallName = labelOf(wallData.header);
    final wallHeight = wallData.height;
    final wall = if (wallHeight != null) {
      model.createWall(wallName, wallData.length.amount, wallData.thickness.amount, wallHeight.amount);
    } else {
      final baseRef = wallData.base_level != null ? resolveRequiredLevel(wallData.base_level, levels) : storeyBase;
      final topRef = wallData.top_level != null ? resolveRequiredLevel(wallData.top_level, levels) : storeyTop;
      if (baseRef == null || topRef == null)
        throw new BimError('Wall "$wallName" requires either height or base_level and top_level');
      model.createLevelWall(wallName,
        wallData.length.amount,
        wallData.thickness.amount,
        baseRef,
        topRef,
        wallData.base_offset.amount,
        wallData.top_offset.amount);
    };
    wall.setPlacement(makePlacement(wallData.x.amount, wallData.y.amount, wallData.z.amount, wallData.rotation.amount));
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
      winData:HxdWindow,
      windowTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final def = resolveLookup(windowTypes, winData.type, "window_type");
    final window = model.createWindow(labelOf(winData.header), def);
    final widthOverride = winData.width;
    if (widthOverride != null) window.setOverride("width", widthOverride.amount);
    final heightOverride = winData.height;
    if (heightOverride != null) window.setOverride("height", heightOverride.amount);
    final frameOverride = winData.frame_thickness;
    if (frameOverride != null) window.setOverride("frameThickness", frameOverride.amount);
    applyGlobalId(window, winData.global_id);
    model.addToStorey(storeyId, window.id);
    model.hostOpening(window, wallId, winData.along.amount, winData.sill.amount);
    recordElement(elementsById, winData.header, window);
  }

  static function compileDoor(model:BimDocument,
      storeyId:ElementId,
      wallId:ElementId,
      doorData:HxdDoor,
      doorTypes:Map<String, Definition>,
      elementsById:Map<String, Element>):Void {
    final def = resolveLookup(doorTypes, doorData.type, "door_type");
    final door = model.createDoor(labelOf(doorData.header), def);
    final widthOverride = doorData.width;
    if (widthOverride != null) door.setOverride("width", widthOverride.amount);
    final heightOverride = doorData.height;
    if (heightOverride != null) door.setOverride("height", heightOverride.amount);
    applyGlobalId(door, doorData.global_id);
    model.addToStorey(storeyId, door.id);
    model.hostOpening(door, wallId, doorData.along.amount, doorData.sill.amount);
    recordElement(elementsById, doorData.header, door);
  }

  static function compileSlab(model:BimDocument,
      storeyId:ElementId,
      slabData:HxdSlab,
      elementsById:Map<String, Element>):Void {
    final slab = model.createSlab(labelOf(slabData.header),
      slabData.width.amount,
      slabData.depth.amount,
      slabData.thickness.amount);
    slab.setPlacement(makePlacement(slabData.x.amount, slabData.y.amount, slabData.z.amount, 0));
    model.addToStorey(storeyId, slab.id);
    applyGlobalId(slab, slabData.global_id);
    recordElement(elementsById, slabData.header, slab);
  }

  static function compileRoof(model:BimDocument,
      storeyId:Null<ElementId>,
      roofData:HxdRoof,
      elementsById:Map<String, Element>):Void {
    final name = labelOf(roofData.header);
    final roof = storeyId != null
      ? createStoreyRoof(model, storeyId, name, roofData)
      : createBuildingRoof(model, name, roofData);
    roof.setProperty(TypedProperty.text("bim.roofRole", "roof"));
    roof.setProperty(TypedProperty.quantity("bim.roofPitch", QuantityKind.Angle, roofData.pitch.amount, "rad"));
    applyGlobalId(roof, roofData.global_id);
    recordElement(elementsById, roofData.header, roof);
  }

  static function createStoreyRoof(model:BimDocument, storeyId:ElementId, name:String, roofData:HxdRoof):Element {
    final slab = model.createSlab(name, roofData.width.amount, roofData.depth.amount, roofData.thickness.amount);
    slab.setPlacement(makePlacement(roofData.x.amount, roofData.y.amount, roofData.z.amount, 0));
    model.addToStorey(storeyId, slab.id);
    return slab;
  }

  static function createBuildingRoof(model:BimDocument, name:String, roofData:HxdRoof):Element {
    final transaction = model.cad.beginTransaction();
    try {
      final body = model.cad.add(BlockFeature.corner(roofData.width.amount,
        roofData.depth.amount,
        roofData.thickness.amount));
      model.cad.trackFeatureCreation(body);
      final element = model.cad.createElement(name, body);
      element.setPlacement(makePlacement(roofData.x.amount, roofData.y.amount, roofData.z.amount, 0));
      transaction.commit();
      return element;
    } catch (error:Dynamic) {
      transaction.cancel();
      throw error;
    }
  }

  static function compileFixture(model:BimDocument,
      hostWallId:Null<ElementId>,
      fixtureData:HxdFixture,
      elementsById:Map<String, Element>):Void {
    final fixture = model.cad.createObject(labelOf(fixtureData.header));
    final placement = makePlacement(fixtureData.x.amount,
      fixtureData.y.amount,
      fixtureData.z.amount,
      fixtureData.rotation.amount);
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
    map.set(BimHxdSchema.slug(label), value);
    final id = header.id;
    if (id != null) map.set(id, value);
  }

  static function resolveLookup<T>(map:Map<String, T>, key:String, kind:String):T {
    final exact = map.get(key);
    if (exact != null) return exact;
    final bySlug = map.get(BimHxdSchema.slug(key));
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

  static function describeError(error:Dynamic):String {
    if ((error is BimError)) return (cast error:BimError).message;
    if ((error is cadkit.parametric.ParametricError)) return (cast error:cadkit.parametric.ParametricError).message;
    if ((error is Exception)) return (cast error:Exception).message;
    return '$error';
  }
}
