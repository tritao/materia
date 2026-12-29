import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.ParameterRole;
import materia.cad.parametric.recording.DocumentBuilder;

/** Named parameters say who sets them (editable, derived, fixed), from what, and keep it saved. */
class ParameterRoleSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "ParameterRoleSmoke: " + message;
  }

  static function throws(action:() -> Void, expected:String, what:String):Void {
    var message:Null<String> = null;
    try action() catch (error:Exception) message = '$error';
    if (message == null) throw "ParameterRoleSmoke: " + what + " did not throw";
    check(message.contains(expected), what + ' threw "$message", expected "$expected"');
  }

  static function roles(document:Document):String
    return [for (name in ["plate.length", "plate.halfWidth", "plate.thickness", "plate.area"]) {
      final p = document.parameter(name);
      '$name=${p.role}/${p.basis}/${p.note}';
    }].join("; ");

  public static function run():Void {
    final document = DocumentBuilder.build(builder -> {
      final length = builder.length("plate.length", 326);
      final halfWidth = builder.length("plate.halfWidth",
        255).derivedBy("rail centre + block bolt spacing / 2 + edge, up to 5 mm");
      final thickness = builder.length("plate.thickness", 20).fixedBy("ground flat stock 20 mm");
      builder.area("plate.area", 0);
      builder.output(builder.box(length, halfWidth, thickness));
    });
    // An expression parameter is derived by construction.
    document.installExpression("plate.area", "plate.length * plate.halfWidth * 2");
    document.recompute();

    final p = document.parameter("plate.length");
    check(p.role == ParameterRole.Editable && p.basis == "" && p.note == "", "editable by default");
    final half = document.parameter("plate.halfWidth");
    check(half.role == ParameterRole.Derived && half.basis == "Derived", "derivedBy sets role and basis");
    check(half.note.contains("block bolt spacing"), "the rule is the note");
    final thick = document.parameter("plate.thickness");
    check(thick.role == ParameterRole.Fixed && thick.basis == "Catalog" && thick.note == "ground flat stock 20 mm",
      "fixedBy");
    final area = document.parameter("plate.area");
    check(area.role == ParameterRole.Derived, "an expression parameter is derived");
    throws(() -> area.editable(), "is derived, not editable", "making an expression editable");
    throws(() -> p.describe("guessed"), "unknown parameter role: guessed", "an unknown role");
    p.editable("Assumed", "operator chooses the stroke");

    final before = roles(document);
    final text = DocumentCodec.encode(document);
    check(text.contains('"role":"derived"') && text.contains('"role":"fixed"'), "roles saved");
    check(!text.contains('"role":"editable"'), "the default role is not written");
    document.close();

    final restored = DocumentCodec.decode(text);
    check(roles(restored) == before, 'roles restored: ${roles(restored)} vs $before');
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");
    restored.close();
    println("ParameterRoleSmoke: editable, derived and fixed parameters keep their rule and source");
  }

  public static function main():Void run();
}
