package materia.machine.motion;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.catalog.HzMotionCatalog;
import materia.machine.catalog.RbkMountData;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MassProperties;
import materia.project.JsonText;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Once;

/** A bolt hole in a mount's base, foot frame: x across, z along from the motor face; measured top and counterbore where reviewed. */
typedef MotorMountHole = {
  final x:Float;
  final z:Float;
  final diameter:Float;
  @:optional final topY:Float;
  @:optional final counterboreDepth:Float;
  @:optional final counterboreDiameter:Float;
}

/**
 * A motor mount row: the motor flange it receives (square `face`, `pilot`, bolts on `pcd` or listed), the body
 * (`flange` thickness, rear block from `rearStart` to `rearEnd`), the screw support it carries (`bearing`, `shaftBore`,
 * the screw `endProfile` and `shoulderZ` it needs, its `oppositeSupport`), and its base bolts. Values in mm and kg.
 */
typedef MotorMountSpec = {
  final model:String;
  final maker:String;
  final revision:String;
  final reference:String;
  final family:String;
  /**
   * How it holds the screw: `integrated`, its own fixed bearing pair in its rear block; `seat`, a pocket a separate
   * flange support bolts into (`acceptsSupport`); `module`, the end body of a linear module.
   */
  final construction:String;
  final acceptsSupport:Null<String>;
  final face:Float;
  final pilot:Float;
  final pilotDepth:Null<Float>;
  final pcd:Float;
  final motorBolts:ReadonlyArray<{
    final x:Float;
    final y:Float;
  }>;
  final thread:String;
  final threadDepth:Null<Float>;
  /** Root radius of the tapped motor bolt holes, where measured on the CAD. */
  final threadRootRadius:Null<Float>;
  final flange:Float;
  final length:Float;
  final shaftHeight:Float;
  final width:Float;
  final rearStart:Float;
  final rearEnd:Float;
  final rearWidth:Float;
  final rearHeight:Float;
  final shaftBore:Float;
  final shoulderZ:Null<Float>;
  final massKg:Null<Float>;
  final baseHoles:ReadonlyArray<MotorMountHole>;
  final auxiliaryHoles:ReadonlyArray<MotorMountHole>;
  final underhang:Float;
  final bearing:Null<String>;
  final bearingArrangement:Null<String>;
  final maxAxialLoadKgf:Null<Float>;
  final oppositeSupport:Null<String>;
  final endProfile:Null<String>;
  final geometryBasis:String;
  /** Measured on the pinned CAD: the fixed bearing's centre below the motor face and the base bolts' seat. */
  final bearingCentreZ:Null<Float>;
  final boltSeatY:Null<Float>;
  final cadSha256:Null<String>;
}

/** One RBK bracket from its pinned CAD: its row, and how that CAD sits before it is moved into the mount frame. */
private typedef RbkInterface = {
  final spec:MotorMountSpec;
  /** The CAD's up axis is Y (shaft along X) rather than Z. */
  final rawYUp:Bool;
  final rawBaseY:Float;
  final rawMotorFaceX:Float;
}

/**
 * A purchased motor mount with an integrated fixed screw support: the motor bolts to its face and the screw's fixed
 * end runs in its bearings. One recipe for every product (HZMotion C/A/KK brackets, Vallder RBK brackets), drawn
 * `nominal` from the row or from its maker's pinned CAD (`hzmotion`, `vallder`). Where the CAD is reviewed, its
 * measured interfaces are the part's whichever drawing is shown; the drawing changes neither the part number nor the
 * published mass. Frame: base at y = 0, motor face at z = 0, the screw running towards +z at the shaft height.
 */
class MotorMount extends MachineComponent {
  public static inline final NOMINAL = "nominal";

  public final spec:MotorMountSpec;
  public final shaftHeight:Float;
  public final pilotDiameter:Float;
  public final underhang:Float;

  static final rbkCache = Once<ReadonlyArray<RbkInterface>>();

  public static function rbkModels():Array<String> return ["RBK12-57", "RBK15-57", "RBK15-86", "RBK17-86"];

  public static function hzmotionModels():Array<String> return [for (model in HzMotionCatalog.models())
    if (HzMotionCatalog.get(model).kind == "mount") model];

  public static function models():Array<String> return hzmotionModels().concat(rbkModels());

