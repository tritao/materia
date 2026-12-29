import materia.casting.CastingInput;
import materia.casting.CastingInput.CastingInputs as I;

class CastingInputTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(raw:Null<Any>):Void {
    var error = "";
    try I.number(materia.project.CanonicalJson.toJsonValue(raw)) catch (e:Exception) error = '$e';
    check(error != "", "Only explicit known/unresolved input records decode");
  }
  public static function run():Void {
    final supplied:CastingInput = Known(0.02);
    final zero:CastingInput = Known(0.0);
    final instrument:CastingInput.CastingTextInput = CastingTextInput.Known("instrument-1");
    check(I.require(I.number(I.record(supplied))) == 0.02, "Known values survive the raw boundary");
    final unresolved:CastingInput = Unresolved("RM0 placement allocation");
    final missing = I.number(I.record(unresolved));
    check(I.missing([zero, missing, missing]).join(",") == "RM0 placement allocation",
      "Missing-input lists retain reasons and deduplicate the same input");
    check(!I.isKnown(missing) && I.isKnown(zero), "An explicit zero is supplied");
    check(I.requireText(I.text(I.textRecord(instrument))) == "instrument-1",
      "Text evidence uses the same input states");
    rejects(null);
    rejects(0.02);
    rejects({kind: "future", value: 1});
    rejects({kind: "unresolved", reason: " "});
    rejects({kind: "known", value: 1, reason: "extra"});
    var error = "";
    try I.require(missing) catch (e:Exception) error = '$e';
    check(error.contains("RM0 placement allocation"), "Unresolved arithmetic names its missing input");
    println('CastingInputTests: $assertions assertions passed');
  }
}
