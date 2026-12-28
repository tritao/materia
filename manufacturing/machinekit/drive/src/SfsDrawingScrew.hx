package machinekit.motion;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;

/** An SFS ground screw with ends machined for Vallder BK25/BF25 supports (to order). Lengths come from the audited
 * support datums (`VallderSupportSeats`): the fixed journal runs from the race shoulder on the BK25's rear sleeve to its
 * retaining-nut seat, then the lock thread and the coupling end; the floating journal carries the BF25 bearing with a
 * retaining-ring groove beyond it. Diameters of the coupling end, lock thread and ring groove are stated assumptions.
 */
class SfsDrawingScrew extends LeadScrew {
  public static inline final COUPLING_DIAMETER:Float = 20;
  public static inline final COUPLING_LENGTH:Float = 40;
  /** M25 x 1.5 lock thread, root envelope, and its relief. */
  public static inline final LOCK_LENGTH:Float = 22;
  public static inline final LOCK_ROOT:Float = 23.4;
  /** Floating journal beyond the bearing and the ring groove. */
  public static inline final FLOAT_MARGIN:Float = 5;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final journalDiameter:Float;
  /** Screw top to the race shoulder; screw bottom to the race end. */
  public final fixedEnd:Float;
  public final floatingEnd:Float;
  /** Screw bottom to the floating bearing centre. */
  public final floatingBearing:Float;
  public function new(public final model:String = "BSC-AAM-SFSR-032-32", length:Float = 800) {
    final n = SfsFamilyData.nut(model);
    final bk = VallderSupportData.get("BK25");
    journalDiameter = bk.bore;
    final journal = VallderSupportSeats.datum("BK25", "retainingNutSeat") - VallderSupportSeats.datum("BK25",
      "raceShoulder");
    final bearing = VallderSupportSeats.datum("BF25", "bearingBack") - VallderSupportSeats.datum("BF25",
      "bearingFront");
    fixedEnd = COUPLING_LENGTH + LOCK_LENGTH + journal;
    floatingBearing = FLOAT_MARGIN + bearing / 2;
    floatingEnd = FLOAT_MARGIN + bearing + FLOAT_MARGIN;
    if (!Math.isFinite(length) || length <= fixedEnd + floatingEnd + n.length
      || length > 4000) {
      throw "SFS screw length must contain its ends and nut";
    }
    if (journalDiameter >= n.diameter - n.ball) throw "BK25 journal must step down from the race";
    super(LeadScrewThread(Ball, n.diameter, n.lead, 1, RightHand, n.diameter - n.ball), length,
      "SFS-DRAWING-" + model + "-BK25-L" + Dimension.format(length));
    addConnector("raceShoulder", Mount, materia.assembly.AssemblyFrames.axial(0, 0, fixedEnd));
    addConnector("floatingSeat", Axis, materia.assembly.AssemblyFrames.axial(0, 0, length - floatingBearing));
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final journal = journalDiameter / 2;
    final l = totalLength;
    final ring = l - FLOAT_MARGIN;
    return b.label(LeadScrew.turnedSections([
      {r: COUPLING_DIAMETER / 2, z1: COUPLING_LENGTH, name: "coupling-end"},
      {r: LOCK_ROOT / 2, z1: COUPLING_LENGTH + LOCK_LENGTH, name: "lock-thread-root"},
      {r: journal, z1: fixedEnd, name: "fixed-journal"},
      {r: thread.screwDiameter / 2, z1: l - floatingEnd, name: "race"},
      {r: journal, z1: ring + 1.2, name: "floating-journal"},
      {r: journal - 0.6, z1: ring + 2.4, name: "ring-groove"},
      {r: journal, z1: l, name: "tip"}
    ]).turned(b), "Turned screw");
  }
  public static function drawingRecipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.sfs-drawing-screw", [
      P.choice("model", SfsFamilyData.models(), "BSC-AAM-SFSR-032-32"),
      P.length("length", 800)
    ],
      v -> SfsDrawingScrew(v.token("model"), v.number("length")))
      .numbered(v -> "SFS-DRAWING-" + v.token("model") + "-BK25-L" + Dimension.format(v.number("length"))));
  }
  override public function componentType():Null<ComponentType> return drawingRecipeType();
  override public function values():ComponentValues return ComponentValues().setToken("model",
    model).setNumber("length", totalLength).setToken("material", materialSpec());
}
