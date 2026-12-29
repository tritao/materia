package materia.machine.hmi;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Footprint;
import materia.cad.threads.SurfaceDetail.DisplayBinding;
import materia.cad.threads.SurfaceDetail.DisplaySpec;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentPort;
import materia.machine.component.ComponentRecipeSupport as R;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import std.thread.Once;

/**
 * A 16 mm panel push button: a bezel flange and a domed cap in front, a threaded barrel through the panel
 * with a nut, a body with terminals behind. `illuminated` buttons carry an LED. Sizes are assumed until a
 * real button is measured: 19 mm bezel, 16 mm cap standing 6 mm, 24 mm body 25 mm deep. The terminals (assumed solder
 * terminals) are on the body's rear end, where the wires leave backward.
 */
class PushButton extends HmiPart {
  static final recipe = Once<ComponentType>();

  static function inputs():Array<ComponentParameter> return [
    HmiPart.basisParameter("assumed"),
    R.choice("colour", ["green", "yellow", "red", "white", "blue", "black"], "white"),
    R.flag("illuminated", true),
    R.length("bezelDiameter", 19),
    R.length("bezelHeight", 1.5),
    R.length("capDiameter", 16),
    R.length("capHeight", 6),
    R.length("keepOutDiameter", 20),
    R.length("barrelDiameter", 16.2),
    R.length("panelThickness", 3),
    R.length("nutDiameter", 22),
    R.length("nutThickness", 2.5),
    R.length("bodyDiameter", 24),
    R.length("behindDepth", 25),
    R.length("pressTravel", 1),
    R.scalar("massGrams", 8, 1)
  ];

  public function new(?v:ComponentValues) {
    super("hmi-push-button",
      "16 mm push button",
      "ABS " + (v == null || v.get("colour") == null ? "white" : v.token("colour")),
      inputs(),
      v);
    positive([
      "bezelDiameter",
      "bezelHeight",
      "capDiameter",
      "capHeight",
      "keepOutDiameter",
      "barrelDiameter",
      "panelThickness",
      "nutDiameter",
      "nutThickness",
      "bodyDiameter",
      "behindDepth",
      "pressTravel",
      "massGrams"
    ]);
    require(n("capDiameter") < n("bezelDiameter") && n("bezelDiameter") <= n("keepOutDiameter"),
      "the cap is smaller than the bezel and the bezel fits its keep-out");
    require(n("capHeight") > n("bezelHeight"), "the cap stands above the bezel");
    require(n("pressTravel") < n("bezelHeight"), "the cap stays in its bezel through its travel");
    require(n("barrelDiameter") < n("bezelDiameter") && n("barrelDiameter") < n("nutDiameter"),
      "the barrel passes through bezel and nut");
    require(n("behindDepth") > n("panelThickness") + n("nutThickness"), "the body has room behind the nut");
    addConnector("panel", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("terminals", Terminal, AssemblyFrames.rearward(0, 0, -n("behindDepth")));
    for (port in terminalPorts()) addPort(port);
    mount({
      cutout: panelCutout(),
      keepOut: panelKeepOut(),
      holes: [],
      above: aboveFace(),
      behind: behindFace(),
      body: rearBody()
    });
    declareMassOverGeometry(n("massGrams") / 1000.0);
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hmi.push-button", inputs(), v -> PushButton(v))
      .numbered(v -> 'PUSHBUTTON-ASSUMED-${v.token("colour").toUpperCase()}-${v.boolean("illuminated") ? "LIT" : "UNLIT"}'));
  }
  override public function componentType():Null<ComponentType> return recipeType();

  /**
   * What is wired at the rear terminals: the normally open contact, and the LED of an illuminated button. The LED is not
   * required: an unused key stays dark. On the device, and on its rear body when it is expanded.
   */
  function terminalPorts():Array<ComponentPort> {
    final result:Array<ComponentPort> = [{
      name: "no",
      kind: Signal,
      role: Passive,
      iface: Plug("solder-terminal", 2),
      required: true,
      connector: "terminals"
    }];
    if (flag("illuminated")) {
      result.push({
        name: "led",
        kind: ElectricalPower,
        role: Consumer,
        iface: Plug("solder-terminal", 2),
        required: false,
        connector: "terminals"
      });
    }
    return result;
  }