  public static function revisions():Array<String> return HzMotionCatalog.revisions().concat(["vallder-rbk-v1"]);

  public static function defaultRevision(model:String):String return rbkModels().contains(model)
    ? "vallder-rbk-v1" : HzMotionCatalog.revision();

  public static function of(model:String,
      ?revision:String,
      drawing:String = NOMINAL,
      bearingGrade:String = "unspecified"):MotorMount return MotorMount(model,
    revision ?? defaultRevision(model),
    drawing,
    bearingGrade);

  /** The row for `model` at `revision`, with the reviewed CAD's measured interfaces applied where they belong to it. */
  public static function row(model:String,
      revision:String):MotorMountSpec return rbkModels().contains(model)
    ? rbk(model, revision).spec : hzmotionRow(model, revision);

  static function hzmotionRow(model:String, revision:String):MotorMountSpec {
    final s = HzMotionCatalog.get(model, revision);
    if (s.kind != "mount") throw 'HZMotion $model is not a motor mount';
    final half = s.pcd / (2 * Math.sqrt(2));
    final construction = switch s.family {
      case "A":
        "seat";
      case "KK":
        "module";
      case _:
        "integrated";
    };
    // The BK12 STEP's datums belong to the corrected drawing revision; older revisions keep their drawing's interfaces.
    final reviewed = HzMotionCatalog.cadModels().contains(model)
      && (model != "M60D-BK12-C" || s.drawingRevision == HzMotionCatalog.revision());
    var width = s.width;
    var baseHoles:Array<MotorMountHole> = [for (h in s.baseHoles) {
      x: h.x, z: h.z, diameter: h.diameter
    }];
    var bearingCentreZ:Null<Float> = null;
    var boltSeatY:Null<Float> = null;
    var cadSha256:Null<String> = null;
    if (reviewed) {
      final asset = HzMotionCatalog.cadAsset(model);
      cadSha256 = asset.sha256;
      if (asset.interfaces != null) {
        width = asset.interfaces.width;
        baseHoles = [for (h in asset.interfaces.baseHoles) {
          x: h.x, z: h.z, diameter: h.diameter
        }];
        bearingCentreZ = asset.interfaces.bearingCentreZ;
        boltSeatY = asset.interfaces.boltSeatY;
      }
    }
    return {
      model: model,
      maker: "HZMotion",
      revision: s.drawingRevision,
      reference: HzMotionCatalog.sourceUrl(model),
      family: s.family,
      construction: construction,
      acceptsSupport: construction == "seat" ? model.split("-")[1] : null,
      face: s.face,
      pilot: s.pilot,
      pilotDepth: s.pilotDepth,
      pcd: s.pcd,
      motorBolts: [for (x in [
        -half,
        half
      ]) for (y in [
        -half,
        half
      ]) {
        x: x, y: y
      }],
      thread: s.thread,
      threadDepth: s.threadDepth,
      threadRootRadius: null,
      flange: s.flange,
      length: s.length,
      shaftHeight: s.shaftHeight,
      width: width,
      rearStart: s.rearStart,
      rearEnd: s.rearEnd,
      rearWidth: s.rearWidth,
      rearHeight: s.rearHeight,
      shaftBore: s.shaftBore,
      shoulderZ: s.shoulderZ,
      massKg: s.massKg,
      baseHoles: baseHoles,
      auxiliaryHoles: [],
      underhang: 0,
      bearing: s.bearing,
      bearingArrangement: s.bearingArrangement,
      maxAxialLoadKgf: s.maxAxialLoadKgf,
      oppositeSupport: s.oppositeSupport,
      endProfile: s.endProfile,
      geometryBasis: s.geometryBasis,
      bearingCentreZ: bearingCentreZ,
      boltSeatY: boltSeatY,
      cadSha256: cadSha256
    };
  }

