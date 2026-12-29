package materia.machine.enclosure.cover;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.BoltedFace.ThreadMaterial;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Once;

/** A round hole through a cover mount, in the mount's frame: `x` across, `y` up from the surface the cover stands on, `d` its diameter, mm. */
typedef MountBore = {x:Float, y:Float, d:Float};

/** A rectangular cut-out through a cover mount (`y0` of 0 or less cuts to the surface), mm. */
typedef MountCut = {x0:Float, x1:Float, y0:Float, y1:Float};

/** Monolithic added stock in the mounting plate's frame, mm. */
typedef MountStock = {x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float};

/** The machined foot of a mount: its stock and the mating faces that locate and clamp it to the machine. */
typedef MountAttachment = {
  stock:Array<MountStock>,
  bolted:Array<BoltedFace>,
  pinned:Array<PinnedFace>
};

/** Optional features on a `WayCoverMount`: through bores, clearance cuts, downward reach and machined foot. */
typedef WayCoverMountOptions = {
  ?bores:Array<MountBore>,
  ?cuts:Array<MountCut>,
  ?below:Float,
  ?attachment:MountAttachment
};

private typedef MountClampRecipe = {
  id:String, frame:AssemblyFrame,
  holes:Null<Array<materia.machine.component.BoltedFace.BoltHole>>, width:Float, height:Float,
  size:Null<String>, clearance:Float, grip:Float, recess:Null<materia.machine.component.BoltedFace.BoltRecess>,
  drawn:Bool, washer:Bool, alternative:Null<String>, rated:Bool
};
private typedef MountPinRecipe = {
  id:String, frame:AssemblyFrame,
  holes:Array<materia.machine.component.BoltedFace.PinHole>, diameter:Float, depth:Float,
  through:Bool, drawn:Bool, fit:String
};
private typedef MountAttachmentRecipe = {
  version:Int, stock:Array<MountStock>, bolted:Array<MountClampRecipe>, pinned:Array<MountPinRecipe>
};

/**
 * The plate a way cover's flange is bolted to where the machine has no face of its own: an end wall behind the folded cover or a carrier
 * on the moving member. Frame: the mounting face at z = 0 with the plate behind it (z from `-thickness` to 0), `x` across, `y` up from the
 * surface the cover stands on, the same frame a cover's flange has (`WayCoverSection`), so a mount and the flange it holds are placed with
 * one pose. The face is a tapped, drilled-to-suit receiving face over the whole plate: the flange's holes decide where it is tapped.
 * Bores let a screw journal or a shaft through; cuts clear the rails and blocks a wall stands over.
 */
class WayCoverMount extends MachineComponent {
  /** How far the plate reaches below the surface the cover stands on (a wall on a bridge lower than the surface), mm. */
  public final below:Float;
  public final bores:Array<MountBore>;
  public final cuts:Array<MountCut>;
  public final attachment:Null<MountAttachment>;

