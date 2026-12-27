import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;

/** Single-setup bearing-block exercise: a 608 seat, two blind fastening recesses and a rounded
 * contour pocket. The stock and target share a bottom-centred frame, in millimetres.
 */
class BearingBlock extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  /** Assumed minimum stock ligament between recesses and at the blank perimeter. */
  public static inline final MIN_WALL:Float = 3;
  public static inline final SEAT_DIAMETER:Float = 22;
  public static inline final SEAT_DEPTH:Float = 7;
  public static inline final COUNTERBORE_DIAMETER:Float = 10;
  public static inline final COUNTERBORE_DEPTH:Float = 5;
  public static inline final POCKET_DEPTH:Float = 3;
  public static inline final POCKET_RADIUS:Float = 3.5;
  public final seatY:Float;
  public final counterboreY:Float;
  public final counterboreX:Float;
  public final pocketWidth:Float;
  public final pocketDepth:Float;
  public final pocketY:Float;

  public function new(width:Float, depth:Float, height:Float) {
    if (width < 60 || depth < 60 || height <= SEAT_DEPTH) throw "Bearing-block stock is too small for its recesses";
    super('BEARING-BLOCK-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}',
      "608 bearing block, single-tool pocket exercise",
      "aluminium 6061",
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    counterboreY = -depth * 0.3;
    counterboreX = width / 3;
    pocketWidth = width / 5;
    pocketDepth = depth / 5;
    pocketY = -depth / 2 + MIN_WALL + pocketDepth / 2;
    seatY = 0;
    addFacet(new machinekit.component.ProcurementIntent(NotSupplied));
    if (seatY - SEAT_DIAMETER / 2 - pocketY - pocketDepth / 2
      < MIN_WALL) {
      throw "Bearing-block depth cannot leave its required recess walls";
    }
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var block = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "blank");
    if (detail == Envelope) return block;
    var tools:Array<Feature> = [
      b.label(b.cylinderZ(SEAT_DIAMETER / 2, height - SEAT_DEPTH, height + 1, 0, seatY), "bearing-seat")
    ];
    for (side in [-1, 1]) {
      tools.push(b.label(b.cylinderZ(COUNTERBORE_DIAMETER / 2,
        height - COUNTERBORE_DEPTH,
        height + 1,
        side * counterboreX,
        counterboreY),
        side < 0 ? "counterbore-left" : "counterbore-right"));
    }
    var bottom = height - POCKET_DEPTH, top = height + 1;
    var pieces:Array<Feature> = [
      b.boxBetween(-(pocketWidth / 2 - POCKET_RADIUS), pocketWidth / 2 - POCKET_RADIUS,
        pocketY - pocketDepth / 2, pocketY + pocketDepth / 2, bottom, top),
      b.boxBetween(-pocketWidth / 2, pocketWidth / 2,
        pocketY - (pocketDepth / 2 - POCKET_RADIUS), pocketY + (pocketDepth / 2 - POCKET_RADIUS), bottom, top)
    ];
    for (sx in [-1, 1]) {
      for (sy in [-1, 1]) {
        pieces.push(b.cylinderZ(POCKET_RADIUS,
          bottom,
          top,
          sx * (pocketWidth / 2 - POCKET_RADIUS),
          pocketY + sy * (pocketDepth / 2 - POCKET_RADIUS)));
      }
    }
    tools.push(b.label(b.unionAll(pieces), "contour-pocket"));
    return b.label(b.cutAll(block, tools), "Bearing block");
  }
  /** Closed-form removal, mm³, independent of the CAD booleans and stock simulation. */
  public function removedVolume():Float return Math.PI
    * (SEAT_DIAMETER * SEAT_DIAMETER / 4 * SEAT_DEPTH + 2 * COUNTERBORE_DIAMETER * COUNTERBORE_DIAMETER / 4
    * COUNTERBORE_DEPTH) + (pocketWidth * pocketDepth - (4 - Math.PI) * POCKET_RADIUS * POCKET_RADIUS) * POCKET_DEPTH;
}
