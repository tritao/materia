package materia.cam;

/** Operation precedence is explicit; final releases additionally depend on every operation on that part. */
typedef CamSheetOperation = {id:String, part:String, area:Float, kind:String, requires:Array<String>, releases:Bool}
typedef CamSheetOrderResult = {operations:Array<CamSheetOperation>, deferred:Array<String>};

class CamSheetOrder {
  /**
   * `admit` tentatively simulates the candidate and must roll it back on refusal.
   * A successful candidate advances that simulation's state. This keeps StockKit
   * and vacuum assumptions in the caller rather than duplicating them in CamKit.
   */
  public static function order(operations:Array<CamSheetOperation>,
      ?admit:(CamSheetOperation) -> Bool):CamSheetOrderResult {
    final ids = Map<String, Bool>();
    for (op in operations) {
      if (op.id == null || op.id.length == 0 || ids.exists(op.id)
        || op.part == null || op.part.length == 0 || !Math.isFinite(op.area) || op.area <= 0 || op.requires == null
        || (switch op.kind {
          case "inside" | "outside" | "drill" | "surface" | "pocket": false;
          default: true;
        })) {
        throw "Invalid sheet operation identity, area or kind";
      }
      ids.set(op.id, true);
    }
    for (op in operations) {
      for (id in op.requires) {
        if (!ids.exists(id)
          || id == op.id) {
          throw "Invalid sheet operation prerequisite";
        }
      }
    }
    final result:Array<CamSheetOperation> = [];
    final done = Map<String, Bool>();
    final deferred:Array<String> = [];
    while (result.length < operations.length) {
      final ready:Array<CamSheetOperation> = [];
      for (op in operations) {
        if (!done.exists(op.id)) {
          var blocked = false;
          for (id in op.requires) {
            if (!done.exists(id)) blocked = true;
          }
          if (op.releases) {
            for (other in operations) {
              if (other.part == op.part
                && !other.releases && other.id != op.id && !done.exists(other.id)) {
                blocked = true;
              }
            }
          }
          if (op.kind == "outside") {
            for (other in operations) {
              if (other.part == op.part
                && other.kind != "outside" && !done.exists(other.id)) {
                blocked = true;
              }
            }
          }
          if (!blocked) ready.push(op);
        }
      }
      ready.sort((a, b) -> {
        if (a.releases != b.releases) return a.releases ? 1 : -1;
        final aOutside = a.kind == "outside";
        final bOutside = b.kind == "outside";
        if (aOutside != bOutside) return aOutside ? 1 : -1;
        if (a.area != b.area) return a.area < b.area ? -1 : 1;
        return std.Comparison.compare(a.id, b.id);
      });
      var selected:Null<CamSheetOperation> = null;
      for (op in ready) {
        if (admit == null || admit(op)) {
          selected = op;
          break;
        }
        if (!deferred.contains(op.id)) deferred.push(op.id);
      }
      if (selected == null) {
        throw ready.length == 0
          ? "Cyclic sheet operation prerequisites" : "No remaining sheet operation passes the freed-part holding check";
      }
      result.push(selected);
      done.set(selected.id, true);
    }
    return {operations: result, deferred: deferred};
  }
}
