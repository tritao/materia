package camkit.commands;

import componentkit.extensions.MachiningJobExtension;
import std.document.Document;

/** A face operation to add to a job; `side` applies to a profile. */
typedef CamFaceOperation = {
  id:String,
  label:String,
  kind:String,
  toolId:String,
  faceName:String,
  ?stepdownMm:Float,
  ?side:String
}

/** Edits `.job.hxon` text, keeping what the author wrote. */
class CamJobAuthoring {
  /** The job with `op` added as its last operation, or why the job or the result is not a valid job. */
  public static function appendFaceOperation(jobSource:String, op:CamFaceOperation):Result<String, String> {
    if (!isIdentifier(op.id)) return Err('Operation ID "${op.id}" may hold only letters, digits, "_" and "-"');
    if (!isIdentifier(op.toolId)) return Err('Unknown tool #${op.toolId}');
    final document = try Document.parse(jobSource).mapErr(error -> error.describe(jobSource));
    if (document.roots.length != 1 || document.roots[0].kind != "machiningJob")
      return Err("Expected one machiningJob root block");
    final fields = ['kind = ${quoted(op.kind)}', 'tool = #${op.toolId}', 'face = ${quoted(op.faceName)}'];
    final side = op.side;
    if (side != null) fields.push('side = ${quoted(side)}');
    final stepdown = op.stepdownMm;
    if (stepdown != null) {
      if (!Math.isFinite(stepdown) || stepdown <= 0) return Err("The stepdown must be positive");
      fields.push('stepdown = ${stepdown}mm');
    }
    final block = '  operation ${quoted(op.label)} #${op.id} {\n'
      + [for (field in fields) '    $field\n'].join("") + "  }\n";
    // The root's closing brace is the last one; only space and comments may follow it.
    final parts = jobSource.split("}");
    var closing = parts.length - 1;
    while (closing > 0 && !isTrailing(parts[closing])) closing--;
    while (closing > 1 && isCommented(parts[closing - 1])) closing--;
    final head = parts.slice(0, closing).join("}").trimEnd();
    final result = head + "\n\n" + block + "}" + parts.slice(closing).join("}");
    final checked = try MachiningJobExtension.documentKind().check(null, result);
    return checked.valid ? Ok(result) : Err(checked.errors.join("; "));
  }

  /** Whether `text` after a brace holds only blank lines and comments. */
  static function isTrailing(text:String):Bool {
    for (line in text.split("\n")) {
      final code = line.trim();
      if (code != "" && !code.startsWith("//")) return false;
    }
    return true;
  }

  /** Whether the brace after `text` is inside a line comment. */
  static function isCommented(text:String):Bool {
    final lines = text.split("\n");
    return lines[lines.length - 1].contains("//");
  }

  static function quoted(text:String):String return '"' + text.replace("\\", "\\\\").replace('"', '\\"')
    .replace("\n", " ") + '"';

  static function isIdentifier(text:String):Bool {
    var rest = text;
    for (c in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-".split("")) rest = rest.replace(c, "");
    return text != "" && rest == "";
  }
}
