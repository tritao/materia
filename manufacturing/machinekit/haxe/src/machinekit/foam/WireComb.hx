package machinekit.foam;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * The toothed copper bar that holds a foam cutter's wires and carries their current. It stands upright with slits a
 * fixed pitch apart, cut through its thickness from one side edge to its middle line, so its teeth hold each wire at
 * one height; a wire runs through its slit along local +Y and leaves the bar's front face (y = thickness). Slot `k`'s
 * connector `slot<k>` sits where the wire leaves the front face at the bottom of the slit, its frame's +Z along the
 * wire: the point the wire pivots about when the two ends of the wire move differently, so the bar's front face is
 * the cutter's wire plane on that side. The bar's back (y = 0) is its `mount`.
 *
 * The two bars of a machine are alike, so their slots match: slot `k` on both is the same wire.
 */
class WireComb extends MachineComponent {
  /** Distance between neighbouring teeth, millimetres. */
  public final pitch:Float;
  public final slots:Int;
  /** Height of slot 0 above the bar's foot, and the bar's width, thickness and height. */
  public final firstSlot:Float;
  public final width:Float;
  public final thickness:Float;
  public final height:Float;
  /** Height of a slit, millimetres. */
  public static inline var SLIT:Float = 1.0;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(pitch:Float = 10, slots:Int = 26, width:Float = 30, thickness:Float = 12) {
    if (!Math.isFinite(pitch) || pitch <= 2 * SLIT || slots < 1 || !Math.isFinite(width) || width <= 0
      || !Math.isFinite(thickness) || thickness <= 0)
      throw "A wire comb needs a pitch wider than its slits, at least one slot and a positive section";
    super(numberFor(pitch, slots, width, thickness),
      'Toothed copper wire bar, $slots slots at ${Dimension.format(pitch)} mm', "copper");
    this.pitch = pitch;
    this.slots = slots;
    this.width = width;
    this.thickness = thickness;
    firstSlot = pitch;
    height = firstSlot + (slots - 1) * pitch + pitch;
    addFacet(new EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    // A slot's +Y (a connector's axis) runs along the wire, out of the bar's front face.
    for (k in 0...slots) addConnector('slot$k', Mount, AssemblyFrames.translation(0, thickness, slotHeight(k)));
    addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
  }

  static function numberFor(pitch:Float, slots:Int, width:Float, thickness:Float):String
    return 'WIRE-COMB-P${Dimension.format(pitch)}-$slots-${Dimension.format(width)}x${Dimension.format(thickness)}';

  /** Height of slot `k`'s notch above the bar's foot. */
  public function slotHeight(k:Int):Float {
    if (k < 0 || k >= slots) throw 'Wire comb has no slot $k';
    return firstSlot + k * pitch;
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.foam.wire-comb", [
      ComponentRecipeSupport.length("pitch", 10),
      ComponentRecipeSupport.count("slots", 26),
      ComponentRecipeSupport.length("width", 30),
      ComponentRecipeSupport.length("thickness", 12)
    ], v -> new WireComb(v.number("pitch"), v.integer("slots"), v.number("width"), v.number("thickness")))
      .numbered(v -> numberFor(v.number("pitch"), v.integer("slots"), v.number("width"), v.number("thickness")))
      .procured(_ -> Make("CNC machining")));
  }

  override public function componentType():Null<ComponentType>
    return (cast WireComb:Class<WireComb>).isExactInstance(this) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues()
    .setNumber("pitch", pitch)
    .setInteger("slots", slots)
    .setNumber("width", width)
    .setNumber("thickness", thickness)
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var bar = b.label(b.boxBetween(-width / 2, width / 2, 0, thickness, 0, height), "Bar");
    if (detail == Envelope) return bar;
    // A slit through the bar at each slot, from its +X edge to just past its middle line, where the wire runs.
    var slits:Array<Feature> = [for (k in 0...slots) b.label(b.boxBetween(-SLIT, width / 2 + 1, -1, thickness + 1,
      slotHeight(k) - SLIT / 2, slotHeight(k) + SLIT / 2), 'Slit $k')];
    return b.label(b.cutAll(bar, slits), "Slits");
  }
}
