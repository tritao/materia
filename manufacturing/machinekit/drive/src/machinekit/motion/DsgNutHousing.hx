package machinekit.motion;
import cadkit.modeling.Axis;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.HoleSpec.HoleKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.MountingHoles;
import machinekit.motion.SfuFamilyData.DsgHousingReference;
import materia.assembly.AssemblyFrames as F;

/** DSG housing: base Y=0, shaft +Z at Y=h, nut flange seats on Z=0.
 * SFU nut must be rotated 90 degrees about Z so its flats match housing height.
 * Published tables omit blind thread depths: caller supplies them for clearance/engagement modelling.
 */
class DsgNutHousing extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final spec:DsgHousingReference;
  public final baseThreadDepth:Float;
  public final flangeThreadDepth:Float;
  public function new(model:String = "DSG16H", baseThreadDepth:Float = 0, flangeThreadDepth:Float = 0) {
    var s = SfuFamilyData.housing(model);
    if (!Math.isFinite(baseThreadDepth + flangeThreadDepth)
      || baseThreadDepth <= 0 || flangeThreadDepth <= 0 || baseThreadDepth > s.height
      || flangeThreadDepth > s.length) {
      throw "DSG needs explicit finite thread depths within the housing";
    }
    super("DSG-" + model + "-BD" + Dimension.format(baseThreadDepth) + "-FD" + Dimension.format(flangeThreadDepth),
      "DSG SFU nut housing " + model,
      "unspecified");
    spec = s;
    this.baseThreadDepth = baseThreadDepth;
    this.flangeThreadDepth = flangeThreadDepth;
    addFacet(EngineeringMetadata.assumed(""));
    lockManufacturingMaterial("unspecified");
    addConnector("base", Mount, F.translation(0, 0, 0));
    addConnector("shaft", Axis, F.axial(0, s.shaftHeight, 0));
    addConnector("nutFace", Mount, F.axial(0, s.shaftHeight, 0));
    var i = 1;
    for (x in [-s.holePitchX / 2, s.holePitchX / 2]) {
      for (z in [s.firstHole, s.firstHole + s.holePitchZ]) {
        addConnector("baseBolt" + i++,
          Mount,
          F.alongY(x, 0, z, 0, -1, 0));
      }
    }
    i = 1;
    for (p in flangePattern()) addConnector("nutBolt" + i++, Mount, F.axial(p.x, s.shaftHeight + p.y, 0));
  }
  public function flangePattern():Array<{x:Float, y:Float}> return [for (a in [135, 180, 225, 315, 0, 45]) {
    x: spec.flangePcd / 2 * Math.cos(a * Math.PI / 180), y: spec.flangePcd / 2 * Math.sin(a * Math.PI / 180)
  }];
  override public function hasGeometry():Bool return true;
  /** The chamfered block bored for the nut, tapped from its base for the mounting bolts and from its face for the nut flange. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var s = spec, w = s.width / 2, h = s.height, e = s.chamfer;
    var body = b.label(new cadkit.parametric.recording.Outline(-w, 0).line(w, 0).line(w, h - e).line(w - e,
      h).line(-w + e, h).line(-w, h - e).close()
      .extruded(b, new Plane(new Vector(0, 0, 0), Vector.X(), Vector.Z()), s.length), "Block");
    // The nut face is z = 0, drilled along +Z.
    var holes:Array<cadkit.parametric.HoleSpec> = [{
      frame: F.identity(),
      x: 0.0,
      y: s.shaftHeight,
      diameter: s.bore,
      depth: s.length,
      through: true,
      kind: Bore,
      name: "bore"
    }];
    if (detail != Envelope) {
      // The base (y = 0), drilled up (+Y): the face's x is the block's, its y runs along -Z.
      var base = F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0]);
      holes = holes.concat(MountingHoles.placed(MountingHoles.tapped([for (x in [-s.holePitchX / 2, s.holePitchX / 2])
        for (z in [
          s.firstHole,
          s.firstHole + s.holePitchZ
        ]) {
          x: x,
          y: -z
        }], s.baseThread, baseThreadDepth, false, "baseBolt"), base));
      holes = holes.concat(MountingHoles.tapped([for (p in flangePattern()) {x: p.x, y: s.shaftHeight + p.y}],
        s.flangeThread, flangeThreadDepth,
        false, "nutBolt"));
    }
    return b.label(b.holes(body, holes), "Bore and tapped holes");
  }
  public static function familyRecipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.dsg-nut-housing",
      [
        P.choice("model", SfuFamilyData.housingModels(), "DSG16H"),
        P.length("baseThreadDepth", 10),
        P.length("flangeThreadDepth", 10)
      ],
      v -> new DsgNutHousing(v.token("model"), v.number("baseThreadDepth"), v.number("flangeThreadDepth")),
      true,
      false,
      null,
      false).procured(_ -> Buy(null, null, null))
      .requiringInputs(["model", "baseThreadDepth", "flangeThreadDepth"]));
  }
  override public function componentType():Null<ComponentType> return familyRecipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("model",
    spec.model).setNumber("baseThreadDepth",
    baseThreadDepth).setNumber("flangeThreadDepth",
    flangeThreadDepth);
}
