import materia.machine.component.MachineKitComponents;
import materia.machine.component.PartNumberLint;
import materia.project.FileAccess;
import std.json.JsonValue;

private class LintCounts {
  public var lines:Int = 0;
  public var invalid:Int = 0;
  public function new() {}
}

/** Report default-recipe and exported BOM identity problems without failing the rollout. */
class BomLintReport {
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(paths:Array<String>):Void {
    var bad = 0;
    var unavailable = 0;
    var checked = 0;
    final registry = MachineKitComponents.standard();
    materia.machine.structural.StructuralComponents.register(registry);
    for (type in registry.all()) {
      var number:String;
      try {
        number = type.create().bom.partNumber;
      } catch (error:Exception) {
        unavailable++;
        println('recipe ${type.id}: default unavailable: ${error}');
        continue;
      }
      checked++;
      final problems = PartNumberLint.problems(number);
      if (problems.length > 0) {
        bad++;
        println('recipe ${type.id}: $number: ${problems.join(", ")}');
      }
    }
    println('recipes: $checked checked, $bad invalid, $unavailable defaults unavailable');
    for (path in paths) {
      final doc = materia.machine.component.BomJson.parse(FileAccess.readText(path));
      final engineering = LintCounts();
      lintNode(doc.assembly, path, engineering);
      final lines = doc.procurement;
      var invalid = 0;
      for (line in lines) {
        final number = line.item.partNumber;
        final problems = PartNumberLint.problems(number);
        if (problems.length > 0) {
          invalid++;
          println('$path: $number [type ${line.item.typeId}]: ${problems.join(", ")}');
        }
      }
      println('$path: ${engineering.lines} engineering occurrences, ${engineering.invalid} invalid; '
        + '${lines.length} procurement lines, $invalid invalid');
    }
  }

  static function lintNode(node:JsonValue, path:String, counts:LintCounts):Void {
    final record = node.asObject();
    final lines = record?.array("lines");
    final children = record?.array("children");
    if (lines == null || children == null) throw 'Invalid engineering tree: $path';
    for (line in lines) {
      final item = line.field("item");
      final fields = item?.asObject();
      final number = fields?.string("partNumber");
      if (fields == null || number == null) throw 'Invalid engineering tree: $path';
      final problems = PartNumberLint.problems(number);
      counts.lines++;
      if (problems.length > 0) {
        counts.invalid++;
        println('$path: engineering $number [type ${fields.string("typeId")}]: ${problems.join(", ")}');
      }
    }
    for (child in children) lintNode(child, path, counts);
  }
}
