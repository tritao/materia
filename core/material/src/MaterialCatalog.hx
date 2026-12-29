package materia.material;

import materia.material.MaterialDef.MaterialMechanical;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Range;

/** The root of a `materials.hxon`: the built-in catalog, or a project's overlay of it. */
@:Block("materials")
@:Labels(0)
struct MaterialCatalog {
  public final header:BlockHeader;
  public final material:Array<MaterialBlock>;
}

/** One `material "<id>"` block. */
@:Block("material")
@:Labels(1)
struct MaterialBlock {
  public final header:BlockHeader;
  public final name:String;
  @:Doc("Other names the built-in library finds the material by, in lower case with dashes. Not for project catalogs.")
  public final aliases:Null<Array<String>>;
  @:Doc("The specification a bill of materials prints.")
  public final spec:String;
  @:Quantity("density")
  @:Range(min: 0.0)
  @:Doc("Bulk density, such as 7850kg/m3.")
  public final density:Float;
  @:Range(min: 0.0, max: 10.0)
  @:Doc("Dry static friction coefficient against steel.")
  public final friction:Null<Float>;
  @:Doc("Whether the material carries current in bulk. Unstated counts as conducting.")
  public final conductive:Null<Bool>;
  @:Range(min: 0.0, max: 1.0)
  @:Doc("Red, green and blue in sRGB.")
  public final baseColor:Array<Float>;
  @:Range(min: 0.0, max: 1.0)
  public final metallic:Float;
  @:Range(min: 0.0, max: 1.0)
  public final roughness:Float;
  @:Range(min: 0.0, max: 1.0)
  @:Doc("Red, green and blue of emitted light in sRGB.")
  public final emissive:Null<Array<Float>>;
  @:Range(min: 0.0, max: 1.0)
  @:Doc("Visual opacity.")
  public final alpha:Null<Float>;
  @:Quantity("pressure")
  @:Range(min: 0.0)
  @:Doc("Bulk elastic modulus, such as 35GPa.")
  public final youngsModulus:Null<Float>;
  public final dampingLossFactor:Null<Float>;
  public final thermalExpansionPerK:Null<Float>;
  public final thermalConductivityWPerMK:Null<Float>;
  @:Doc("Whether the physical values are planning assumptions rather than data of a product.")
  public final propertiesAssumed:Null<Bool>;
  @:Doc("Strengths and elastic modulus: {uts = 400MPa, yield = 250MPa, youngs = 205GPa}.")
  public final mechanical:Null<MechanicalRecord>;
  public function id():String return header.labels[0];

  /** A new portable record, which its caller may change. */
  public function definition():MaterialDef return {
    id: id(),
    name: name,
    visual: {
      baseColor: baseColor.copy(),
      metallic: metallic,
      roughness: roughness,
      emissive: emissive?.copy(),
      alpha: alpha
    },
    physical: {
      density: density,
      spec: spec,
      youngsModulusPa: youngsModulus,
      dampingLossFactor: dampingLossFactor,
      thermalExpansionPerK: thermalExpansionPerK,
      thermalConductivityWPerMK: thermalConductivityWPerMK,
      propertiesAssumed: propertiesAssumed,
      friction: friction,
      conductive: conductive
    },
    mechanical: mechanical?.definition()
  };
}

/** Pascals per MPa (N/mm²), the unit of `MaterialMechanical`. */
private inline final MPA = 1e6;

struct MechanicalRecord {
  @:Quantity("pressure") public final uts:Float;
  @:Quantity("pressure") public final yield:Float;
  @:Quantity("pressure") public final youngs:Float;

  public function definition():MaterialMechanical
    return {uts: uts / MPA, yield: yield / MPA, youngs: youngs / MPA};
}
