package app.bim;

/**
 * The fixed choices of every BIM property that the Inspector shows as a dropdown. The building schema types these
 * fields as plain strings, so this is the one place in the editor that lists what each accepts. Lists drawn from the
 * project itself, such as materials, deck surfaces and floor profiles, are built by the Inspector.
 */
class BimEnumSchema {
  static final YES_NO_AUTO = ["auto", "yes", "no"];
  static final PLAN_AXES = ["x", "y"];
  static final WALL_SIDES = ["negative", "positive"];

  /**
   * The choices for `field` on a `kind` block, or an empty array when the field is not a dropdown. A roof's drainage
   * choices also depend on its state: `parapet` allows scuppers, and `scuppers` always need a downpipe.
   */
  public static function choices(kind:String, field:String, parapet:Bool = false,
      scuppers:Bool = false):Array<String> {
    final own = switch kind {
      case "roof": roof(field, parapet, scuppers);
      case "dormer": dormer(field);
      case "penetration": penetration(field);
      case "stair": stair(field);
      case "deck": deck(field);
      case "ceiling": ceiling(field);
      case "door", "window", "doorType", "windowType": opening(kind, field);
      case "baseRun": field == "side" ? WALL_SIDES : [];
      default: [];
    };
    return own.length > 0 ? own : common(field);
  }

  /** The parapet edges that can take scuppers, after the choices that select several. */
  public static function scupperEdges(edges:Array<String>):Array<String> return ["auto", "all"].concat(edges);

  /** Whether "none" is a value the source stores. For every other dropdown it clears the field to an empty string. */
  public static function storesNone(field:String):Bool
    return [
      "lining",
      "handle",
      "soffit",
      "gutter",
      "downpipe",
      "railSides",
      "infill",
      "steelBase",
      "steelBrace"
    ].contains(field) || archkit.Authoring.isDoorTrim(field);

  static function roof(field:String, parapet:Bool, scuppers:Bool):Array<String> return switch field {
    case "form": ["flat", "mono", "gable", "hip"];
    case "ridge": PLAN_AXES;
    case "gutter": parapet ? ["none", "rectangular", "half-round", "scupper"] : ["none", "rectangular", "half-round"];
    case "downpipe": scuppers ? ["auto", "start", "end"] : ["auto", "start", "end", "none"];
    case "soffit": ["none", "horizontal", "sloped"];
    default: [];
  };

  static function dormer(field:String):Array<String> return switch field {
    case "form": ["gable", "shed", "flat"];
    case "junction": ["auto", "intersect", "box"];
    default: [];
  };

  static function penetration(field:String):Array<String> return switch field {
    case "kind": ["chimney", "vent", "pipe"];
    case "profile": ["rectangular", "circular"];
    default: [];
  };

  static function stair(field:String):Array<String> return switch field {
    case "direction": ["north", "east", "south", "west"];
    case "layout": ["straight", "l-left", "l-right", "u-left", "u-right"];
    case "railSides": ["both", "left", "right", "none"];
    case "railMaterial": ["steel", "timber", "aluminium", "match"];
    case "infill": ["balusters", "horizontal", "glass", "none"];
    default: [];
  };

  static function deck(field:String):Array<String> return switch field {
    case "kind": ["balcony", "terrace"];
    case "guard": ["auto", "solid", "glass", "metal", "open"];
    default: [];
  };

  static function ceiling(field:String):Array<String> return switch field {
    case "lining": ["gypsum", "mgo", "none"];
    case "direction": PLAN_AXES;
    case "profile": [for (p in framingkit.SteelPreset.floors()) p.profile];
    default: [];
  };

  /** Properties shared with an opening type come from ArchKit, which also validates type edits against them. */
  static function opening(kind:String, field:String):Array<String> return switch field {
    case "hinge": ["start", "end"];
    case "swing" if (kind == "door"): ["in", "out"];
    case "openingMode": ["tilt", "turn"];
    default: archkit.OpeningTypes.choices(kind, field);
  };

  /** Foundation, earthwork and steel framing fields, which mean the same on every block that has them. */
  static function common(field:String):Array<String> return switch field {
    case "bearing", "pad": YES_NO_AUTO;
    case "stripStepAxis": ["off", "x", "y"];
    case "earthworkStage": ["excavation", "finished"];
    case "platformEdge": ["vertical", "batter", "retained"];
    case "joistAxis": ["y", "x"];
    case "steelAssembly": framingkit.SteelAssembly.names();
    case "steelBase": ["none", "floor", "foundation", "strip", "raft"];
    case "steelBrace": ["none", "rising", "falling", "cross"];
    case "steelRivet": ["R48", "R40"];
    case "steelFlangeSide": WALL_SIDES;
    case "steelRowSide": ["owner", "mate"];
    default: [];
  };
}
