import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;

/** Explicit representative inputs for registry-wide recipe audits. */
class ComponentRecipeFixtures {
  public static function hasFixture(type:ComponentType):Bool return type.id
    == machinekit.structural.CastInsert.recipeType().id || type.id
    == machinekit.tooling.ToolingSourceCasting.recipeType().id;

  public static function values(type:ComponentType):ComponentValues {
    var overrides = new ComponentValues();
    if (type.id == machinekit.structural.CastInsert.recipeType().id) {
      overrides.setToken("role",
        materia.casting.InsertSpec.InsertRole.GenericMount);
    }
    if (type.id == machinekit.tooling.ToolingSourceCasting.recipeType().id) {
      overrides.setToken("source",
        materia.tooling.ToolingCodec.encodeInput({
          id: "recipe-audit-casting",
          revision: 1,
          lengthUnit: materia.tooling.ToolingEnums.ToolingLengthUnit.Millimetres,
          datumScheme: null,
          interfaces: [],
          interfaceContext: null,
          postCureInserts: [],
          liftingPoints: [],
          envelope: [{
            id: "body",
            height: 20,
            pose: materia.assembly.AssemblyFrames.identity(),
            profile: [{x: -20, y: -15}, {x: 20, y: -15}, {x: 20, y: 15}, {x: -20, y: 15}]
          }],
          features: [],
          inserts: []
        }));
    }
    return type.resolve(overrides);
  }
}
