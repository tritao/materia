import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.CollisionHullFacet;

typedef CabinetModuleGrip = {
  tool:String, widthMm:Float, yawRad:Float, tipHeightMm:Float
};

/** Reachable presentation intent and actual housing/gripper compatibility.
 * These frames feed execution; they do not assert that paths or processes ran.
 */
class CabinetBackplateLayout {
  /** Positive contact gap for conservative planning bounds, below the 0.5 mm pose window. */
  public static inline final CONTACT_GAP_MM = 0.02;
  public final product:CabinetProduct;
  public function new(?product:CabinetProduct) this.product = product ?? CabinetProduct();
  public function origin():AssemblyFrame return AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 12);
  function index(id:String):Int {
    final found = product.modules.indexOf(id);
    if (found < 0) throw "Unknown backplate module";
    return found;
  }
  public function target(id:String):AssemblyFrame {
    index(id);
    return AssemblyFrames.compose(origin(), product.member(id).target);
  }
  public function presentation(id:String):AssemblyFrame {
    final slot = index(id);
    // The narrow module's yawed small-gripper capture otherwise puts the
    // elbow within 1 mm of the empty drive-x tray rail in the complete cell.
    if (id == "terminals") {
      return AssemblyFrames.translation(-300, 500,
        CabinetPlacementCell.TABLE_Z + PartTray.SEAT_Z + CONTACT_GAP_MM);
    }
    return AssemblyFrames.translation(-450 + (slot % 3) * 150, 150 + (slot / 3).toInt() * 150,
      CabinetPlacementCell.TABLE_Z + PartTray.SEAT_Z + CONTACT_GAP_MM);
  }
  public function presenterOrigin(slot:Int, capacity:Int = 12):AssemblyFrame {
    if ((capacity != 12 && capacity != 20) || slot < 0
      || slot >= capacity) {
      throw "Screw presenter slot is outside its declared cabinet kit";
    }
    return AssemblyFrames.translation(230 + (slot % 4) * 80, -540 + (slot / 4).toInt() * 80,
      CabinetPlacementCell.TABLE_Z);
  }
  /** The flange and upper housing have different widths. Select a closing
   * direction from the authored housing solids, then require actual jaw travel
   * inside the gripped switch window, away from both empty/open end stops.
   */
  public function grip(id:String, ?requested:String):CabinetModuleGrip {
    index(id);
    final component = cast(product.member(id).component, CabinetParts);
    final facet = CollisionHullFacet.of(component);
    if (facet == null) throw "Module lost its authored collision solids";
    final flange = component.connector("screw1").frame.z;
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    var found = false;
    for (piece in facet.hulls) {
      var top = Math.NEGATIVE_INFINITY;
      for (i in 0...(piece.length / 3).toInt()) top = Math.max(top, piece[3 * i + 2]);
      if (top <= flange + 1e-6) continue;
      found = true;
      for (i in 0...piece.length) {
        final axis = i % 3;
        low[axis] = Math.min(low[axis], piece[i]);
        high[axis] = Math.max(high[axis], piece[i]);
      }
    }
    if (!found) throw "Module needs housing material above its mounting flange";
    for (tool in requested == null ? ["gripper", "terminals"] : [requested]) {
      final spec = CabinetToolSet.gripperTool(tool).spec;
      final window = spec.grippedTravelWindow();
      for (axis in 0...2) {
        final width = high[axis] - low[axis];
        final travel = (spec.maximumPartWidth() - width) / 2;
        if (travel < window.lower || travel > window.upper) continue;
        // Leave 2 mm above the mounting flange and below the gripper housing.
        // This is a geometric reference grasp; force/slip limits need hardware.
        final tip = Math.max(flange + 2, high[2] - spec.fingerLength + 2);
        if (tip >= high[2]) continue;
        return {tool: tool, widthMm: width, yawRad: axis == 0 ? 0 : Math.PI / 2, tipHeightMm: tip};
      }
    }
    throw 'No configured gripper can capture the actual $id housing';
  }
  public function graspFrame(id:String, body:AssemblyFrame):AssemblyFrame {
    final chosen = grip(id);
    final a = chosen.yawRad / 2;
    return AssemblyFrames.compose(body, AssemblyFrame(0, 0, chosen.tipHeightMm, Math.cos(a), Math.sin(a), 0, 0));
  }
}
