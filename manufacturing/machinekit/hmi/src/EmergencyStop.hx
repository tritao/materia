package machinekit.hmi;

import cadkit.modeling.Footprint;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentPort;
import machinekit.component.ComponentRecipeSupport as R;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyFrames;

/**
 * A 22 mm twist-release emergency stop (XB2-ES542 style): a mushroom head on a collar, the stem through the
 * panel, a ring nut behind it, a latching base and one to three snap-on contact blocks across it. Defaults
 * are a seller's drawing of that family: 31 above the panel, 43 behind it (nut, base and a 24 mm block),
 * a 42 mm wide base, 29 mm blocks. The block row, the base's other dimension and the head profile are drawn
 * from photos. A compact maker's part (EAO Series 84, APEM EC Compact) is the same recipe with a thin base.
 */
class EmergencyStop extends HmiPart {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  /** Depth of the counterbore each terminal screw head sits in. */
  static inline final TERMINAL_POCKET:Float = 1.5;

  static function inputs():Array<ComponentParameter> return [
    R.catalog("model", ControlCatalogs.eStops(), ControlCatalogs.XB2),
    HmiPart.basisParameter("stated"),
    R.length("headDiameter", 40),
    R.length("collarDiameter", 30),
    R.length("collarHeight", 9),
    R.length("headHeight", 22),
    R.length("pressTravel", 4),
    R.length("panelHole", 22.3),
    R.length("panelThickness", 3),
    R.length("nutDiameter", 30),
    R.length("nutThickness", 5),
    R.length("baseWidth", 42),
    R.length("baseDepth", 30),
    R.length("baseLength", 11),
    R.length("blockWidth", 29),
    R.length("blockThickness", 14.8),
    R.length("blockLength", 24),
    R.count("blocks", 1),
    R.scalar("massGrams", 52.4, 1)
  ];

  public function new(?v:ComponentValues) {
    super("hmi-emergency-stop",
      "twist-release emergency stop with " + ((v == null
      || v.get("blocks") == null) ? 1 : v.integer("blocks")) + " NC contact block(s)",
      "ABS red",
      inputs(),
      ControlCatalogs.withModel(ControlCatalogs.eStops(), ControlCatalogs.XB2, v));
    addFacet(EngineeringMetadata.assumed(""));
    positive([
      "headDiameter",
      "collarDiameter",
      "collarHeight",
      "headHeight",
      "pressTravel",
      "panelHole",
      "panelThickness",
      "nutDiameter",
      "nutThickness",
      "baseWidth",
      "baseDepth",
      "baseLength",
      "blockWidth",
      "blockThickness",
      "blockLength",
      "massGrams"
    ]);
    require(n("collarDiameter") < n("headDiameter") && n("panelHole") < n("collarDiameter"),
      "the head is wider than its collar and the collar wider than the opening");
    require(n("pressTravel") + 1 < n("collarHeight"), "the collar stands taller than the head's travel");
    require(count("blocks") >= 1 && count("blocks") <= 3, "one to three contact blocks");
    require(n("blockThickness") * count("blocks") <= n("baseDepth") + 1e-9 && n("blockWidth") <= n("baseWidth"),
      "the blocks fit the base");
    addConnector("panel", Mount, AssemblyFrames.axial(0, 0, 0));
    mount({
      cutout: panelCutout(),
      keepOut: panelKeepOut(),
      holes: [],
      above: aboveFace(),
      behind: behindFace(),
      body: rearBody()
    });
    for (i in 1...count("blocks") + 1) {
      addConnector("block" + i,
        Terminal,
        AssemblyFrames.rearward(0, blockY(i - 1), blockRear()));
    }
    for (port in contactPorts()) addPort(port);
    declareMassOverGeometry(n("massGrams") / 1000.0);
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hmi.emergency-stop",
      inputs(), v -> EmergencyStop(v)).numbered(v -> v.token("model") == "CUSTOM"
      ? 'ESTOP-ASSUMED-${v.integer("blocks")}NC' : '${v.token("model")}-${v.integer("blocks")}NC')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["panelHole", "blocks"], [], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();

  /**
   * One NC dry contact per block, to be wired into the safety chain, at the terminal screws on the block's rear face. On the
   * device, and on the blocks when it is expanded.
   */
  function contactPorts():Array<ComponentPort> return [for (i in 1...count("blocks") + 1) {
    name: "nc" + i, kind: Signal, role: Passive, iface: Plug("dry-contact", 2), required: true, connector: "block" + i
  }];

  function panelCutout():Footprint return Circle(n("panelHole"));
  function panelKeepOut():Footprint return Circle(n("headDiameter"));
  function aboveFace():Float return n("collarHeight") + n("headHeight");
  function behindFace():Float return n("panelThickness") + n("nutThickness") + n("baseLength") + n("blockLength");
  function rearBody():Footprint return Rect(n("baseWidth"), n("baseDepth"));

  /**
   * The head is pushed in by `pressTravel` and latches there until it is twisted out: released at 0, pushed at the end of its travel.
   * It latches (no rest position), and a pushed head opens the contacts, so a simulator reads the chain as open while it is in.
   */
  override public function joints():Array<DeviceJointSpec> {
    final travel = n("pressTravel");
    final limits:AssemblyJointLimits = {
      lower: -travel,
      upper: 0.0,
      velocity: null,
      effort: null,
      detents: [-travel, 0.0]
    };
    return [DeviceJointSpec("press", Prismatic, "operator", "head", limits, 0.0)];
  }

