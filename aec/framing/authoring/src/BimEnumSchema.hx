package materia.framing.authoring;

import materia.arch.OpeningTypes;

/**
 * The fixed choices of every BIM property that the Inspector shows as a dropdown. The building schema lists what each
 * field accepts. This adds the choices that depend on the state of the object or that come from a catalogue. Lists drawn
 * from the project itself, such as materials and deck surfaces, are built by the Inspector.
 */
class BimEnumSchema {
  /**
   * The choices for `field` on a `kind` block, or an empty array when the field is not a dropdown. A roof's drainage
   * choices also depend on its state: `parapet` allows scuppers, and `scuppers` always need a downpipe.
   */
  public static function choices(kind:String, field:String, parapet:Bool = false,
      scuppers:Bool = false):Array<String> return switch [
        kind,
        field
      ] {
        case ["roof", "gutter"] if (!parapet): listed(kind, field).filter(value -> value != "scupper");
        case ["roof", "downpipe"] if (scuppers): listed(kind, field).filter(value -> value != "none");
        case ["ceiling", "profile"]: [for (p in materia.framing.SteelPreset.floors()) p.profile];
        case ["assembly", "steelAssembly"]: materia.framing.SteelAssembly.names();
        // The Inspector offers these with their own names for the empty choice.
        case [_, "cassettePattern"], [_, "latticePattern"]: [];
        default: listed(kind, field);
      };

  /** The values of the schema. An empty one is shown as "none". */
  static function listed(kind:String, field:String):Array<String>
    return OpeningTypes.choices(kind, field).map(value -> value == "" ? "none" : value);

  /** The parapet edges that can take scuppers, after the choices that select several. */
  public static function scupperEdges(edges:Array<String>):Array<String> return ["auto", "all"].concat(edges);

  /** Whether "none" is a value the source stores. For every other dropdown it clears the field to an empty string. */
  public static function storesNone(kind:String, field:String):Bool
    return OpeningTypes.choices(kind, field).contains("none");
}
