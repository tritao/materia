package materia.toolpath.tool;

/** Tools referenced by controller-independent tool changes. */
class ToolLibrary {
  final tools:Map<Int, Tool> = Map();

  public function new() {}

  public function set(tool:Tool):Void {
    if (tool == null) throw "tool must not be null";
    tools.set(tool.number, tool);
  }

  public function tool(number:Int):Tool {
    final result = tools.get(number);
    if (result == null) throw 'Unknown tool $number';
    return result;
  }
}
