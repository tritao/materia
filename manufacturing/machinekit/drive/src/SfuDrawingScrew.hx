package machinekit.motion;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import materia.assembly.AssemblyFrames;

/** A rolled SFU ball screw with Vallder's published standard ends (SFU1605, and the SFU20/SFU25 ends shared by
 * their 5/10 mm lead variants): coupling end, lock thread, fixed journal, race, floating journal and ring groove.
 * Semantic race; root envelope for the lock thread. Small chamfers/fillets omitted.
 * Root diameter is an explicit engineering assumption. Catalogue end option, not custom machining.
 */
class SfuDrawingScrew extends LeadScrew {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public static function models():Array<String> return [
    "SFU1605",
    "SFU1610",
    "SFU2005",
    "SFU2010",
    "SFU2505",
    "SFU2510"
  ];
  public final fixedEnd:Float;
  public final floatingEnd:Float;
  public final couplingDiameter:Float;
  public final couplingLength:Float;
  public final journalDiameter:Float;
  /** The floating end's journal, which may be smaller than the fixed one (SFU1605: 10 mm for BF12 against 12 mm for BK12). */
  public final floatingJournalDiameter:Float;
  public final journalStart:Float;
  public final grooveStart:Float;
  public final grooveDepth:Float;
  public function new(public final model:String = "SFU2005", length:Float = 500, raceRootDiameter:Float = 0) {
    if (!models().contains(model)) throw "Unknown drawing screw: " + model;
    final s = SfuFamilyData.nut(model);
    final ends = SfuFamilyData.ends(model);
    final end = ends.fixedEnd;
    final floatEnd = ends.floatingEnd;
    if (!Math.isFinite(length) || length <= end + floatEnd + s.length
      || length > 4000) {
      throw "SFU length must contain its standard ends and selected nut";
    }
    super(LeadScrewThread(Ball, s.diameter, s.pitch, 1, RightHand, raceRootDiameter),
      length,
      "SFU-DRAWING-" + model + "-L" + Dimension.format(length));
    fixedEnd = end;
    floatingEnd = floatEnd;
    couplingDiameter = ends.couplingDiameter;
    couplingLength = ends.couplingLength;
    journalDiameter = ends.journalDiameter;
    floatingJournalDiameter = ends.floatingJournalDiameter;
    journalStart = ends.couplingLength + ends.threadReliefLength;
    grooveStart = length - floatEnd + ends.ringSeatLength;
    grooveDepth = ends.grooveDepth;
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("raceStart", Mount, AssemblyFrames.axial(0, 0, fixedEnd));
    addConnector("fixedJournalStart", Axis, AssemblyFrames.axial(0, 0, journalStart));
    addConnector("floatingSeat", Axis, AssemblyFrames.axial(0, 0, length - floatingEnd));
    addConnector("outputRing", Mount, AssemblyFrames.axial(0, 0, grooveStart + 1.15 / 2));
  }
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final d = journalDiameter;
    final l = totalLength;
    final floating = floatingJournalDiameter / 2;
    return threadedRace(b, LeadScrew.turnedSections([
      {r: couplingDiameter / 2, z1: couplingLength, name: "coupling-end"},
      {r: (d - 1.2) / 2, z1: journalStart - 2, name: "lock-thread-root"},
      {r: (d - 2) / 2, z1: journalStart, name: "relief"},
      {r: d / 2, z1: fixedEnd, name: "fixed-journal"},
      {r: thread.screwDiameter / 2, z1: l - floatingEnd, name: "race"},
      {r: floating, z1: grooveStart, name: "floating-journal"},
      {r: floating - grooveDepth, z1: grooveStart + 1.15, name: "ring-groove"},
      {r: floating, z1: l, name: "tip"}
    ]).turned(b), detail);
  }
  override public function inputDiameter():Float return couplingDiameter;
  override public function axialStiffness():Float return 1 / axialComplianceBetween(0, totalLength);
  override public function axialRigidityAt(z:Float):Float {
    if (!Math.isFinite(z) || z < 0 || z > totalLength) throw "Invalid SFU shaft station";
    final d = if (z < couplingLength) couplingDiameter else if (z < journalStart - 2) journalDiameter
      - 1.2 else if (z < journalStart) journalDiameter - 2 else if (z < fixedEnd) journalDiameter
      else if (z < totalLength - floatingEnd) thread.rootDiameter() else if (z
      >= grooveStart && z <= grooveStart + 1.15) floatingJournalDiameter - 2 * grooveDepth else floatingJournalDiameter;
    return LeadScrew.YOUNGS_MODULUS / 1e6 * Math.PI * d * d / 4;
  }
  override public function axialComplianceBetween(from:Float, to:Float):Float {
    if (!Math.isFinite(from + to) || Math.min(from,
      to) < 0 || Math.max(from, to) > totalLength) {
      throw "Invalid SFU compliance interval";
    }
    final points = [
      0.0,
      couplingLength,
      journalStart - 2,
      journalStart,
      fixedEnd,
      totalLength - floatingEnd,
      grooveStart,
      grooveStart + 1.15,
      totalLength
    ];
    var sum = 0.0;
    for (i in 0...points.length - 1) {
      final a = Math.max(Math.min(from, to), points[i]);
      final b = Math.min(Math.max(from, to), points[i + 1]);
      if (b > a) sum += (b - a) / axialRigidityAt((a + b) / 2);
    }
    return sum;
  }
  public static function drawingRecipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.sfu-drawing-screw",
      [P.choice("model", models(), "SFU2005"), P.length("length", 500), P.length("raceRootDiameter", 16)],
      v -> SfuDrawingScrew(v.token("model"), v.number("length"), v.number("raceRootDiameter")))
      .numbered(v -> v.token("model") + "-DRAWING-L" + Dimension.format(v.number("length"))
      + "-R" + Dimension.format(v.number("raceRootDiameter")))
      .procured(_ -> Buy(null, null, null)).requiringInputs(["model", "length", "raceRootDiameter"]));
  }
  override public function componentType():Null<ComponentType> return drawingRecipeType();
  override public function values():ComponentValues return ComponentValues().setToken("model",
    model).setNumber("length",
    totalLength).setNumber("raceRootDiameter",
    thread.rootDiameter()).setToken("material",
    materialSpec());
}
