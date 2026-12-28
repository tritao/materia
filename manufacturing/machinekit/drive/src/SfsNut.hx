package machinekit.motion;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.motion.SfsFamilyData.SfsNutReference;

/** High-lead SFS flange nut from the pinned spec sheet (`SfsFamilyData`): barrel, flange with two flats at the screw
 * end, six clearance holes. The race root is the nominal less one ball, an engineering assumption as for SFU nuts. */
class SfsNut extends LeadScrewNut {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final spec:SfsNutReference;
  public static function mountScrewFor(hole:Float):String return if (hole <= 5.5) "M5" else if (hole <= 6.6) "M6"
    else if (hole <= 9) "M8" else "M10";
  public function new(model:String = "BSC-AAM-SFSR-032-32") {
    final s = SfsFamilyData.nut(model);
    super(LeadScrewThread(Ball, s.diameter, s.lead, 1, RightHand, s.diameter - s.ball), 6, true, BallNut,
      {
        bodyDiameter: s.barrel,
        bodyLength: s.length,
        flangeDiameter: s.flange,
        flangeThickness: s.thickness,
        flangeOffset: 0,
        boltCircleDiameter: s.pcd,
        mountScrew: mountScrewFor(s.hole)
      });
    spec = s;
    setMaterial("steel");
  }
  override public function boltPattern():Array<{x:Float, y:Float}> return [for (a in [30, 90, 150, 210, 270, 330]) {
    x: boltCircleDiameter / 2 * Math.cos(a * Math.PI / 180),
    y: boltCircleDiameter / 2 * Math.sin(a * Math.PI / 180)
  }];
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = super.record(b, detail);
    final s = spec;
    if (body == null) return null;
    final tools:Array<Feature> = [];
    final flat = s.flats / 2;
    for (side in [-1, 1]) {
      final y0 = side < 0 ? -flat - 2 * s.flange : flat;
      tools.push(b.label(b.boxBetween(-s.flange / 2, s.flange / 2, y0, y0 + 2 * s.flange, -0.1, s.thickness + 0.1),
        side < 0 ? "Flat -Y" : "Flat +Y"));
    }
    if (detail != Envelope) {
      for (k => p in boltPattern())
        tools.push(b.label(b.cylinderZ(s.hole / 2, -0.1, s.thickness + 0.1, p.x, p.y), 'Flange hole ${k + 1}'));
    }
    return b.label(b.cutAll(body, tools), "Flange flats and holes");
  }
  public static function familyRecipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.sfs-nut",
      [P.choice("model", SfsFamilyData.models(), "BSC-AAM-SFSR-032-32")], v -> SfsNut(v.token("model")))
      .numbered(v -> v.token("model") + "-NUT"));
  }
  override public function componentType():Null<ComponentType> return familyRecipeType();
  override public function values():ComponentValues return ComponentValues().setToken("model",
    spec.model).setToken("material", materialSpec());
}
