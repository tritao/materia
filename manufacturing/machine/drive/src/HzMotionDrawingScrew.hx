package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import std.thread.Once;

/** Required SFU1605/BK12 and SFU2005/BK15 machining, HZMotion Motor_Bracket.pdf p10.
 * A procurement/design requirement, not a purchased Vallder screw designation.
 * Shoulder-to-thread-end E1=36, coupling F1=15, M12x1 over S1=12.
 * BK12 has a 51 mm fixed end; BK15 has 64 mm (E1=44 + F1=20),
 * unlike the Vallder standard ends. Race roots are explicit study assumptions.
 */
class HzMotionDrawingScrew extends LeadScrew {
  public static inline final FIXED_END:Float = 51;
  public static inline final FLOAT_END:Float = 11;
  /** BK12 housing length (`ScrewSupportCatalog`); its screw-side face seats on the 51 mm shoulder. */
  public static inline final BK12_HOUSING:Float = 25;
  /** Screw end to the BK12 support centre on the standard fixed end. */
  public static inline final BK12_SUPPORT_CENTRE:Float = FIXED_END - BK12_HOUSING / 2;
  /** Width of the BF12 bearing (6000ZZ), seated on the 11 mm end's shoulder; the retaining ring is on the tip side. */
  public static inline final BF12_BEARING_WIDTH:Float = 8;
  /** Screw tip to the BF12 support centre on the standard floating end (shoulder at 11 mm, bearing 8 wide: 7 mm). */
  public static inline final BF12_SUPPORT_CENTRE:Float = FLOAT_END - BF12_BEARING_WIDTH / 2;
  static final recipe = Once<ComponentType>();
  public final fixedEnd:Float;
  public final floatingEnd:Float;
  /** Fixed end, shoulder to the thread run-out, for a profile. */
  public static function fixedEndFor(endProfile:String):Float return checked(endProfile) == "BK15" ? 64 : FIXED_END;
  /** Floating journal length from the screw end. */
  public static function floatingEndFor(endProfile:String):Float return checked(endProfile) == "BK15" ? 13 : FLOAT_END;
  /** Coupling journal diameter at the fixed end. */
  public static function couplingDiameterFor(endProfile:String):Float return checked(endProfile)
    == "BK15" ? 12.0 : 10.0;
  static function checked(endProfile:String):String {
    if ((switch endProfile {
      case "BK12" | "BK15": false;
      default: true;
    })) {
      throw "Unknown HZMotion screw end";
    }
    return endProfile;
  }
  public function new(length:Float = 400, public final endProfile:String = "BK12") {
    checked(endProfile);
    if (!Math.isFinite(length) || length < 150) throw "HZMotion screw must contain machined ends and nut travel";
    super(endProfile == "BK15" ? LeadScrewThread(Ball, 20, 5, 1, RightHand, 16) : BallScrew.race(),
      length,
      'HZMOTION-DRAWING-$endProfile-L${Dimension.format(length)}');
    fixedEnd = fixedEndFor(endProfile);
    floatingEnd = floatingEndFor(endProfile);
    // Bought ground from the maker's drawing (NJPE/HZMotion machined ends): the thread, length and end profile select the part.
    if (materia.machine.component.EngineeringMetadata.of(this) == null)
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.choice("family", '${thread.family}'),
      materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null,
        thread.screwDiameter),
      materia.machine.component.Procurement.ProcurementCodec.requirement("pitch", "mm", null, null, thread.pitch),
      materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length),
      materia.machine.component.Procurement.ProcurementCodec.choice("endProfile", endProfile)
    ]));
    addConnector("fixedShoulder", Mount, AssemblyFrames.axial(0, 0, fixedEnd));
    addConnector("floatingSeat", Axis, AssemblyFrames.axial(0, 0, length - floatingEnd));
  }
  /** The machined ends turned with the race; the M12x1 (M15x1) lock thread is drawn at its root, with no helical thread. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final l = totalLength;
    // HZMotion p10, BK15: F1=20, E1=44, S1=12, bearing 15, M15x1; its floating end follows the SFU20 standard 13 mm end.
    final sections = endProfile == "BK15" ? [
      {r: 6.0, z1: 20.0, name: "input"}, {r: 6.9, z1: 32.0, name: "relief"}, {
        r: 7.5,
        z1: 64.0,
        name: "journal"
      },
      {r: 10.0, z1: l - 13, name: "race"}, {r: 7.5, z1: l - 4, name: "neck"}, {r: 7.15, z1: l - 2.85, name: "groove"}, {
        r: 7.5,
        z1: l,
        name: "tip"
      }
    ] : [
      {
        r: 5.0,
        z1: 15.0,
        name: "input"
      }, {
        r: 5.4,
        z1: 27.0,
        name: "relief"
      }, {
        r: 6.0,
        z1: 51.0,
        name: "journal"
      },
      {r: 8.0, z1: l - 11, name: "race"}, {r: 5.0, z1: l - 3, name: "neck"}, {r: 4.8, z1: l - 1.85, name: "groove"}, {
        r: 5.0,
        z1: l,
        name: "tip"
      }
    ];
    return threadedRace(b, LeadScrew.turnedSections(sections).turned(b), detail);
  }

  override public function axialRigidityAt(z:Float):Float {
    if (!Math.isFinite(z) || z < 0 || z > totalLength) throw "Invalid HZ screw station";
    final coupling = endProfile == "BK15" ? 20.0 : 15.0;
    final journal = endProfile == "BK15" ? 32.0 : 27.0;
    final diameter = if (z < coupling)(if (endProfile
      == "BK15") 12.0 else 10.0) else if (z < journal)(if (endProfile == "BK15") 13.8 else 10.8) else if (z < fixedEnd)
      (if (endProfile
      == "BK15") 15.0 else 12.0) else if (z < totalLength - floatingEnd) thread.rootDiameter()
      else if (z >= totalLength - 4
      && z <= totalLength - 2.85 && endProfile == "BK15") 14.3 else if (endProfile == "BK15") 15.0 else 10.0;
    return LeadScrew.YOUNGS_MODULUS / 1e6 * Math.PI * diameter * diameter / 4;
  }
  override public function inputDiameter():Float return couplingDiameterFor(endProfile);
  override public function axialStiffness():Float return 1 / axialComplianceBetween(0, totalLength);
  override public function axialComplianceBetween(from:Float, to:Float):Float {
    if (!Math.isFinite(from + to) || Math.min(from,
      to) < 0 || Math.max(from, to) > totalLength) {
      throw "Invalid HZ screw compliance interval";
    }
    final points = endProfile == "BK15" ? [
      0.0,
      20,
      32,
      fixedEnd,
      totalLength - floatingEnd,
      totalLength - 4,
      totalLength - 2.85,
      totalLength
    ] : [
      0.0,
      15,
      27,
      fixedEnd,
      totalLength - floatingEnd,
      totalLength - 3,
      totalLength - 1.85,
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
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.hzmotion-bk12-screw-end-study",
      [P.length("length", 400), P.choice("endProfile", ["BK12", "BK15"], "BK12")],
      v -> HzMotionDrawingScrew(v.number("length"), v.token("endProfile")))
      .numbered(v -> 'HZMOTION-DRAWING-${v.token("endProfile")}-L${Dimension.format(v.number("length"))}'));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("length",
    totalLength).setToken("endProfile",
    endProfile).setToken("material",
    materialSpec());
}