  /**
   * The grey operator (stem and latching base), the stainless ring nut, the dark contact blocks that carry the NC contacts, and
   * the red mushroom head on its collar.
   */
  override public function bodies():Null<Array<DeviceBodySpec>> {
    final t = n("panelThickness");
    final nut = n("nutThickness");
    return [DeviceBodySpec("operator", "emergency stop operator and latching base", "ABS grey", b -> {
      // The latching base is a rounded block; the stem goes up through the panel from it.
      b.label(b.unionAll([
        b.label(HmiPart.post(b, n("panelHole") / 2, -t - nut, 0.0), "Stem"),
        b.label(HmiPart.post(b, postRadius(), -1.0, postTop()), "Post"),
        b.label(HmiPart.roundedBlock(b, {
          w: n("baseWidth"),
          h: n("baseDepth"),
          radius: 3.0,
          z0: -t - nut - n("baseLength"),
          z1: -t - nut
        }), "Latching base")
      ]), "Operator");
    }),
      DeviceBodySpec("nut", "emergency stop ring nut", "stainless A2-70",
      b -> b.label(HmiPart.tube(b, n("nutDiameter") / 2,
      n("panelHole") / 2, -t - nut, -t), "Ring nut")),
      DeviceBodySpec("blocks", "emergency stop contact blocks", "device housing dark", b -> {
      // Contact blocks side by side across the base's depth, centred. Each has a shoulder at one rear corner and four shallow
      // counterbores in its rear face for the terminal screws, and its terminal numbers inlaid flush in that face.
      final w = n("blockWidth"), th = n("blockThickness"), rear = blockRear();
      final blocks:Array<Feature> = [];
      for (i in 0...count("blocks")) {
        final y = blockY(i), which = 'block ${i + 1}';
        final body = HmiPart.block(b, w, th, n("blockLength"), 0.0, y, rear);
        final tools:Array<Feature> = [b.boxBetween(w / 2 - 2.0, w / 2, y - th / 2 - 1.0, y + th / 2 + 1.0, rear,
          rear + 5.0)];
        final labels = ['$which shoulder'];
        for (k => spot in terminalSpots()) {
          tools.push(HmiPart.post(b, 3.1, rear - 1.0, rear + TERMINAL_POCKET, spot.x, y + spot.y));
          labels.push('$which terminal ${k + 1} counterbore');
        }
        tools.push(legend(b, y, rear));
        labels.push('$which terminal numbers');
        blocks.push(b.label(b.cutAll(body, tools, labels), 'Contact block ${i + 1}'));
      }
      b.label(b.unionAll(blocks), "Contact blocks");
    }, contactPorts()),
      DeviceBodySpec("contact-screws", "emergency stop terminal screws", "stainless A2-70", b -> {
      final heads:Array<Feature> = [];
      for (i in 0...count("blocks")) {
        for (spot in terminalSpots()) {
          heads.push(ScrewHeads.pan(b, {
            radius: 2.2,
            height: 1.2,
            recess: 2.6,
            depth: 0.7,
            x: spot.x,
            y: blockY(i) + spot.y,
            z: blockRear() + TERMINAL_POCKET
          }));
        }
      }
      b.label(b.unionAll(heads), "Terminal screws");
    }),
      DeviceBodySpec("legend", "emergency stop terminal numbers", "ABS white", b -> {
      // The terminal numbers are an inlay, flush with the rear face: the same shape is cut from the block.
      final pieces:Array<Feature> = [for (i in 0...count("blocks")) legend(b, blockY(i), blockRear())];
      b.label(b.unionAll(pieces), "Terminal numbers");
    }),
      DeviceBodySpec("head", "emergency stop mushroom head", materialSpec(), b -> {
      // Drawn released: the collar's foot stands `pressTravel` above the panel and reaches it when the head is pushed in. The head is
      // hollow underneath and slides over the operator's post, on its wall, at both ends of the travel.
      final above = aboveFace(), c = n("collarHeight"), h = n("headDiameter") / 2, travel = n("pressTravel");
      final post = postRadius();
      final socket = postTop() + travel + 1.0, collar = n("collarDiameter") / 2;
      b.label(cadkit.parametric.recording.Outline(post, travel).to("collar-foot", collar, travel).to("collar",
        collar, c).to("underside", h - 1.5, c + 1.5)
        .to("lower-edge", h, c + 4.0).to("side", h, above - 3.0).to("shoulder", h - 3.0, above - 0.6).to("crown",
        h - 8.0, above)
        .to("top", 0.0, above).to("axis", 0.0, socket).to("socket-floor", post, socket).close("socket-wall").turned(b),
        "Mushroom head");
    })];
  }

  /** The post the head slides over: a little narrower than the opening, and as tall as the head's travel plus the length it stays engaged. */
  function postRadius():Float return n("panelHole") / 2 - 1.0;
  function postTop():Float return n("pressTravel") + 3.0;

  /** Where each block's four terminal screws sit on its rear face, from the block's centre. */
  function terminalSpots():Array<{x:Float, y:Float}> return [for (sx in [-1.0, 1.0]) for (sy in [-1.0, 1.0]) {
    x: sx * 9.0, y: sy * (n("blockThickness") / 2 - 4.0)
  }];

  /** A block's terminal numbers, 0.3 mm deep in its rear face at `rear`, centred on y: 11 and 12, the NC pair, mirrored to read from behind. */
  function legend(b:DocumentBuilder, y:Float, rear:Float):Feature return b.strokeText("11 12", 2.4, 0.3, rear,
    rear + 0.3, {mirror: true, x: 0.0, y: y - 1.2});

  /** One block's centre across the base's depth. */
  function blockY(i:Int):Float return (i - (count("blocks") - 1) / 2) * n("blockThickness");

  /** The block's rear face: the base's back face less the block's length. */
  function blockRear():Float return -n("panelThickness") - n("nutThickness") - n("baseLength") - n("blockLength");

}
