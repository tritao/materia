package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.spatial.Millimetres;
import std.thread.Once;

/** Nominal cylindrical envelope of a lead screw. The thread is semantic and shared with its nut;
 * the flank profile, reliefs and machined ends are not generated.
 */
class LeadScrew extends MachineComponent {
  /** It spins about its own +Z, along which it is built. */
  override public function spinAxis():Null<materia.assembly.AssemblyRecord.AssemblyFrame>
    return AssemblyFrames.identity();
  /** A screw lies along its axis (+Z), whatever its length. */
  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .component.ComponentView
    .lengthAlongZ();

  /** The damping of a steel screw drive, as a ratio of critical damping (assumed: a ball screw shaft rings a little). */
  public static inline final ASSUMED_DAMPING_RATIO:Float = 0.03;

  /** Resolve the coupling from these parts. */
  public static function relation(screw:LeadScrew,
      nut:LeadScrewNut, alignment:Float):materia.machine.motion.transmission.TransmissionRelation {
    if (screw.thread.designation != nut.thread.designation) {
      throw materia.machine
        .motion
        .transmission.TransmissionDesignError("Lead screw and nut threads differ; update the nut to match the screw");
    }
    // Assembly travel is in millimetres, so this field carries N/mm.
    // AssemblySimulationBridge converts it to N/m with the joint's length scale.
    final result =
      materia.machine.motion.transmission.TransmissionRelation(2 * Math.PI * alignment / screw.thread.signedLead(),
      nut.efficiency(),
      screw.thread.family == Ball ? screw.supportedStiffness(nut) : null,
      nut.backlash(),
      nut.drag());
    result.setBasis("stiffness",
      materia.material.ValueBasis.Assumed,
      screw.thread.family == Ball ? "ball screw drive stiffness (shaft, nut and support bearings in series)" : "rigid");
    if (screw.thread.family == Ball) {
      result.dampingRatio = ASSUMED_DAMPING_RATIO;
      result.setBasis("dampingRatio", materia.material.ValueBasis.Assumed, "steel screw damping");
    }
    result.setBasis("efficiency",
      materia.material.ValueBasis.Assumed,
      screw.thread.family == Ball ? "ball screw efficiency" : "nut friction");
    result.setBasis("backlash", materia.material.ValueBasis.Assumed, "nut backlash");
    result.setBasis("drag", materia.material.ValueBasis.Assumed, "nut drag");
    return result;
  }

  /** Assumed axial stiffness of the fixed end's support bearings (an angular-contact pair, preloaded), N/mm: about 200 N/um. */
  public static inline final SUPPORT_BEARING_STIFFNESS:Float = 200000;

  /**
   * What the drive gives against axial force, N/mm: the shaft, the nut and the support bearings in series (each a spring
   * the force passes through, so the compliances add). The nut and bearing values are catalogue-typical and assumed.
   */
  public function supportedStiffness(nut:LeadScrewNut):Float {
    var compliance = 1.0 / axialStiffness() + 1.0 / SUPPORT_BEARING_STIFFNESS;
    final nutStiffness = nut.axialStiffness();
    if (nutStiffness != null) compliance += 1.0 / nutStiffness;
    return 1.0 / compliance;
  }

  /* Shaft-only axial stiffness, N/mm, from the race root and full shaft length.
	 * Nut and support compliance must be supplied by a measured transmission override.
	 */
  /** The diameter a coupling grips at the input end: the screw itself, unless the end is turned down. */
  public function inputDiameter():Float return thread.screwDiameter;

  public function axialStiffness():Float {
    final root = thread.rootDiameter();
    return YOUNGS_MODULUS / 1e6 * Math.PI * root * root / (4 * totalLength);
  }

  /** Axial rigidity EA at a shaft station, N. */
  public function axialRigidityAt(position:Float):Float return YOUNGS_MODULUS
    / 1e6 * Math.PI * thread.rootDiameter() * thread.rootDiameter() / 4.0;

  /** Shaft compliance between physical bearing/nut stations, mm/N. */
  public function axialComplianceBetween(from:Float, to:Float):Float {
    if (!Math.isFinite(from) || !Math.isFinite(to) || Math.min(from,
      to) < 0 || Math.max(from, to) > totalLength) {
      throw "Axial load path must lie on the screw shaft";
    }
    return Math.abs(to - from) / axialRigidityAt((from + to) * 0.5);
  }

  public final totalLength:Float;
  final hasCustomDesignation:Bool;