  function panelCutout():Footprint return Circle(n("barrelDiameter"));
  function panelKeepOut():Footprint return Circle(n("keepOutDiameter"));
  function aboveFace():Float return n("capHeight");
  function behindFace():Float return n("behindDepth");
  function rearBody():Footprint return Circle(n("bodyDiameter"));

  /**
   * The cap slides in the bezel by `pressTravel` and clicks at its two ends: released at 0, pressed at the end of its travel.
   * It is a momentary button: its spring returns it to 0 when released, so a simulator reads "pressed" only while it is held.
   */
  override public function joints():Array<DeviceJointSpec> {
    final travel = n("pressTravel");
    final limits:AssemblyJointLimits = {
      lower: -travel,
      upper: 0.0,
      velocity: null,
      effort: null,
      detents: [-travel, 0.0],
      rest: 0.0
    };
    return [DeviceJointSpec("press", Prismatic, "bezel", "cap", limits, 0.0)];
  }

  var light:Null<DisplaySpec> = null;

  /**
   * Says who lights the cap in a simulation: the driver `source`, the operator profile it serves, the joints that feed its signals
   * and the `output` of the driver that is this button's LED. The cap's top face then carries a disc a simulator fills with the
   * LED's colour. Without it the cap is plain. Returns the button, for a layout to chain.
   */
  public function lit(source:String, profile:String, bindings:Array<DisplayBinding>, output:String):PushButton {
    final size = n("capDiameter") * 0.8;
    light = DisplaySpec(size, size, source, profile, bindings, {
      channel: output,
      round: true
    });
    return this;
  }

  /** A metal barrel and nut, the grey rear body and the coloured cap and bezel in front. */
  override public function bodies():Null<Array<DeviceBodySpec>> {
    final t = n("panelThickness");
    final nut = n("nutThickness");
    return [DeviceBodySpec("housing", "push button barrel and nut", "stainless A2-70", b -> b.label(b.unionAll([
      b.label(HmiPart.post(b, n("barrelDiameter") / 2, -t - nut, 0.0), "Barrel"),
      b.label(HmiPart.post(b, n("nutDiameter") / 2, -t - nut, -t), "Nut")
    ]), "Barrel and nut")),
      DeviceBodySpec("body", "push button rear body", "ABS grey",
      b -> b.label(HmiPart.post(b, n("bodyDiameter") / 2, -n("behindDepth"), -t - nut),
      "Rear body"), terminalPorts()),
      DeviceBodySpec("bezel", "push button bezel", materialSpec(), b -> {
        final r = n("bezelDiameter") / 2, hole = n("capDiameter") / 2, bh = n("bezelHeight");
        b.label(materia.cad.parametric.recording.Outline(hole, 0.0).to("base", r, 0.0).to("rim", r, bh).to("face", hole,
          bh).close("bore").turned(b), "Bezel");
      }),
        DeviceBodySpec("cap", "push button cap", materialSpec(), b -> {
      // The cap stands clear of the barrel by its travel (no more than the bezel is deep, so it stays in the bezel), and sinks as it
      // is pressed. Lit, its top carries the light.
      final c = n("capDiameter") / 2, top = n("capHeight"), rest = n("pressTravel");
      final cap = b.label(materia.cad.parametric.recording.Outline(0.0, rest).to("base", c, rest).to("side", c,
        top - 1.2).to("chamfer", c - 1.2, top).to("top", 0.0, top)
        .close("axis").turned(b), "Cap");
      final spec = light;
      spec == null ? cap : b.label(b.surfaceDetail(cap,
        materia.cad.parametric.recording.DocumentBuilder.sweptFace(cap, "top"), Display(spec)), "Light");
    })];
  }

}
