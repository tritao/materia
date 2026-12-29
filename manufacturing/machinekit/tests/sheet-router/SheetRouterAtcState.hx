import SheetRouterAtc.RouterTool;
import materia.cnc.CncController;

/** Atomic saved tool inventory and measured H values. The host compiles the next
 * cutting segment after this checkpoint, using the updated controller table.
 */
class SheetRouterAtcState {
  static function applyLengths(tools:Array<RouterTool>, controller:CncController):Void {
    for (t in tools) {
      final length = t.measuredGaugeTipMm;
      if (length == null) continue;
      if (!Math.isFinite(length) || length <= 0) throw "Invalid measured ATC length";
      final old:Null<materia.toolpath.tool.Tool> = try controller.toolLibrary.tool(t.number) catch (_:Exception) null;
      if (old == null) {
        controller.toolLibrary.set(materia.toolpath.tool.Tool(t.number,
          length / 1000,
          t.diameterMm / 1000));
      }
      else {
        if (Math.abs(old.diameter - t.diameterMm / 1000) > 1e-9) throw "CNC/ATC tool diameters disagree";
        controller.setToolLength(t.number, length / 1000);
      }
    }
  }
  public static function checkpoint(path:String, controller:CncController):(String) -> Void {
    return json -> {
      applyLengths(SheetRouterAtc.savedTools(SheetRouterAtc.savedState(json)), controller);
      final temporary = path + ".pending";
      if (std.fs.Files.metadata(temporary).isOk()) throw "Unresolved ATC checkpoint file requires recovery";
      std.fs.Files.writeText(temporary, json + "\n").unwrap();
      std.fs.Files.rename(temporary, path).unwrap();
    };
  }
  public static function load(machine:SheetRouter, path:String, controller:CncController):SheetRouterAtc {
    final writer = checkpoint(path, controller);
    final json = std.fs.Files.readText(path).unwrap();
    final state = SheetRouterAtc.fromJson(machine, json, writer);
    // Rehydrate H values before any program segment is compiled. Do not
    // clear the persisted in-progress/recovery marker.
    applyLengths(state.tools, controller);
    return state;
  }
}
