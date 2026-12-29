package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.Shape;
import materia.cad.ir.PartBodyTable;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;

/** One material as the dropper shows it. */
struct MaterialSwatch {
  public final id:String;
  public final label:String;
  public final category:String;
  public final red:Float;
  public final green:Float;
  public final blue:Float;
  public final metallic:Float;
  public final roughness:Float;
  /** kg/m³. */
  public final density:Float;
}

/**
 * The paint bucket: it writes a library material onto a part or one of its bodies as one undoable edit, so that
 * appearance, mass and the parts list follow. Its eyedropper reads a material back.
 */
class PartMaterialDropper implements std.Observable {
  /** The scene slot of the open part's paint bucket. */
  public static final KEY = ExtensionKey<PartMaterialDropper>("materia.cad.material-dropper",
    raw -> raw as? PartMaterialDropper);

  public static inline final ALL:String = "All";
  public static inline final METAL:String = "Metal";
  static inline final PLASTIC:String = "Plastic";
  static inline final COMPOSITE:String = "Composite";
  static inline final WOOD:String = "Wood";
  static inline final ELASTOMER:String = "Elastomer";
  static inline final OTHER:String = "Other";

  public private(set) var active:Bool = false;
  public private(set) var activeId:String = "aluminium";
  public private(set) var category:String = METAL;
  /** What the last click did, or why it was refused. */
  public private(set) var message:String = "";
  public private(set) var failed:Bool = false;
  /** Materials the project defines besides, or in place of, the library's. */
  public private(set) var custom:ReadonlyArray<MaterialDef> = [];
  @:unobservable final geometry:PartSnapGeometry;

  public function new(final part:HxonPartProject) {
    geometry = PartSnapGeometry(part);
  }

  /** The paint bucket of the scene's open part, made when first needed; null for a scene that shows no part. */
  @:borrowed public static function of(scene:CadPartSceneSurface):Null<PartMaterialDropper> {
    final part = scene.activePart();
    if (part == null) return null;
    if (existing(scene) != null) return existing(scene);
    scene.extensions.set(KEY, PartMaterialDropper(part));
    return scene.extensions.get(KEY);
  }

  /** The open part's paint bucket if it was ever used. Reading it makes none. */
  @:borrowed public static function existing(scene:CadPartSceneSurface):Null<PartMaterialDropper> {
    final found = scene.extensions.get(KEY);
    return found != null && found.part == scene.activePart() ? found : null;
  }

  public function available():Bool return !part.editingFeature && !part.rolledBack && part.hasSolid;

  public var engaged:Bool {
    get return active && available();
  }

  public function begin(?materials:ReadonlyArray<MaterialDef>):Bool {
    if (!available()) return false;
    custom = materials ?? [];
    message = "";
    failed = false;
    active = true;
    return true;
  }

  public function end():Void {
    active = false;
    message = "";
    failed = false;
  }

  // --- Library ---------------------------------------------------------------------------------

  public static function categories():Array<String> return [ALL, METAL, PLASTIC, COMPOSITE, WOOD, ELASTOMER, OTHER];

  /** The library has no category of its own, so it is told from the material's name, then from whether it conducts. */
  public static function categoryOf(item:MaterialDef):String {
    final name = (item.id + " " + item.name).toLowerCase();
    function named(words:Array<String>):Bool return words.exists(word -> name.contains(word));
    if (item.id == "neutral" || named(["adhesive"])) return OTHER;
    if (named(["plywood", "mdf", "particleboard", "wood", "timber"])) return WOOD;
    if (named(["rubber", "polyurethane", "silicone", "elastomer"])) return ELASTOMER;
    if (named([
      "carbon-fiber",
      "grp",
      "fr4",
      "honeycomb",
      "sandwich",
      "composite",
      "laminate",
      "mineral",
      "phenolic",
      "replication"
    ])) {
      return COMPOSITE;
    }
    return item.physical.conductive == true || item.visual.metallic >= 0.5 ? METAL : PLASTIC;
  }

  static function swatch(item:MaterialDef):MaterialSwatch {
    final color = item.visual.baseColor;
    return MaterialSwatch(item.id, item.name, categoryOf(item), color[0], color[1], color[2], item.visual.metallic,
      item.visual.roughness, item.physical.density);
  }

