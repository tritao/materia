package archkit;

import bimkit.core.DoorTrim;
import bimkit.core.Opening;
import componentkit.Blueprint;
import componentkit.BlueprintHash;
import componentkit.ComponentDescriptor;
import std.expression.Value;

/** Bridges `bimkit.core.Opening` values and host wall context into ADR-006 `Blueprint`s
    (`WindowBlueprint` or `DoorBlueprint`), hashed deterministically via `BlueprintHash`. */
class OpeningBlueprint {
  /** All architectural opening descriptors registered by `archkit`. */
  public static function descriptors():Array<ComponentDescriptor>
    return [WindowBlueprint.descriptor(), DoorBlueprint.descriptor()];

  /** ADR-006 component ID for a given `bimkit.core.Opening`. */
  public static function componentId(opening:Opening):Result<String, String> return switch opening.kind {
    case "window": Ok(WindowBlueprint.ID);
    case "door": Ok(DoorBlueprint.ID);
    default: Err('Unsupported opening kind "${opening.kind}"');
  };

  /** Convert a `bimkit.core.Opening` into authored parameter values for its blueprint descriptor. */
  public static function inputsFor(opening:Opening):Result<Map<String, Value>, String> {
    return switch opening.kind {
      case "window":
        final op = opening.operation == "" ? "fixed" : opening.operation;
        Ok([
          "width" => Number(opening.width, "length"),
          "height" => Number(opening.height, "length"),
          "sill" => Number(opening.sill, "length"),
          "frameWidth" => Number(opening.frameWidth, "length"),
          "frameDepth" => Number(opening.frameDepth, "length"),
          "framePosition" => Text(opening.framePosition),
          "setback" => Number(opening.setback, "length"),
          "sillThickness" => Number(opening.sillThickness, "length"),
          "sillProjection" => Number(opening.sillProjection, "length"),
          "lintelHeight" => Number(opening.lintelHeight, "length"),
          "mullions" => Number(opening.mullions, ""),
          "transoms" => Number(opening.transoms, ""),
          "operation" => Text(op),
          "frameFinish" => Text(opening.frameFinish)
        ]);
      case "door":
        final op = switch opening.operation {
          case "", "single", "hinged": "hinged";
          case other: other;
        };
        final hingeSide = opening.hinge == "end" ? "right" : "left";
        final swing = opening.inside < 0 ? "outward" : "inward";
        Ok([
          "width" => Number(opening.width, "length"),
          "height" => Number(opening.height, "length"),
          "frameWidth" => Number(opening.frameWidth, "length"),
          "frameDepth" => Number(opening.frameDepth, "length"),
          "framePosition" => Text(opening.framePosition),
          "setback" => Number(opening.setback, "length"),
          "leafThickness" => Number(opening.panelThickness, "length"),
          "thresholdHeight" => Number(opening.thresholdRise(), "length"),
          "operation" => Text(op),
          "hingeSide" => Text(hingeSide),
          "swing" => Text(swing),
          "finish" => Text(opening.frameFinish)
        ]);
      default:
        Err('Unsupported opening kind "${opening.kind}"');
    };
  }

  /** Build the host context map for an opening placed in a wall of `wallDepth`. */
  public static function hostFor(wallDepth:Float, ?wallOpeningWidth:Float, ?wallOpeningHeight:Float,
      ?wallFace:String):Map<String, Value>
    return WindowBlueprint.host(wallDepth, wallOpeningWidth, wallOpeningHeight, wallFace);

  /** Evaluate any `bimkit.core.Opening` + host wall context into a pure-data `Blueprint`. */
  public static function fromOpening(opening:Opening, wallDepth:Float, ?wallFace:String,
      ?wallOpeningWidth:Float, ?wallOpeningHeight:Float):Result<Blueprint, String> {
    final inputs = try inputsFor(opening);
    final host = hostFor(wallDepth, wallOpeningWidth, wallOpeningHeight, wallFace);
    return switch opening.kind {
      case "window": WindowBlueprint.descriptor().build(inputs, host);
      case "door": DoorBlueprint.descriptor().build(inputs, host);
      default: Err('Unsupported opening kind "${opening.kind}"');
    };
  }

