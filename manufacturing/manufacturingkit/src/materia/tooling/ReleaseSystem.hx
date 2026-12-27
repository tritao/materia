package materia.tooling;

import materia.casting.CastingInput;
import materia.casting.CastingInput.CastingTextInput;
import materia.casting.CastingInput.CastingInputs;
import materia.casting.CastingFeature.CastingFeatureCodec;
import materia.casting.CastingRecordCodec;

@:wire enum EPSReleaseSafety {
  @:id(1) DeclaredSafe;
  @:id(2) Unsafe;
  @:id(3) Unresolved(reason:String);
}

enum abstract EPSCoveringKind(String) to String {
  var Tape = "tape";
  var Film = "film";
}

typedef ReleaseSealer = {
  var reference:CastingTextInput;
  var coats:Int;
  var drySeconds:CastingInput;
  var cureSeconds:CastingInput;
}

typedef ReleaseAgent = {
  var reference:CastingTextInput;
  var coats:Int;
  var drySeconds:CastingInput;
  var buffSeconds:CastingInput;
  var recoatSeconds:CastingInput;
  var cureSeconds:CastingInput;
}

typedef ReleaseFilm = {
  var reference:CastingTextInput;
  var coats:Int;
  var drySeconds:CastingInput;
}

/** One declared process, shared by every geometrically wetted tooling face.
 * Product selection and manufacturer times may remain unresolved shop inputs.
 * A declaration of EPS safety never substitutes for a physical coupon trial.
 */
typedef ReleaseSystem = {
  var sealer:ReleaseSealer;
  var agent:ReleaseAgent;
  var pva:Null<ReleaseFilm>;
  var epsCovering:{kind:EPSCoveringKind, reference:CastingTextInput};
  var epsSafety:EPSReleaseSafety;
}

class ReleaseSystems {
  /** Examples declare coat counts; actual products and their datasheet times
   * remain shop inputs. There are no library defaults for these choices.
   */
  public static function unresolved(sealerCoats:Int,
      agentCoats:Int, pvaCoats:Null<Int>, kind:EPSCoveringKind):ReleaseSystem {
    final seal = "Select an exposed-board sealer and supply its product timing data";
    final agent = "Select a mold-release wax and supply its product timing data";
    final film = "Select PVA release film and supply its product drying data";
    var pva:Null<ReleaseFilm> = null;
    if (pvaCoats != null) {
      pva = {
        reference: CastingTextInput.Unresolved(film),
        coats: pvaCoats,
        drySeconds: CastingInput.Unresolved(film)
      };
    }
    return copy({
      sealer: {
        reference: CastingTextInput.Unresolved(seal),
        coats: sealerCoats,
        drySeconds: CastingInput.Unresolved(seal),
        cureSeconds: CastingInput.Unresolved(seal)
      },
      agent: {
        reference: CastingTextInput.Unresolved(agent),
        coats: agentCoats,
        drySeconds: CastingInput.Unresolved(agent),
        buffSeconds: CastingInput.Unresolved(agent),
        recoatSeconds: CastingInput.Unresolved(agent),
        cureSeconds: CastingInput.Unresolved(agent)
      },
      pva: pva,
      epsCovering: {kind: kind, reference: CastingTextInput.Unresolved("Select the declared EPS covering product")},
      epsSafety: EPSReleaseSafety.Unresolved("Release-agent EPS safety is not yet declared")
    });
  }

