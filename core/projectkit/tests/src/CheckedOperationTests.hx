import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.Patterns;

/** A failed file, JSON or pattern operation names what it failed on. */
class CheckedOperationTests {
  static var assertions = 0;

  static function failsWith(operation:() -> Void, parts:Array<String>, message:String):Void {
    assertions++;
    var thrown = "";
    try operation() catch (error:Exception) thrown = error.message;
    if (thrown == "") throw message + ": nothing was thrown";
    for (part in parts) {
      if (!thrown.contains(part)) throw message + ': "$thrown" does not mention "$part"';
    }
  }

  public static function run():Int {
    assertions = 0;
    final missing = "/nonexistent-materia-directory/file.json";
    failsWith(() -> {
      _ = FileAccess.readText(missing);
    }, [missing, "not found"], "reading a missing text file");
    failsWith(() -> {
      _ = FileAccess.read(missing);
    }, [missing, "not found"], "reading a missing file");
    failsWith(() -> FileAccess.writeText(missing, "x"), [missing, "not found"], "writing below a missing directory");
    failsWith(() -> FileAccess.writeAtomic(missing, std.bytes.Bytes.ofString("x")), [missing, "not found"],
      "replacing a file below a missing directory");
    failsWith(() -> FileAccess.delete(missing), [missing, "not found"], "deleting a missing file");
    failsWith(() -> FileAccess.rename(missing, missing + ".moved"), [missing, missing + ".moved", "not found"],
      "renaming a missing file");
    failsWith(() -> {
      _ = JsonText.parse("{", "route points");
    }, ["route points"], "parsing truncated JSON");
    failsWith(() -> {
      _ = Patterns.compile("(");
    }, ['"("'], "compiling a broken pattern");
    assertions++;
    if (JsonText.parse("[1]", "list").asList() == null || !Patterns.compile("^a+$").isMatch("aa"))
      throw "valid input is returned";
    return assertions;
  }
}
