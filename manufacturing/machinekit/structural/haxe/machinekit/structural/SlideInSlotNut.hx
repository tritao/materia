package machinekit.structural;

import cadkit.modeling.Part;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** Dimension-driven end-loaded nut. XY is the bearing plane; ridge top Z=0,
 * shoulders Z=-ridgeHeight and bottom Z=-height. X is across the slot.
 * Sharp corners conservatively retain unspecified chamfers. Threads are semantic.
 * A series name alone never establishes a fit or a load rating.
 */
class SlideInSlotNut extends MachineComponent {
  public final width:Float;
  public final length:Float;
  public final height:Float;
  public final ridgeWidth:Float;
  public final ridgeHeight:Float;
  public final size:String;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(width:Float, length:Float, height:Float, ridgeWidth:Float, ridgeHeight:Float, size:String) {
    if (!Math.isFinite(width + length + height + ridgeWidth + ridgeHeight)
      || width <= 0 || length <= 0 || height <= 0 || ridgeWidth <= 0
      || ridgeWidth >= width || ridgeHeight <= 0 || ridgeHeight >= height) {
      throw "Invalid stepped slot nut dimensions";
    }
    var screw = SocketHeadCapScrew.metric(size, 10);
    if (screw.diameter >= width || screw.diameter >= length) throw "Thread exceeds nut body";
    super('SLIDE-NUT-$size-${width}x${length}x${height}-R${ridgeWidth}x${ridgeHeight}',
      "Dimension-driven slide-in slot nut; fit requires review",
      "steel");
    this.width = width;
    this.length = length;
    this.height = height;
    this.ridgeWidth = ridgeWidth;
    this.ridgeHeight = ridgeHeight;
    this.size = size;
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("thread", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  /** Unperforated conservative envelope for interference checks. Caller owns it. */
  public function fitEnvelope():Part return PartRecordings.evaluate(body);
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var nut = body(b);
    if (detail == Envelope) return nut;
    var screw = SocketHeadCapScrew.metric(size, 10);
    return b.label(b.cutAll(nut, [TSlotTableParts.threadBore(b, screw.diameter / 2, -height - 0.1, 0.1,
      screw.thread.mating())], ["Thread"]), "Tapped nut");
  }
  /** The base in the undercut and the ridge in the slot, without the thread. */
  function body(b:DocumentBuilder):Feature {
    var x = width / 2, y = length / 2, ridge = ridgeWidth / 2;
    return b.label(b.unionAll([
      b.label(b.boxBetween(-x, x, -y, y, -height, -ridgeHeight), "Base"),
      b.label(b.boxBetween(-ridge, ridge, -y, y, -ridgeHeight, 0), "Ridge")
    ]), "Body");
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.structural.slide-in-slot-nut",
      [
        ComponentRecipeSupport.length("width", 15.9),
        ComponentRecipeSupport.length("length", 15.5),
        ComponentRecipeSupport.length("height", 5.9),
        ComponentRecipeSupport.length("ridgeWidth", 8),
        ComponentRecipeSupport.length("ridgeHeight", 1.9),
        ComponentRecipeSupport.choice("size", ["M3", "M4", "M5", "M6", "M8"], "M6")
      ],
      v -> new SlideInSlotNut(v.number("width"),
      v.number("length"),
      v.number("height"),
      v.number("ridgeWidth"),
      v.number("ridgeHeight"),
      v.token("size")))
      .numbered(v -> 'SLIDE-${v.token("size")}-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("length"))}x${Dimension.format(v.number("height"))}-R${Dimension.format(v.number("ridgeWidth"))}x${Dimension.format(v.number("ridgeHeight"))}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        var terms = [machinekit.component.Procurement.ProcurementCodec.choice("thread", v.token("size"))];
        for (name in ["width", "length", "height", "ridgeWidth", "ridgeHeight"]) {
          terms.push(machinekit.component.Procurement.ProcurementCodec.requirement(name, "mm", null, null,
            v.number(name)));
        }
        return terms;
      }));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("width",
    width).setNumber("length",
    length).setNumber("height",
    height).setNumber("ridgeWidth",
    ridgeWidth).setNumber("ridgeHeight",
    ridgeHeight).setToken("size",
    size).setToken("material",
    materialSpec());
}
