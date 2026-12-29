package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/**
 * A cable chain's fold: half a ring of links standing in the plane of its travel and its bend, centred on its origin,
 * the ring's open side towards local -X (where both runs come from), the lower run at local -Z and the upper at +Z. Its
 * `center` connector is the ring's centre, its +Y (a connector's axis) along the travel, local +X.
 */
class CableChainFold extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final chain:CableChain;

  public function new(?chain:CableChain) {
    this.chain = chain ?? CableChain.sized();
    super(numberFor(this.chain.innerWidth(), this.chain.innerHeight(), this.chain.bendRadius()),
      'Cable chain fold, ${Dimension.format(this.chain.innerWidth())} x '
      + '${Dimension.format(this.chain.innerHeight())} R${Dimension.format(this.chain.bendRadius())}', "plastic");
    addFacet(EngineeringMetadata.assumed(""));
    // The connector's +Y (its axis) along the fold's travel, local +X; its +Z the bend's, local +Z.
    addConnector("center", Mount, AssemblyFrames.fromRotationMatrix(0, 0, 0, [0.0, 1, 0, -1, 0, 0, 0, 0, 1]));
  }

  static function numberFor(innerWidth:Float, innerHeight:Float, bendRadius:Float):String
    return 'CHAIN-${Dimension.format(innerWidth)}x${Dimension.format(innerHeight)}-R${Dimension.format(bendRadius)}-FOLD';

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.cable-chain-fold", [
      ComponentRecipeSupport.length("innerWidth", 25),
      ComponentRecipeSupport.length("innerHeight", 15),
      ComponentRecipeSupport.length("bendRadius", 75)
    ], v -> CableChainFold(CableChain.sized(v.number("innerWidth"), v.number("innerHeight"),
      v.number("bendRadius"))))
      .numbered(v -> numberFor(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius")))
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["innerWidth", "innerHeight", "bendRadius"], [], []));
  }

  override public function componentType():Null<ComponentType>
    return isExactly(CableChainFold) ? recipeType() : null;

  override public function values():ComponentValues return ComponentValues()
    .setNumber("innerWidth", chain.innerWidth())
    .setNumber("innerHeight", chain.innerHeight())
    .setNumber("bendRadius", chain.bendRadius())
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final r = chain.bendRadius();
    final outer = r + chain.linkHeight();
    final w = chain.outerWidth();
    // The half ring towards +X, in the plane of the travel (x) and the bend (z): the runs leave it at x = 0.
    final centre = Vector(0, 0, 0);
    final quarter = Math.PI / 2;
    final ring = b.profile([
      Named("links", Arc(centre, outer, -quarter, quarter, false)),
      Named("upper-end", Straight(Vector(0, outer, 0), Vector(0, r, 0))),
      Named("inside", Arc(centre, r, quarter, -quarter, true)),
      Named("lower-end", Straight(Vector(0, -r, 0), Vector(0, -outer, 0)))
    ],
      Plane(Vector(0, w / 2, 0), Vector.X(), Vector.Y().scale(-1)));
    return b.label(b.extrude(ring, w), "Fold");
  }
}
