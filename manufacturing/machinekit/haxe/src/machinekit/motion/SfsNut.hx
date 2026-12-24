package machinekit.motion;
import cadkit.modeling.*;
import machinekit.component.*;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.motion.SfsFamilyData.SfsNutReference;

/** High-lead SFS flange nut from the pinned spec sheet (`SfsFamilyData`): barrel, flange with two flats at the screw
 * end, six clearance holes. The race root is the nominal less one ball, an engineering assumption as for SFU nuts. */
class SfsNut extends LeadScrewNut {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final spec:SfsNutReference;
  public static function mountScrewFor(hole:Float):String return hole <= 5.5 ? "M5" : hole <= 6.6 ? "M6" : hole <= 9
    ? "M8" : "M10";
  public function new(model:String = "BSC-AAM-SFSR-032-32") {
    var s = SfsFamilyData.nut(model);
    super(new LeadScrewThread(Ball, s.diameter, s.lead, 1, RightHand, s.diameter - s.ball), 6, true, BallNut,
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
  override public function geometry(detail:ComponentDetail = Preview):Part {
    var body = super.geometry(detail), s = spec;
    return Solids.building([body], owned -> {
      var tools:Array<Part> = [];
      for (side in [-1, 1]) {
        var raw = Part.box(s.flange, s.flange * 2, s.thickness + 0.2),
          flat = Solids.named(raw.translated(new Vector(0, side * (s.flats / 2 + s.flange), -0.1)),
            side < 0 ? "flat-neg" : "flat-pos");
        raw.close();
        owned.push(flat);
        tools.push(flat);
      }
      if (detail != Envelope) {
        var i = 0;
        for (p in boltPattern()) {
          var hole = Solids.named(Part.cylinderSpan(s.hole / 2, -0.1, s.thickness + 0.1, p.x, p.y),
            'flange-hole-${i++}');
          owned.push(hole);
          tools.push(hole);
        }
      }
      return Solids.cut(body, tools);
    });
  }
  public static function familyRecipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.sfs-nut",
      [P.choice("model", SfsFamilyData.models(), "BSC-AAM-SFSR-032-32")], v -> new SfsNut(v.token("model")))
      .numbered(v -> v.token("model") + "-NUT"));
  }
  override public function componentType():Null<ComponentType> return familyRecipeType();
  override public function values():ComponentValues return new ComponentValues().setToken("model",
    spec.model).setToken("material", materialSpec());
}
