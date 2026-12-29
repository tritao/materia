package materia.machine.motion;

import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Generic SFU1605 screw. Race root and efficiency are assumed reference values.
 * The shaft, support critical speed and transmission use the same screw model as sliding screws.
 */
class BallScrew extends LeadScrew {
  /* Assumed machined bearing journals, shared by support and coupling placement. */
  /** Assumed SFU1605 race root; not a formula for other nominal sizes. */
  public static inline final RACE_ROOT_DIAMETER:Float = 13;
  public static function race():LeadScrewThread return LeadScrewThread(Ball,
    16,
    5,
    1,
    RightHand,
    RACE_ROOT_DIAMETER);
  public static inline final JOURNAL_DIAMETER:Float = 12;
  public static inline final JOURNAL_LENGTH:Float = 25;
  public static inline final INPUT_JOURNAL_LENGTH:Float = 50;
  /** Length of the floating-end journal (`JOURNAL_LENGTH` unless the drawing's standard 11 mm end is used). */
  public final outputJournalLength:Float;
  /** Procurement requirement only; ground does not certify a lead-error grade. */
  public final ground:Bool;
  public function new(length:Float, public final inputJournalLength:Float = INPUT_JOURNAL_LENGTH, ground:Bool = false,
      outputJournalLength:Float = JOURNAL_LENGTH) {
    super(race(), length);
    this.ground = ground;
    this.outputJournalLength = outputJournalLength;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    if (!Math.isFinite(inputJournalLength)
      || inputJournalLength < JOURNAL_LENGTH) {
      throw "Input journal must accommodate its bearing seat";
    }
    if (!Math.isFinite(outputJournalLength) || outputJournalLength <= 0) throw "Floating journal must have a length";
    if (length <= inputJournalLength + outputJournalLength) throw "Ball screw needs a race between its journals";
    addConnector("retainer", Mount, materia.assembly.AssemblyFrames.axial(0, 0, BallScrewRetainer.STATION));
  }

  override public function axialRigidityAt(position:Float):Float {
    if (position >= inputJournalLength
      && position <= totalLength - outputJournalLength) {
      return super.axialRigidityAt(position);
    }
    return LeadScrew.YOUNGS_MODULUS / 1e6 * Math.PI * JOURNAL_DIAMETER * JOURNAL_DIAMETER / 4.0;
  }

  override public function axialComplianceBetween(from:Float, to:Float):Float {
    if (!Math.isFinite(from) || !Math.isFinite(to) || Math.min(from,
      to) < 0 || Math.max(from, to) > totalLength) {
      throw "Axial load path must lie on the ball screw shaft";
    }
    final low = Math.min(from, to);
    final high = Math.max(from, to);
    var compliance = 0.0;
    final boundaries = [0.0, inputJournalLength, totalLength - outputJournalLength, totalLength];
    for (index in 0...3) {
      final a = Math.max(low, boundaries[index]);
      final b = Math.min(high, boundaries[index + 1]);
      if (b > a) compliance += (b - a) / axialRigidityAt((a + b) * 0.5);
    }
    return compliance;
  }

  /**
   * The race between turned reference journals, one half-section: the input journal chamfered and relieved at the race, the output
   * journal with its retaining-ring groove. The stiffness model keeps the journals' nominal section, which is the envelope.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:materia.machine.component.ComponentDetail):Null<materia.cad.parametric.Feature> {
    final j = JOURNAL_DIAMETER / 2;
    final input = inputJournalLength;
    final output = totalLength - outputJournalLength;
    final end = totalLength;
    final race = thread.screwDiameter / 2;
    if (detail == Envelope) {
      return threadedRace(b, LeadScrew.turnedSections([
        {r: j, z1: input, name: "input-journal"},
        {r: race, z1: output,
          name: "race"},
        {r: j, z1: end, name: "output-journal"}
      ]).turned(b), detail);
    }
    final section = materia.cad.parametric.recording.Outline(0, 0).line(5.4, 0).line(6.0, 0.6).to("input-journal", 6.0,
      input - 1.2).line(5.7, input - 0.8)
      .line(5.7, input).line(race, input).to("race", race, output).line(5.7, output).line(5.7, output + 0.8).line(6.0,
      output + 1.2)
      .to("output-journal", 6.0, end - 4.2).line(5.6, end - 4.2).to("ring-groove", 5.6, end - 3.2).line(6.0,
      end - 3.2).line(6.0, end - 0.6)
      .line(5.4, end).line(0, end).close();
    return threadedRace(b, section.turned(b), detail);
  }

  public function retainer():BallScrewRetainer return BallScrewRetainer();

  public static function sfu1605(length:Float):BallScrew return BallScrew(length);

  static final ballRecipe = Once<ComponentType>();
  public static function ballRecipeType():ComponentType {
    return ballRecipe.get(() -> ComponentType("machinekit.motion.ball-screw",
      [
        ComponentRecipeSupport.length("length", 400),
        ComponentRecipeSupport.length("inputJournalLength", INPUT_JOURNAL_LENGTH),
        ComponentRecipeSupport.flag("ground", false),
        ComponentRecipeSupport.length("outputJournalLength", JOURNAL_LENGTH)
      ],
      v -> BallScrew(v.number("length"), v.number("inputJournalLength"), v.boolean("ground"),
      v.number("outputJournalLength")))
      .numbered(v -> 'SFU1605-L${Dimension.format(v.number("length"))}-J${Dimension.format(v.number("inputJournalLength"))}-'
      + (v.number("outputJournalLength") == JOURNAL_LENGTH
      ? "" : 'F${Dimension.format(v.number("outputJournalLength"))}-')
      + (v.boolean("ground") ? "GROUND" : "UNSPEC")).procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null, 16),
        materia.machine.component.Procurement.ProcurementCodec.requirement("lead", "mm", null, null, 5),
        materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null,
          v.number("length")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("inputJournalLength", "mm", null, null,
          v.number("inputJournalLength")),
        materia.machine.component.Procurement.ProcurementCodec.choice("ground", v.boolean("ground") ? "true" : "false")
      ].concat(v.number("outputJournalLength") == JOURNAL_LENGTH ? [] : [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outputJournalLength", "mm", null, null,
          v.number("outputJournalLength"))
      ])));
  }
  override public function componentType():Null<ComponentType> return ballRecipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("length",
    totalLength).setNumber("inputJournalLength",
    inputJournalLength).setNumber("outputJournalLength",
    outputJournalLength).setBoolean("ground",
    ground).setToken("material",
    materialSpec());
}
