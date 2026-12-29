package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.Bom;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.standard.SocketHeadCapScrew;
import materia.project.JsonText;
import std.thread.Once;

/** One radial tapped set-screw hole in a shaft coupling. `z` is the axial location and `angle`
 * is measured in radians from local +X toward +Y. The thread flanks are not modelled. */
typedef ShaftCouplingSetScrew = {
  var z:Float;
  var angle:Float;
}

/** Rigid sleeve coupling joining two shaft ends, with an independent bore on each side (a
 * reducer coupling when they differ). Preview includes configurable radial tapped holes for
 * the semantic set screws, through the wall into the bore; Envelope keeps the turned sleeve and bores only.
 * CAD frame: axis along +Z, side A face at z=0, side B face at z=length, matching
 * `DeepGrooveBearing`. Connectors: `sideA`, `sideB` (faces) and `axis` (mid-length), all with
 * +Y along +Z.
 */
class ShaftCoupling extends MachineComponent {
  /** It spins about its own +Z, along which it is built. */
  override public function spinAxis():Null<materia.assembly.AssemblyRecord.AssemblyFrame>
    return AssemblyFrames.identity();
  override public function fastensByForm():Bool return true;

  public final outerDiameter:Float;
  public final length:Float;
  public final setScrew:String;
  public final setScrews:Array<ShaftCouplingSetScrew>;
  public final setScrewHoleDiameter:Float;

  public function new(public final boreA:Float,
      public final boreB:Float,
      ?outerDiameter:Float,
      ?length:Float,
      ?setScrews:Array<ShaftCouplingSetScrew>) {
    if (!(boreA > 0) || !(boreB > 0)) throw "Shaft coupling needs positive bore diameters";
    final maxBore = Math.max(boreA, boreB);
    final wall = Math.max(3, maxBore * 0.4);
    final od = outerDiameter ?? maxBore + 2 * wall;
    final len = length ?? maxBore * 3;
    if (!(od > maxBore)) throw "Shaft coupling outer diameter must be larger than both bores";
    if (!(len > 0)) throw "Shaft coupling needs a positive length";
    final a = Dimension.format(boreA);
    final b = Dimension.format(boreB);
    final size = '${Dimension.format(od)}x${Dimension.format(len)}';
    super('COUPLING-${a}x$b-$size', 'Shaft coupling $a to $b mm, $size', "aluminium 6061");
    this.outerDiameter = od;
    this.length = len;
    setScrew = if (this.outerDiameter <= 20) "M3" else if (this.outerDiameter <= 30) "M4" else "M5";
    setScrewHoleDiameter = SocketHeadCapScrew.catalog().get(setScrew).tapDrill;
    final resolvedScrews = setScrews?.copy() ?? defaultSetScrews(len);
    this.setScrews = resolvedScrews;
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    validateSetScrews(resolvedScrews);
    addConnector("sideA", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, this.length / 2));
    addConnector("sideB", Face, AssemblyFrames.axial(0, 0, this.length));
    var i = 1;
    for (hole in this.setScrews) {
      final x = this.outerDiameter / 2 * Math.cos(hole.angle);
      final y = this.outerDiameter / 2 * Math.sin(hole.angle);
      addConnector('setScrew${i++}',
        Mount,
        AssemblyFrames.alongY(x, y, hole.z, Math.cos(hole.angle), Math.sin(hole.angle), 0));
    }
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.shaft-coupling",
      [
        ComponentRecipeSupport.length("boreA", 8),
        ComponentRecipeSupport.length("boreB", 8),
        ComponentRecipeSupport.length("outerDiameter", 20),
        ComponentRecipeSupport.length("length", 30),
        ComponentRecipeSupport.text("setScrews", '[{"z":7.5,"angle":0},{"z":22.5,"angle":0}]')
      ],
      v -> ShaftCoupling(v.number("boreA"),
      v.number("boreB"),
      v.number("outerDiameter"),
      v.number("length"),
      ShaftCoupling.setScrewsFromText(v.token("setScrews"))),
      true).procured(_ -> Buy(null, null, null)));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(ShaftCoupling) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setNumber("boreA",
    boreA).setNumber("boreB",
    boreB).setNumber("outerDiameter",
    outerDiameter).setNumber("length",
    length).setToken("setScrews",
    materia.project.CanonicalJson.write(setScrews)).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The turned sleeve less its two bores; Preview adds the set-screw holes, each tapped through the wall into the bore. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final axis = Vector.Z();
    final origin = Vector(0, 0, 0);
    final body = b.label(b.cylinderAlong(origin, axis, outerDiameter / 2, 0, length), "Stock · Sleeve");
    final tools:Array<Feature> = [
      b.cylinderAlong(origin, axis, boreA / 2, -0.1, length / 2 + 0.1),
      b.cylinderAlong(origin, axis, boreB / 2, length / 2 - 0.1, length + 0.1)
    ];
    final labels = [
      "bore A",
      "bore B"
    ];
    if (detail != Envelope) {
      for (i in 0...setScrews.length) {
        final hole = setScrews[i];
        final radial = Vector(Math.cos(hole.angle), Math.sin(hole.angle), 0);
        tools.push(b.cylinderAlong(Vector(0, 0, hole.z), radial, setScrewHoleDiameter / 2, 0,
          outerDiameter / 2 + 0.1));
        labels.push('set screw ${i + 1}');
      }
    }
    return b.label(b.cutAll(body, tools, labels), detail == Envelope ? "Bores" : "Bores and set-screw holes");
  }

  /** Set screw that clamps the coupling to a shaft. */
  public function setScrewPart(length:Float):SocketHeadCapScrew return SocketHeadCapScrew.metric(setScrew, length);

  /** Coupling BOM, optionally including one semantic set screw for each radial hole. */
  public function billOfMaterials(screwLength:Float = 10):Bom {
    final result = Bom();
    result.addComponent(this);
    if (setScrews.length > 0) result.addComponent(setScrewPart(screwLength), setScrews.length);
    return result;
  }

  static function defaultSetScrews(length:Float):Array<ShaftCouplingSetScrew> return [
    {z: length * 0.25, angle: 0},
    {z: length * 0.75, angle: 0}
  ];

  function validateSetScrews(holes:Array<ShaftCouplingSetScrew>):Void {
    for (i in 0...holes.length) {
      final hole = holes[i];
      final endMargin = setScrewPart(10).diameter * 1.5;
      if (hole == null || hole.z < endMargin || hole.z > length - endMargin || !Math.isFinite(hole.z)
        || !Math.isFinite(hole.angle)) {
        throw "Shaft coupling set screw location must clear both ends by 1.5 screw diameters";
      }
      for (j in 0...i) {
        if (Math.abs(holes[j].z - hole.z) < 1e-6
          && Math.abs(holes[j].angle - hole.angle) < 1e-6) {
          throw "Shaft coupling set screw locations must be unique";
        }
      }
    }
  }

  public static function setScrewsFromText(text:String):Array<ShaftCouplingSetScrew> {
    final rows = JsonText.parse(text, "set screws").asList();
    if (rows == null) throw "Set screws must be a JSON array";
    return [for (row in rows) {
      final obj = row.asObject();
      if (obj == null) throw "Set screw entry must be an object";
      {
        z: obj.number("z") ?? 0.0, angle: obj.number("angle") ?? 0.0
      };
    }];
  }
}
