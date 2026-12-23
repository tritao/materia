import materia.casting.CastingInput;
import materia.casting.CastingInput.CastingTextInput;
import materia.tooling.ReleaseSystem;
import materia.tooling.ReleaseSystem.ReleaseSystems;

class ReleaseSystemTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }
  static function fixture():ReleaseSystem return {
    sealer: {
      reference: CastingTextInput.Known("fixture sealer"),
      coats: 2,
      drySeconds: CastingInput.Known(30),
      cureSeconds: CastingInput.Known(60)
    },
    agent: {
      reference: CastingTextInput.Known("fixture wax"),
      coats: 5,
      drySeconds: CastingInput.Known(20),
      buffSeconds: CastingInput.Known(10),
      recoatSeconds: CastingInput.Known(30),
      cureSeconds: CastingInput.Known(60)
    },
    pva: {reference: CastingTextInput.Known("fixture PVA"), coats: 1, drySeconds: CastingInput.Known(60)},
    epsCovering: {kind: EPSCoveringKind.Tape, reference: CastingTextInput.Known("fixture tape")},
    epsSafety: EPSReleaseSafety.DeclaredSafe
  };

  static function withRelease(s:ReleaseSystem, ?sealer:ReleaseSealer, ?agent:ReleaseAgent, ?pva:Null<ReleaseFilm>,
      ?setPva:Bool, ?epsCovering:{kind:EPSCoveringKind, reference:CastingTextInput},
      ?epsSafety:EPSReleaseSafety):ReleaseSystem return {
        sealer: sealer != null ? sealer : s.sealer,
        agent: agent != null ? agent : s.agent,
        pva: setPva == true ? pva : s.pva,
        epsCovering: epsCovering != null ? epsCovering : s.epsCovering,
        epsSafety: epsSafety != null ? epsSafety : s.epsSafety
      };
  static function withSealer(s:ReleaseSealer, ?reference:CastingTextInput, ?coats:Int, ?drySeconds:CastingInput,
      ?cureSeconds:CastingInput):ReleaseSealer return {
        reference: reference != null ? reference : s.reference,
        coats: coats != null ? coats : s.coats,
        drySeconds: drySeconds != null ? drySeconds : s.drySeconds,
        cureSeconds: cureSeconds != null ? cureSeconds : s.cureSeconds
      };
  static function withAgent(a:ReleaseAgent, ?coats:Int):ReleaseAgent return {
    reference: a.reference,
    coats: coats != null ? coats : a.coats,
    drySeconds: a.drySeconds,
    buffSeconds: a.buffSeconds,
    recoatSeconds: a.recoatSeconds,
    cureSeconds: a.cureSeconds
  };

  public static function run():Void {
    var source = fixture(), copy = ReleaseSystems.copy(source);
    check(copy.sealer.coats == 2 && copy.agent.coats == 5 && copy.pva != null && copy.pva.coats == 1,
      "The source declares the complete coat counts without library hardware defaults");
    check(ReleaseSystems.missing(copy).length == 0, "Known product/timing inputs have no missing-input records");
    check(!materia.casting.CastingRecordCodec.has(ReleaseSystems.record(copy), "couponEvidence"),
      "Chemical coupon evidence keeps its single existing fabrication-spec source");
    copy = withRelease(copy, null, withAgent(copy.agent, 3));
    check(source.agent.coats == 5, "Typed process copies do not alias mutable choices");
    copy = withRelease(copy, null, null, null, true);
    check(ReleaseSystems.copy(copy).pva == null, "A declared process may omit the optional PVA film");
    var reason = "Select sealer product and supply its datasheet";
    copy = withRelease(copy, withSealer(copy.sealer,
      CastingTextInput.Unresolved(reason),
      null,
      CastingInput.Unresolved(reason),
      CastingInput.Unresolved(reason)));
    var missing = ReleaseSystems.missing(copy);
    check(missing.length == 1 && missing[0].reason == reason && missing[0].blocks.length == 3,
      "One missing shop input reports every process step that it blocks");
    for (value in ReleaseSystems.safetyValues()) {
      check(materia.project.CanonicalJson
        .write(ReleaseSystems.safetyRecord(ReleaseSystems.safety(ReleaseSystems.safetyRecord(value))))
        == materia.project.CanonicalJson.write(ReleaseSystems.safetyRecord(value)),
        "Every EPS safety state round-trips through its checked decoder");
      source = withRelease(source, null, null, null, false, null, value);
      check(materia.project.CanonicalJson.write(ReleaseSystems.safetyRecord(ReleaseSystems.copy(source).epsSafety))
        == materia.project.CanonicalJson.write(ReleaseSystems.safetyRecord(value)),
        "Every EPS safety state survives the complete raw codec");
    }
    for (value in ReleaseSystems.coveringValues()) {
      check(ReleaseSystems.covering((value:String)) == value,
        "Every EPS covering vocabulary value round-trips through its checked decoder");
      source = withRelease(source, null, null, null, false, {kind: value, reference: source.epsCovering.reference});
      check(ReleaseSystems.copy(source).epsCovering.kind == value,
        "Every EPS covering token survives the complete raw codec");
    }
    rejects(() -> ReleaseSystems.safety(materia.project.CanonicalJson.toJsonValue({kind: "probably-safe"})),
      "Unknown EPS release safety");
    rejects(() -> ReleaseSystems.covering("paint"), "Unknown EPS covering kind");
    var baseRaw = ReleaseSystems.record(source);
    var agentRaw = materia.casting.CastingRecordCodec.field(baseRaw, "agent");
    var raw = materia.casting.CastingRecordCodec.withField(baseRaw, "agent",
      materia.casting.CastingRecordCodec.withField(agentRaw, "coats", 0));
    rejects(() -> ReleaseSystems.snapshot(raw), "Invalid release coat count");
    raw = materia.casting.CastingRecordCodec
      .parseJsonValue(materia.project.CanonicalJson.write(baseRaw).replace('"coats":5',
      '"coats":1.5'));
    rejects(() -> ReleaseSystems.snapshot(raw), "Invalid release coat count");
    raw = materia.casting.CastingRecordCodec.withField(baseRaw, "agent",
      materia.casting.CastingRecordCodec.withField(agentRaw, "drySeconds", {kind: "known", value: -1}));
    rejects(() -> ReleaseSystems.snapshot(raw), "Negative release process time: drySeconds");
    raw = materia.casting.CastingRecordCodec.withField(baseRaw, "epsSafety", {kind: "yes"});
    rejects(() -> ReleaseSystems.snapshot(raw), "Unknown EPS release safety");
    raw = materia.casting.CastingRecordCodec.withField(baseRaw, "agent",
      materia.casting.CastingRecordCodec.withField(agentRaw, "reference", {kind: "known", value: ""}));
    rejects(() -> ReleaseSystems.snapshot(raw), "Empty known casting input");
    raw = materia.casting.CastingRecordCodec.withField(baseRaw, "unplanned", "extra");
    rejects(() -> ReleaseSystems.snapshot(raw), "Unexpected casting record fields");
    println('ReleaseSystemTests: $assertions assertions passed');
  }
  public static function main():Void run();
}