  public function new(drawing:String, public final halfWidth:Float, public final height:Float,
      public final thickness:Float, ?options:WayCoverMountOptions) {
    final bores = options?.bores;
    final cuts = options?.cuts;
    final below = options?.below ?? 0.0;
    final attachment = options?.attachment;
    super(drawing,
      "Way cover mounting plate", "steel", true);
    if (!(halfWidth > 0) || !(height > 0)
      || !(thickness >= 8)) {
      throw "A cover mount needs a width, a height and at least 8 mm of steel to tap";
    }
    this.below = below;
    this.bores = bores?.copy() ?? [];
    this.cuts = cuts?.copy() ?? [];
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(materia.machine.component.Procurement.Make(attachment == null
      ? "laser cutting and tapping" : "CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    if (attachment != null) {
      if (attachment.stock.length == 0
        || attachment.bolted.length == 0) {
        throw "A mounting foot needs stock and clamping faces";
      }
      for (b in attachment.stock) {
        if (!(b.x1 > b.x0) || !(b.y1 > b.y0) || !(b.z1 > b.z0)
          || !Math.isFinite(b.x0 + b.x1 + b.y0 + b.y1 + b.z0 + b.z1)) {
          throw "A mounting foot needs finite, positive stock";
        }
      }
      for (face in attachment.bolted) {
        if (!face.isClamped())
          throw "A mounting foot declares its clamped faces; its host owns the receiving faces";
      }
    }
    this.attachment = attachment == null ? null : {
      stock: attachment.stock.copy(), bolted: attachment.bolted.copy(), pinned: attachment.pinned.copy()
    };
    var x0 = -halfWidth;
    var x1 = halfWidth;
    var y0 = -below;
    var y1 = height;
    var z0 = -thickness;
    var z1 = 0.0;
    if (attachment != null) {
      for (b in attachment.stock) {
        x0 = Math.min(x0, b.x0);
        x1 = Math.max(x1, b.x1);
        y0 = Math.min(y0, b.y0);
        y1 = Math.max(y1, b.y1);
        z0 = Math.min(z0, b.z0);
        z1 = Math.max(z1, b.z1);
      }
    }
    addFacet(materia.machine.component.ManufacturingRoute.milled(attachment == null ? 1 : 2, "fine",
      [{name: "guard interfaces and holes; RFQ shop to confirm fixturing", tolerance: 0.05, roughnessRa: 3.2}],
      Math.max(x1 - x0, Math.max(y1 - y0, z1 - z0))));
    if (attachment != null && this.cuts.length == 0) {
      final boxes:Array<Array<Float>> = [[-halfWidth, -below, -thickness, halfWidth, height, 0.0]];
      for (s in attachment.stock) boxes.push([s.x0, s.y0, s.z0, s.x1, s.y1, s.z1]);
      addFacet(CollisionHullFacet.fromBoxes(boxes));
    }
  }

  static final recipe = Once<materia.machine.component.ComponentType>();
  public static function recipeType():materia.machine.component.ComponentType {
    return recipe.get(() -> materia.machine.component.ComponentType("machinekit.cover.way-cover-mount", [
      materia.machine.component.ComponentRecipeSupport.text("drawing", "WAYCOVER-MOUNT"),
      materia.machine.component.ComponentRecipeSupport.length("halfWidth", 50),
      materia.machine.component.ComponentRecipeSupport.length("height", 50),
      materia.machine.component.ComponentRecipeSupport.length("thickness", 14),
      materia.machine.component.ComponentRecipeSupport.length("below", 0),
      materia.machine.component.ComponentRecipeSupport.text("bores", "[]"),
      materia.machine.component.ComponentRecipeSupport.text("cuts", "[]"),
      materia.machine.component.ComponentRecipeSupport.text("attachment", "null")
    ], v -> WayCoverMount(v.token("drawing"), v.number("halfWidth"), v.number("height"), v.number("thickness"), {
      bores: readBores(v.token("bores")),
      cuts: readCuts(v.token("cuts")),
      below: v.number("below"),
      attachment: readAttachment(v.token("attachment"))
    }), true).versioned(2).numbered(v -> v.token("drawing")));
  }
  override public function componentType():Null<materia.machine.component.ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues()
    .setToken("drawing", drawingNumber ?? "").setNumber("halfWidth",
    halfWidth).setNumber("height", height)
    .setNumber("thickness", thickness).setNumber("below", below).setToken("bores",
    materia.project.CanonicalJson.write(bores))
    .setToken("cuts", materia.project.CanonicalJson.write(cuts)).setToken("attachment", writeAttachment(attachment))
    .setToken("material", materialSpec());

  static function writeAttachment(a:Null<MountAttachment>):String {
    if (a == null) return "null";
    final bolts:Array<MountClampRecipe> = [for (f in a.bolted) {
      if (f.thicknessAt != null) throw "A cover mount recipe cannot serialize a stock callback";
      switch f.role {
        case Clamped(size, clearance, grip, recess): {
          id: f.id, frame: f.frame, holes: f.holes, width: f.width, height: f.height, size: size,
          clearance: clearance, grip: grip, recess: recess, drawn: f.drawn, washer: f.washer,
          alternative: f.alternative, rated: f.rated
        };
        case _: throw "A mounting foot declares its clamped faces";
      }
    }];
    final pins:Array<MountPinRecipe> = [for (f in a.pinned) {
      id: f.id, frame: f.frame, holes: f.holes, diameter: f.diameter, depth: f.depth,
      through: f.through, drawn: f.drawn, fit: f.fit
    }];
    final data:MountAttachmentRecipe = {version: 1, stock: a.stock, bolted: bolts, pinned: pins};
    return materia.project.CanonicalJson.write(data);
  }
  static function requireObject(value:JsonValue, message:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw message;
    return obj;
  }
  static function requireList(value:JsonValue, message:String):Array<JsonValue> {
    final items = value.asList();
    if (items == null) throw message;
    return items;
  }
  static function requireNumber(obj:JsonObject, key:String, message:String):Float {
    final v = obj.number(key);
    if (v == null) throw message;
    return v;
  }
  static function requireBool(obj:JsonObject, key:String, message:String):Bool {
    final v = obj.bool(key);
    if (v == null) throw message;
    return v;
  }
  static function requireString(obj:JsonObject, key:String, message:String):String {
    final v = obj.string(key);
    if (v == null) throw message;
    return v;
  }
  static function optionalString(obj:JsonObject, key:String, message:String):Null<String> {
    return switch obj.field(key) {
      case null, Null: null;
      case Text(s): s;
      case _: throw message;
    };
  }
  static function readBores(text:String):Array<MountBore> {
    final rows = requireList(JsonText.parse(text, "cover mount bores"), "Cover mount bores must be an array");
    return [for (item in rows) {
      final r = requireObject(item, "Cover mount bore must be an object");
      {
        x: requireNumber(r, "x", "Invalid bore x"),
        y: requireNumber(r, "y", "Invalid bore y"),
        d: requireNumber(r, "d", "Invalid bore diameter")
      };
    }];
  }
  static function readCuts(text:String):Array<MountCut> {
    final rows = requireList(JsonText.parse(text, "cover mount cuts"), "Cover mount cuts must be an array");
    return [for (item in rows) {
      final r = requireObject(item, "Cover mount cut must be an object");
      {
        x0: requireNumber(r, "x0", "Invalid cut x0"),
        x1: requireNumber(r, "x1", "Invalid cut x1"),
        y0: requireNumber(r, "y0", "Invalid cut y0"),
        y1: requireNumber(r, "y1", "Invalid cut y1")
      };
    }];
  }
  static function readFrame(r:JsonObject):AssemblyFrame {
    final frame:AssemblyFrame = AssemblyFrame(requireNumber(r, "x",
      "Invalid frame x"), requireNumber(r, "y", "Invalid frame y"), requireNumber(r, "z", "Invalid frame z"),
      requireNumber(r, "qx", "Invalid frame qx"), requireNumber(r, "qy", "Invalid frame qy"),
      requireNumber(r, "qz", "Invalid frame qz"), requireNumber(r, "qw", "Invalid frame qw"));
    materia.assembly.AssemblyCodec.validateFrame(frame);
    return frame;
  }
  static function readHoles(value:Null<JsonValue>):Null<Array<materia.machine.component.BoltedFace.BoltHole>>
    return switch value {
      case null, Null: null;
      case List(rows): [for (item in rows) {
          final r = requireObject(item, "A bolt hole must be an object");
          {
            x: requireNumber(r, "x", "Invalid hole x"), y: requireNumber(r, "y", "Invalid hole y")
          };
        }];
      case _: throw "Bolt holes must be an array";
    };
  static function readAttachment(text:String):Null<MountAttachment> {
    final parsed = JsonText.parse(text, "cover mount attachment");
    if (parsed == Null) return null;
    final data = requireObject(parsed, "Cover mount attachment must be an object");
    if (data.int("version") != 1) throw "Unsupported cover mount attachment recipe";
    final rawStock = data.array("stock");
    final rawBolts = data.array("bolted");
    final rawPins = data.array("pinned");
    if (rawStock == null || rawBolts == null || rawPins == null)
      throw "Unsupported cover mount attachment recipe";
    final stock:Array<MountStock> = [for (item in rawStock) {
      final b = requireObject(item, "Mount stock must be an object");
      {
        x0: requireNumber(b, "x0", "Invalid stock x0"),
        x1: requireNumber(b, "x1", "Invalid stock x1"),
        y0: requireNumber(b, "y0", "Invalid stock y0"),
        y1: requireNumber(b, "y1", "Invalid stock y1"),
        z0: requireNumber(b, "z0", "Invalid stock z0"),
        z1: requireNumber(b, "z1", "Invalid stock z1")
      };
    }];
    final bolts:Array<BoltedFace> = [for (item in rawBolts) {
      final f = requireObject(item, "A bolted face must be an object");
      final frameObj = f.object("frame");
      if (frameObj == null) throw "A bolted face needs a frame object";
      final recessObj = f.object("recess");
      final recess:Null<materia.machine.component.BoltedFace.BoltRecess> = recessObj == null ? null : {
        diameter: requireNumber(recessObj, "diameter", "Invalid recess diameter"),
        depth: requireNumber(recessObj, "depth", "Invalid recess depth")
      };
      BoltedFace.clampedRecord(requireString(f, "id", "A bolted face needs an id"),
        readFrame(frameObj), {
          size: optionalString(f, "size", "Invalid bolt size"),
          clearance: requireNumber(f, "clearance", "Invalid bolt clearance"),
          grip: requireNumber(f, "grip", "Invalid bolt grip"),
          recess: recess,
          holes: readHoles(f.field("holes")),
          width: requireNumber(f, "width", "Invalid bolted face width"),
          height: requireNumber(f, "height", "Invalid bolted face height"),
          drawn: requireBool(f, "drawn", "Invalid bolted face drawn flag"),
          washer: requireBool(f, "washer", "Invalid bolted face washer flag"),
          alternative: optionalString(f, "alternative", "Invalid bolted face alternative"),
          rated: requireBool(f, "rated", "Invalid bolted face rated flag")
        });
    }];
    final pins:Array<PinnedFace> = [for (item in rawPins) {
      final f = requireObject(item, "A locating face must be an object");
      final frameObj = f.object("frame");
      if (frameObj == null) throw "A locating face needs a frame object";
      final holes = readHoles(f.field("holes"));
      if (holes == null) throw "A locating face needs its hole pattern";
      PinnedFace(requireString(f, "id", "A locating face needs an id"),
        readFrame(frameObj),
        holes,
        requireNumber(f, "diameter", "Invalid pin diameter"),
        requireNumber(f, "depth", "Invalid pin depth"), {
          through: requireBool(f, "through", "Invalid pin through flag"),
          drawn: requireBool(f, "drawn", "Invalid pin drawn flag"),
          fit: requireString(f, "fit", "A locating face needs a fit")
        });
    }];
    return {stock: stock, bolted: bolts, pinned: pins};
  }

  static function dimensionsKey(values:Array<Float>):String
    return values.map(v -> materia.machine.component.ComponentNumberKey.encode(v)).join(",");

  static function frameKey(f:AssemblyFrame):String
    return dimensionsKey([f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw]);

  static function attachmentKey(attachment:MountAttachment):String {
    final stock = [for (b in attachment.stock) dimensionsKey([b.x0, b.x1, b.y0, b.y1, b.z0, b.z1])];
    final bolts = [for (face in attachment.bolted) {
      final role = switch face.role {
        case Clamped(size, clearance, grip, recess): materia.project.CanonicalJson.write({
          size: size,
          dimensions: dimensionsKey([clearance, grip]),
          recess: recess == null ? null : dimensionsKey([recess.diameter, recess.depth])
        });
        case _: throw "A mounting foot declares its clamped faces";
      };
      {
        id: face.id, frame: frameKey(face.frame), role: role, footprint: dimensionsKey([face.width, face.height]),
        holes: face.holes == null ? null : [for (h in face.holes) dimensionsKey([h.x, h.y])],
        drawn: face.drawn, washer: face.washer, alternative: face.alternative
      };
    }];
    final pins = [for (pin in attachment.pinned) {
      id: pin.id,
      frame: frameKey(pin.frame),
      holes: [for (h in pin.holes) dimensionsKey([h.x, h.y])],
      dimensions: dimensionsKey([pin.diameter, pin.depth]),
      through: pin.through,
      drawn: pin.drawn,
      fit: pin.fit
    }];
    return materia.machine.component.BomRevision.fingerprint(materia.project.CanonicalJson.write({
      stock: stock,
      bolts: bolts,
      pins: pins
    }),
      1);
  }

  override public function revisionFingerprint():Null<String> {
    final inputs = [
      drawingNumber,
      materialSpec(),
      Dimension.format(halfWidth),
      Dimension.format(height),
      Dimension.format(below),
      Dimension.format(thickness)
    ];
    for (b in bores) inputs.push('B${Dimension.format(b.x)},${Dimension.format(b.y)},${Dimension.format(b.d)}');
    for (c in cuts)
      inputs.push('C${Dimension.format(c.x0)},${Dimension.format(c.x1)},${Dimension.format(c.y0)},${Dimension.format(c.y1)}');
    if (attachment != null) inputs.push(attachmentKey(attachment));
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }

  /** The face the cover's flange is bolted to: the whole front of the plate, tapped to suit the flange's holes. */
  override public function fasteningFaces():Array<BoltedFace> return [BoltedFace.drilledToSuit("cover",
    BoltedFace.frameOf({x: 0, y: (height - below) / 2, z: 0}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
    2 * halfWidth,
    height + below,
    thickness - 2,
    thickness, {material: ThreadMaterial.Steel})].concat(attachment?.bolted ?? []);

  override public function pinnedFaces():Array<PinnedFace> return attachment?.pinned?.copy() ?? [];

  override public function machinable():Bool return true;

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    var body:materia.cad.parametric.Feature = b.label(b.boxBetween(-halfWidth, halfWidth, -below, height, -thickness,
      0),
      "Plate");
    if (attachment != null) {
      final pieces = [body];
      for (k => s in attachment.stock) {
        pieces.push(b.label(b.boxBetween(s.x0, s.x1, s.y0, s.y1, s.z0, s.z1),
          'Attachment ${k + 1}'));
      }
      body = b.label(b.unionAll(pieces), "Plate and attachment");
    }
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (k => h in bores) {
      tools.push(b.cylinderZ(h.d / 2, -thickness - 1, 1, h.x, h.y));
      labels.push('Bore ${k + 1}');
    }
    for (k => c in cuts) {
      tools.push(b.boxBetween(c.x0, c.x1, c.y0, c.y1, -thickness - 1, 1));
      labels.push('Cut ${k + 1}');
    }
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Cut plate");
  }
}