  static function requireArray(obj:JsonObject, key:String, message:String):Array<JsonValue> {
    final items = obj.array(key);
    if (items == null) throw message;
    return items;
  }
  static function requireString(obj:JsonObject, key:String, message:String):String {
    final v = obj.string(key);
    if (v == null) throw message;
    return v;
  }
  static function requireNumber(obj:JsonObject, key:String, message:String):Float {
    final v = obj.number(key);
    if (v == null) throw message;
    return v;
  }
  static function rbk(model:String, revision:String):RbkInterface {
    final interfaces = rbkCache.get(() -> {
      final data = JsonText.parse(RbkMountData.text(), "RBK interface data").asObject();
      if (data == null) throw "Invalid RBK interface data";
      return [for (row in requireArray(data, "interfaces", "Invalid RBK interface data")) {
        final entry = row.asObject();
        if (entry == null) throw "Invalid RBK interface data";
        rbkInterface(entry);
      }];
    });
    for (entry in interfaces) {
      if (entry.spec.model == model && entry.spec.revision == revision) return entry;
    }
    throw "Unknown pinned RBK interface revision";
  }

  /** Vallder's RBK table weights, kg, bearings included (https://vallder.com/product/rbk-motor-bracket/). */
  static function rbkWeight(model:String):Float return switch model {
    case "RBK12-57":
      1.00;
    case "RBK15-57":
      1.20;
    case "RBK15-86":
      1.55;
    case "RBK17-86":
      2.65;
    case _:
      throw 'No published weight for $model';
  };

  /** RBK brackets publish their interfaces and CAD, not body dimensions: the nominal body follows the NEMA face. */
  static function rbkInterface(e:JsonObject):RbkInterface {
    final model = requireString(e, "model", "Invalid RBK model");
    final face = model.endsWith("-86") ? 86.0 : 57.0;
    final holes = requireArray(e, "base_holes", "Invalid RBK base_holes");
    final aux = requireArray(e, "auxiliary_holes", "Invalid RBK auxiliary_holes");
    final rawBolts = requireArray(e, "motor_bolts_xy", "Invalid RBK motor_bolts_xy");
    final bolts:Array<Array<Float>> = [for (row in rawBolts) {
      final coords = row.asList();
      if (coords == null || coords.length < 2) throw "Invalid RBK motor_bolts_xy";
      final bx = coords[0].asNumber();
      final by = coords[1].asNumber();
      if (bx == null || by == null) throw "Invalid RBK motor_bolts_xy";
      [bx, by];
    }];
    final sh = requireNumber(e, "shaft_height_mm", "Invalid RBK shaft_height_mm");
    var deepest = 0.0;
    function hole(raw:JsonValue):MotorMountHole {
      final h = raw.asObject();
      if (h == null) throw "Invalid RBK hole";
      final hz = requireNumber(h, "z", "Invalid RBK hole z");
      deepest = Math.max(deepest, hz);
      return {
        x: requireNumber(h, "x", "Invalid RBK hole x"),
        z: hz,
        diameter: requireNumber(h, "diameter", "Invalid RBK hole diameter"),
        topY: h.number("top_y_mm"),
        counterboreDepth: h.number("counterbore_depth_mm"),
        counterboreDiameter: h.number("counterbore_diameter")
      };
    }
    final base = [for (h in holes) hole(h)];
    final auxiliary = [for (h in aux) hole(h)];
    final length = deepest + 12;
    final flange = requireNumber(e, "motor_flange_thickness_mm", "Invalid RBK flange thickness");
    final bolt0 = bolts[0];
    final pcd = 2 * Math.sqrt(Math.pow(bolt0[0], 2) + Math.pow(bolt0[1] - sh, 2));
    final spec:MotorMountSpec = {
      model: model,
      maker: "Vallder",
      revision: requireString(e, "revision", "Invalid RBK revision"),
      reference: requireString(e, "drawing_url", "Invalid RBK drawing_url"),
      family: "RBK",
      construction: "integrated",
      acceptsSupport: null,
      face: face,
      pilot: requireNumber(e, "pilot_diameter_mm", "Invalid RBK pilot_diameter_mm"),
      pilotDepth: e.number("pilot_recess_depth_mm"),
      pcd: pcd,
      motorBolts: [for (b in bolts) {
        x: b[0], y: b[1] - sh
      }],
      thread: requireString(e, "motor_thread", "Invalid RBK motor_thread"),
      threadDepth: e.number("motor_thread_depth_mm"),
      threadRootRadius: e.number("motor_thread_root_radius_mm"),
      flange: flange,
      length: length,
      shaftHeight: sh,
      width: face,
      rearStart: flange,
      rearEnd: length,
      rearWidth: face * 0.6,
      rearHeight: sh + face * 0.3,
      shaftBore: requireNumber(e, "shaft_diameter_mm", "Invalid RBK shaft_diameter_mm"),
      shoulderZ: null,
      massKg: rbkWeight(model),
      baseHoles: base,
      auxiliaryHoles: auxiliary,
      underhang: requireNumber(e, "underhang_mm", "Invalid RBK underhang_mm"),
      bearing: e.string("bearing"),
      bearingArrangement: null,
      maxAxialLoadKgf: null,
      oppositeSupport: null,
      endProfile: null,
      geometryBasis: "pinned CAD interfaces; nominal body from the NEMA face",
      bearingCentreZ: null,
      boltSeatY: null,
      cadSha256: e.string("asset_sha256")
    };
    return {
      spec: spec,
      rawYUp: e.string("raw_orientation") == "x_shaft_y_up",
      rawBaseY: requireNumber(e, "raw_base_y", "Invalid RBK raw_base_y"),
      rawMotorFaceX: requireNumber(e, "raw_motor_face_x", "Invalid RBK raw_motor_face_x")
    };
  }

