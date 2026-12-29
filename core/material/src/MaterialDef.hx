package materia.material;

/** Visual and bulk properties; density is kg/m3, mechanical properties are MPa. */
@:wire typedef MaterialDef = {
  @:id(1) var id:String;
  @:id(2) var name:String;
  @:id(3) var visual:MaterialVisual;
  @:id(4) var physical:MaterialPhysical;
  @:id(5) @:optional var mechanical:Null<MaterialMechanical>;
}

@:wire typedef MaterialVisual = {
  @:id(1) var baseColor:Array<Float>;
  @:id(2) var metallic:Float;
  @:id(3) var roughness:Float;
  @:id(4) @:optional var emissive:Null<Array<Float>>;
  @:id(5) @:optional var alpha:Null<Float>;
}

@:wire typedef MaterialPhysical = {
  @:id(1) var density:Float;
  @:id(2) var spec:String;
  /** Optional bulk inputs; no automatic structural/thermal simulation is implied. */
  @:id(3) @:optional var youngsModulusPa:Null<Float>;
  @:id(4) @:optional var dampingLossFactor:Null<Float>;
  @:id(5) @:optional var thermalExpansionPerK:Null<Float>;
  @:id(6) @:optional var thermalConductivityWPerMK:Null<Float>;
  @:id(7) @:optional var propertiesAssumed:Null<Bool>;
  /** Dry static friction coefficient against steel. Contacts take the larger of two materials' coefficients. */
  @:id(8) @:optional var friction:Null<Float>;
  /**
   * Whether the material carries current in bulk (a metal, painted or anodised included: its bolted joints conduct). A
   * material that does not say counts as conducting wherever an assembly must be kept apart electrically.
   */
  @:id(9) @:optional var conductive:Null<Bool>;
}

/** Strengths and elastic modulus in MPa. Optional for nonstructural materials. */
@:wire typedef MaterialMechanical = {
  @:id(1) final uts:Float;
  @:id(2) final yield:Float;
  @:id(3) final youngs:Float;
}