  /** The materials of `category` (every one for null or `All`) whose ID, name or specification contains `query`. */
  public function swatches(?category:String, ?query:String):Array<MaterialSwatch>
    return library(category, query, custom);

  /** `swatches` of the library, with the project's own materials `custom` besides or in place of its own. */
  public static function library(?category:String, ?query:String,
      ?custom:ReadonlyArray<MaterialDef>):Array<MaterialSwatch> {
    final wanted = (query ?? "").trim().toLowerCase();
    // A trade name or alias, such as "aluminum_6061", finds its material too.
    final alias = wanted == "" ? null : MaterialLibrary.resolve(wanted)?.id;
    return [for (item in MaterialLibrary.merge(MaterialLibrary.all(), custom ?? []))
      if ((category == null || category == ALL || categoryOf(item) == category)
      && (wanted == "" || item.id == alias
      || '${item.id} ${item.name} ${item.physical.spec}'.toLowerCase().contains(wanted))) swatch(item)];
  }

  /** The material an ID, alias or trade name refers to: the project's own first, then the library's. */
  public static function resolve(materialId:String,
      ?custom:ReadonlyArray<MaterialDef>):Result<MaterialDef, String> {
    final id = materialId.trim();
    final own = custom?.find(item -> item.id == id);
    final found = own ?? MaterialLibrary.resolve(id);
    return found == null ? Err('Unknown material "$materialId"') : Ok(found);
  }

  public function setCategory(name:String):Void if (categories().contains(name)) category = name;

  public function choose(materialId:String):Result<String, String> {
    final item = try resolve(materialId, custom);
    activeId = item.id;
    message = "";
    failed = false;
    return Ok(item.id);
  }

  // --- Parts -----------------------------------------------------------------------------------

  static function text(value:Null<String>):Null<String> {
    final trimmed = value?.trim() ?? "";
    return trimmed == "" ? null : trimmed;
  }

  /** The material written on a body, or on the part when the body names none; null when neither does. */
  public static function authoredMaterial(doc:DocumentHxon, ?bodyName:String):Null<String> {
    final body = bodyName == null ? null : doc.bodies.find(item -> item.name == bodyName);
    return text(body?.metadata?.material) ?? text(doc.part.material);
  }

  /** The eyedropper: the ID of the material of a part or one of its bodies, or null when it has none. */
  public static function sampleMaterialFromPart(part:HxonPartProject, ?bodyName:String,
      ?custom:ReadonlyArray<MaterialDef>):Null<String> {
    final doc = part.current.partDocument;
    final authored = doc == null ? null : authoredMaterial(doc, bodyName);
    if (authored == null) return null;
    return switch resolve(authored, custom) {
      case Ok(item): item.id;
      case Err(_): authored;
    };
  }

  /**
   * Writes a material on the part, or on body `bodyName` alone, as one undoable edit. Returns the ID written, which is
   * the library's own even when an alias was given.
   */
  public static function applyToPart(part:HxonPartProject, materialId:String, ?bodyName:String,
      ?custom:ReadonlyArray<MaterialDef>):Result<String, String> {
    final doc = part.current.partDocument;
    if (doc == null) return Err("Open a part first");
    final item = try resolve(materialId, custom);
    final root = doc.hxon.document.roots[0];
    final value = HxonBlockWriter.quote(item.id);
    final source = if (bodyName == null) {
      (try doc.hxon.setField(doc.hxon.blockPath(root), "material", value)).source;
    } else {
      final body = doc.bodies.find(entry -> entry.name == bodyName);
      if (body == null) return Err('The part has no body "$bodyName"');
      final block = root.children.find(child -> child.kind == "body" && PartBodyTable.labelOf(child) == bodyName);
      if (block != null) {
        (try doc.hxon.setField(doc.hxon.blockPath(block), "material", value)).source;
      } else {
        // The new block takes over from what a feature says of the body, so it repeats that.
        final alloc = HxonBlockWriter.nextId(doc, "body", [], bodyName);
        final writer = HxonBlockWriter.block("body", bodyName, alloc.id).text("material", item.id);
        if (!body.metadata.export) writer.bool("export", false);
        (try doc.hxon.restructure([StructureEdit.Insert(root, writer.build(true))])).source;
      }
    };
    _ = try part.applySource("Apply " + item.name, source);
    return Ok(item.id);
  }