  /** The drawings a row offers: nominal, and its maker's pinned CAD where reviewed. */
  public static function drawings(spec:MotorMountSpec):Array<String> return spec.cadSha256 == null ? [NOMINAL] : [
    NOMINAL,
    spec.maker.toLowerCase()
  ];

  function new(public final model:String, revision:String, public final drawing:String,
      public final bearingGrade:String) {
    final s = row(model, revision);
    if (!drawings(s).contains(drawing)) throw 'No "$drawing" drawing of motor mount $model';
    if ((switch bearingGrade {
      case "unspecified" | "C3" | "C4" | "C5": false;
      default: true;
    })) {
      throw "Unknown bearing grade";
    }
    if (bearingGrade != "unspecified"
      && (s.family == "A" || s.maker != "HZMotion")) {
      throw "Part has no selectable fixed-end bearing grade";
    }
    super('${s.maker.toUpperCase()}-$model' + (bearingGrade == "unspecified" ? "" : '-$bearingGrade'),
      '${s.maker} $model motor mount',
      "unspecified");
    spec = s;
    shaftHeight = s.shaftHeight;
    pilotDiameter = s.pilot;
    underhang = s.underhang;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed").setToken("source", s.reference)));
    lockManufacturingMaterial("unspecified");
    final h = s.shaftHeight;
    // The base plane under the motor face: +Y (a connector's axis) up into the mount.
    addConnector("base", Mount, F.alongY(0, 0, 0, 0, 1, 0));
    addConnector("motor", Mount, F.axial(0, h, 0));
    addConnector("shaftAxis", Axis, F.axial(0, h, 0));
    // The fixed bearing pair's centre on the screw axis, where the CAD is measured.
    if (s.bearingCentreZ != null && s.construction == "integrated") {
      addConnector("bearingAxis", Axis,
        F.axial(0, h, s.bearingCentreZ));
    }
    for (i in 0...s.motorBolts.length) {
      addConnector('motorBolt${i + 1}',
        Face,
        F.axial(s.motorBolts[i].x, h + s.motorBolts[i].y, 0));
    }
    for (i in 0...s.baseHoles.length) {
      addConnector('baseBolt${i + 1}',
        Face,
        F.alongY(s.baseHoles[i].x, 0, s.baseHoles[i].z, 0, 1, 0));
    }
    for (i in 0...s.auxiliaryHoles.length) {
      addConnector('baseAux${i + 1}',
        Face,
        F.alongY(s.auxiliaryHoles[i].x, 0, s.auxiliaryHoles[i].z, 0, 1, 0));
    }
    if (s.shoulderZ != null) addConnector("screwShoulder", Axis, F.axial(0, h, s.shoulderZ));
    if (s.family == "A") addConnector("fixedSupport", Mount, F.alongY(0, h, s.rearEnd, 0, 0, -1));
  }

  public function motorThread():String return spec.thread;

  /** The face the motor bolts to, as `MotorFlanges` compares it. */
  public function receivingFace():MotorFlanges.MotorReceivingFace return {
    pilot: spec.pilot,
    pilotDepth: spec.pilotDepth,
    bolts: spec.motorBolts,
    thread: spec.thread,
    threadDepth: spec.threadDepth
  };

