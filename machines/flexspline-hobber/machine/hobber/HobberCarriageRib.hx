package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import std.collections.ReadonlyArray;
import std.thread.Once;

/** Separate unwelded X-carriage rib, sawn from bright drawn steel flat stock.
 * The scale carrier is a deliberate height interface derived from its head seat.
 * Hole geometry and purchase hardware come only from the declared joints. */
class HobberCarriageRib extends MachineComponent {
  /** ASSUMED shop acceptance floor. RCSC 2020 section 5.4/8.4 gives
   * mu=0.50 for bare blast-cleaned steel; qualify these small metric joints
   * with a coupon before release. No coating, oil or adhesive on the lands. */
  public static inline final ASSUMED_FAYING_FRICTION = 0.40;
  public static final ROLES:ReadonlyArray<String> = ["leftOuter", "leftInner", "rightInner", "scale"];
  public final role:String;
  /** The layout this rib is made for. */
  public final skeleton:HobberSkeleton;
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("machinekit.hobbing.carriage-rib",
    [P.choice("role", ROLES, "leftInner")], v -> HobberCarriageRib(HobberSkeleton.reference(), v))
    .numbered(v -> "HOBBER-X-RIB-" + v.token("role").toUpperCase())
    .procured(v -> Make(routeFor(HobberSkeleton.reference(), v.token("role")).process()))
    .requiring(v -> routeFor(HobberSkeleton.reference(), v.token("role")).requirements()));
  public function new(skeleton:HobberSkeleton, ?overrides:ComponentValues) {
    final v = P.resolve([P.choice("role", ROLES, "leftInner")], overrides);
    super("HOBBER-X-RIB-" + v.token("role").toUpperCase(), "Bolted bright drawn steel carriage rib", "steel", false,
      v);
    role = v.token("role");
    this.skeleton = skeleton;
    addConnector("datum", Mount, F.identity());
    // Blast-clean the dry steel lands; no bond or dowel credit in rib slip.
    addFacet(routeFor(skeleton, role));
    addFacet(materia.machine.component.EngineeringMetadata
      .assumed("Bright drawn bar and dry bolted joint remain unqualified"));
  }
  override public function componentType():Null<ComponentType> return recipeType();

  /** The rib's own frame in the part datum frame: its top, where it bolts to the carriage's underside, +Z down into the rib. */
  public static function frameFor(skeleton:HobberSkeleton, role:String):materia.assembly.AssemblyRecord.AssemblyFrame
    return HobberCarriageRib(skeleton, ComponentValues().setToken("role", role)).interfaceFrame(-1);

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final band = band();
    var body:Null<materia.cad.parametric.Feature> = null;
    b.group("Stock", () -> {
      final length = b.length("rib.length",
        skeleton.columnRear - 140).derivedBy("front window's rear edge (x 140) to the column rear");
      final thickness = b.length("rib.thickness",
        band.high - band.low).derivedBy("the rib's band across the carriage (layout)");
      final height = b.length("rib.height", HobberXCarriage.xCarriageBottom(skeleton)
        - band.bottom).derivedBy("rib bottom to the carriage underside");
      body = b.label(b.block(length, thickness, height), "Bright bar");
    });
    HobberRecording.datum(b, "plate", F.identity());
    if (role == "scale") {
      HobberRecording.datum(b, "scale-head",
        F.compose(F.inverse(interfaceFrame(-1)), scaleHeadFace().frame));
    }
    return body;
  }

  function scaleHeadFace():BoltedFace return HobberScales.carrierFace(HobberScales.x(skeleton), [0.0, 0, 0], 8,
    HobberXCarriage.xCarriageBottom(skeleton) - band().bottom);
  override public function machinable():Bool return true;
  public function band():{low:Float, high:Float, bottom:Float} return bandFor(skeleton, role);
  static function bandFor(skeleton:HobberSkeleton, role:String):{low:Float, high:Float,
    bottom:Float} return switch role {
      case "leftOuter": {low: -180.0, high: -160.0, bottom: HobberXCarriage.xCarriageBottom(skeleton) - 40.0};
      case "leftInner": {low: -140.0, high: -120.0, bottom: HobberXCarriage.xCarriageBottom(skeleton) - 40.0};
      case "rightInner": {low: 120.0, high: 140.0, bottom: HobberXCarriage.xCarriageBottom(skeleton) - 40.0};
      case "scale":
        final box = HobberScales.carrierBox(HobberScales.x(skeleton), HobberScales.HEAD_CARRIER_MARGIN);
        {
          low: box[2], high: box[3], bottom: HobberScales.headFace(HobberScales.x(skeleton))[2]
        };
      case _: throw "Unknown carriage rib";
    };
  static function routeFor(skeleton:HobberSkeleton, role:String):ManufacturingRoute {
    final b = bandFor(skeleton, role);
    var width = HobberXCarriage.xCarriageBottom(skeleton) - b.bottom;
    var thickness = b.high - b.low;
    // The scale carrier is a deliberate height/width interface, milled from
    // the next five-mm nominal square. No stock tolerance is called vendor data.
    if (role == "scale") {
      final nominal = Math.ceil(Math.max(width, thickness) / 5) * 5;
      width = nominal;
      thickness = nominal;
    }
    final blank:materia.machine.component.ManufacturingRoute.BarBlank = {
      width: width,
      thickness: thickness,
      length: 246,
      source: "nominal bright drawn steel section; supplier quote and blast-cleaned faying-face qualification pending",
      assumed: true
    };
    final faces:Array<materia.machine.component.ManufacturingRoute.MachinedFace> = [{
      name: "bare blast-cleaned steel faying face, mu>=0.40 ASSUMED until coupon-qualified; mask block-pad datums, no paint/oil/adhesive; holes drilled, counterbored and match-reamed",
      tolerance: 0.1,
      roughnessRa: null
    }];
    return role == "scale" ? ManufacturingRoute.milledFromBar(blank, faces) : ManufacturingRoute.sawnBar(blank,
      faces);
  }
  public function interfaceFrame(into:Float):materia.assembly.AssemblyRecord.AssemblyFrame {
    final b = band();
    return BoltedFace.frameOf({x: 263, y: (b.low + b.high) / 2, z: HobberXCarriage.xCarriageBottom(skeleton)},
      {x: 0, y: 0, z: into}, {x: 1, y: 0, z: 0});
  }
  public function boltSize():String return role == "scale" ? "M5" : "M6";
  public function boltXs():Array<Float> {
    final xs:Array<Float> = [155, 195, 235, 275, 315, 365];
    if (role == "scale") {
      // Keep the attachment counterbores clear of the head's upward tapped
      // bores, including their required edge-support annuli.
      xs[2] = 220;
      xs[4] = 325;
    }
    return xs;
  }
  public function pinXs():Array<Float> return [175, 345];
  override public function fasteningFaces():Array<BoltedFace> {
    final b = band();
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(boltSize());
    final recess = screw.headHeight + 0.5;
    final faces = [BoltedFace.clamped("plate", recordedDatum("plate"),
      [for (x in boltXs()) {x: x - 263, y: 0.0}], screw.clearanceMedium,
      HobberXCarriage.xCarriageBottom(skeleton) - b.bottom - recess, {
        size: boltSize(),
        recess: {
          diameter: screw.headDiameter + 2,
          depth: recess
        },
        drawn: false
      })];
    if (role == "scale") faces.push(scaleHeadFace().at(recordedDatum("scale-head")));
    return faces;
  }
  override public function pinnedFaces():Array<PinnedFace> return [PinnedFace("plate-pins",
    recordedDatum("plate"), [for (x in pinXs()) {x: x - 263, y: 0.0}], 4, 8)];
}