  /** The body a picked face belongs to, or null when the part has only one body without a material of its own. */
  public static function bodyAtFace(part:HxonPartProject, faceIndex:Int):Null<String> {
    final doc = part.current.partDocument;
    if (doc == null || faceIndex < 0 || doc.bodies.length == 0) return null;
    if (doc.bodies.length == 1)
      return text(doc.bodies[0].metadata.material) == null ? null : doc.bodies[0].name;
    final solid = doc.result();
    if (faceIndex >= solid.subshapeCount(CadKit.ShapeKind.Face)) return null;
    final picked = solid.subshape(CadKit.ShapeKind.Face, faceIndex);
    defer picked.close();
    // A two-sided split names both of its bodies with one block, so the face itself has to tell.
    for (body in doc.bodies) {
      final shape = body.output.currentShape();
      if (shape != null && hasFace(shape, picked)) return body.name;
    }
    final owner = doc.faceIndex().owners.get(faceIndex);
    return owner == null ? null : doc.bodyOfBlockId(owner);
  }

  static function hasFace(shape:Shape, wanted:Shape):Bool {
    final center = Vector.fromNative(wanted.center());
    final normal = Vector.fromNative(wanted.faceNormal());
    final area = wanted.faceArea();
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (Math.abs(face.faceArea() - area) <= 1e-6 * Math.max(1.0, area)
        && Vector.fromNative(face.center()).subtract(center).length() < 1e-6
        && Vector.fromNative(face.faceNormal()).dot(normal) > 0.999) {
        return true;
      }
    }
    return false;
  }

  // --- Clicks ----------------------------------------------------------------------------------

  /** Paints the body under a face, or with `sample` picks up its material instead. */
  public function click(faceIndex:Int, sample:Bool):Bool {
    failed = true;
    if (faceIndex < 0) {
      message = "Point at the part";
      return false;
    }
    final body = bodyAtFace(part, faceIndex);
    if (sample) {
      final found = sampleMaterialFromPart(part, body, custom);
      if (found == null) {
        message = "Nothing to pick up: no material is set here";
        return false;
      }
      switch choose(found) {
        case Ok(id):
          message = "Picked up " + labelOf(id);
          return true;
        case Err(reason):
          message = reason;
          failed = true;
          return false;
      }
    }
    switch applyToPart(part, activeId, body, custom) {
      case Ok(id):
        message = labelOf(id) + (body == null ? " applied" : ' applied to $body');
        failed = false;
        return true;
      case Err(reason):
        message = reason;
        return false;
    }
  }

  public function labelOf(id:String):String return nameOf(id, custom);

  /** The name of a material, or `id` itself when there is no such one. */
  public static function nameOf(id:String, ?custom:ReadonlyArray<MaterialDef>):String return switch resolve(id,
    custom) {
      case Ok(item): item.name;
      case Err(_): id;
    };

  internal function faceUnder(host:ViewportInputHost, x:Float, y:Float):Int
    return geometry.pick(host.camera(), x, y, host.width(), host.height());
}

/** Routes viewport clicks to the open part's paint bucket while it is out. */
class PartMaterialDropperInput implements ViewportInputHandler {
  public static inline final ID:String = "materia.cad.material-dropper";

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH + 20;

  static function tool(host:ViewportInputHost):Null<PartMaterialDropper> {
    final scene = CadSceneSurfaces.of(host.sceneSurface());
    final found = scene == null ? null : PartMaterialDropper.existing(scene);
    return found?.engaged == true ? found : null;
  }

  public function isActive(host:ViewportInputHost):Bool return tool(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function blocksParameterDrag(host:ViewportInputHost):Bool return isActive(host);

  /** Alt-click is the eyedropper; the middle and right buttons still turn the view. */
  public function claimsAltPress(host:ViewportInputHost):Bool return isActive(host);

  static function consume(host:ViewportInputHost, event:UiEvent):Void {
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
  }

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || event.button != 0 || !host.editingEnabled()) return false;
    _ = active.click(active.faceUnder(host, event.localX, event.localY), event.modifiers.contains(UiModifier.Alt));
    consume(host, event);
    return true;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || event.key != UiKey.Escape) return false;
    active.end();
    consume(host, event);
    return true;
  }
}
