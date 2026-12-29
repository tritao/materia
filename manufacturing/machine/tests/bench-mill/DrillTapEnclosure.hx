import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.enclosure.EnclosureLayout;
import materia.machine.enclosure.GeneratedEnclosure;
import materia.machine.milling.MillToolTurret;
import materia.machine.panels.EnclosureRules;

/** DT8 enclosure for the drill-tap configuration (DRILL_TAP_PLAN.md DT8): the shared front-loading shell fitted to the
 * machine's swept bounds, with opposed sliding doors sized for the cobot to load the 4th axis. The swept bounds sample
 * X/Y/Z at their ends (Z including the tool-change stroke) and the turret swing in 10° steps; members turning with A
 * are bounded by a sphere about the A axis, and the turret disc and its tools by a cylinder about the index axis.
 */
class DrillTapEnclosure {
  /** Cobot gripper reservation around the part and its lift above the chuck, mm (assumed until DT12). */
  static inline final GRIPPER:Float = 80;
  static inline final LIFT:Float = 150;
  static inline final MARGIN:Float = 75;
  static inline final OPENING:Float = 500;
  static inline final SWING_STEP:Float = Math.PI / 18;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function union(a:Null<PartBox>, b:PartBox):PartBox return a == null ? b : PartBox(Math.min(a.minX,
    b.minX), Math.min(a.minY, b.minY), Math.min(a.minZ, b.minZ), Math.max(a.maxX, b.maxX), Math.max(a.maxY,
    b.maxY), Math.max(a.maxZ, b.maxZ));

  static function grow(b:PartBox, p:Float):PartBox
    return PartBox(b.minX - p, b.minY - p, b.minZ - p, b.maxX + p, b.maxY + p, b.maxZ + p);

  static function inside(b:PartBox, outer:{lowX:Float, highX:Float, frontY:Float, rearY:Float, roofZ:Float}):Bool
    return b.minX >= outer.lowX && b.maxX <= outer.highX && b.minY >= outer.frontY && b.maxY <= outer.rearY
      && b.maxZ <= outer.roofZ;

