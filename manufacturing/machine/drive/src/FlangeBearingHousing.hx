package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ToolSpec;

import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.MachineComponent;
import materia.machine.standard.BearingFit;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.SocketHeadCapScrew;
import std.thread.Once;

/** Compact flange-style bearing housing: a square flange with a central bore for `bearing` and
 * four mounting screws around it, all along the bore axis -- the same face/bolt-circle layout as
 * `NemaStepper`, not a classic two-bolt pillow block whose base is perpendicular to the bore.
 * CAD frame: mounting face at z=0, flange toward +Z. Connectors: `bore` (axis, mid-depth) for the
 * bearing, and `bolt1`..`bolt4` (mount), all with +Y along +Z.
 */
class FlangeBearingHousing extends MachineComponent {
  public final face:Float;
  public final depth:Float;
  public final boltSpacing:Float;
  public final mountScrew:String;
  public final allowance:Float;

  public function new(public final bearing:DeepGrooveBearing, public final fit:BearingHousingFit = Slip) {
    final wall = Math.max(6, bearing.outside * 0.2);
    final depth = bearing.width + wall;
    final mountScrew = if (bearing.bore <= 12) "M5" else if (bearing.bore <= 20) "M6" else "M8";
    // Bolts sit mid-wall on the diagonal; the face grows so each screw head keeps 1 mm of edge.
    final boltSpacing = bearing.outside + wall;
    final edge = Math.max(wall / 2, SocketHeadCapScrew.catalog().get(mountScrew).headDiameter / 2 + 1);
    final face = boltSpacing + 2 * edge;
    super('PILLOWBLOCK-${bearing.designation}', 'Flange bearing housing for ${bearing.designation}', "cast iron");
    this.face = face;
    this.depth = depth;
    this.boltSpacing = boltSpacing;
    this.mountScrew = mountScrew;
    this.allowance = BearingFit.housingAllowance(fit, bearing.outside);
    if (isExactly(FlangeBearingHousing)) {
      addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    addConnector("bore", Axis, AssemblyFrames.axial(0, 0, depth / 2));
    var i = 1;
    for (point in boltPattern()) addConnector('bolt${i++}', Mount, AssemblyFrames.axial(point.x, point.y, 0));
    // A single convex hull would fill the bearing bore and all four bolt
    // clearances, making seated screws collide with the housing in simulation.
    final collision = materia.machine.component.PartRecordings.evaluate(b -> drawing(b, Preview));
    defer collision.close();
    addFacet(materia.machine.component.CollisionHullFacet.fromExtrusion(collision, 0, depth));
  }

  /** Bolt centres on the mounting face, counter-clockwise from (+,+). */
  public function boltPattern():Array<{x:Float, y:Float}> {
    final h = boltSpacing / 2;
    return [{x: h, y: h}, {x: -h, y: h}, {x: -h, y: -h}, {x: h, y: -h}];
  }

  override public function hasGeometry():Bool return true;

  /** The square block bored for the bearing; the preview drills the bolt pattern through it. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return drawing(b, detail);
  }

  /** The block, its bore and (outside the envelope) its bolt holes; the constructor's collision hulls come from it too. */
  function drawing(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):materia.cad.parametric.Feature {
    var holes = [materia.machine.component.MountingHoles.bore("bore", bearing.outside + allowance, depth)];
    if (detail != Envelope) {
      holes = holes.concat(materia.machine.component.MountingHoles.clearance(boltPattern(),
        mountScrewPart(10).clearanceDiameter(Medium), depth));
    }
    return b.label(b.holes(b.label(b.boxBetween(-face / 2, face / 2, -face / 2, face / 2, 0, depth), "Block"), holes),
      "Bore and bolts");
  }

  /** Screw that fits the housing's mounting holes. */
  public function mountScrewPart(length:Float):SocketHeadCapScrew return SocketHeadCapScrew.metric(mountScrew, length);

  override public function toolSpecs():Array<ToolSpec> return [ToolSpec("bearingSeat",
    [ComponentRecipeSupport.toolDepth(bearing.width)])];

  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "bearingSeat") return bearing.housingSeat(values.number("depth"), fit);
    return super.buildTool(name, values);
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.flange-bearing-housing",
      [
        ComponentRecipeSupport.catalog("bearing", DeepGrooveBearing.catalog(), "608"),
        ComponentRecipeSupport.flag("shielded", true),
        ComponentRecipeSupport.choice("fit", ["Slip", "Transition", "Interference"], "Slip")
      ],
      v -> FlangeBearingHousing(DeepGrooveBearing.metric(v.token("bearing"), v.boolean("shielded")),
      BearingFit.housingFromToken(v.token("fit"))))
      .numbered(v -> 'FLANGE-HOUSING-${v.token("bearing")}-${v.token("fit").toUpperCase()}')
      .procured(_ -> Make("casting and machining")));
  }

  override public function componentType():Null<ComponentType> return isExactly(FlangeBearingHousing)
    ? recipeType() : null;

  override public function values():ComponentValues {
    return ComponentValues().setToken("bearing", this.bearing.spec.designation).setBoolean("shielded",
      this.bearing.shielded).setToken("fit",
      '${this.fit}').setToken("material",
      materialSpec());
  }

}
