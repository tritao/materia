package materia.machine.hmi;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Footprint;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentPort;
import materia.machine.component.ComponentRecipeSupport as R;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import std.thread.Once;

/**
 * A panel rotary switch with a knob: a threaded bush through the panel with a nut, a round switch body
 * behind, a knob in front. `positions` says how many throws it has (3 for the step switch, 12
 * for the axis switch). All sizes are assumed until a real switch is measured: knob 25, bush 10, body 30 by 25. Its
 * common and one contact per position are on solder terminals at the body's rear end, so a board reads the position as
 * one input per position: exactly one closed is a valid position.
 */
class RotarySwitch extends HmiPart {
  static final recipe = Once<ComponentType>();

  static function inputs():Array<ComponentParameter> return [
    HmiPart.basisParameter("assumed"),
    R.count("positions", 12),
    R.scalar("detentDegrees", 30, 1, 180),
    R.scalar("startDegrees", 0, -180, 180),
    R.length("knobDiameter", 25),
    R.length("knobHeight", 18),
    R.length("bushDiameter", 10),
    R.length("panelThickness", 3),
    R.length("nutDiameter", 14),
    R.length("nutThickness", 2),
    R.length("bodyDiameter", 30),
    R.length("behindDepth", 25),
    R.scalar("massGrams", 25, 1)
  ];

  public function new(?v:ComponentValues) {
    super("hmi-rotary-switch",
      "rotary switch with knob, " + ((v == null
      || v.get("positions") == null) ? 12 : v.integer("positions")) + " positions",
      "ABS black",
      inputs(),
      v);
    positive([
      "knobDiameter",
      "knobHeight",
      "bushDiameter",
      "panelThickness",
      "nutDiameter",
      "nutThickness",
      "bodyDiameter",
      "behindDepth",
      "massGrams",
      "detentDegrees"
    ]);
    require(count("positions") >= 2 && count("positions") <= 24, "two to 24 positions");
    require((count("positions") - 1) * n("detentDegrees") < 360.0, "the positions fit round the switch");
    require(n("bushDiameter") < n("nutDiameter") && n("nutDiameter") < n("knobDiameter"),
      "the nut is wider than the bush and narrower than the knob");
    require(n("behindDepth") > n("panelThickness") + n("nutThickness"), "the body has room behind the nut");
    addConnector("panel", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("terminals", Terminal, AssemblyFrames.rearward(0, 0, -n("behindDepth")));
    addPort(contactsPort());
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
    return recipe.get(() -> ComponentType("machinekit.hmi.rotary-switch", inputs(), v -> RotarySwitch(v))
      .numbered(v -> 'ROTARY-SWITCH-ASSUMED-${v.integer("positions")}POS'));
  }
  override public function componentType():Null<ComponentType> return recipeType();

  /** The common and one contact per position, wired at the rear terminals. On the device, and on its body when it is expanded. */
  function contactsPort():ComponentPort return {
    name: "contacts",
    kind: Signal,
    role: Passive,
    iface: Plug("solder-terminal", count("positions") + 1),
    required: true,
    connector: "terminals"
  };

  function panelCutout():Footprint return Circle(n("bushDiameter") + 0.2);
  function panelKeepOut():Footprint return Circle(n("knobDiameter"));
  function aboveFace():Float return n("knobHeight");
  function behindFace():Float return n("behindDepth");
  function rearBody():Footprint return Circle(n("bodyDiameter"));

  /** The switch (brass bush and nut, grey body) and the knob that turns on it. */
  override public function bodies():Null<Array<DeviceBodySpec>> {
    final t = n("panelThickness");
    final nut = n("nutThickness");
    return [DeviceBodySpec("switch", "rotary switch bush and nut", "brass", b -> b.label(b.unionAll([
      b.label(HmiPart.post(b, n("bushDiameter") / 2, -t - nut, 0.0), "Bush"),
      b.label(HmiPart.post(b, n("nutDiameter") / 2, -t - nut, -t), "Nut")
    ]), "Bush and nut")),
      DeviceBodySpec("body", "rotary switch body", "ABS grey",
      b -> b.label(HmiPart.post(b, n("bodyDiameter") / 2, -n("behindDepth"), -t - nut),
      "Body"), [contactsPort()]),
      DeviceBodySpec("knob", "rotary switch knob", materialSpec(), b -> {
        final r = n("knobDiameter") / 2, k = n("knobHeight");
        final knob = b.label(materia.cad.parametric.recording.Outline(0.0, 0.0).to("base", r - 1.0,
          0.0).to("base-chamfer",
          r, 1.0).to("side", r, k - 2.0)
          .to("top-chamfer", r - 2.0, k).to("top", 0.0, k).close("axis").turned(b), "Knob blank");
        // The pointer's groove, filled flush by the white pointer body.
        b.label(b.cutAll(knob, [pointerGroove(b)], ["pointer groove"]), "Pointer groove");
      }),
        DeviceBodySpec("pointer", "rotary switch pointer", "ABS white", b -> b.label(pointerGroove(b), "Pointer"))];
  }

  /** The white pointer's shape: a line along the knob's top from near the centre toward its rim, 0.5 mm deep, at the knob's rest angle (up). */
  function pointerGroove(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature {
    final r = n("knobDiameter") / 2;
    final k = n("knobHeight");
    final from = 4.0;
    final to = r - 3.5;
    final depth = 0.5;
    return b.boxBetween(-0.7, 0.7, from, to, k - depth, k);
  }

  /**
   * The knob turns on the switch between end stops and clicks into each of its positions, `detentDegrees` apart, the first at
   * `startDegrees` (the knob's rest angle). Both come from the part: pitch and start differ between switches, and the rotation
   * outside the first and last position is not available, because the end stops block it. Editors place the knob only at the
   * positions unless asked for free motion.
   */
  override public function joints():Array<DeviceJointSpec> {
    final pitch = n("detentDegrees") * Math.PI / 180.0;
    final start = n("startDegrees") * Math.PI / 180.0;
    final positions = count("positions");
    final limits:AssemblyJointLimits = {
      lower: start,
      upper: start + (positions - 1) * pitch,
      velocity: null,
      effort: null,
      detents: [for (i in 0...positions) start + i * pitch]
    };
    // The pointer is part of the knob: it is fixed to it and turns with it.
    return [
      DeviceJointSpec("position", Revolute, "switch", "knob", limits, start),
      DeviceJointSpec("pointer-mount", Fixed, "knob", "pointer")
    ];
  }
}
