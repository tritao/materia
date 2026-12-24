package machinekit.motion;
import cadkit.modeling.Part;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;

/** An SFS ground screw with ends machined for Vallder BK25/BF25 supports (to order). Lengths come from the audited
 * support datums (`VallderSupportSeats`): the fixed journal runs from the race shoulder on the BK25's rear sleeve to its
 * retaining-nut seat, then the lock thread and the coupling end; the floating journal carries the BF25 bearing with a
 * retaining-ring groove beyond it. Diameters of the coupling end, lock thread and ring groove are stated assumptions.
 */
class SfsDrawingScrew extends LeadScrew {
  public static inline var COUPLING_DIAMETER:Float = 20;
  public static inline var COUPLING_LENGTH:Float = 40;
  /** M25 x 1.5 lock thread, root envelope, and its relief. */
  public static inline var LOCK_LENGTH:Float = 22;
  public static inline var LOCK_ROOT:Float = 23.4;
  /** Floating journal beyond the bearing and the ring groove. */
  public static inline var FLOAT_MARGIN:Float = 5;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final model:String;
  public final journalDiameter:Float;
  /** Screw top to the race shoulder; screw bottom to the race end. */
  public final fixedEnd:Float;
  public final floatingEnd:Float;
  /** Screw bottom to the floating bearing centre. */
  public final floatingBearing:Float;
  public function new(model:String = "BSC-AAM-SFSR-032-32", length:Float = 800) {
    var n = SfsFamilyData.nut(model), bk = VallderSupportData.get("BK25");
    journalDiameter = bk.bore;
    var journal = VallderSupportSeats.datum("BK25", "retainingNutSeat") - VallderSupportSeats.datum("BK25",
      "raceShoulder");
    var bearing = VallderSupportSeats.datum("BF25", "bearingBack") - VallderSupportSeats.datum("BF25", "bearingFront");
    fixedEnd = COUPLING_LENGTH + LOCK_LENGTH + journal;
    floatingBearing = FLOAT_MARGIN + bearing / 2;
    floatingEnd = FLOAT_MARGIN + bearing + FLOAT_MARGIN;
    if (!Math.isFinite(length) || length <= fixedEnd + floatingEnd + n.length
      || length > 4000) throw "SFS screw length must contain its ends and nut";
    if (journalDiameter >= n.diameter - n.ball) throw "BK25 journal must step down from the race";
    super(new LeadScrewThread(Ball, n.diameter, n.lead, 1, RightHand, n.diameter - n.ball), length,
      "SFS-DRAWING-" + model + "-BK25-L" + Dimension.format(length));
    this.model = model;
    addConnector("raceShoulder", Mount, materia.assembly.AssemblyFrames.axial(0, 0, fixedEnd));
    addConnector("floatingSeat", Axis, materia.assembly.AssemblyFrames.axial(0, 0, length - floatingBearing));
  }
  override public function geometry(detail:ComponentDetail = Preview):Part {
    var d = journalDiameter, l = totalLength, ring = FLOAT_MARGIN;
    return Solids.union([
      Solids.named(Part.cylinderSpan(COUPLING_DIAMETER / 2, 0, COUPLING_LENGTH), "coupling-end"),
      Solids.named(Part.cylinderSpan(LOCK_ROOT / 2, COUPLING_LENGTH, COUPLING_LENGTH + LOCK_LENGTH),
        "lock-thread-root"),
      Solids.named(Part.cylinderSpan(d / 2, COUPLING_LENGTH + LOCK_LENGTH, fixedEnd), "fixed-journal"),
      Solids.named(Part.cylinderSpan(thread.screwDiameter / 2, fixedEnd, l - floatingEnd), "race"),
      Solids.named(Part.cylinderSpan(d / 2, l - floatingEnd, l - ring + 1.2), "floating-journal"),
      Solids.named(Part.cylinderSpan(d / 2 - 0.6, l - ring + 1.2, l - ring + 2.4), "ring-groove"),
      Solids.named(Part.cylinderSpan(d / 2, l - ring + 2.4, l), "tip")
    ]);
  }
  public static function drawingRecipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.sfs-drawing-screw", [
      P.choice("model", SfsFamilyData.models(), "BSC-AAM-SFSR-032-32"),
      P.length("length", 800)
    ],
      v -> new SfsDrawingScrew(v.token("model"), v.number("length")))
      .numbered(v -> "SFS-DRAWING-" + v.token("model") + "-BK25-L" + Dimension.format(v.number("length"))));
  }
  override public function componentType():Null<ComponentType> return drawingRecipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("model",
    model).setNumber("length", totalLength).setToken("material", materialSpec());
}
