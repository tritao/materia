package machinekit.component;

import cadkit.modeling.Part;

/** MachineKit helpers that consume parts, plus its joint-axis convention. */
class Solids {
  /** Return a single conservative bounding solid and close the supplied part. */
  public static function envelope(part:Part):Part {
    try {
      var bounds = part.shape.bounds(), lo = bounds.get_min(), hi = bounds.get_max();
      var result = Part.prism([
        new cadkit.modeling.Vector(lo.get_x(), lo.get_y()),
        new cadkit.modeling.Vector(hi.get_x(), lo.get_y()),
        new cadkit.modeling.Vector(hi.get_x(), hi.get_y()),
        new cadkit.modeling.Vector(lo.get_x(), hi.get_y())
      ], lo.get_z(), hi.get_z());
      part.close();
      return result;
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  /** Build a result while tracking temporary parts. If the callback throws, every still-open
	 * part in `parts` is closed before the original error is rethrown. Successful callbacks keep
	 * the same consuming semantics as `union` and `cut`.
	 */
  public static function building(parts:Array<Part>, fn:Array<Part>->Part):Part {
    try {
      return fn(parts);
    } catch (error:Exception) {
      for (part in parts) if (part != null && !part.shape.isClosed()) try part.close() catch (error:Exception) {
        // Best-effort cleanup while rethrowing the original error.
        _ = std.io.Stdio.stderr().writeText('Solids.building: failed to close temporary part: ${error.message}\n');
      }
      throw error;
    }
  }

  /**
		`part` with its faces, edges and vertices named under `tag` (`body`, `shaft`, `bolt2`), closing `part`. Name the
		bodies of a recipe whose faces users may pick, so a mate on them follows the face as parameters change
		(cadkit/plans/TOPOLOGICAL_NAMING.md). Use names that mean the same body for every parameter value, never an index
		that shifts when an optional body comes or goes.
	**/
  public static function named(part:Part, tag:String):Part {
    try {
      var result = part.named(tag);
      part.close();
      return result;
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  /** Fuse all parts and close each input. */
  public static function union(parts:Array<Part>):Part {
    var result:Null<Part> = null;
    try {
      var fused = Part.fuseAll(parts);
      result = fused;
      for (part in parts) part.close();
      return fused;
    } catch (error:Exception) {
      if (result != null) result.close();
      for (part in parts) if (part != null) part.close();
      throw error;
    }
  }

  /** Subtract all tools and close the base and tools. */
  public static function cut(base:Part, tools:Array<Part>):Part {
    if (tools.length == 0) return base;
    var result:Null<Part> = null;
    try {
      var cutPart = base.subtractAll(tools);
      result = cutPart;
      base.close();
      for (tool in tools) tool.close();
      return cutPart;
    } catch (error:Exception) {
      if (result != null) result.close();
      base.close();
      for (tool in tools) if (tool != null) tool.close();
      throw error;
    }
  }

}
