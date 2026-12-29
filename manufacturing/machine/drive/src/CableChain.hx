package materia.machine.motion;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** Assumed catalogue-class cable chain. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class CableChain extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("bendRadius", 75),
    P.length("innerWidth", 40),
    P.length("innerHeight", 25),
    P.length("wall", 3),
    P.length("travel", 2800),
    P.quantity("fillArea", 400, "mm2"),
    P.scalar("maxFill", 0.6, 0, 1)
  ];
  public function new(?v:ComponentValues) {
    super("cable-chain", "cable chain", "PA12 nylon", inputs(), v);
    positive(["bendRadius", "innerWidth", "innerHeight", "wall", "travel", "maxFill"]);
    require(n("bendRadius") > n("innerHeight") / 2 + n("wall"), "bend radius too small for chain height");
    require(n("fillArea") <= n("innerWidth") * n("innerHeight") * n("maxFill"), "chain fill exceeds available area");
    addConnector("fixed", Mount, F.translation(0, 0, 0));
    addConnector("moving", Mount, movingFrame(n("travel") / 2));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.cable-chain", inputs(), v -> CableChain(v))
      .numbered(partNumber).procured(_ -> Buy(null, null, null)).requiringInputs([
        "bendRadius",
        "innerWidth",
        "innerHeight"
      ], [
        "travel",
        "fillArea"
      ], []));
  }
  public static function partNumber(v:ComponentValues):String
    return 'CHAIN-ASSUMED-${Dimension.format(v.number("innerWidth"))}x${Dimension.format(v.number("innerHeight"))}-'
      + 'R${Dimension.format(v.number("bendRadius"))}-L${Dimension.format(v.number("travel") / 2 + Math.PI * v.number("bendRadius"))}';
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;

  /** The chain at mid-travel, its fixed end at the origin. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    return recordAt(b, n("travel") / 2, detail);
  }

  /** The chain with its moving end at `position` along the travel. */
  public function geometryAt(position:Float, detail:ComponentDetail = Preview):Part
    return PartRecordings.evaluate(b -> recordAt(b, position, detail));

  /**
   * The hollow link section run along the centreline (`path`): the lower run from the fixed end, the bend about the X axis
   * and the upper run back to the moving end; links and pins are nominal. The envelope is the box the chain sweeps over
   * its whole travel.
   */
  public function recordAt(b:DocumentBuilder, position:Float, detail:ComponentDetail):Feature {
    movingFrame(position);
    final h = n("innerHeight") + 2 * n("wall");
    final w = n("innerWidth") + 2 * n("wall");
    final r = n("bendRadius");
    if (detail == Envelope) {
      return b.label(b.boxBetween(-w / 2, w / 2, -n("travel") / 2, n("travel") / 2 + r + h / 2,
        -h / 2, 2 * r + h / 2),
        "Travel envelope");
    }
    final delta = position - n("travel") / 2;
    final lower = position / 2;
    function run(width:Float, height:Float):Feature {
      final section = Outline(-width / 2, -height / 2).line(width / 2, -height / 2).line(width / 2,
        height / 2).line(-width / 2, height / 2)
        .close();
      final pieces:Array<Feature> = [b.revolve(section.profile(b,
        Plane(Vector(0, lower, 0), Vector.X(), Vector.Y())), Vector(0, lower, r), Vector.X(),
        Math.PI)];
      if (lower > 1e-9) pieces.push(section.extruded(b, Plane(Vector(0, 0, 0), Vector.X(), Vector.Y()), lower));
      if (lower - delta > 1e-9) {
        pieces.push(section.extruded(b,
          Plane(Vector(0, lower, 2 * r), Vector.X(), Vector.Y().scale(-1)),
          lower - delta));
      }
      return b.unionAll(pieces);
    }
    return b.label(b.cutAll(b.label(run(w, h), "Links"), [run(n("innerWidth"), n("innerHeight"))]), "Chain");
  }

  public static function sized(innerWidth:Float = 25,
      innerHeight:Float = 15,
      bendRadius:Float = 75,
      wall:Float = 4,
      travel:Float = 2000):CableChain {
    return CableChain(ComponentValues()
      .setNumber("innerWidth", innerWidth)
      .setNumber("innerHeight", innerHeight)
      .setNumber("bendRadius", bendRadius)
      .setNumber("wall", wall)
      .setNumber("travel", travel)
      .setNumber("fillArea", innerWidth * innerHeight * 0.4));
  }

  public function innerWidth():Float return n("innerWidth");
  public function innerHeight():Float return n("innerHeight");
  public function wall():Float return n("wall");
  public function bendRadius():Float return n("bendRadius");
  public function linkHeight():Float return n("innerHeight") + 2 * n("wall");
  public function outerWidth():Float return n("innerWidth") + 2 * n("wall");
  /** Height from the lower run's underside to the upper run's top. */
  public function foldHeight():Float return 2 * n("bendRadius") + 2 * linkHeight();

  /** Fixed end at mid-travel; both tangents remain nonnegative at travel limits. */
  public function developedLength():Float return n("travel") / 2 + Math.PI * n("bendRadius");
  public function movingFrame(position:Float):materia.assembly.AssemblyRecord.AssemblyFrame {
    require(Math.isFinite(position) && position >= 0 && position <= n("travel"), "moving end outside travel");
    return F.translation(0, position - n("travel") / 2, 2 * n("bendRadius"));
  }
  /** Centreline in the YZ plane, lower run, 180-degree bend, upper run. */
  public function path(position:Float):Array<Vector> {
    movingFrame(position);
    final delta = position - n("travel") / 2;
    final lower = (n("travel") / 2 + delta) / 2;
    final r = n("bendRadius");
    final points = [Vector(0, 0, 0), Vector(0, lower, 0)];
    for (i in 1...33) {
      final a = Math.PI * i / 32;
      points.push(Vector(0, lower + r * Math.sin(a), r * (1 - Math.cos(a))));
    }
    points.push(Vector(0, delta, 2 * r));
    return points;
  }
}
