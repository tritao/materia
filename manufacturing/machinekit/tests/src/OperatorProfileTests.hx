import machinekit.operator.JogRule;
import machinekit.operator.OperatorAxis;
import machinekit.operator.OperatorKey;
import machinekit.operator.OperatorProfile;
import machinekit.operator.OperatorProfileCodec;
import machinekit.operator.ReferenceOperatorProfiles;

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
      spindle = true):OperatorProfile return new OperatorProfile("test",
    [new OperatorAxis("x", "X"), new OperatorAxis("z", "Z")],
    pendant ?? ["x", "z", null, null, null, null, null, null, null, null, null],
    keys ?? [new OperatorKey(Unused, ""), new OperatorKey(Unused, ""), new OperatorKey(Unused, "")],
    [Auto, Jog],
    spindle,
    hasDoor,
    rules ?? []);

  public static function run():Void {
    for (p in [ReferenceOperatorProfiles.drillTap(), ReferenceOperatorProfiles.hobber()]) {
      var bytes = OperatorProfileCodec.encode(p);
      var back = OperatorProfileCodec.decode(bytes);
      if ('${OperatorProfileCodec.toRecord(back)}'
        != '${OperatorProfileCodec.toRecord(p)}') {
        throw 'Round trip changed ${p.name}';
      }
      if (materia.project.CanonicalJson.write(OperatorProfileCodec.toRecord(back)) != bytes.toString())
        throw "Encoding is not stable";
    }
    var hobber = ReferenceOperatorProfiles.hobber();
    if (hobber.pendantLabel(5) != "B hob" || hobber.pendantLabel(7) != "") throw "Pendant labels";
    if (hobber.jogRules.length != 2 || hobber.jogRules[0].blockedWhen != GearboxEngaged) throw "Hobber jog rules";
    if (!ReferenceOperatorProfiles.drillTap().hasDoor) throw "The drill-tap has a door";

    rejects("unknown pendant axis", () -> profile(["q", null, null, null, null, null, null, null, null, null, null]));
    rejects("axis twice", () -> profile(["x", "x", null, null, null, null, null, null, null, null, null]));
    rejects("short pendant map", () -> profile(["x", "z"]));
    rejects("door key without a door",
      () -> profile(null,
      [new OperatorKey(DoorToggle, "Door"), new OperatorKey(Unused, ""), new OperatorKey(Unused, "")]));
    rejects("spindle key without spindle",
      () -> profile(null,
      [new OperatorKey(SpindleJog, "Spin"), new OperatorKey(Unused, ""), new OperatorKey(Unused, "")],
      null,
      false,
      false));
    rejects("rule with unknown axis", () -> profile(null, null, [new JogRule("q", DoorOpen, "Blocked")]));
    rejects("long axis label", () -> new OperatorAxis("x", "ABCDEFGHIJKLM"));
    rejects("long key label", () -> new OperatorKey(Mist, "Mist on"));
    rejects("labelled unused key", () -> new OperatorKey(Unused, "No"));
    rejects("non-ASCII label", () -> new OperatorAxis("x", "Ä"));
    rejects("no jog mode",
      () -> new OperatorProfile("t",
      [new OperatorAxis("x", "X")],
      ["x", null, null, null, null, null, null, null, null, null, null],
      [new OperatorKey(Unused, ""), new OperatorKey(Unused, ""), new OperatorKey(Unused, "")],
      [Auto],
      false,
      false,
      []));

    var record = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "schemaVersion",
      2);
    rejects("other schema version", () -> OperatorProfileCodec.fromRecord(record));
    var extra = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "legacy", true);
    rejects("unknown field", () -> OperatorProfileCodec.fromRecord(extra));
    var broken = materia.casting.CastingRecordCodec.withField(OperatorProfileCodec.toRecord(hobber), "pendantAxes",
      ["x"]);
    rejects("decode validates", () -> OperatorProfileCodec.fromRecord(broken));
    var baseRec = OperatorProfileCodec.toRecord(hobber);
    var jogRules = materia.casting.CastingRecordCodec.array(baseRec, "jogRules");
    var badRule = materia.casting.CastingRecordCodec.withField(jogRules[0], "blockedWhen", "unknown");
    var condition = materia.casting.CastingRecordCodec.withField(baseRec, "jogRules", [badRule]);
    rejects("unknown condition name", () -> OperatorProfileCodec.fromRecord(condition));
    trace("operator profile tests passed");
  }
  public static function main():Void run();
}
