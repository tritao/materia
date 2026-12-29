package hobber;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sheetmetal.SheetEdgeFeature.SheetSelectedEdge;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sheetmetal.SheetMaterial;
import materia.machine.assembly.PosedParts;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyArray;
import std.thread.Once;

private typedef FlangeTrim = {
  final start:Float;
  final end:Float;
  final mirrored:Bool;
}

/** Fixed and moving chip shields, formed from one 2 mm blank per role; no welding.
 * Mounting holes are cut only by JointFasteners. Tool ports follow PanelHolePlug
 * and the foot-bolt axes. The rear flat lid is laser cut; other roles are formed. */
class HobberChipCover extends MachineComponent {
  public static inline final OUTER_HALF_WIDTH = 70.0;
  public static inline final REAR_END = 630.0;
  public final role:String;
  public static final MADE:ReadonlyArray<String> = [
    "XleftFront",
    "XrightFront",
    "XleftRear",
    "XrightRear",
    "Xfront",
    "Xrear",
    "Xskirt"
  ];

  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return [materia.machine.component.ComponentRecipeSupport
    .choice("role", MADE, "XleftFront")];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.chip-cover", parameters(),
      v -> HobberChipCover(HobberSkeleton.reference(), v), false, {materialEditable: false})
      .versioned(2).numbered(v -> "HOBBER-GUARD-" + v.token("role").toUpperCase())
      .procured(v -> Make(v.token("role") == "Xrear" ? "cut plate" : "cut and formed sheet"))
      .requiring(v -> routeFor(v.token("role")).requirements()));
  }
  /** The layout this cover is made for. */
  public final skeleton:HobberSkeleton;
  public function new(skeleton:HobberSkeleton, ?overrides:ComponentValues) {
    final v = materia.machine.component.ComponentRecipeSupport.resolve(parameters(), overrides);
    final r = v.token("role");
    super("HOBBER-GUARD-" + r.toUpperCase(), "Chip shield: " + r, "steel", false, v);
    role = r;
    this.skeleton = skeleton;
    addFacet(routeFor(r));
    addFacet(EngineeringMetadata.assumed("Sheet guard sized to clear the X drive; no load or deflection check"));
    addConnector("mount", Mount, F.axial(0, 0, 0));
  }
  static function routeFor(role:String):ManufacturingRoute {
    final bends = if (role.startsWith("Xleft")
      || role.startsWith("Xright")) 3 else if (role == "Xfront") 1 else if (role == "Xskirt") 16 else 3;
    return role == "Xrear" ? ManufacturingRoute.cutPlate() : ManufacturingRoute.foldedSheet(2, bends, 2);
  }
  override public function componentType():Null<ComponentType> return recipeType();
  static function plane(x:Float, y:Float, z:Float, into:Float):AssemblyFrame return BoltedFace.frameOf({
    x: x,
    y: y,
    z: z
  }, {
    x: 0,
    y: 0,
    z: into
  }, {
    x: 1,
    y: 0,
    z: 0
  });
  public static function installations(skeleton:HobberSkeleton):Array<{
    id:String,
    role:String,
    parent:String,
    seat:AssemblyFrame
  }> {
    final rows:Array<{id:String, role:String, parent:String, seat:AssemblyFrame}>= [];
    for (front in [true, false]) {
      for (side in [-1, 1]) {
        rows.push({
          id: "Xcover" + (front ? "Front" : "Rear") + (side < 0 ? "Left" : "Right"),
          role: "X" + (side < 0 ? "left" : "right") + (front ? "Front" : "Rear"),
          parent: "bed/driveSeat",
          seat: plane(footX(skeleton, front), side * footY(skeleton), footZ(skeleton), 1)
        });
      }
    }
    rows.push({
      id: "XfrontCover",
      role: "Xfront",
      parent: "XcoverFrontLeft",
      seat: plane(242, -lidY(skeleton), 222, 1)
    });
    rows.push({
      id: "XrearCover",
      role: "Xrear",
      parent: "XcoverRearLeft",
      seat: plane(rearLidCentre(skeleton), -lidY(skeleton), 232, 1)
    });
    rows.push({id: "Xskirt", role: "Xskirt", parent: "Xbridge", seat: plane(170, -100, 260, -1)});
    return rows;
  }
  // Front row stays behind the skirt at the parked carriage, including driver radius.
  public static function rearLidCentre(skeleton:HobberSkeleton):Float return (386 + skeleton.xRetract + 9 + 560) / 2;
  public static function rearLidHoles(skeleton:HobberSkeleton):Array<BoltHole> return [
    {
      x: 386 + skeleton.xRetract + 9 - rearLidCentre(skeleton),
      y: 0.0
    }, {
      x: 560 - rearLidCentre(skeleton),
      y: 0.0
    }
  ];
  public static function plugs(skeleton:HobberSkeleton):Array<{id:String, parent:String, x:Float, y:Float,
    z:Float}> return [
      for (front in [true, false]) for (side in [-1, 1]) {
        id: "X" + (front ? "front" : "rear") + "Plug" + (side < 0 ? "Left" : "Right"),
        parent: front ? "XfrontCover" : "XrearCover",
        x: footX(skeleton, front),
        y: side * footY(skeleton),
        z: front ? 224.0 : 234.0
      }
    ];
  public static function fixedMembers(skeleton:HobberSkeleton):Array<String> return [for (r in installations(skeleton))
    if (r.parent != "Xbridge") r.id].concat([for (p in plugs(skeleton)) p.id]);
  public static function lidY(skeleton:HobberSkeleton):Float return (footY(skeleton) + 11 + OUTER_HALF_WIDTH - 4) / 2;
  public static function footY(skeleton:HobberSkeleton):Float {
    final d = HobberDrives.x(skeleton);
    final b = HobberDrives.barBounds(d, "fixed");
    return (b[4] - b[1]) / 2 + 2 + 5;
  }
  public static function footZ(skeleton:HobberSkeleton):Float return HobberDrives.barBounds(HobberDrives.x(skeleton),
    "fixed")[2];
  public static function footX(skeleton:HobberSkeleton, front:Bool):Float {
    final points = HobberDrives.seatHoles(HobberDrives.x(skeleton),
      "fixed").concat(HobberDrives.seatHoles(HobberDrives.x(skeleton), "floating"));
    var low = 1e9;
    var high = -1e9;
    for (p in points) {
      low = Math.min(low, p.position[0]);
      high = Math.max(high, p.position[0]);
    }
    return front ? low + 7 : high - 7; // Existing guard tool-port station, independent of seat stock.
  }
  public static function insertReceivers(skeleton:HobberSkeleton):Array<BoltedFace> return [for (front in [
    true,
    false
  ]) for (side in [
    -1,
    1
  ])
    BoltedFace.drilledToSuit("chip-" + (front ? "front" : "rear") + side, plane(footX(skeleton, front),
    side * footY(skeleton), footZ(skeleton), -1), 12, 12, 12, 20, {
      material: BoltedFace.ThreadMaterial.Steel,
      size: "M3"
    })];
  public static function carriageReceivers():Array<BoltedFace> {
    final faces = [for (x in [170.0, 350.0]) for (side in [-1, 1]) BoltedFace.drilledToSuit("skirt-" + x + "-" + side,
      plane(x, side * 100, 260, 1), 14, 14, 10, 20, {material: BoltedFace.ThreadMaterial.Steel, size: "M4"})];
    return faces;
  }
  override public function fasteningFaces():Array<BoltedFace> {
    final zero:Array<BoltHole>= [{x: 0.0, y: 0.0}], side = role.startsWith("Xleft") ? -1 : 1;
    if (role.startsWith("Xleft") || role.startsWith("Xright")) {
      final front = role.endsWith("Front");
      return [
        BoltedFace.clamped("pad", plane(footX(skeleton, front), side * footY(skeleton), footZ(skeleton), 1),
          zero, 4.0, 2, {size: "M3", drawn: false, washer: true}),
        front ? BoltedFace.clamped("lid", plane(242, side * lidY(skeleton), 222, -1), zero, 4.0, 2, {
          size: "M3",
          drawn: false,
          washer: true
        })
          : BoltedFace.through("lid", plane(rearLidCentre(skeleton), side * lidY(skeleton), 232, -1),
          rearLidHoles(skeleton), 4.0, 2, "M3", false)
      ];
    }
    if (role == "Xfront" || role == "Xrear") {
      final front = role == "Xfront";
      // Rear nuts are fitted on the bench. A flat AF5.5 spanner enters along
      // the open rear channel for service; no captive retention is assumed.
      return [for (wing in [-1, 1]) front
        ? BoltedFace.through("side" + wing, plane(242, wing * lidY(skeleton), 222, 1), zero, 4.0, 2, "M3",
        false)
        : BoltedFace.clamped("side" + wing, plane(rearLidCentre(skeleton), wing * lidY(skeleton), 232, 1),
        rearLidHoles(skeleton), 4.0, 2, {size: "M3", drawn: false, washer: true})];
    }
    if (role == "Xskirt") {
      return [for (x in [170.0, 350.0]) for (wing in [-1, 1])
        BoltedFace.clamped("tab" + x + "-" + wing, plane(x, wing * 100, 260, -1), zero, 5.0, 2, {
          size: "M4",
          drawn: false,
          washer: true
        })];
    }
    throw "Unknown X chip cover role: " + role;
  }
  public function toolHoles():Array<ManufacturingRoute.RouteHole> {
    if (role != "Xfront" && role != "Xrear") return [];
    final front = role == "Xfront";
    final z = front ? 224.0 : 234.0;
    return [for (side in [-1, 1]) {
      id: "tool-port" + side,
      kind: "bore",
      thread: null,
      diameter: materia.machine.standard.PanelHolePlug.HOLE,
      nominal: materia.machine.standard.PanelHolePlug.HOLE,
      fit: null,
      depth: materia.machine.standard.PanelHolePlug.PANEL,
      position: [footX(skeleton, front), side * footY(skeleton), z],
      direction: [0.0, 0, -1]
    }];
  }
  public static function coverage(skeleton:HobberSkeleton):Array<String> {
    final b = nutBounds(skeleton);
    final front = 20 + b.minX - 3;
    final rear = 115 + b.maxX + 3;
    final frontOverlap = front - (120 + 115);
    final rearOverlap = (386 + 20) - rear;
    if (frontOverlap < 10 || rearOverlap < 10) throw "X chip-shield end overlap is insufficient";
    return ['Chip shields: X end overlaps ${frontOverlap} / ${rearOverlap} mm over travel plus 5 mm overtravel; side flat overlap 6 mm (projected edge 10 mm). '
      + 'Z rail bellows are checked separately; offset-screw ingress remains unqualified. No channel drain declared: no fall or bore is modelled.'];
  }
  public static function nutBounds(skeleton:HobberSkeleton):materia.machine.assembly.PosedParts.PartBox {
    final drive = HobberDrives.x(skeleton);
    final block = HobberDrives.nutBlock(drive, materia.machine.motion.BallNut());
    final cache = PosedParts();
    final b = cache.box(block, HobberDrives.nutBlockPose(drive, materia.machine.motion.BallNut()));
    cache.close();
    return b;
  }
  /** 2 mm mild steel, rolled along the cover's length (machine X). */
  static function stock():SheetMaterial return SheetMaterial.fromDefinition(MaterialLibrary.require("mild-steel"),
    THICKNESS, 0);

  static inline final THICKNESS = 2.0;
  static inline final RADIUS = 2.0;

  /**
   * A sheet in the plane `z = top`, material below it (`z = top - 2`), from a polygon given for the right-hand part. Mirrored,
   * the polygon is reflected in y and reversed so it stays counter-clockwise: edge `i` of the right-hand polygon is then edge
   * `n - 2 - i` and runs the other way, so its start and end gaps swap.
   */
  static function sheet(b:DocumentBuilder, points:Array<Array<Float>>, top:Float, mirrored:Bool):{
    base:SheetFeature,
    edge:(Int) -> String
  } {
    final n = points.length;
    final corners = [for (p in points) Vector(p[0], mirrored ? -p[1] : p[1])];
    if (mirrored) corners.reverse();
    final base = b.label(b.sheetBase(b.label(b.polygonSketch(corners, topPlane(top)), "Outline"), stock()), "Blank");
    return {base: base, edge: i -> "sketch:e" + (mirrored ? (2 * n - 2 - i) % n : i)};
  }

  /** A flange on the right-hand polygon's edge `i`, its span cut back by `trim` along that edge. */
  static function flange(b:DocumentBuilder, from:SheetFeature, wall:Int, edge:String, leg:Float, up:Bool,
      ?trim:FlangeTrim):SheetEdgeFlangeFeature {
    final start = trim?.start ?? 0.0;
    final end = trim?.end ?? 0.0;
    final mirrored = trim?.mirrored ?? false;
    return b.sheetFlange(from, [SheetSelectedEdge(wall:, identity: edge)], leg,
      up ? Math.PI / 2 : -Math.PI / 2, RADIUS, {
        lengthSpec: Leg,
        position: BendOutside,
        offset: 0,
        gap1: mirrored ? end : start,
        gap2: mirrored ? start : end
      });
  }

  /** Side cover: a roof with an upstand on its outer edge, and a web down its inner edge to a foot on the drive seat. */
  static function side(skeleton:HobberSkeleton, b:DocumentBuilder, front:Bool, mirrored:Bool):Feature {
    final x0 = front ? 179.0 : 250.0;
    final x1 = front ? 279.0 : REAR_END;
    final roof = front ? 220.0 : 230.0;
    final top = front ? 228.0 : 242.0;
    final web = front ? 179.0 : 378.0;
    final inner = footY(skeleton) + 11;
    final s = sheet(b, [[x0, inner], [x1, inner], [x1, 66], [x0, 66]], roof + THICKNESS, mirrored);
    final upstand = b.label(flange(b, s.base, 1, s.edge(2), top - (roof + 4), true), "Upstand");
    final down = b.label(flange(b, upstand, 1, s.edge(0), roof - 2 - (footZ(skeleton) + 4), false, {
      start: web - x0,
      end: x1 - (web + 100),
      mirrored: mirrored
    }), "Web");
    return b.label(flange(b, down, down.wallIds()[0], "flange:tip", 10, true), "Foot");
  }

  /** The cover's top plane, where its blank is sketched (material below). */
  static function topPlane(z:Float):Plane return Plane(Vector(0, 0, z), Vector.X(), Vector.Z());

  /** Lid: the front one turns down over the skirt end; both carry the tool ports, cut in the blank. */
  static function lid(skeleton:HobberSkeleton, b:DocumentBuilder, front:Bool):Feature {
    final nut = nutBounds(skeleton);
    final end = 20 + nut.minX - 3;
    final start = 115 + nut.maxX + 3;
    final top = front ? 224.0 : 234.0;
    final body:SheetFeature = if (front) {
      final s = sheet(b, [[174, -65], [end, -65], [end, 65], [174, 65]], top, false);
      b.label(flange(b, s.base, 1, s.edge(3), 5, false), "Front lip");
    } else {
      sheet(b, [[start, -65], [REAR_END, -65], [REAR_END, 65], [start, 65]], top, false).base;
    }
    final ports = b.label(b.circlesSketch([for (y in [-footY(skeleton), footY(skeleton)]) Vector(footX(skeleton,
      front), y)], materia.machine.standard.PanelHolePlug.HOLE / 2,
      topPlane(top)), "Port circles");
    return b.label(b.sheetCut(body, ports, 1), "Tool ports");
  }

  /**
   * Skirt: a plate with lips down at both ends, the far one in three pieces either side of two notches, and along each side a
   * skirt down in three spans with two tabs between them that step up and out to the carriage receivers. The nut clearance is
   * cut in the blank.
   */
  static function skirt(skeleton:HobberSkeleton, b:DocumentBuilder):Feature {
    final spans = [124.0, 160, 180, 340, 360, 382];
    final notches = [-76.0, -73, -65, 65, 73, 76];
    final points = [for (x in spans) [x, -76.0]].concat([for (y in notches.slice(1, 5)) [382, y]])
      .concat([for (i in 0...spans.length) [spans[spans.length - 1 - i], 76.0]]);
    final s = sheet(b, points, 248, false);
    final n = points.length;
    var walls:SheetFeature = s.base;
    // Edges 0..4 run along y = -76 and 10..14 along y = +76 (even: skirt spans, odd: tabs); 5..9 are the far end, 15 the near end.
    for (i in [5, 7, 9, n - 1]) walls = b.label(flange(b, walls, 1, s.edge(i), 5.5, false), "End lip");
    for (i in [0, 2, 4, 10, 12, 14]) walls = b.label(flange(b, walls, 1, s.edge(i), 28, false), "Skirt");
    for (i in [1, 3, 11, 13]) {
      final riser = b.label(flange(b, walls, 1, s.edge(i), 6, true), "Tab riser");
      walls = b.label(flange(b, riser, riser.wallIds()[0], "flange:tip", 28, false), "Tab");
    }
    final nut = nutBounds(skeleton);
    final x0 = nut.minX - 3;
    final x1 = nut.maxX + 3;
    final y0 = nut.minY - 3;
    final y1 = nut.maxY + 3;
    final outline = b.label(b.polygonSketch([
      Vector(x0, y0),
      Vector(x1, y0),
      Vector(x1, y1),
      Vector(x0, y1)
    ], topPlane(248)),
      "Nut clearance outline");
    return b.label(b.sheetCut(walls, outline, 1), "Nut clearance");
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return switch role {
    case "XleftFront": side(skeleton, b, true, true);
    case "XrightFront": side(skeleton, b, true, false);
    case "XleftRear": side(skeleton, b, false, true);
    case "XrightRear": side(skeleton, b, false, false);
    case "Xfront": lid(skeleton, b, true);
    case "Xrear": lid(skeleton, b, false);
    case "Xskirt": skirt(skeleton, b);
    default: throw "unknown chip cover role";
  };
}
