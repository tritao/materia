package hobber;

import materia.cad.modeling.Vector;
import materia.cad.modeling.Plane;
import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.structural.GroundStock;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.thread.Once;

/**
 * GE-X-carriage: the ground steel deck the column stands on, riding four HGH25 blocks. Recorded in its own frame (the deck's
 * underside, centred between the X rails and along the deck: `HobberSkeleton.xCarriageSeat`), so its history reads as its
 * steps and its interfaces are expressed in that frame. Owns its stock, interfaces and manufacturing route.
 */
class HobberXCarriage extends HobberMadePart {
  static final carriageRecipe = Once<ComponentType>();

  /**
   * Its own recipe. Every dimension comes from the skeleton or from stock, so its inputs are the machine's layout inputs
   * (`HobberSkeleton.layoutInputs`): editing one on the carriage restages the whole machine. A carriage of another layout
   * is numbered apart.
   */
  public static function carriageType():ComponentType return carriageRecipe.get(() -> ComponentType("machinekit.hobbing.x-carriage",
    HobberSkeleton.layoutInputs(), v -> HobberXCarriage(HobberSkeleton.withInputs(v)), false,
    {materialEditable: false}).versioned(2)
    .numbered(v -> partNumber(HobberSkeleton.withInputs(v)))
    .procured(_ -> Make("steel fabrication and machining"))
    .requiring(v -> route(HobberSkeleton.withInputs(v)).requirements()));

