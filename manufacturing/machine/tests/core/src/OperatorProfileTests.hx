import materia.machine.operator.JogRule;
import materia.machine.operator.OperatorAxis;
import materia.machine.operator.OperatorKey;
import materia.machine.operator.OperatorProfile;
import materia.machine.operator.OperatorProfileCodec;
import materia.machine.operator.ReferenceOperatorProfiles;

class OperatorProfileTests {
  static function rejects(message:String, body:() -> Void):Void {
    var failed = false;
    try body() catch (_:Exception) failed = true;
    if (!failed) throw 'Expected rejection: $message';
  }
  static function profile(?pendant:Array<Null<String>>,
      ?keys:Array<OperatorKey>,
      ?rules:Array<JogRule>,
      hasDoor = false,
      spindle = true):OperatorProfile return OperatorProfile("test", {
        axes: [OperatorAxis("x", "X"), OperatorAxis("z", "Z")],
        pendantAxes: pendant ?? ["x", "z", null, null, null, null, null, null, null, null, null],
        keys: keys ?? [OperatorKey(Unused, ""), OperatorKey(Unused, ""), OperatorKey(Unused, "")],
        modes: [Auto, Jog],
        hasSpindle: spindle,
        hasDoor: hasDoor,
        jogRules: rules ?? []
      });

  public static function run():Void {
    for (p in [ReferenceOperatorProfiles.drillTap(), ReferenceOperatorProfiles.hobber()]) {
      final bytes = OperatorProfileCodec.encode(p);
      final back = OperatorProfileCodec.decode(bytes);
      if ('${OperatorProfileCodec.toRecord(back)}'
        != '${OperatorProfileCodec.toRecord(p)}') {
        throw 'Round trip changed ${p.name}';
      }
      if (materia.project.CanonicalJson.write(OperatorProfileCodec.toRecord(back)) != bytes.toString())
        throw "Encoding is not stable";
    }
    final hobber = ReferenceOperatorProfiles.hobber();
    if (hobber.pendantLabel(5) != "B hob" || hobber.pendantLabel(7) != "") throw "Pendant labels";
    if (hobber.jogRules.length != 2 || hobber.jogRules[0].blockedWhen != GearboxEngaged) throw "Hobber jog rules";
    if (!ReferenceOperatorProfiles.drillTap().hasDoor) throw "The drill-tap has a door";

    rejects("unknown pendant axis", () -> profile(["q", null, null, null, null, null, null, null, null, null, null]));
    rejects("axis twice", () -> profile(["x", "x", null, null, null, null, null, null, null, null, null]));
    rejects("short pendant map", () -> profile(["x", "z"]));
    rejects("door key without a door",
      () -> profile(null,
      [OperatorKey(DoorToggle, "Door"), OperatorKey(Unused, ""), OperatorKey(Unused, "")]));
    rejects("spindle key without spindle",
      () -> profile(null,
      [OperatorKey(SpindleJog, "Spin"), OperatorKey(Unused, ""), OperatorKey(Unused, "")],
      null,
      false,
      false));
    rejects("rule with unknown axis", () -> profile(null, null, [JogRule("q", DoorOpen, "Blocked")]));
    rejects("long axis label", () -> OperatorAxis("x", "ABCDEFGHIJKLM"));
    rejects("long key label", () -> OperatorKey(Mist, "Mist on"));
    rejects("labelled unused key", () -> OperatorKey(Unused, "No"));
    rejects("non-ASCII label", () -> OperatorAxis("x", "Ä"));
    rejects("no jog mode",
      () -> OperatorProfile("t", {
        axes: [OperatorAxis("x", "X")],
        pendantAxes: ["x", null, null, null, null, null, null, null, null, null, null],
        keys: [OperatorKey(Unused, ""), OperatorKey(Unused, ""), OperatorKey(Unused, "")],
        modes: [Auto],
        hasSpindle: false,
        hasDoor: false,
        jogRules: []
      }));

    final record = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "schemaVersion",
      2);
    rejects("other schema version", () -> OperatorProfileCodec.fromRecord(record));
    final extra = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "legacy", true);
    rejects("unknown field", () -> OperatorProfileCodec.fromRecord(extra));
    final broken = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "pendantAxes",
      ["x"]);
    rejects("decode validates", () -> OperatorProfileCodec.fromRecord(broken));
    final baseRec = OperatorProfileCodec.toRecord(hobber);
    final jogRules = materia.casting.CastingRecordCodec.array(baseRec, "jogRules");
    final badRule = materia.casting.CastingRecordCodec.withField(jogRules[0], "blockedWhen", "unknown");
    final condition = materia.casting.CastingRecordCodec.withField(baseRec, "jogRules", [badRule]);
    rejects("unknown condition name", () -> OperatorProfileCodec.fromRecord(condition));
    trace("operator profile tests passed");
  }
  public static function main():Void run();
}