  /** A supplier-specific end profile may provide its own BOM designation. */
  public function new(public final thread:LeadScrewThread, length:Float, ?designation:String) {
    if (thread == null) throw "Lead screw needs a thread specification";
    if (!(length > 0) || !Math.isFinite(length)) throw "Lead screw needs a positive length";
    super(designation ?? 'LEADSCREW-${thread.designation}-L${Dimension.format(length)}',
      'Lead screw ${thread.designation}, ${Dimension.format(length)} mm long',
      "steel");
    hasCustomDesignation = designation != null;
    totalLength = length;
    if (isExactly(LeadScrew)) {
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
      if (designation != null) {
        addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
          materia.machine.component.Procurement.ProcurementCodec.choice("family", '${thread.family}'),
          materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null,
            thread.screwDiameter),
          materia.machine.component.Procurement.ProcurementCodec.requirement("pitch", "mm", null, null, thread.pitch),
          materia.machine.component.Procurement.ProcurementCodec.requirement("starts", "1", null, null, thread.starts),
          materia.machine.component.Procurement.ProcurementCodec.choice("hand", '${thread.hand}'),
          materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length)
        ]));
      }
    }
    addConnector("input", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("output", Axis, AssemblyFrames.axial(0, 0, length));
  }

  /** Young's modulus of steel, Pa. */
  public static inline final YOUNGS_MODULUS:Float = 200e9;
  /** Density of steel, kg/m³. */
  public static inline final DENSITY:Float = 7850;

  /**
   * Eigenvalue (lambda) of a uniform beam's first bending mode for the two ends' supports, from
   * the standard Euler-Bernoulli beam results: fixed-free 1.875, simple-simple pi, fixed-simple
   * 3.927, fixed-fixed 4.730. Two free ends leave nothing to hold the screw.
   */
  public static function bendingEigenvalue(near:ScrewSupport, far:ScrewSupport):Float {
    final fixed = (near == Fixed ? 1 : 0) + (far == Fixed ? 1 : 0);
    final simple = (near == Simple ? 1 : 0) + (far == Simple ? 1 : 0);
    if (fixed == 2) return 4.730040745;
    if (fixed == 1 && simple == 1) return 3.926602312;
    if (fixed == 1) return 1.875104069;
    if (simple == 2) return Math.PI;
    throw "A lead screw needs at least one held end";
  }

  /**
   * Speed, in rad/s, below which the screw is kept from whipping: `margin` of its first bending
   * speed, omega = lambda^2 / L^2 * sqrt(E I / (rho A)) = lambda^2 d_r / (4 L^2) * sqrt(E / rho)
   * for a solid round section of root diameter d_r. `unsupported` is the longest stretch between
   * supports in mm (the whole screw by default; a nut rides along it, so the longest stretch is
   * the one that counts). The usual margin is 80% of the critical speed. The root diameter
   * ignores the thread's flanks, which add stiffness: this is conservative.
   */
  public function criticalSpeed(near:ScrewSupport, far:ScrewSupport, ?unsupported:Float, margin:Float = 0.8):Float {
    final length = Millimetres.of(unsupported ?? totalLength).toMetres();
    if (!(length.value > 0)
      || !(margin > 0 && margin <= 1)) {
      throw "Critical speed needs a positive length and a margin in (0, 1]";
    }
    final lambda = bendingEigenvalue(near, far);
    final root = Millimetres.of(thread.rootDiameter()).toMetres();
    return margin * lambda * lambda * root.value / (4 * length.value * length.value)
      * Math.sqrt(YOUNGS_MODULUS / DENSITY);
  }

  override public function hasGeometry():Bool return true;

  /** A plain threaded rod: one section, the race, threaded over its length. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return threadedRace(b, turnedSections([{r: thread.screwDiameter / 2, z1: totalLength, name: "race"}]).turned(b),
      detail);
  }

  /**
   * A screw's half-section from the axis at z = 0: one edge per section `{r, z1, name}` (to z1), with a step between sections of
   * different radii, then back to the axis.
   */
  public static function turnedSections(sections:Array<{r:Float, z1:Float,
    name:String}>):materia.cad.parametric.recording.Outline {
    var outline = materia.cad.parametric.recording.Outline(0, 0), r = 0.0, z = 0.0;
    for (section in sections) {
      if (section.r != r) outline.line(section.r, z);
      outline.to(section.name, section.r, section.z1);
      r = section.r;
      z = section.z1;
    }
    return outline.line(0, z).close();
  }

  /** The turned screw, with the cosmetic thread over its `race` edge's face except in the envelope. */
  function threadedRace(b:materia.cad.parametric.recording.DocumentBuilder, turned:materia.cad.parametric.Feature,
      detail:ComponentDetail):materia.cad.parametric.Feature {
    final body = b.label(turned, "Turned screw");
    if (detail == Envelope) return body;
    return b.label(b.thread(body, materia.cad.parametric.recording.DocumentBuilder.sweptFace(turned, "race"),
      thread.threadSpec(), AxisMinimum),
      "Race thread");
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.lead-screw",
      LeadScrewThread.recipeParameters().concat([ComponentRecipeSupport.length("length", 100)]),
      v -> LeadScrew(LeadScrewThread.fromValues(v), v.number("length")))
      .numbered(v -> 'SCREW-${LeadScrewThread.partNumberFromValues(v)}-L${Dimension.format(v.number("length"))}')
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["family", "screwDiameter", "pitch", "starts", "hand", "length"]));
  }

  override public function componentType():Null<ComponentType> return (isExactly(LeadScrew)
    && !hasCustomDesignation) ? recipeType() : null;

  override public function values():ComponentValues {
    return LeadScrewThread.toValues(this.thread).setNumber("length", this.totalLength).setToken("material",
      materialSpec());
  }

}
