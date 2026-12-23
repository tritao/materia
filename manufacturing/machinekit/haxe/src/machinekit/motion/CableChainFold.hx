package machinekit.motion;

import cadkit.modeling.Axis;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/**
 * A cable chain's fold: half a ring of links standing in the plane of its travel and its bend, centred on its origin,
 * the ring's open side towards local -X (where both runs come from), the lower run at local -Z and the upper at +Z. Its
 * `center` connector is the ring's centre, its +Y (a connector's axis) along the travel, local +X.
 */
class CableChainFold extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final chain:CableChain;

  public function new(?chain:CableChain) {
    this.chain = chain == null ? CableChain.sized() : chain;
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
    return recipe.get(() -> new ComponentType("machinekit.motion.cable-chain-fold", [
      ComponentRecipeSupport.length("innerWidth", 25),
      ComponentRecipeSupport.length("innerHeight", 15),
      ComponentRecipeSupport.length("bendRadius", 75)
    ], v -> new CableChainFold(CableChain.sized(v.number("innerWidth"), v.number("innerHeight"),
      v.number("bendRadius"))))
      .numbered(v -> numberFor(v.number("innerWidth"), v.number("innerHeight"), v.number("bendRadius")))
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["innerWidth", "innerHeight", "bendRadius"], [], []));
  }

  override public function componentType():Null<ComponentType>
    return (cast CableChainFold:Class<CableChainFold>).isExactInstance(this) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues()
    .setNumber("innerWidth", chain.innerWidth())
    .setNumber("innerHeight", chain.innerHeight())
    .setNumber("bendRadius", chain.bendRadius())
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var r = chain.bendRadius(), outer = r + chain.linkHeight(), w = chain.outerWidth();
    // Cylinders across the chain with their seam (local +X of a cylinder) turned to -X, into the half cut away, so each
    // curved face of the half ring stays one face.
    function across(radius:Float, width:Float, name:String):Part
      return Solids.named(Part.cylinder(radius, width).placed(Location.translation(new Vector(0, width / 2, 0))
        .compose(Location.rotation(Axis.Y(), Math.PI))
        .compose(Location.rotation(Axis.X(), Math.PI / 2))), name);
    var ring = Solids.cut(across(outer, w, "links"), [across(r, w + 2, "inside")]);
    // Only the half ring towards +X: the runs leave it at x = 0, the upper run's end and the lower's each named.
    var span = 2 * outer + 2;
    return Solids.cut(ring, [
      Solids.named(Part.box(span, w + 2, outer + 1, Max, Center, Min), "upper-end"),
      Solids.named(Part.box(span, w + 2, outer + 1, Max, Center, Max), "lower-end")
    ]);
  }
}
