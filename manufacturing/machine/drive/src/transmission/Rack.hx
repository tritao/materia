package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType.Angle;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValues;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.material.ValueBasis;
import std.thread.Once;

/** Involute rack: the straight-flank limit of a spur gear's tooth profile (infinite pitch
 * radius), for meshing with a `SpurGear` of the same module and pressure angle.
 *
 * CAD frame: pitch line at y=0, teeth pointing toward +Y, length along local +Z from z=0 to
 * z=length (a tooth gap centred at each end, so the root line runs out to square end faces),
 * extruded along local +X for `faceWidth`.
 */
class Rack extends MachineComponent {
  /** Lies along its length (+Z) with its teeth (+Y) up. */
  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .component.ComponentView
    .lengthAlongZ();

  /** Assumed power efficiency of a lubricated rack and pinion. */
  public static inline final DEFAULT_EFFICIENCY:Float = 0.95;

  /** Resolve the coupling from these parts. */
  public static function relation(pinion:SpurGear, rack:Null<Rack>, alignment:Float):TransmissionRelation {
    if (rack != null && (rack.moduleSize != pinion.moduleSize
      || rack.pressureAngle != pinion.pressureAngle)) {
      throw materia.machine
        .motion
        .transmission.TransmissionDesignError("Rack and pinion module or pressure angle differ; update the rack to match the pinion");
    }
    final result = TransmissionRelation(alignment * 2 / pinion.pitchDiameter,
      DEFAULT_EFFICIENCY,
      null,
      pinion.backlash + (rack?.backlash ?? 0));
    result.setBasis("efficiency", ValueBasis.Assumed, "rack efficiency");
    result.setBasis("stiffness", materia.material.ValueBasis.Assumed, "rigid");
    return result;
  }

  public final length:Float;
  public final barHeight:Float;
  /** Tangential reversal clearance at the pitch line, mm. */
  public final backlash:Float;

  public function new(public final moduleSize:Float,
      public final teethCount:Int,
      public final faceWidth:Float,
      public final pressureAngle:Float = SpurGear.STANDARD_PRESSURE_ANGLE,
      ?barHeight:Float,
      backlash:Float = 0) {
    if (!Math.isFinite(backlash) || backlash < 0) throw "Rack backlash must be finite and non-negative";
    if (!(moduleSize > 0)) throw "Rack needs a positive module";
    if (teethCount < 1) throw "Rack needs at least one tooth";
    if (!(faceWidth > 0)) throw "Rack needs a positive face width";
    if (!SpurGear.validPressureAngle(pressureAngle)) throw "Rack pressure angle must be between 14.5 and 25 degrees";
    final resolvedBarHeight = barHeight ?? 1.5 * moduleSize;
    if (!Math.isFinite(resolvedBarHeight)
      || resolvedBarHeight < 0) {
      throw "Rack bar height must be finite and non-negative";
    }
    final length = teethCount * Math.PI * moduleSize;
    final moduleText = Dimension.format(moduleSize);
    final designation = 'RACK-M$moduleText-${teethCount}T${backlash == 0 ? "" : "-B" + Dimension.format(backlash)}';
    final description = 'Rack module $moduleText, ${teethCount} teeth';
    super(designation, description, "steel");
    this.barHeight = resolvedBarHeight;
    this.backlash = backlash;
    this.length = length;
    if (isExactly(Rack)) addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("axis", ConnectorRole.Axis, AssemblyFrames.axial(faceWidth / 2, 0, length / 2));
    addConnector("pitch", ConnectorRole.Pitch, AssemblyFrames.axial(faceWidth / 2, 0, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final a = moduleSize;
    final root = 1.25 * moduleSize;
    final p = Math.PI * moduleSize;
    final halfThickness = p / 4;
    final bottom = -root - barHeight;
    function halfWidth(y:Float):Float return halfThickness - y * Math.tan(pressureAngle);
    // Square ends: the root line runs out to z=0 and z=length before the bar drops to `bottom`.
    final points:Array<Vector> = [Vector(bottom, 0), Vector(-root, 0)];
    for (k in 0...teethCount) {
      final center = (k + 0.5) * p;
      points.push(Vector(-root, center - halfWidth(-root)));
      points.push(Vector(a, center - halfWidth(a)));
      points.push(Vector(a, center + halfWidth(a)));
      points.push(Vector(-root, center + halfWidth(-root)));
    }
    points.push(Vector(-root, length));
    points.push(Vector(bottom, length));
    return b.label(b.extrude(b.polygon(points, Plane.YZ()), faceWidth), "Rack");
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.transmission.involute-rack",
      [
        ComponentRecipeSupport.length("moduleSize", 2),
        ComponentRecipeSupport.count("teethCount", 10),
        ComponentRecipeSupport.length("faceWidth", 10),
        ComponentParameter("pressureAngle",
          Angle,
          Number(SpurGear.STANDARD_PRESSURE_ANGLE),
          "rad",
          SpurGear.MIN_PRESSURE_ANGLE,
          SpurGear.MAX_PRESSURE_ANGLE),
        ComponentRecipeSupport.length("barHeight", 3),
        ComponentRecipeSupport.length("backlash", 0)
      ],
      v -> Rack(v.number("moduleSize"),
      v.integer("teethCount"),
      v.number("faceWidth"),
      v.number("pressureAngle"),
      v.number("barHeight"),
      v.number("backlash")),
      true).procured(_ -> Buy(null, null, null))
      .requiringInputs(["moduleSize", "teethCount", "faceWidth", "pressureAngle", "barHeight", "material"], [],
      ["backlash"]));
  }

  override public function componentType():Null<ComponentType> return isExactly(Rack)
    ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues().setNumber("moduleSize",
    moduleSize).setInteger("teethCount",
    teethCount).setNumber("faceWidth",
    faceWidth).setNumber("pressureAngle",
    pressureAngle).setNumber("barHeight",
    barHeight).setNumber("backlash",
    backlash).setToken("material",
    materialSpec());
}
