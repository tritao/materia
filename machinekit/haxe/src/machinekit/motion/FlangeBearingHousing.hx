package machinekit.motion;

import materia.assembly.AssemblyFrames;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentValue.*;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ToolSpec;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import machinekit.standard.ClearanceFit;
import machinekit.standard.BearingFit.BearingHousingFit;
import machinekit.standard.BearingFit;
import machinekit.standard.DeepGrooveBearing;
import machinekit.standard.SocketHeadCapScrew;

/** Compact flange-style bearing housing: a square flange with a central bore for `bearing` and
 * four mounting screws around it, all along the bore axis -- the same face/bolt-circle layout as
 * `NemaStepper`, not a classic two-bolt pillow block whose base is perpendicular to the bore.
 * CAD frame: mounting face at z=0, flange toward +Z. Connectors: `bore` (axis, mid-depth) for the
 * bearing, and `bolt1`..`bolt4` (mount), all with +Y along +Z.
 */
class FlangeBearingHousing extends MachineComponent {
  public final bearing:DeepGrooveBearing;
  public final face:Float;
  public final depth:Float;
  public final boltSpacing:Float;
  public final mountScrew:String;
  public final fit:BearingHousingFit;
  public final allowance:Float;

  public function new(bearing:DeepGrooveBearing, fit:BearingHousingFit = Slip) {
    var wall = Math.max(6, bearing.outside * 0.2);
    var depth = bearing.width + wall;
    var mountScrew = bearing.bore <= 12 ? "M5" : bearing.bore <= 20 ? "M6" : "M8";
    // Bolts sit mid-wall on the diagonal; the face grows so each screw head keeps 1 mm of edge.
    var boltSpacing = bearing.outside + wall;
    var edge = Math.max(wall / 2, SocketHeadCapScrew.catalog().get(mountScrew).headDiameter / 2 + 1);
    var face = boltSpacing + 2 * edge;
    super('PILLOWBLOCK-${bearing.designation}', 'Flange bearing housing for ${bearing.designation}', "cast iron");
    if (Std.isExactType(this, FlangeBearingHousing)) addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    this.bearing = bearing;
    this.face = face;
    this.depth = depth;
    this.boltSpacing = boltSpacing;
    this.mountScrew = mountScrew;
    this.fit = fit;
    this.allowance = BearingFit.housingAllowance(fit, bearing.outside);
    addConnector("bore", Axis, AssemblyFrames.axial(0, 0, depth / 2));
    var i = 1;
    for (point in boltPattern()) addConnector('bolt${i++}', Mount, AssemblyFrames.axial(point.x, point.y, 0));
    // A single convex hull would fill the bearing bore and all four bolt
    // clearances, making seated screws collide with the housing in simulation.
    var collision = machinekit.component.PartRecordings.evaluate(b -> drawing(b, Preview));
    try addFacet(machinekit.component.CollisionHullFacet.fromExtrusion(collision, 0, depth)) catch (error:Dynamic) {
      collision.close();
      throw error;
    }
    collision.close();
  }

  /** Bolt centres on the mounting face, counter-clockwise from (+,+). */
  public function boltPattern():Array<{x:Float, y:Float}> {
    var h = boltSpacing / 2;
    return [{x: h, y: h}, {x: -h, y: h}, {x: -h, y: -h}, {x: h, y: -h}];
  }

  override public function hasGeometry():Bool return true;

  /** The square block bored for the bearing; the preview drills the bolt pattern through it. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    return drawing(b, detail);
  }

  /** The block, its bore and (outside the envelope) its bolt holes; the constructor's collision hulls come from it too. */
  function drawing(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):cadkit.parametric.Feature {
    var holes = [machinekit.component.MountingHoles.bore("bore", bearing.outside + allowance, depth)];
    if (detail != Envelope) holes = holes.concat(machinekit.component.MountingHoles.clearance(boltPattern(), mountScrewPart(10).clearanceDiameter(Medium), depth));
    return b.label(b.holes(b.label(b.boxBetween(-face / 2, face / 2, -face / 2, face / 2, 0, depth), "Block"), holes), "Bore and bolts");
  }

  /** Screw that fits the housing's mounting holes. */
  public function mountScrewPart(length:Float):SocketHeadCapScrew return SocketHeadCapScrew.metric(mountScrew, length);

  override public function toolSpecs():Array<ToolSpec> return [new ToolSpec(
    "bearingSeat",
    [ComponentRecipeSupport.toolDepth(bearing.width)]
  )];

  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "bearingSeat") return bearing.housingSeat(values.number("depth"), fit);
    return super.buildTool(name, values);
  }

  private static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType(
      "machinekit.motion.flange-bearing-housing",
      [
        ComponentRecipeSupport.catalog("bearing", DeepGrooveBearing.catalog(), "608"),
        ComponentRecipeSupport.flag("shielded", true),
        ComponentRecipeSupport.choice("fit", ["Slip", "Transition", "Interference"], "Slip")
      ],
      v -> new FlangeBearingHousing(
        DeepGrooveBearing.metric(v.token("bearing"), v.boolean("shielded")),
        ComponentRecipeSupport.fit(v.token("fit"))
      )
    ).numbered(v -> 'FLANGE-HOUSING-${v.token("bearing")}-${v.token("fit").toUpperCase()}')
      .procured(_ -> Make("casting and machining")));
  }

  override public function componentType():Null<ComponentType> return Std.isExactType(this,
    FlangeBearingHousing) ? recipeType() : null;

  override public function values():ComponentValues {
    return new ComponentValues().setToken("bearing", this.bearing.spec.designation).setBoolean(
      "shielded",
      this.bearing.shielded
    ).setToken(
      "fit",
      Std.string(this.fit)
    ).setToken(
      "material",
      materialSpec()
    );
  }

}