  /** Whether `flange` fits this mount nominally; empty when it does. */
  public function findings(flange:Null<MotorFlange>):Array<String> return MotorFlanges.findings(receivingFace(),
    flange);

  /** Drawing value only; null where absent. Not a measured effective thread engagement. */
  public function motorThreadDepth():Null<Float> return spec.threadDepth;

  /** Fixed-bearing centre below the motor face, measured on the pinned STEP. */
  public function bearingCentreZ():Float {
    if (spec.bearingCentreZ == null) throw '$model has no measured bearing centre';
    return spec.bearingCentreZ;
  }

  /** Base-bolt counterbore seat above the mounting base, measured on the pinned STEP. */
  public function boltSeatY():Float {
    if (spec.boltSeatY == null) throw '$model has no measured bolt seat';
    return spec.boltSeatY;
  }

  override public function massProperties(detail:ComponentDetail = Preview):MassProperties {
    final published = spec.massKg;
    if (published
      == null) {
      throw 'Published assembly mass unavailable for $model; do not assign a homogeneous material to its bearings';
    }
    // Catalogue mass, with the nominal drawing's centroid; no inertia declaration.
    final p = nominalSolid();
    try {
      final centre = p.massProperties().centerOfMass;
      p.close();
      declareMass(published, centre);
    } catch (e:Exception) {
      p.close();
      throw e;
    }
    return super.massProperties();
  }

  /** Axial rigidity of the integrated fixed bearing pair, N/mm: the catalogue-typical assumed value (the maker publishes none); null for a mount without one. */
  public function axialStiffness():Null<Float> return (spec.construction == "integrated"
    && spec.bearingCentreZ != null) ? LeadScrew.SUPPORT_BEARING_STIFFNESS : null;

  /** The seat the mount's base holes tap into: where its feet stand, y = 0 in the mount's frame. */
  override public function mountingFace():Null<materia.machine.component.MountingFace> return materia.machine
    .component.MountingFace
    .tappedFoot([for (hole in spec.baseHoles) {x: hole.x, z: hole.z, diameter: hole.diameter}], 0);