  /** The carriage's part number for `skeleton`: the reference machine's, or that with a digest of the layout. */
  static function partNumber(skeleton:HobberSkeleton):String {
    final key = skeleton.key();
    if (key == "reference") return "HOBBER-GE-X-CARRIAGE";
    final digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key)).toHex();
    return "HOBBER-GE-X-CARRIAGE-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(8)).toUpperCase();
  }

  /** The layout this carriage is made for. */
  public final skeleton:HobberSkeleton;
  /** One joint declaration also reserves its source drilling before cast-anchor
   * selection. Anchor hardware must never be selected through a service thread. */
  public static function columnSoleFace(skeleton:HobberSkeleton, pad:hobber.HobberSkeleton.ColumnSolePad):BoltedFace {
    final cx = (pad.x0 + pad.x1) / 2;
    final cy = (pad.y0 + pad.y1) / 2;
    return columnSoleFaceAt(pad,
      BoltedFace.frameOf({x: cx, y: cy, z: xCarriageTop(skeleton)}, {x: 0, y: 0, z: -1}, {
        x: 1,
        y: 0,
        z: 0
      }));
  }

  /** The sole pad's clamped face at `frame` (origin at the pad centre on the deck top, +Z down into the deck). */
  public static function columnSoleFaceAt(pad:hobber.HobberSkeleton.ColumnSolePad, frame:AssemblyFrame):BoltedFace {
    final cx = (pad.x0 + pad.x1) / 2;
    final cy = (pad.y0 + pad.y1) / 2;
    return BoltedFace.clamped("column-sole-" + pad.id, frame,
      [for (x in pad.boltXs) {x: x - cx, y: cy - pad.boltY}],
      9.0, 11.0, {size: "M8", recess: {diameter: 15.0, depth: 9.0}, drawn: false});
  }
  /** Material under the heads of the guide-block screws (the pocket is cut from the far face), mm: M6 into a 20 mm deck, M4 into the 13 and 12 mm plates. */
  public static inline final X_BLOCK_SOLE = 10.0;
  public static function xGuideOriginZ(skeleton:HobberSkeleton):Float return skeleton.heights().xGuideOriginZ
    - skeleton.workDatumZ;
  public static function xGuideSpec():materia.machine.motion.LinearRailProfile.LinearRailProfileSpec {
    final spec = materia.machine.motion.LinearRailSystem.catalog().get("HGH25CA");
    if (spec == null) throw "X guide specification unavailable";
    return spec;
  }
  public static function xCarriageBottom(skeleton:HobberSkeleton):Float return skeleton.heights().xCarriageBottomZ
    - skeleton.workDatumZ;
  public static function xCarriageTop(skeleton:HobberSkeleton):Float return skeleton.heights().xCarriageTopZ
    - skeleton.workDatumZ;
  /** Half the carriage width for `skeleton`: out from the outermost guide-block bolt by its edge/head wall requirement, in
   * 10 mm full-width stock increments. */
  public static function xCarriageHalfWidth(skeleton:HobberSkeleton):Float {
    final block = materia.machine.motion.LinearRailBlock.metric("HGH25CA");
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(block.spec.blockMountThread);
    final edge = materia.machine.assembly.JointFasteners.requiredEdgeRadius(screw.diameter, screw.headDiameter + 2);
    return Math.ceil((skeleton.bedRailCentre + block.spec.blockHoleSpacingAcross / 2 + edge) / 5) * 5;
  }
  public function new(skeleton:HobberSkeleton) {
    super("GE-X-carriage", skeleton.inputs());
    this.skeleton = skeleton;
    finish(true);
  }
  override public function componentType():Null<ComponentType> return carriageType();

  /** Part datum frame to this carriage's own frame. */
  function fromDatum():AssemblyFrame return F.inverse(skeleton.xCarriageSeat());

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    var plate:Null<materia.cad.parametric.Feature> = null;
    b.group("Stock", () -> {
      final length = b.length("plate.length",
        skeleton.columnRear - skeleton.xDeckFront).derivedBy("X deck front to column rear (skeleton)");
      b.length("plate.halfWidth", xCarriageHalfWidth(skeleton))
        .derivedBy("rail centre + block bolt spacing / 2 + bolt edge distance, rounded up to 5 mm");
      final width = b.expression("plate.width", materia.cad.parametric.ParameterKind.Length, "mm",
        "2 * plate.halfWidth");
      final thickness = b.length("plate.thickness",
        skeleton.xCarriageThickness).derivedBy("the layout's carriage thickness (skeleton)");
      plate = b.label(b.block(length, width, thickness), "Ground plate");
    });
    // Open at the front (it starts 5 mm ahead of the deck), 80 mm into the deck and 300 mm wide: clears the hob and work.
    final front = -(skeleton.columnRear - skeleton.xDeckFront) / 2;
    final window = b.boxBetween(front - 5, front + 80, -150, 150, -1, skeleton.xCarriageThickness + 1);
    if (plate == null) throw "X carriage stock was not created";
    final body = b.label(b.cutAll(plate, [window], ["front window"]), "Front window");
    // The carriage's own interfaces, in its frame: the four guide-block lands under it and the column's sole pads on top.
    final seat = skeleton.xCarriageSeat();
    for (side in [-1, 1]) {
      for (row in [skeleton.xBlockFront, skeleton.xBlockRear]) {
        b.datum(blockId(side, row),
          Plane(Vector(row - seat.x, side * skeleton.bedRailCentre, 0), Vector.X(), Vector.Z()));
      }
    }
    for (pad in skeleton.columnSolePads()) {
      b.datum("column-sole-" + pad.id, Plane(Vector((pad.x0 + pad.x1) / 2 - seat.x, (pad.y0 + pad.y1) / 2,
        skeleton.xCarriageThickness),
        Vector.X(), Vector(0, 0, -1)));
    }
    // Where the other parts mate with it: the nut block, the chip covers, the Z bellows and the ribs.
    final toOwn = fromDatum();
    for (face in matingFaces()) HobberRecording.datum(b, "face:" + face.id, F.compose(toOwn, face.frame));
    for (pins in matingPins()) HobberRecording.datum(b, "pins:" + pins.id, F.compose(toOwn, pins.frame));
    return body;
  }
  override public function machinable():Bool return true;
  /** The dowels other parts locate on the carriage (nut block, ribs), as their helpers give them in the part datum frame. */
  function matingPins():Array<PinnedFace> {
    final pins = [HobberDriveBar.nutBlockPins(HobberDrives.x(skeleton), [0.0, 0, 0])];
    for (role in HobberCarriageRib.ROLES) {
      final rib = HobberCarriageRib(skeleton, ComponentValues().setToken("role", role));
      pins.push(PinnedFace("rib-" + role, rib.interfaceFrame(1),
        [for (x in rib.pinXs()) {x: x - 263, y: 0.0}], 4, 8));
    }
    return pins;
  }

  /** The faces other parts bolt to the carriage (nut block, chip covers, Z bellows, ribs), in the part datum frame. */
  function matingFaces():Array<BoltedFace> {
    var faces:Array<BoltedFace> = [HobberDriveBar.nutBlockFace(HobberDrives.x(skeleton),
      skeleton.xCarriageThickness, [
        0.0,
        0,
        0
      ])];
    faces = faces.concat(HobberChipCover.carriageReceivers()).concat(skeleton.zBellowsDeckReceivers());
    // The X scale head's two M4 enter from the seat side (below, before the carriage is set on the rails) and thread into the rib's underside.
    for (role in HobberCarriageRib.ROLES) {
      final rib = HobberCarriageRib(skeleton, ComponentValues().setToken("role", role));
      final b = rib.band();
      faces.push(BoltedFace.drilledToSuit("rib-" + role, rib.interfaceFrame(1), 246, b.high - b.low, 15, 20, {
        material: BoltedFace.ThreadMaterial.Steel,
        size: rib.boltSize()
      }));
    }
    return faces;
  }

  /** Every dowel set at its recorded datum. */
  override public function pinnedFaces():Array<PinnedFace> return [for (pins in matingPins())
    pins.at(recordedDatum("pins:" + pins.id))];
  override public function holes():Array<materia.machine.component.ManufacturingRoute.RouteHole> return {derivedRouteHoles();
  };
  override public function manufacturingRoute():Null<ManufacturingRoute> return route(skeleton);

  static function route(skeleton:HobberSkeleton):ManufacturingRoute return {ManufacturingRoute.groundStock(GroundStock.plate(GroundStock.STEEL,
    skeleton.xCarriageThickness), [
      {
        name: "inspect/select ground stock or finish-grind four block lands in one setup to0.01 mm; no replicated pads",
        tolerance: 0.01,
        roughnessRa: 1.6
      },
      {name: "column sole seat and rib bond lands", tolerance: 0.02, roughnessRa: 1.6}
    ]);
  };
  function blockId(side:Int,
      row:Float):String return "block" + (side < 0 ? "L" : "R") + (row == skeleton.xBlockFront ? "1" : "2");

  /**
   * The carriage's bolted faces, each at a datum its recording declares: its own (block lands, sole pads), then the faces
   * other parts bolt to it (their holes and roles from those parts' helpers).
   */
  override public function fasteningFaces():Array<BoltedFace> {
    final own:Array<BoltedFace> = [];
    final block = materia.machine.motion.LinearRailBlock.metric("HGH25CA",
      materia.machine.motion.LinearRailBlock.SUPPLIER);
    for (side in [-1, 1]) {
      for (row in [skeleton.xBlockFront, skeleton.xBlockRear]) {
        own.push(HobberPartGeometry.blockFaceAt(blockId(side, row), recordedDatum(blockId(side, row)), block, 20,
          X_BLOCK_SOLE));
      }
    }
    for (pad in skeleton.columnSolePads()) own.push(columnSoleFaceAt(pad, recordedDatum("column-sole-" + pad.id)));
    return own.concat([for (face in matingFaces()) face.at(recordedDatum("face:" + face.id))]);
  }
}
