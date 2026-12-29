package materia.machine.motion;

import materia.assembly.AssemblyFrames as F;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Initial routed chain body. The machine owns the axis coordinate and asks
 * the source chain for posed geometry when updating its preview. */
class RoutedCableChain extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final endConnector:String;
  public function new(public final chain:CableChain,
      public final fixedHost:String = "fixedHost",
      public final movingHost:String = "movingHost",
      public final axis:String = "x",
      public final positionOffset:Float = 0) {
    super(chain.designation + "-ROUTED",
      chain.description,
      chain.materialSpec(),
      true,
      chain.values().setToken("fixedHost",
      fixedHost).setToken("movingHost", movingHost).setToken("axis", axis).setNumber("positionOffset",
      positionOffset));
    chain.movingFrame(positionOffset);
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
      return ComponentType("machinekit.motion.routed-cable-chain", inputs, v -> {
        final cv = ComponentValues();
        for (p in CableChain.recipeType().parameters()) {
          final val = v.get(p.name);
          if (val != null) cv.set(p.name, val);
        }
        return RoutedCableChain(CableChain(cv),
          v.token("fixedHost"),
          v.token("movingHost"),
          v.token("axis"),
          v.number("positionOffset"));
      }, false, {bomExcludedInputs: ["fixedHost", "movingHost", "axis", "positionOffset"]})
        .numbered(CableChain.partNumber).procured(_ -> Buy(null, null, null)).requiring(v -> {
        final cv = ComponentValues();
        for (p in CableChain.recipeType().parameters()) {
          final val = v.get(p.name);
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