  public static function safety(raw:std.json.JsonValue):EPSReleaseSafety {
    final obj = CastingRecordCodec.requireObject(raw, "EPS release safety");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "declared-safe":
        CastingRecordCodec.jsonFields(obj, ["kind"]);
        EPSReleaseSafety.DeclaredSafe;
      case "unsafe":
        CastingRecordCodec.jsonFields(obj, ["kind"]);
        EPSReleaseSafety.Unsafe;
      case "unresolved":
        final reason = switch CastingInputs.text(raw) {
          case Known(_):
            throw "Expected unresolved EPS safety";
          case Unresolved(value):
            value;
        };
        EPSReleaseSafety.Unresolved(reason);
      default:
        throw "Unknown EPS release safety";
    };
  }

  public static function safetyRecord(value:EPSReleaseSafety):std.json.JsonValue return switch value {
    case DeclaredSafe:
      materia.project.CanonicalJson.toJsonValue({kind: "declared-safe"});
    case Unsafe:
      materia.project.CanonicalJson.toJsonValue({kind: "unsafe"});
    case Unresolved(reason):
      materia.project.CanonicalJson.toJsonValue({kind: "unresolved", reason: reason});
  };

  public static function covering(token:String):EPSCoveringKind return switch token {
    case "tape":
      Tape;
    case "film":
      Film;
    default:
      throw "Unknown EPS covering kind: " + token;
  };

  public static function safetyValues():Array<EPSReleaseSafety> return [
    EPSReleaseSafety.DeclaredSafe,
    EPSReleaseSafety.Unsafe,
    EPSReleaseSafety.Unresolved("fixture safety input")
  ];

  public static function coveringValues():Array<EPSCoveringKind> return [Tape, Film];

  static function coats(obj:std.json.JsonObject):Int {
    final count = CastingRecordCodec.jsonNumber(obj, "coats");
    if (count != Math.floor(count) || count < 1 || count > 100) throw "Invalid release coat count";
    return count.toInt();
  }

  static function seconds(obj:std.json.JsonObject, key:String):CastingInput {
    final raw = CastingRecordCodec.jsonField(obj, key);
    final value = CastingInputs.number(raw ?? std.json.JsonValue.Null);
    if (value is Known(number)) {
      if (number < 0) throw "Negative release process time: " + key;
    }
    return value;
  }

  /** Raw records only. Typed copies explicitly pass through record(). */
  public static function snapshot(raw:std.json.JsonValue):ReleaseSystem {
    final obj = CastingRecordCodec.requireObject(raw, "release system");
    CastingRecordCodec.jsonFields(obj, ["sealer", "agent", "pva", "epsCovering", "epsSafety"]);
    final sealer = CastingRecordCodec.requireFieldObject(obj, "sealer", "release sealer");
    final agent = CastingRecordCodec.requireFieldObject(obj, "agent", "release agent");
    CastingRecordCodec.jsonFields(sealer, ["reference", "coats", "drySeconds", "cureSeconds"]);
    CastingRecordCodec.jsonFields(agent,
      ["reference", "coats", "drySeconds", "buffSeconds", "recoatSeconds", "cureSeconds"]);
    final pvaRaw = CastingRecordCodec.jsonField(obj, "pva");
    var pva:Null<ReleaseFilm> = null;
    if (pvaRaw != null) {
      final pvaObj = CastingRecordCodec.requireObject(pvaRaw, "release PVA film");
      CastingRecordCodec.jsonFields(pvaObj, ["reference", "coats", "drySeconds"]);
      final pvaRef = CastingRecordCodec.jsonField(pvaObj, "reference");
      pva = {
        reference: CastingInputs.text(pvaRef ?? std.json.JsonValue.Null),
        coats: coats(pvaObj),
        drySeconds: seconds(pvaObj, "drySeconds")
      };
    }
    final eps = CastingRecordCodec.requireFieldObject(obj, "epsCovering", "EPS covering");
    CastingRecordCodec.jsonFields(eps, ["kind", "reference"]);
    final sealerRef = CastingRecordCodec.jsonField(sealer, "reference");
    final agentRef = CastingRecordCodec.jsonField(agent, "reference");
    final epsRef = CastingRecordCodec.jsonField(eps, "reference");
    final epsSafetyRaw = CastingRecordCodec.jsonField(obj, "epsSafety");
    return {
      sealer: {
        reference: CastingInputs.text(sealerRef ?? std.json.JsonValue.Null),
        coats: coats(sealer),
        drySeconds: seconds(sealer, "drySeconds"),
        cureSeconds: seconds(sealer, "cureSeconds")
      },
      agent: {
        reference: CastingInputs.text(agentRef ?? std.json.JsonValue.Null),
        coats: coats(agent),
        drySeconds: seconds(agent, "drySeconds"),
        buffSeconds: seconds(agent, "buffSeconds"),
        recoatSeconds: seconds(agent, "recoatSeconds"),
        cureSeconds: seconds(agent, "cureSeconds")
      },
      pva: pva,
      epsCovering: {
        kind: covering(CastingRecordCodec.jsonString(eps, "kind")),
        reference: CastingInputs.text(epsRef ?? std.json.JsonValue.Null)
      },
      epsSafety: safety(epsSafetyRaw ?? std.json.JsonValue.Null)
    };
  }

  static function filmRecord(film:ReleaseFilm):std.json.JsonValue
    return materia.project.CanonicalJson.toJsonValue({
      reference: CastingInputs.textRecord(film.reference),
      coats: film.coats,
      drySeconds: CastingInputs.record(film.drySeconds)
    });

  public static function record(system:ReleaseSystem):std.json.JsonValue
    return materia.project.CanonicalJson.toJsonValue({
      sealer: {
        reference: CastingInputs.textRecord(system.sealer.reference),
        coats: system.sealer.coats,
        drySeconds: CastingInputs.record(system.sealer.drySeconds),
        cureSeconds: CastingInputs.record(system.sealer.cureSeconds)
      },
      agent: {
        reference: CastingInputs.textRecord(system.agent.reference),
        coats: system.agent.coats,
        drySeconds: CastingInputs.record(system.agent.drySeconds),
        buffSeconds: CastingInputs.record(system.agent.buffSeconds),
        recoatSeconds: CastingInputs.record(system.agent.recoatSeconds),
        cureSeconds: CastingInputs.record(system.agent.cureSeconds)
      },
      pva: system.pva == null ? null : filmRecord(system.pva),
      epsCovering: {
        kind: (system.epsCovering.kind: String),
        reference: CastingInputs.textRecord(system.epsCovering.reference)
      },
      epsSafety: safetyRecord(system.epsSafety)
    });

  public static function copy(system:ReleaseSystem):ReleaseSystem return snapshot(record(system));

  /** Missing inputs are gathered from typed states, never field-name reflection. */
  public static function missing(system:ReleaseSystem,
      needsSealer:Bool = true,
      needsEPS:Bool = true,
      needsAgent:Bool = true):Array<{
        reason:String,
        blocks:Array<String>
      }> {
    final result:Array<{reason:String, blocks:Array<String>}> = [];
    function add(reason:String, block:String):Void {
      final existing = result.filter(item -> item.reason == reason);
      if (existing.length == 0) result.push({reason: reason, blocks: [block]});
      else if (!existing[0].blocks.contains(block)) existing[0].blocks.push(block);
    }
    function text(value:CastingTextInput, block:String):Void switch value {
      case Known(_):
      case Unresolved(reason):
        add(reason, block);
    }
    function time(value:CastingInput, block:String):Void switch value {
      case Known(_):
      case Unresolved(reason):
        add(reason, block);
    }
    if (needsSealer) {
      text(system.sealer.reference, "board sealing");
      time(system.sealer.drySeconds, "sealer recoating");
      time(system.sealer.cureSeconds, "release after sealer cure");
    }
    if (needsAgent) {
      text(system.agent.reference, "release coating");
      time(system.agent.drySeconds, "release-agent drying");
      time(system.agent.buffSeconds, "release-agent buffing");
      time(system.agent.recoatSeconds, "release-agent recoating");
      time(system.agent.cureSeconds, "assembly after release cure");
      final film = system.pva;
      if (film != null) {
        text(film.reference, "PVA coating");
        time(film.drySeconds, "assembly after PVA drying");
      }
    }
    if (needsEPS) text(system.epsCovering.reference, "EPS covering");
    result.sort((a, b) -> std.Comparison.compare(a.reason, b.reason));
    return result;
  }
}
