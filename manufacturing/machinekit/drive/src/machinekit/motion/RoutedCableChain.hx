package machinekit.motion;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames as F;

/** Initial routed chain body. The machine owns the axis coordinate and asks
 * the source chain for posed geometry when updating its preview. */
class RoutedCableChain extends MachineComponent {
  public final chain:CableChain;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final fixedHost:String;
  public final movingHost:String;
  public final axis:String;
  public final endConnector:String;
  public final positionOffset:Float;
  public function new(chain:CableChain,
      fixedHost:String = "fixedHost",
      movingHost:String = "movingHost",
      axis:String = "x",
      positionOffset:Float = 0) {
    super(chain.designation + "-ROUTED",
      chain.description,
      chain.materialSpec(),
      true,
      chain.values().setToken("fixedHost",
      fixedHost).setToken("movingHost", movingHost).setToken("axis", axis).setNumber("positionOffset",
      positionOffset));
    chain.movingFrame(positionOffset);
    this.positionOffset = positionOffset;
    this.chain = chain;
    this.fixedHost = fixedHost;
    this.movingHost = movingHost;
    this.axis = axis;
    this.endConnector = "chain-" + axis + "-end";
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("fixed", Mount, F.identity());
    addConnector("moving", Mount, chain.movingFrame(positionOffset));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> {
      var inputs = CableChain.recipeType().parameters().filter(p -> p.name != "material");
      inputs = inputs.concat([
        P.text("fixedHost", "fixedHost"),
        P.text("movingHost", "movingHost"),
        P.text("axis", "x"),
        P.length("positionOffset", 0)
      ]);
      return new ComponentType("machinekit.motion.routed-cable-chain", inputs, v -> {
        var cv = new ComponentValues();
        for (p in CableChain.recipeType().parameters()) {
          var val = v.get(p.name);
          if (val != null) cv.set(p.name, val);
        }
        return new RoutedCableChain(new CableChain(cv),
          v.token("fixedHost"),
          v.token("movingHost"),
          v.token("axis"),
          v.number("positionOffset"));
      }, false, false, ["fixedHost", "movingHost", "axis", "positionOffset"])
        .numbered(CableChain.partNumber).procured(_ -> Buy(null, null, null)).requiring(v -> {
        var cv = new ComponentValues();
        for (p in CableChain.recipeType().parameters()) {
          var val = v.get(p.name);
          if (val != null) cv.set(p.name, val);
        }
        return CableChain.recipeType().requirements(cv);
      });
    });
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return chain.recordAt(b, positionOffset, detail);
}