  public static function fitted(l:DrillTapLayout, a:MachineAssembly):{
    layout:EnclosureLayout,
    swept:PartBox,
    loading:PartBox,
    samples:Int
  } {
    final c = l.capacity, model = AssemblyModel("mm");
    a.addTo(model, "");
    final state = model.initialState(), definition = state.definition, parents:Map<String, String> = [];
    for (j in definition.joints) parents.set(j.child, j.parent);
    function under(id:String, root:String):Bool {
      var current:Null<String> = id;
      while (current != null) {
        if (current == root) return true;
        current = parents.get(current);
      }
      return false;
    }
    var turret = MillToolTurret(l.turret),
      cache = PosedParts(),
      rows = a.components(),
      swept:Null<PartBox> = null;
    var plinth:Null<PartBox> = null, samples = 0;
    final stroke = c.zTravel + l.toolChangeHeight, swings = Math.ceil(turret.swingAngle / SWING_STEP);
    for (x in [-c.xTravel / 2, c.xTravel / 2]) {
      for (y in [-c.yTravel / 2, c.yTravel / 2]) {
        for (z in [-stroke, 0.0]) {
          for (s in 0...swings + 1) {
            state.setJoint("xyStage/x", x);
            state.setJoint("xyStage/y", y);
            state.setJoint("zAxis/z", z);
            state.setJoint("turret/swing", turret.swingAngle * s / swings);
            state.forwardKinematics();
            final axis = state.worldConnector("fourthAxis/body", "rotation"),
              disc = state.worldConnector("turret/disc", "axis");
            for (row in rows) {
              // The drive cabinet, and the air service on its side, stand outside on the floor beside the shell.
              if (under(row.id, "cabinet/body")) continue;
              var box = cache.box(row.component, state.worldPose(row.id));
              if (under(row.id, "fourthAxis/faceplate") || row.id == "workpiece") {
                // Turning with A: the box swept about the A axis (X) is bounded by its farthest Y/Z corner from the axis.
                final r = Math.sqrt(Math.pow(Math.max(Math.abs(box.minY - axis.y), Math.abs(box.maxY - axis.y)), 2)
                  + Math.pow(Math.max(Math.abs(box.minZ - axis.z), Math.abs(box.maxZ - axis.z)), 2));
                box = PartBox(box.minX, axis.y - r, axis.z - r, box.maxX, axis.y + r, axis.z + r);
              } else if (row.id == "turret/disc" || row.id.startsWith("turretTool")) {
                final r = Math.sqrt(Math.pow(Math.max(Math.abs(box.minX - disc.x), Math.abs(box.maxX - disc.x)), 2)
                  + Math.pow(Math.max(Math.abs(box.minY - disc.y), Math.abs(box.maxY - disc.y)), 2));
                box = PartBox(disc.x - r, disc.y - r, box.minZ, disc.x + r, disc.y + r, box.maxZ);
              }
              swept = union(swept, box);
              if (row.id == "frame/base/casting") plinth = box;
            }
            samples++;
          }
        }
      }
    }
    // The cobot loads at the front stop with the part under the door: the chuck, jaws and bar, plus the gripper.
    state.setJoint("xyStage/x", 0);
    state.setJoint("xyStage/y", c.yTravel / 2);
    state.setJoint("zAxis/z", 0);
    state.setJoint("turret/swing", 0);
    state.forwardKinematics();
    var load:Null<PartBox> = null;
    for (row in rows) {
      if (row.id == "workpiece" || row.id == "fourthAxis/chuck"
        || row.id.startsWith("fourthAxis/jaw")) {
        load = union(load, cache.box(row.component, state.worldPose(row.id)));
      }
    }
    cache.close();
    if (swept == null || plinth == null || load == null) throw "Missing machine, plinth or loading envelope";
    final sweptBox:PartBox = swept, part:PartBox = load, base:PartBox = plinth;
    final loading = PartBox(part.minX - GRIPPER, sweptBox.minY - 225, part.minZ - GRIPPER / 2,
      part.maxX + GRIPPER, part.maxY + 15, part.maxZ + LIFT);
    final rebate = materia.machine.enclosure.TraySeat.WIDTH;
    final opening = PartBox(base.minX + rebate, base.minY + rebate, base.minZ,
      base.maxX - rebate, base.maxY - rebate, base.maxZ);
    return {
      layout: EnclosureLayout({
        swept: sweptBox,
        loading: loading,
        plinth: opening,
        floorZ: base.maxZ,
        margin: MARGIN,
        openingWidth: OPENING,
        opposedDoors: true
      }),
      swept: sweptBox,
      loading: loading,
      samples: samples
    };
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final a = DrillTapStudy.build(l);
    final fit = fitted(l, a);
    final layout = fit.layout;
    final bounds = {
      lowX: layout.lowX,
      highX: layout.highX,
      frontY: layout.frontY,
      rearY: layout.rearY,
      roofZ: layout.roofZ
    };
    check(inside(grow(fit.swept, MARGIN - 1e-6), bounds), "The shell clears the whole swept machine by the margin");
    check(layout.doorWidth >= fit.loading.maxX - fit.loading.minX,
      "The door opening admits the cobot's loading envelope");
    check(layout.roofZ >= fit.loading.maxZ + MARGIN - 1e-6, "The roof clears the loading lift");
    // The drive cabinet stands clear of the shell, its door free to open toward the operator.
    final poses = a.solvedPoses();
    var cabinetBox:Null<PartBox> = null;
    final posed = PosedParts();
    for (row in a.components()) {
      if (row.id == "cabinet/body") {
        final pose = poses.get(row.id);
        if (pose == null) throw 'Missing solved pose for ${row.id}';
        cabinetBox = posed.box(row.component, pose);
      }
    }
    posed.close();
    if (cabinetBox == null) throw "The model has no drive cabinet";
    final cab:PartBox = cabinetBox;
    check(cab.maxX <= layout.lowX - MARGIN || cab.minX >= layout.highX + MARGIN || cab.maxY <= layout.frontY - MARGIN
      || cab.minY >= layout.rearY + MARGIN,
      'The drive cabinet stands outside the shell: x ${cab.minX}..${cab.maxX} against ${layout.lowX}');
    final shell = GeneratedEnclosure(layout, {halfWidth: 60.0, rearY: layout.input.plinth.maxY});
    final uses:Array<PanelUse> = [];
    for (m in shell.components()) {
      if ((m.component is materia.machine.enclosure.EnclosurePanel)) {
        final panel = cast(m.component, materia.machine.enclosure.EnclosurePanel);
        final zones:Array<EnclosureZone> = if (m.id == "door/leaf" || m.id == "door/leftLeaf") [Window, Impact,
          Splash] else if (m.id.startsWith("tray")) [Chute] else [Splash];
        uses.push({
          panelId: m.id,
          construction: panel.construction,
          zones: zones,
          edgesSealed: false,
          seamsSealed: false
        });
      }
    }
    // Flood-ready (DT-D5): qualify the panels for wet machining even though MQL runs first.
    final issues = EnclosureRules.check(uses, {
      process: WetMachining,
      maximumTemperatureC: 60,
      oilMist: true,
      extractionProvided: false,
      drainageProvided: false,
      chamberControlProvided: false,
      boundaryGuardProvided: false
    });
    check(uses.length > 0, "The shell has panels");
    println('Drill-tap enclosure ${Math.round(layout.width())} x ${Math.round(layout.depth())} x ${Math.round(layout.height())} mm '
      + '(W x D x H from the base top), door ${Math.round(layout.doorWidth)} mm in two leaves, ${fit.samples} samples; '
      + '${issues.length} flood-qualification issues');
    final rules:Map<String, Int> = [];
    for (issue in issues) {
      rules.set(issue.rule + ": " + issue.message,
        (rules.get(issue.rule + ": " + issue.message) ?? 0) + 1);
    }
    for (rule => count in rules) println('  $count panel(s) — $rule');
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/enclosure.json", std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
      status: "DT8 shell and doors, drive cabinet beside it",
      dimensionsMm: [layout.width(), layout.depth(), layout.height()],
      doorWidthMm: layout.doorWidth,
      doorStrokeMm: layout.stroke,
      swept: fit.swept,
      loading: fit.loading,
      samples: fit.samples,
      floodQualificationIssues: [for (i in issues) {rule: i.rule, panel: i.panelId, zone: i.zone, message: i.message}],
      assumptions: '75 mm clearance; 500 mm opening; opposed leaves; ${GRIPPER} mm gripper reservation, ${LIFT} mm lift'
    }), "  ")).unwrap();
    println('Drill-tap enclosure: $assertions assertions');
  }
}
