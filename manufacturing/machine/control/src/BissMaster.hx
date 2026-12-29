package materia.machine.control;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * The controller's BiSS-C master: a rail module with `channels` encoder inputs, one `ch<n>` port each, for the absolute scales and
 * encoders that speak BiSS-C (`EncoderPart.interfaceName`). Each channel is a point-to-point link; the clock rate and the number of
 * channels read in one control cycle are what the module is bought for, and both are assumed here (no product behind them yet).
 */
class BissMaster extends MachineComponent {
  static final recipe = Once<ComponentType>();
  /** Highest clock the master drives a channel at, MHz. */
  public final clockMHz:Float;

  public function new(public final channels:Int = 4, clockMHz:Float = 10, public final width:Float = 100,
      public final height:Float = 90, public final depth:Float = 60) {
    if (channels < 1 || channels > 16) throw "A BiSS master needs 1 to 16 channels";
    for (value in [clockMHz, width, height, depth]) {
      if (!(value > 0)
        || !Math.isFinite(value)) {
        throw "A BiSS master needs finite positive ratings and dimensions";
      }
    }
    super('BISS-MASTER-$channels', "Controller BiSS-C master module (assumed ratings and envelope)", "device housing");
    this.clockMHz = clockMHz;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    for (slot in 0...channels) {
      addPort({
        name: channelName(slot),
        kind: Signal,
        role: Consumer,
        iface: Unspecified,
        required: false
      });
    }
  }

  /** The port of channel `slot` (0-based). */
  public function channelName(slot:Int):String {
    if (slot < 0 || slot >= channels) throw "BiSS channel is outside the master";
    return 'ch${slot + 1}';
  }

  public function interfaceName():String return "BiSS-C";

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.biss-master",
      [
        ComponentRecipeSupport.count("channels", 4),
        ComponentRecipeSupport.scalar("clockMHz", 10, 0.001),
        ComponentRecipeSupport.length("width", 100),
        ComponentRecipeSupport.length("height", 90),
        ComponentRecipeSupport.length("depth", 60)
      ],
      v -> BissMaster(v.integer("channels"), v.number("clockMHz"), v.number("width"), v.number("height"),
      v.number("depth")))
      .numbered(v -> 'BISS-MASTER-ASSUMED-${v.integer("channels")}CH-${Dimension.format(v.number("clockMHz"))}MHZ')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["clockMHz"], ["channels"]));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setInteger("channels", channels)
    .setNumber("clockMHz", clockMHz).setNumber("width", width).setNumber("height", height).setNumber("depth", depth)
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  /** A rail module with the encoder connectors along its front (`DeviceHousing.panelModule`). */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, width, height,
      depth) : materia.machine.control.power.DeviceHousing.panelModule(b, width, height, depth, {
        vents: true,
        terminals: Math.min(16, channels).toInt()
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);

  override public function presentationView():Null<materia.machine.component.ComponentView> return materia.machine
    .control.power.DeviceHousing
    .panelView();
}
