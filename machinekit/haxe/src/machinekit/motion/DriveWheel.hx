package machinekit.motion;

import materia.assembly.AssemblyFrames;
import machinekit.component.ComponentDetail;
import ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;

/** Drive wheel of a wheeled base: a tread disc on a hub boss, bored to sit straight on a motor or
 * gearbox shaft. CAD frame: the axle runs along +Z, the hub's inner end is at z=0 and the tread
 * spans z = hubLength..hubLength+width, with a shallow dish in its outer face. Connectors: `bore`
 * (shaft, at the hub end) and `centre` (axis, mid-tread), both with +Y along +Z. The tread's
 * floor contact is `radius` from the axle.
 */
class DriveWheel extends MachineComponent {
  public final diameter:Float;
  public final width:Float;
  public final boreDiameter:Float;
  public final hubDiameter:Float;
  public final hubLength:Float;
  public var radius(get, never):Float;

  /** Depth of the dish in the outer face, and the tread ring it leaves round it. */
  static inline var DISH_DEPTH:Float = 3;
  static inline var TREAD_RING:Float = 12;

  public function new(diameter:Float, width:Float, boreDiameter:Float, hubDiameter:Float, hubLength:Float) {
    for (value in [diameter, width,
      boreDiameter, hubDiameter, hubLength]) if (!Math.isFinite(value)) throw "Drive wheel dimensions must be finite";
    if (!(boreDiameter > 0) || !(hubDiameter > boreDiameter + 4)
      || !(diameter / 2 - TREAD_RING > hubDiameter / 2 + 2) || !(width > DISH_DEPTH + 2) || !(hubLength
      >= 0)) throw "Drive wheel needs a bore inside its hub, the hub inside its tread, and a positive width";
    var text = 'D${Dimension.format(diameter)}-W${Dimension.format(width)}-B${Dimension.format(boreDiameter)}';
    super(
      'DRIVE-WHEEL-$text-H${Dimension.format(hubDiameter)}x${Dimension.format(hubLength)}',
      'Drive wheel, ${Dimension.format(diameter)} x ${Dimension.format(width)} mm, ${Dimension.format(boreDiameter)} mm bore',
      "polyurethane PU",
      true
    );
    if (Std.isExactType(this, DriveWheel)) addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.diameter = diameter;
    this.width = width;
    this.boreDiameter = boreDiameter;
    this.hubDiameter = hubDiameter;
    this.hubLength = hubLength;
    addConnector("bore", Shaft, AssemblyFrames.axial(0, 0, 0));
    addConnector("centre", Axis, AssemblyFrames.axial(0, 0, hubLength + width / 2));
  }

  function get_radius():Float return diameter / 2;

  static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.motion.drive-wheel",
      [
        ComponentRecipeSupport.length("diameter", 150),
        ComponentRecipeSupport.length("width", 40),
        ComponentRecipeSupport.length("boreDiameter", 8),
        ComponentRecipeSupport.length("hubDiameter", 40),
        ComponentRecipeSupport.length("hubLength", 10)
      ],
      v -> new DriveWheel(
        v.number("diameter"),
        v.number("width"),
        v.number("boreDiameter"),
        v.number("hubDiameter"),
        v.number("hubLength")
      ),
      true
    ).procured(_ -> Buy(null, null, null))
      .requiringInputs(["diameter", "width", "boreDiameter", "hubDiameter", "hubLength", "material"]));
  }

  override public function componentType():Null<ComponentType> return Std.isExactType(this,
    DriveWheel) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues().setNumber("diameter",
    diameter).setNumber(
      "width",
      width
    ).setNumber(
      "boreDiameter",
      boreDiameter
    ).setNumber(
      "hubDiameter",
      hubDiameter
    ).setNumber(
      "hubLength",
      hubLength
    ).setToken(
      "material",
      materialSpec()
    );

  override public function hasGeometry():Bool return true;

  /** Turned: the hub and the tread, the outer face dished between the hub and the tread ring, on its bore; the envelope is solid. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    var outer = hubLength + width, r = diameter / 2, hub = hubDiameter / 2, inner = detail == Envelope ? 0.0 : boreDiameter / 2;
    var section = new cadkit.parametric.recording.Outline(inner, 0);
    if (hubLength > 0) section.line(hub, 0).line(hub, hubLength);
    section.line(r, hubLength).to("tread", r, outer);
    if (detail != Envelope) section.line(r - TREAD_RING, outer).line(r - TREAD_RING, outer - DISH_DEPTH).line(hub, outer - DISH_DEPTH).line(hub, outer);
    section.line(inner, outer);
    return b.label((detail == Envelope ? section.close() : section.close("bore")).turned(b), "Wheel");
  }
}
