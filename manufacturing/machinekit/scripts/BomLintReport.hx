import machinekit.component.MachineKitComponents;
import machinekit.component.PartNumberLint;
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
    var bad = 0, unavailable = 0, checked = 0;
    var registry = MachineKitComponents.standard();
    machinekit.structural.StructuralComponents.register(registry);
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
      var problems = PartNumberLint.problems(number);
      if (problems.length > 0) {
        bad++;
        println('recipe ${type.id}: $number: ${problems.join(", ")}');
      }
    }
    println('recipes: $checked checked, $bad invalid, $unavailable defaults unavailable');
    for (path in paths) {
      var doc = machinekit.component.BomJson.parse(FileAccess.readText(path));
      var engineering = new LintCounts();
      lintNode(doc.assembly, path, engineering);
      var lines = doc.procurement;
      var invalid = 0;
      for (line in lines) {
        var number = line.item.partNumber;
        var problems = PartNumberLint.problems(number);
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
    var record = node.asObject();
    var lines = record == null ? null : record.array("lines"),
      children = record == null ? null : record.array("children");
    if (lines == null || children == null) throw 'Invalid engineering tree: $path';
    for (line in lines) {
      var item = line.field("item"), fields = item == null ? null : item.asObject();
      var number = fields == null ? null : fields.string("partNumber");
      if (fields == null || number == null) throw 'Invalid engineering tree: $path';
      var problems = PartNumberLint.problems(number);
      counts.lines++;
      if (problems.length > 0) {
        counts.invalid++;
        println('$path: engineering $number [type ${fields.string("typeId")}]: ${problems.join(", ")}');
      }
    }
    for (child in children) lintNode(child, path, counts);
  }
}