  /*
   * The faces the mount is bolted by. `motor`: the flange face the servo's flange screws thread into (the row's bolt pattern, thread
   * and measured thread depth, in the mount's material). `foot`: the base holes, clearance holes the screws pass, bearing on the
   * bolt seat where the reviewed CAD measured it (none otherwise: a mount whose seat is not measured is not derived).
   */
  /** External packing under the foot, mm; part of the clamp grip, not supplier geometry. */
  public var footSpacer:Float = 0;

  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    final faces:Array<materia.machine.component.BoltedFace> = [];
    final depth = spec.threadDepth
      ?? 2 * materia.machine.standard.SocketHeadCapScrew.catalog().get(spec.thread).diameter;
    final material = materialSpec().toLowerCase().contains("alumin")
      ? materia.machine.component.BoltedFace.ThreadMaterial.Aluminium
      : materia.machine.component.BoltedFace.ThreadMaterial.Steel;
    faces.push(materia.machine.component.BoltedFace.tapped("motor",
      materia.machine.component.BoltedFace.frameOf({x: 0, y: spec.shaftHeight, z: 0}, {x: 0, y: 0, z: 1},
      {x: 1, y: 0, z: 0}),
      [for (b in spec.motorBolts) {x: b.x, y: b.y}],
      spec.thread,
      depth,
      Math.max(depth, spec.flange), {material: material}));
    final seat = spec.boltSeatY;
    if (seat != null && spec.baseHoles.length > 0) {
      final hole = spec.baseHoles[0];
      final bolt = materia.machine.component.MountingFace.boltFor(hole.diameter);
      final recess = hole.counterboreDiameter != null && hole.counterboreDepth != null ? {
        diameter: hole.counterboreDiameter,
        depth: hole.counterboreDepth
      } : null;
      faces.push(materia.machine.component.BoltedFace.clamped(
        "foot",
        materia.machine.component.BoltedFace.frameOf({x: 0, y: -footSpacer, z: 0}, {x: 0, y: 1, z: 0}, {
          x: 1,
          y: 0,
          z: 0
        }),
        // The face's y axis runs along -Z of the mount.
        [for (h in spec.baseHoles) {x: h.x, y: -h.z}],
        hole.diameter,
        seat + footSpacer,
        {size: bolt.name, recess: recess}
      ));
    }
    return faces;
  }

  /** Whether the machine locates the foot with two dowels reamed at assembly (see `ScrewSupportUnit.footPinned`). */
  public var footPinned = false;

  /** Installation match-pin sites in the foot frame; packed M60D uses its solid rear block.
   * ASSUMED installer sites, verified against the supplier solid by the module checks. */
  public function footDowelPoints():Array<{x:Float, y:Float, z:Float}> {
    if (model == "M60D-BK12-C" && footSpacer > 0) return [{x: -8.0, y: 0.0, z: 70.0}, {x: 8.0, y: 0.0, z: 70.0}];
    return SupportedScrewDrive.dowelPoints([for (h in spec.baseHoles) {x: h.x, y: 0.0, z: h.z}],
      spec.baseHoles.length == 0
      ? SupportedScrewDrive.DOWEL_INBOARD : SupportedScrewDrive.footDowelInset(spec.baseHoles[0].diameter, footSpacer));
  }

  /** The foot's two dowels (`SupportedScrewDrive.dowelPoints`), on the base plane, the bore running to the bolt seat. */
  override public function pinnedFaces():Array<materia.machine.component.BoltedFace.PinnedFace> {
    final seat = spec.boltSeatY;
    if (!footPinned || seat == null || spec.baseHoles.length == 0) return [];
    final holes = [for (p in footDowelPoints()) {x: p.x, y: -p.z}];
    if (holes.length == 0) return [];
    return [materia.machine.component.BoltedFace.PinnedFace("foot-pins", materia.machine.component.BoltedFace.frameOf({
      x: 0,
      y: -footSpacer,
      z: 0
    }, {
      x: 0,
      y: 1,
      z: 0
    },
      {x: 1, y: 0, z: 0}), holes, SupportedScrewDrive.DOWEL_DIAMETER,
      (model == "M60D-BK12-C" && footSpacer > 0 ? 6 : seat) + footSpacer, {drawn: true})];
  }

  override public function carriesJournal():Bool return true;

  override public function hasGeometry():Bool return true;

  /**
   * The nominal drawing, or the drawn maker's pinned model placed in the mount frame (motor face at z = 0, shaft up +Z). A
   * maker's mount takes the nominal drawing from its own row as its envelope.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (drawing == NOMINAL || detail == Envelope) return nominal(b);
    if (spec.maker == "HZMotion") {
      final asset = HzMotionCatalog.cadAsset(model);
      final t = asset.translation;
      return b.label(b.placeFrame(b.label(b.pinnedAsset("hzmotion", asset.sha256), "Maker's model"),
        F.fromRotationMatrix(t[0], t[1], t[2],
        asset.rotation)), "In the mount frame");
    }
    final raw = rbk(model, spec.revision);
    final frame = Plane(Vector(0, raw.rawYUp ? -raw.rawBaseY : 0, -raw.rawMotorFaceX), Vector(0, 0, 1),
      raw.rawYUp ? Vector(-1, 0, 0) : Vector(0, 1, 0));
    final sha256 = spec.cadSha256;
    if (sha256 == null) throw 'Missing supplier CAD hash for motor mount "$model"';
    return b.label(b.placeIn(b.label(b.pinnedAsset("vallder", sha256), "Maker's model"), frame),
      "In the mount frame");
  }

  override public function geometryFidelity():materia.machine.component.GeometryFidelity
    return drawing == NOMINAL ? super.geometryFidelity() : materia.machine.component.GeometryFidelity.Supplier;

  /** The nominal drawing as a solid, whichever drawing this mount shows; the caller owns it. */
  function nominalSolid():Part
    return materia.machine.component.PartRecordings
      .solid(materia.cad.parametric.recording.DocumentBuilder.build(b -> b.output(nominal(b))));

  /** The body from its row, by how it is built: each starts from the motor flange plate and ends in its rear block. */
  function nominal(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature {
    final s = spec;
    final h = s.shaftHeight;
    final pieces:Array<materia.cad.parametric.Feature> = [];
    function block(width:Float, y0:Float, y1:Float, z0:Float, z1:Float, x:Float = 0):materia.cad.parametric.Feature {
      if (!(width > 0) || !(y1 > y0) || !(z1 > z0)) throw 'Invalid motor mount box: $width $y0 $y1 $z0 $z1';
      return b.boxBetween(x - width / 2, x + width / 2, y0, y1, z0, z1);
    }
    // The motor flange plate. The flange may hang below the base plane (RBK's underhang): its seat needs relief.
    pieces.push(b.label(s.construction == "module" ? block(s.width, 0, s.rearHeight, 0, s.flange)
      : block(s.face, h - s.face / 2, h + s.face / 2, 0, s.flange), "Flange plate"));
    // Side webs from the flange to the rear block; undimensioned on seat and module bodies and on RBK (8 mm assumed).
    var web = (s.width - s.rearWidth) / 2;
    if (s.construction != "integrated" || s.family == "RBK" || !(web > 0)) web = 8;
    final inner = s.width / 2 - web;
    for (k => side in [-1, 1]) {
      pieces.push(b.label(block(web, 0, s.construction == "module" ? 10 : 24, s.flange, s.length,
        side * (inner + web / 2)), 'Web ${k + 1}'));
    }
    pieces.push(b.label(block(s.rearWidth, 0, s.rearHeight, s.rearStart, s.rearEnd), "Rear block"));
    final up = Vector.Z();
    final axis = Vector(0, h, 0);
    final tools:Array<materia.cad.parametric.Feature> = [
      b.cylinderAlong(axis, up, s.pilot / 2, -1, s.flange + 0.01),
      b.cylinderAlong(axis, up, s.shaftBore / 2, s.rearStart - 1, s.rearEnd + 1)
    ];
    final labels = ["pilot", "shaft bore"];
    // A seat body's pocket takes its flange support's locating boss.
    if (s.construction == "seat") {
      tools.push(b.cylinderAlong(axis, up, seatRadius(), s.rearStart - 1, s.rearEnd + 1));
      labels.push("seat pocket");
    }
    final thread = Float.parse(s.thread == "" ? "" : s.thread.slice(s.thread.indexAfter(s.thread.startIndex())).trim())
      .unwrapOr(Float.NaN);
    final root = s.threadRootRadius ?? (if (thread == 6) 2.5 else if (thread == 5) 2.1 else 1.65);
    for (k => bolt in s.motorBolts) {
      tools.push(b.cylinderAlong(Vector(bolt.x, h + bolt.y, 0), up, root, -1, s.flange + 1));
      labels.push('bolt ${k + 1}');
    }
    for (k => hole in s.baseHoles) {
      tools.push(b.cylinderAlong(Vector(hole.x, 0, hole.z), Vector.Y(), hole.diameter / 2, -1, s.rearHeight + 1));
      labels.push('base hole ${k + 1}');
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Body"), tools, labels), "Bores and holes");
  }

  /** The seat pocket's radius: the accepted support's locating pilot, from its maker's drawing. */
  function seatRadius():Float {
    final support = spec.acceptsSupport;
    if (support == null) throw '$model accepts no support';
    return HzMotionCatalog.get(support).pilot / 2;
  }

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.motor-mount", [
      P.choice("model", models(), "M60D-BK12-C"),
      P.choice("revision", revisions(), HzMotionCatalog.revision()),
      P.choice("bearingGrade", ["unspecified", "C3", "C4", "C5"], "unspecified"),
      P.choice("geometry", [NOMINAL, "hzmotion", "vallder"], NOMINAL),
      P.flag("footPinned", false),
      P.length("footSpacer", 0)
    ], v -> {
      var model = v.token("model"), revision = v.token("revision");
      // A revision belongs to one maker's tables; the default follows the model.
      if ((rbkModels().contains(model)) != (revision == "vallder-rbk-v1")) revision = defaultRevision(model);
      final mount = MotorMount(model, revision, v.token("geometry"), v.token("bearingGrade")) {
        footPinned = v.boolean("footPinned"),
        footSpacer = v.number("footSpacer")
      };
      return mount;
    }, true,
      {bomExcludedInputs: ["geometry", "footSpacer"], materialEditable: false}).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setToken("model",
    model).setToken("revision",
    spec.revision).setToken("bearingGrade",
    bearingGrade).setToken("geometry",
    drawing).setBoolean("footPinned", footPinned).setNumber("footSpacer", footSpacer);
}
