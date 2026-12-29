import materia.cam.CamContour;
import materia.cam.CamCutDirection;
import materia.cam.CamJob;
import materia.cam.CamSheetOrder;
import materia.cam.CamSheetProfile;
import materia.cam.CamSheetProfiles;
import materia.cam.CamSheetOrder.CamSheetOperation;
import materia.cam.CamSheetProfile.CamSheetProfileSettings;
import materia.spatial.Vec3;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockComponents;
import materia.stock.StockLattice;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.tool.Tool;

class SheetOperationsChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String, tol:Float = 1e-10):Void check(Math.abs(a - b) <= tol,
    '$label ($a vs $b)');
  static function rejects(action:() -> Void, label:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, label);
  }
  public static function rectangle(x:Float, y:Float, w:Float, h:Float):CamContour return CamContour([
    Vec3(x, y, 0.018),
    Vec3(x + w, y, 0.018),
    Vec3(x + w, y + h, 0.018),
    Vec3(x, y + h, 0.018)
  ]);
  static function settings(autoTabs:Int = 4, ?tabCentres:Array<Float>, skinPass:Bool = true,
      rampLength:Float = 0.025, leadRadius:Float = 0.002):CamSheetProfileSettings return {
        autoTabs: autoTabs,
        tabCentres: tabCentres,
        tabLength: 0.008,
        tabThickness: 0.003,
        cornerClearance: 0.003,
        stepDown: 0.006,
        onionSkin: 0.0005,
        skinPass: skinPass,
        rampLength: rampLength,
        leadRadius: leadRadius
      };
  static function pointAt(path:Array<PathGeometry>, distance:Float):Vec3 {
    for (g in path) {
      final length = GeometryTools.length(g);
      if (distance <= length) return GeometryTools.pointAt(g, distance);
      distance -= length;
    }
    throw "test path distance";
  }
  static function planChecks():Void {
    final contour = rectangle(0.02,
      0.02, 0.04, 0.05);
    final tool = Tool(3, 0, 0.006, null, 0.04, 0.06);
    var options = settings();
    final plan = CamSheetProfile.plan(contour, tool, options);
    check(plan.tabs.length == 4, "four automatic tabs fit away from corners");
    for (tab in plan.tabs) {
      near(tab.end - tab.start, 0.014, "tab lift includes cutter diameter");
      near(tab.thickness, 0.003, "tab thickness");
    }
    final manual = settings(autoTabs: 0, tabCentres: [plan.tabs[0].centre, plan.tabs[2].centre]);
    check(CamSheetProfile.plan(contour, tool, manual).tabs.length == 2, "manual tab locations");
    final corner = settings(autoTabs: 0, tabCentres: [0.0]);
    rejects(() -> CamSheetProfile.plan(contour, tool, corner), "entry/corner tab refused");
    options = settings();
    final leadIn = CamSheetProfile.lead(plan, 0, Climb, false);
    final leadOut = CamSheetProfile.lead(plan, 0, Climb, true);
    final tangent = GeometryTools.tangentAt(plan.path[0], 0);
    final a = GeometryTools.tangentAt(leadIn,
      GeometryTools.length(leadIn));
    final b = GeometryTools.tangentAt(leadOut,
      0);
    near(a.x * tangent.x + a.y * tangent.y, 1, "lead-in tangent");
    near(b.x * tangent.x + b.y * tangent.y, 1, "lead-out tangent");
    final directions:Array<CamCutDirection> = [Climb, Conventional];
    for (outside in [false, true]) {
      for (direction in directions) {
        final p = CamSheetProfile.plan(contour, tool, {side: outside ? "outside" : "inside", direction: direction});
        var area = 0.0;
        for (g in p.path) {
          var previous = GeometryTools.pointAt(g, 0);
          final length = GeometryTools.length(g);
          for (i in 1...33) {
            final next = GeometryTools.pointAt(g, i == 32 ? length : length * i / 32);
            area += previous.x * next.y - next.x * previous.y;
            previous = next;
          }
        }
        check((area > 0) == ((direction == Climb) != outside), "inside/outside climb/conventional winding");
      }
    }
    final circleText = "0\nSECTION\n2\nENTITIES\n0\nCIRCLE\n8\nCUT\n10\n50\n20\n50\n40\n30\n0\nENDSEC\n0\nEOF\n";
    final imported = materia.cad.sheetmetal.DxfContours.assemble(materia.drawing.dxf.Dxf.read(circleText).curves);
    final mapped = CamSheetProfiles.fromDxf(imported.parts[0], 0.018);
    final circlePlan = CamSheetProfile.plan(mapped.outer,
      tool,
      settings());
    final boundary = mapped.outer.exactBoundary;
    if (boundary == null) throw "missing DXF boundary";
    check(boundary.length == 2 && circlePlan.tabs.length == 4,
      "DXF circle retains exact semicircles and accepts four tabs");
    near(circlePlan.length, 2 * Math.PI * 0.033, "DXF-to-CAM units and circular compensation");
    final job = CamJob(0.025,
      12000, Vec3(0, 0, 0.025)).sheetProfile(contour, tool, 0, 0.05, options).finish();
    var ramps = 0;
    for (op in job.ops) {
      if (op is Move(Ramp, g, _, _, _)) {
        if (GeometryTools.length(g) > 0) ramps++;
      }
    }
    check(ramps > 0, "profile ramp is an authored feed move");
  }
  static function stockChecks():Void {
    final contour = rectangle(0.02,
      0.02, 0.04, 0.05);
    final tool = Tool(3, 0, 0.006, null, 0.04, 0.06);
    final lattice = StockLattice.covering(0, 0, 0, 0.08, 0.096, 0.018, 0.0005);
    final rough = Stock.box(lattice, 0, 0, 0, 0.08, 0.096, 0.018);
    final finished = Stock.box(lattice,
      0,
      0,
      0,
      0.08,
      0.096,
      0.018);
    rough.setThreads(1);
    finished.setThreads(1);
    final noSkinOptions = settings(skinPass: false, rampLength: 0, leadRadius: 0);
    rough.cut(CutMoves.fromProgram(CamJob(0.025, 12000, Vec3(0, 0, 0.025)).sheetProfile(contour,
      tool,
      0,
      0.05,
      noSkinOptions).finish()));
    final options = settings(skinPass: true, rampLength: 0, leadRadius: 0);
    finished.cut(CutMoves.fromProgram(CamJob(0.025, 12000, Vec3(0, 0, 0.025)).sheetProfile(contour,
      tool,
      0,
      0.05,
      options).finish()));
    var changed = 0;
    var valid = true;
    for (row in 0...rough.grid.countV) {
      final a = rough.rays(0, row, rough.grid.countU, 1);
      final b = finished.rays(0, row, finished.grid.countU, 1);
      for (i in 0...a.length) {
        final before = a[i].length == 0 ? 0 : a[i][0].hi;
        final after = b[i].length == 0 ? 0 : b[i][0].hi;
        final difference = before - after;
        if (Math.abs(difference) > 1e-10) {
          changed++;
          if (Math.abs(difference - 0.0005) > 1e-10) valid = false;
        }
      }
    }
    check(changed > 0 && valid, "skin pass removes only the declared 0.5 mm layer");
    check(StockComponents.measure(finished).length == 1, "three-millimetre tabs retain the through-profile part");
    final plan = CamSheetProfile.plan(contour, tool, options);
    for (tab in plan.tabs) {
      final p = pointAt(plan.path,
        tab.centre);
      final i = Math.round((p.x - finished.grid.u(0)) / finished.grid.spacing);
      final j = Math.round((p.y - finished.grid.v(0)) / finished.grid.spacing);
      final rays = finished.rays(i, j, 1, 1);
      check(rays[0].length == 1, "tab centre contains material");
      near(rays[0][0].hi, 0.003, "native tab thickness");
      for (delta in [-0.0035, 0.0035]) {
        final q = pointAt(plan.path,
          tab.centre + delta);
        final u = Math.round((q.x - finished.grid.u(0)) / finished.grid.spacing);
        final v = Math.round((q.y - finished.grid.v(0)) / finished.grid.spacing);
        final sample = finished.rays(u, v, 1, 1);
        check(sample[0].length == 1 && Math.abs(sample[0][0].hi - 0.003) < 1e-10,
          "native web retains stated length away from the rounded cutter caps");
      }
    }
    check(finished.volume() < rough.volume(), "skin pass removes additional material");
    rough.dispose();
    finished.dispose();
    // An independent box target, not a replay of the toolpath, verifies volume accounting.
    final surface = Stock.box(lattice, 0, 0, 0, 0.08, 0.096, 0.018);
    final target = Stock.box(lattice,
      0,
      0,
      0,
      0.08,
      0.096,
      0.016);
    final job = CamJob(0.025, 12000, Vec3(0, 0, 0.025)).surface(Vec3(0, 0, 0.018),
      Vec3(0.08, 0.096, 0.018),
      tool,
      0.016,
      0.05,
      0.003,
      {stepDown: 0.001});
    final program = job.finish();
    final before = surface.volume();
    surface.cut(CutMoves.fromProgram(program));
    near(surface.compare(target).gougeVolume(), 0, "surfacing does not gouge box target");
    near(surface.compare(target).leftoverVolume(), 0, "surfacing clears complete target plane");
    near(before - surface.volume(),
      before - target.volume(),
      "removed volume equals stock minus independent target",
      1e-12);
    surface.dispose();
    target.dispose();
  }
  static function drillingAndOrder():Void {
    final tool = Tool(3, 0, 0.006, null, 0.04, 0.06);
    final job = CamJob(0.025, 12000, Vec3(0, 0, 0.025));
    job.drill([Vec3(0.01, 0.01, 0.018)], tool, 0.012, 0.020, 0.005, "pecks", 0.002);
    job.withSpindleSpeed(18000).drill([Vec3(0.02, 0.02, 0.018)], tool, 0.016, 0.020, 0.005, "speed");
    var pecks = 0;
    var changes = 0;
    final rpm:Array<Float> = [];
    for (op in job.finish().ops) {
      switch (op) {
        case Move(Plunge, _, _, _, span):
          if (span.featureRef == "pecks") pecks++;
        case ToolChange(_, _):
          changes++;
        case Spindle(Clockwise, s, _):
          rpm.push(s);
        case _:
      }
    }
    check(pecks == 3, "three pecks reach 6 mm depth");
    check(changes == 1 && rpm.length == 2 && rpm[0] == 12000 && rpm[1] == 18000,
      "per-operation speed changes without reloading tool");
    final operations:Array<CamSheetOperation> = [
      {id: "large-out", part: "large", area: 0.4, kind: "outside", requires: [], releases: true},
      {id: "small-out", part: "small", area: 0.0025, kind: "outside", requires: [], releases: true},
      {id: "small-hole", part: "small", area: 0.0025, kind: "inside", requires: [], releases: false},
      {id: "large-hole", part: "large", area: 0.4, kind: "inside", requires: [], releases: false}
    ];
    final order = CamSheetOrder.order(operations);
    check([for (op in order.operations) op.id].join(",") == "small-hole,large-hole,small-out,large-out",
      "inside-first then small-before-large release ordering");
    rejects(() -> CamSheetOrder.order(operations, op -> op.id != "small-out"),
      "failed holding check prevents an unsafe completed plan");
  }
  public static function main():Void {
    planChecks();
    stockChecks();
    drillingAndOrder();
    println('Sheet operation checks passed ($assertions assertions)');
  }
}
