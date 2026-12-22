import machinekit.component.MachineKitComponents;
import machinekit.component.PartNumberLint;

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
    for (type in MachineKitComponents.standard().all()) {
      var number:String;
      try {
        number = type.create().bom.partNumber;
      } catch (error:Dynamic) {
        unavailable++;
        println('recipe ${type.id}: default unavailable: ${Std.string(error)}');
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
      var doc:Dynamic = machinekit.component.BomJson.parse(std.fs.Files.readText(path).unwrap());
      var engineering = new LintCounts();
      lintNode(doc.assembly, path, engineering);
      var lines:Array<Dynamic> = doc.procurement;
      var invalid = 0;
      for (line in lines) {
        var number:String = line.item.partNumber;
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

  static function lintNode(node:Dynamic, path:String, counts:LintCounts):Void {
    var lines:Array<Dynamic> = node.lines, children:Array<Dynamic> = node.children;
    if (lines == null || children == null) throw 'Invalid engineering tree: $path';
    for (line in lines) {
      var number:String = line.item.partNumber;
      var problems = PartNumberLint.problems(number);
      counts.lines++;
      if (problems.length > 0) {
        counts.invalid++;
        println('$path: engineering $number [type ${line.item.typeId}]: ${problems.join(", ")}');
      }
    }
    for (child in children) lintNode(child, path, counts);
  }
}