  /** Deterministic SHA-256 `BlueprintHash` for a hosted opening. */
  public static function hashFor(opening:Opening, wallDepth:Float, ?wallFace:String,
      ?wallOpeningWidth:Float, ?wallOpeningHeight:Float):Result<String, String> {
    final bp = try fromOpening(opening, wallDepth, wallFace, wallOpeningWidth, wallOpeningHeight);
    return Ok(BlueprintHash.digest(bp));
  }

  /** Reconstruct a `bimkit.core.Opening` from an evaluated `WindowBlueprint` or `DoorBlueprint`. */
  public static function toOpening(blueprint:Blueprint, id:String = "opening", label:String = "",
      along:Int = 0):Result<Opening, String> {
    final schedule = blueprint.facet("archkit.opening-schedule");
    if (schedule == null) return Err('Blueprint "${blueprint.componentId}" missing archkit.opening-schedule facet');
    final fields = schedule.fields;
    final kind = readText(fields, "kind");
    final width = readNumber(fields, "width");
    final height = readNumber(fields, "height");
    if (kind == null || width == null || height == null)
      return Err('Blueprint "${blueprint.componentId}" schedule facet missing kind, width, or height');

    final frameWidth = Math.round(readNumber(fields, "frameWidth") ?? 0.0);
    final frameDepth = Math.round(readNumber(fields, "frameDepth") ?? 0.0);
    final framePosition = readText(fields, "framePosition") ?? "centre";
    final setback = Math.round(readNumber(fields, "setback") ?? 0.0);
    final effectiveLabel = label != "" ? label : (kind == "door" ? DoorBlueprint.LABEL : WindowBlueprint.LABEL);

    return switch kind {
      case "window":
        final sill = Math.round(readNumber(fields, "sill") ?? 0.0);
        final mullions = Math.round(readNumber(fields, "mullions") ?? 0.0);
        final transoms = Math.round(readNumber(fields, "transoms") ?? 0.0);
        final operation = readText(fields, "operation") ?? "fixed";
        final frameFinish = readText(fields, "frameFinish") ?? "aluminium";
        final sillThickness = Math.round(readNumber(fields, "sillThickness") ?? 0.0);
        final sillProjection = Math.round(readNumber(fields, "sillProjection") ?? 0.0);
        final lintelHeight = Math.round(readNumber(fields, "lintelHeight") ?? 0.0);
        Ok(new Opening(id, effectiveLabel, "window", along, Math.round(width), Math.round(height), sill, frameWidth,
          mullions, transoms, operation, frameFinish: frameFinish, frameDepth: frameDepth,
          framePosition: framePosition, setback: setback, lintelHeight: lintelHeight,
          sillThickness: sillThickness, sillProjection: sillProjection));
      case "door":
        final rawOp = readText(fields, "operation") ?? "hinged";
        final op = rawOp == "hinged" ? "single" : rawOp;
        final hingeSide = readText(fields, "hingeSide") ?? "left";
        final swing = readText(fields, "swing") ?? "inward";
        final finish = readText(fields, "finish") ?? "timber";
        final leafThickness = Math.round(readNumber(fields, "leafThickness") ?? 0.0);
        final thresholdHeight = Math.round(readNumber(fields, "thresholdHeight") ?? 0.0);
        final trim = thresholdHeight > 0 ? new DoorTrim(threshold: "raised", thickness: thresholdHeight) : null;
        Ok(new Opening(id, effectiveLabel, "door", along, Math.round(width), Math.round(height), 0, frameWidth, 0, 0,
          op, frameFinish: finish, hinge: hingeSide == "right" ? "end" : "start",
          inside: swing == "outward" ? -1 : 1, frameDepth: frameDepth, framePosition: framePosition,
          setback: setback, trim: trim, panelThickness: leafThickness));
      default:
        Err('Unsupported schedule opening kind "$kind"');
    };
  }

  static function readNumber(map:Map<String, Value>, key:String):Null<Float> {
    final value = map.get(key);
    if (value == null) return null;
    return switch value {
      case Number(n, _): n;
      default: null;
    };
  }

  static function readText(map:Map<String, Value>, key:String):Null<String> {
    final value = map.get(key);
    if (value == null) return null;
    return switch value {
      case Text(s): s;
      default: null;
    };
  }
}
