import CadKit;
import DrillTapProcessPlan.PlannedOperation;
import DrillTapTooling.DrillTapCutter;
import DrillTapTooling.DrillTapTool;
import ReferenceHousing.HousingFeature;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.cam.CamSurface;
import materia.cam.CamWaterline;
import materia.cam.CamWaterline.CamWaterlineTool;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.machine.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.Tool;

/** One operation's program: its work offset (machine millimetres), the toolpath and the G-code written from it. */
typedef HousingProgram = {setup:String, code:Int, workOffset:Array<Float>, program:ToolpathProgram, source:String};

/** Where a hole cycle's tip ends, for checking the program against the machine model (work frame, mm). */
typedef HoleTip = {feature:String, tool:String, degrees:Float, tip:Vector};

/**
  The reference housing's indexed 3+1 programs (DRILL_TAP_PLAN.md DT9b), one per operation, in the process plan's order.

  - Work coordinates: G54 for Op 1, G55 for Op 2, each with its origin on the A axis at the setup's centre, X along A and Z
    up. Turning A leaves them in place, so every index is cut in the same offset with the part turned under it.
  - The outside, the bores and the pockets come from the part's own sections (`CamWaterline`): the Ø50 face mill faces,
    the Ø16 rougher clears with a 0.3 mm allowance, the Ø16 finisher takes it off and leaves 0.1 mm in the precision
    bores for the boring head. Holes, taps and the precision bores are cycles at their feature points.
  - Machine coordinates: the spindle gauge line from its position at the top stop over the table centre, as
    `MillCapacityStudy` checks.

  Cutting data are assumed for 6061 with carbide, as in `DrillTapProcessPlan`.
 **/
class DrillTapHousingProgram {
  public static inline final A_JOINT:String = "fourthAxis/A";
  static inline final ROUGH_DOWN:Float = 8;
  static inline final ROUGH_OVER:Float = 6.4;
  static inline final ALLOWANCE:Float = 0.3;
  static inline final BORING_STOCK:Float = 0.1;
  static inline final FINISH_DOWN:Float = 20;
  static inline final FACE_DOWN:Float = 3;
  /** Tab removal steps down this finely within the blend to the drum, leaving the ball terraces it takes in one pass. */
  static inline final BLEND_DOWN:Float = 1;
  static inline final BLEND_BAND:Float = 0.5;
  static inline final TAB_DOWN:Float = 5;
  static inline final RETRACT:Float = 2;
  static inline final M3_PITCH:Float = 0.5;
  /** Spindle speeds, rpm: 6061 with carbide (HSS-E tap), assumed. */
  static final SPEEDS:Map<String, Float> = [
    "T01" => 6000,
    "T02" => 10000,
    "T03" => 12000,
    "T04" => 12000,
    "T05" => 12000,
    "T06" => 8000,
    "T07" => 8000,
    "T08" => 8000,
    "T09" => 8000,
    "T10" => 6000,
    "T11" => 3000,
    "T12" => 1500,
    "T13" => 1000,
    "T14" => 1500,
    "T15" => 1500,
    "T16" => 1500
  ];

  static var assertions = 0;

  static function speed(tool:String):Float {
    final rpm = SPEEDS.get(tool);
    if (rpm == null) throw 'No spindle speed for $tool';
    return rpm;
  }

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  /** A joint position (radians, [0, 2π)) that presents `setup`'s index `degrees` to the spindle. */
  public static function aFor(degrees:Float):Float {
    final a = (360 - degrees) % 360;
    return a * Math.PI / 180;
  }

  /** Part frame to work coordinates (mm) at `degrees`: the indexer frame less the setup centre's place on A. */
  public static function workFrame(l:DrillTapLayout, setup:String, degrees:Float):AssemblyFrame
    return F.compose(F.translation(-l.along(setup), 0, -l.indexer.number("centreHeight")), l.partFrame(setup, degrees));

  /** G54/G55 for `setup`, machine mm: the A-axis point at the setup's centre, less the gauge line at the top stop. */
  public static function workOffset(l:DrillTapLayout, setup:String):Array<Float> {
    final c = l.capacity;
    final stroke = c.zTravel + l.toolChangeHeight;
    return [l.faceplateX + l.along(setup), l.axisY, l.indexer.number("centreHeight") - (c.noseMin + stroke)];
  }

  public static function tools(l:DrillTapLayout):Map<String, Tool> {
    final out:Map<String, Tool> = [];
    // Tool numbers are the list positions (T01 is 1); shapes are the cutters with their holders.
    for (i in 0...l.tooling.tools.length) {
      final t = l.tooling.tools[i];
      out.set(t.id, Tool(i + 1, t.length / 1000, t.cuttingDiameter() / 1000, t.profile(), t.stickout / 1000,
        t.stickout / 1000));
    }
    return out;
  }

  /** Deepest point of `feature`'s section that a cutter of `radius` reaches: where the section is at least that wide. */
  static function depthFor(feature:HousingFeature, radius:Float):Float {
    var depth = 0.0;
    for (point in feature.section) {
      if (point.r >= radius - 1e-6) depth = Math.max(depth, point.z);
    }
    return depth;
  }

  /**
    Where `tool`'s tip goes in `feature`: a drill to the section's point, its full diameter as deep as the section's
    and its point the drawn one; a countersink drill where its sink meets the section's countersink, which must take
    its full diameter as deep; an end mill to the floor at its own radius.
   **/
  static function drillDepth(feature:HousingFeature, tool:DrillTapTool):Float {
    final r = tool.diameter / 2;
    final full = depthFor(feature, r);
    final tip = depthFor(feature, 0);
    return switch tool.cutter {
      case Drill(point):
        check(Math.abs(point - ReferenceHousing.DRILL_POINT) < 1e-9
          && Math.abs(tip - full - ReferenceHousing.pointLength(r)) < 1e-6,
          '${feature.id} is drawn with ${tool.id}\'s point');
        tip;
      case CountersinkDrill(_, _, fromTip):
        var sink = Math.POSITIVE_INFINITY;
        for (point in feature.section) {
          if (Math.abs(point.r - r) < 1e-6) sink = Math.min(sink, point.z);
        }
        final depth = sink + fromTip;
        check(depth - ReferenceHousing.pointLength(r) >= full - 1e-6,
          '${tool.id} takes ${feature.id}\'s full diameter as deep as drawn');
        depth;
      case _: full;
    };
  }

  /** How low the ball works `feature` (work height, mm): the drum's flank at the junction's reach, or well down the tab. */
  static function ballFloor(_l:DrillTapLayout, feature:HousingFeature, frame:AssemblyFrame):Float {
    final r = ReferenceHousing.RADIUS;
    final reach = DrillTapGuides.junctionReach();
    final flank = feature.kind == "blend" ? r - Math.sqrt(r * r - reach * reach) : r;
    final p = feature.entry.subtract(feature.approach.scale(flank + 0.5));
    return F.transformPoint(frame, p.x, p.y, p.z).z;
  }

  static function moved(part:Part, frame:AssemblyFrame):Part {
    final posed = PosedParts.moved(part, frame);
    part.close();
    return posed;
  }

  /** Heights of the upward planar faces of `part` (work frame): floors a waterline has to stop on. */
  static function floors(part:Part):Array<Float> {
    final out:Array<Float> = [];
    for (face in part.shape.faces().all()) {
      if (face.surfaceKind() == CadKit.SurfaceKind.Plane
        && face.normal().get_z() > 1 - 1e-9) {
        out.push(face.center().get_z());
      }
    }
    return out;
  }

  /** Uniform steps of `step` from below `top` to `bottom`, with `floors` between, descending. */
  static function levels(top:Float, bottom:Float, step:Float, floors:Array<Float>,
      ?fine:{above:Float, step:Float}):Array<Float> {
    var out:Array<Float> = [], z = top;
    while (z > bottom + 1e-6) {
      final next = fine != null && z - step < fine.above + 1e-9 ? z - fine.step : z - step;
      z = Math.max(bottom, next);
      out.push(z);
    }
    for (f in floors) {
      if (f < top - 1e-6 && f > bottom + 1e-6) out.push(f);
    }
    out.sort((a, b) -> std.Comparison.compare(b, a));
    final unique:Array<Float> = [];
    for (level in out) {
      if (unique.length == 0 || unique[unique.length - 1] - level > 0.05) unique.push(level);
    }
    return unique;
  }

  /** What the waterline passes leave in `setup` (part frame): Op 1 the drum with its bores, pockets and contours cut and
   * the holes still solid, plus the tabs; Op 2 the finished housing. `finishing` leaves the boring stock in the precision
   * bores. */
  static function target(l:DrillTapLayout, setup:String, finishing:Bool):Part {
    final housing = l.housing;
    if (setup == "op2") return housing.geometry();
    final cutters = [for (f in housing.featuresIn("op1")) if (f.section.length > 0
      && l.tooling.toolsFor(f).contains(l.tooling.get("T02")))
      f.cutter(finishing && f.kind == "precision-bore" ? BORING_STOCK : 0)];
    final env = ReferenceHousing.envelope();
    final cut = cutters.length == 0 ? Part(env.shape.cloneShape()) : env.subtractAll(cutters);
    env.close();
    for (c in cutters) c.close();
    final tabs = ReferenceHousing.tabs();
    final out = Part.fuseAll([cut, tabs]);
    cut.close();
    tabs.close();
    return out;
  }

  /** What holds the part in `setup` at `degrees` (part frame): the 4th axis's workholding (DT2/DT7) and, in Op 1, the bar
   * ends from the parting planes out. */
  static function fixture(l:DrillTapLayout, setup:String, degrees:Float):Part {
    final parts = [for (member in l.workholding(setup, degrees)) member.part];
    if (setup == "op1") {
      final reach = ReferenceHousing.partingReach();
      final c = ReferenceHousing.BAR_CENTRE;
      final half = ReferenceHousing.BAR / 2;
      final len = ReferenceHousing.BAR_LENGTH / 2 - reach;
      for (side in [1, -1]) {
        parts.push(materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(side > 0 ? reach : -reach - len,
          side > 0 ? reach + len : -reach, c.y - half, c.y + half, c.z - half, c.z + half)));
      }
    }
    final fused = Part.fuseAll(parts);
    for (part in parts) part.close();
    return fused;
  }

  /** Every operation of `setup` in the plan, as a program. Hole tips are collected for the machine check. */
  public static function build(l:DrillTapLayout, ops:Array<PlannedOperation>, setup:String, roughingCm3PerMin:Float,
      tips:Array<HoleTip>):HousingProgram {
    final housing = l.housing;
    final code = setup == "op1" ? 54 : 55;
    final offset = workOffset(l, setup);
    final library = tools(l);
    final safe = (setup == "op1" ? l.op1Swing : l.op2Swing) + DrillTapLayout.CLEARANCE;
    // The spindle starts at the top stop over the table centre (machine zero), here in work coordinates.
    final job = CamJob(safe / 1000, speed("T02"),
      Vec3(-offset[0] / 1000, -offset[1] / 1000, -offset[2] / 1000));
    final roughFeed = roughingCm3PerMin * 1000 / (ROUGH_DOWN * ROUGH_OVER);
    final reaches = l.reaches();
    for (op in ops) {
      if (op.setup == setup) {
        final frame = workFrame(l, setup, op.index);
        final spec = l.tooling.get(op.tool);
        final found = library.get(op.tool);
        if (found == null) throw 'No tool ${op.tool}';
        final tool:Tool = found;
        final features = [for (id in op.features) housing.feature(id)];
        for (f in features) {
          final n = F.transformVector(frame, f.approach.x, f.approach.y, f.approach.z);
          check(n.z > 1 - 1e-9, '${f.id} faces the spindle at ${op.index}°');
        }
        job.index(A_JOINT, aFor(op.index), '$setup@${op.index}');
        job.withSpindleSpeed(speed(op.tool));
        final ref = '${op.tool}:${op.features.join(",")}';
        function entry(f:HousingFeature):Vec3 {
          final e = F.transformPoint(frame, f.entry.x, f.entry.y, f.entry.z);
          return Vec3(e.x / 1000, e.y / 1000, e.z / 1000);
        }
        function hole(f:HousingFeature, depth:Float):Void
          tips.push({feature: f.id, tool: op.tool, degrees: op.index, tip: f.entry.subtract(f.approach.scale(depth))});
        switch op.tool {
          case "T01", "T02", "T03":
            final finishing = op.tool == "T03";
            final tabs = setup == "op2";
            final part = moved(target(l, setup, finishing), frame);
            final holding = moved(fixture(l, setup, op.index), frame);
            // Op 2's tabs carry the corners Op 1's finisher left round them.
            final stock = moved(tabs
              ? ReferenceHousing.tabs(l.tooling.get("T03").diameter / 2) : ReferenceHousing.stock(),
              frame);
            final top = PosedParts.boxOf(stock).maxZ;
            final waterlineTool = CamWaterlineTool(radius: spec.diameter / 2,
              stickout: spec.stickout,
              holderRadius: spec.holderDiameter / 2);
            // Down to the deepest tip this tool has at this index (contours to the A plane), the rougher as deep as the
            // finisher after it; tabs to the last stock outside the part.
            final finisher = l.tooling.get("T03");
            var bottom = Math.POSITIVE_INFINITY;
            for (r in reaches) {
              if ((r.tool == spec || (op.tool == "T02" && r.tool == finisher))
                && r.feature.setup == setup
                && r.index == op.index) {
                final tip = F.transformPoint(frame, r.tip.x, r.tip.y, r.tip.z);
                bottom = Math.min(bottom, tip.z);
              }
            }
            if (tabs) {
              // The tab facing the spindle: the stock outside the part above the A axis.
              final above = materia.machine.component.PartRecordings.evaluate(b -> b.block(1000, 1000, 1000));
              final outside = stock.subtract(part);
              final up = outside.intersect(above);
              bottom = PosedParts.boxOf(up).minZ;
              PosedParts.closeAll([above, outside, up]);
            }
            final cuts = switch op.tool {
              case "T01": CamWaterline.clear({
                part: part.shape,
                fixture: holding.shape,
                stock: stock.shape,
                top: top,
                levels: levels(top, bottom, FACE_DOWN, []),
                tool: waterlineTool,
                allowance: 0
              }, DrillTapProcessPlan.FACE_STEP);
              case "T02": CamWaterline.clear({
                part: part.shape,
                fixture: holding.shape,
                stock: stock.shape,
                top: top,
                levels: levels(top, bottom, ROUGH_DOWN, floors(part)),
                tool: waterlineTool,
                allowance: ALLOWANCE
              }, ROUGH_OVER);
              case _ if (tabs): CamWaterline.clear({
                part: part.shape,
                fixture: holding.shape,
                stock: stock.shape,
                top: top,
                levels: levels(top, bottom, TAB_DOWN, floors(part),
                  {above: ReferenceHousing.RADIUS + BLEND_BAND, step: BLEND_DOWN}),
                tool: waterlineTool,
                allowance: 0
              }, 0.4 * spec.diameter);
              case _: CamWaterline.finish({
                part: part.shape,
                fixture: holding.shape,
                stock: stock.shape,
                top: top,
                levels: levels(top, bottom, FINISH_DOWN, floors(part)),
                tool: waterlineTool,
                allowance: 0
              });
            };
            final feed = switch op.tool {
              case "T01": DrillTapProcessPlan.FACE_FEED;
              case "T02": roughFeed;
              case _: DrillTapProcessPlan.FINISH_FEED;
            };
            job.waterline(cuts, tool, feed / 60000, DrillTapProcessPlan.DRILL_FEED / 60000, ref);
            // Rest laps round the contoured walls, the finisher's bottom on what stands below them (DT9c); it comes down
            // beside the allowance a pushed-off lap left, up to a whole step tall.
            final walls = finishing && !tabs ? features.filter(f -> f.kind == "contour") : [];
            if (walls.length > 0) {
              final solid = Part.fuseAll([part, holding]);
              final surface = CamSurface(solid.shape, Flat(spec.diameter / 2));
              solid.close();
              for (f in walls) {
                final guide = DrillTapGuides.restLap(f, l.tooling);
                final points = [for (p in guide.points) {
                  final w = F.transformPoint(frame, p.x, p.y, p.z);
                  CamGuidePoint(w.x, w.y);
                }];
                job.projection(surface.project(points, DrillTapGuides.STEP, bottom - 0.5, true, FINISH_DOWN + 1), tool,
                  DrillTapProcessPlan.FINISH_FEED / 60000, DrillTapProcessPlan.DRILL_FEED / 60000, f.id);
              }
            }
            part.close();
            holding.close();
            stock.close();
          case "T05":
            // The ball over the part and what holds it, down each blend's guides (DT9c).
            final part = moved(target(l, setup, true), frame);
            final holding = moved(fixture(l, setup, op.index), frame);
            final solid = Part.fuseAll([part, holding]);
            final surface = CamSurface(solid.shape, Ball(spec.diameter / 2));
            PosedParts.closeAll([part, holding, solid]);
            for (f in features) {
              // The most stock over the surface: the Ø16 finisher's corner, which stands its radius up a wall, and 1 mm.
              var paths:Array<CamSurface.CamSurfacePath> = [];
              final floor = ballFloor(l, f, frame);
              final stock = l.tooling.get("T03").diameter / 2 + 1;
              for (guide in DrillTapGuides.ball(f, l.tooling)) {
                final points = [for (p in guide.points) {
                  final w = F.transformPoint(frame, p.x, p.y, p.z);
                  CamGuidePoint(w.x, w.y);
                }];
                paths = paths.concat(surface.project(points, DrillTapGuides.STEP, floor, guide.closed, stock));
              }
              job.projection(paths, tool, DrillTapProcessPlan.BALL_FEED / 60000, DrillTapProcessPlan.DRILL_FEED / 60000,
                f.id);
            }
          case "T04":
            for (f in features) {
              final e = entry(f);
              final r = f.diameter() / 2000;
              final sides = 72;
              final circle = CamContour([for (i in 0...sides) Vec3(e.x + r * Math.cos(2 * Math.PI * i / sides),
                e.y + r * Math.sin(2 * Math.PI * i / sides), e.z)]);
              job.pocket(circle, tool, e.z - f.depth() / 1000, DrillTapProcessPlan.FINISH_FEED / 60000,
                0.4 * tool.diameter, 0.002,
                {plungeFeed: DrillTapProcessPlan.DRILL_FEED / 60000, featureRef: f.id});
              hole(f, f.depth());
            }
          case "T06":
            // A 90° spot to the hole's mouth: its chamfer, or the next drill's diameter plus 0.2 mm where the hole has none.
            for (f in features) {
              final drill = l.tooling.toolsFor(f)[1];
              final depth = Math.max(f.section[1].r, drill.diameter / 2 + 0.2);
              final e = entry(f);
              job.drill([e], tool, e.z - depth / 1000, e.z + RETRACT / 1000, DrillTapProcessPlan.DRILL_FEED / 60000,
                f.id);
              hole(f, depth);
            }
          case "T07", "T08", "T09", "T10":
            for (f in features) {
              final depth = drillDepth(f, spec);
              final e = entry(f);
              job.drill([e], tool, e.z - depth / 1000, e.z + RETRACT / 1000, DrillTapProcessPlan.DRILL_FEED / 60000,
                f.id);
              hole(f, depth);
            }
          case "T11":
            // The form tap stops 1 mm short of the drilled full diameter.
            for (f in features) {
              final depth = depthFor(f, ReferenceHousing.FORM_TAP_CORE / 2) - 1;
              final e = entry(f);
              job.tap([e], tool, e.z - depth / 1000, e.z + RETRACT / 1000, M3_PITCH / 1000, speed("T11"), f.id);
              hole(f, depth);
            }
          case _ if (DrillTapTooling.isBoringBar(spec)):
            for (f in features) {
              final depth = f.depth();
              final e = entry(f);
              job.bore([e], tool, e.z - depth / 1000, e.z + RETRACT / 1000, DrillTapProcessPlan.BORING_FEED / 60000,
                f.id);
              hole(f, depth);
            }
          case other: throw 'No toolpath for $other';
        }
      }
    }
    final program = job.finish(Setup('${code - 53}',
      Vec3(offset[0] / 1000, offset[1] / 1000, offset[2] / 1000)));
    final controller = controllerFor(l, library);
    return {
      setup: setup,
      code: code,
      workOffset: offset,
      program: program,
      source: CncWriter.write(program, controller)
    };
  }

  public static function controllerFor(l:DrillTapLayout, library:Map<String, Tool>):CncController {
    final controller = CncController();
    for (tool in library) controller.toolLibrary.set(tool);
    controller.setRotaryAxis(A_JOINT);
    for (setup in ["op1", "op2"]) {
      final o = workOffset(l, setup);
      controller.setWorkOffset(setup == "op1" ? 54 : 55, o[0] / 1000, o[1] / 1000, o[2] / 1000);
    }
    return controller;
  }

  /** The machine's travel, metres: X and Y about the table centre, Z from the top stop down the whole stroke. */
  public static function travel(l:DrillTapLayout):TravelEnvelope {
    final c = l.capacity;
    final stroke = c.zTravel + l.toolChangeHeight;
    return TravelEnvelope(Vec3(-c.xTravel / 2000, -c.yTravel / 2000, -stroke / 1000),
      Vec3(c.xTravel / 2000, c.yTravel / 2000, 0));
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final plan = DrillTapProcessPlan.plan(l);
    final library = tools(l);
    final tips:Array<HoleTip> = [];
    // The parting planes leave the rougher room between the drum and the bar ends: its diameter, the allowance either
    // side and 1 mm.
    final gap = ReferenceHousing.partingReach() - ReferenceHousing.RADIUS;
    final rougher = l.tooling.get("T02").diameter;
    check(gap >= rougher + 2 * ALLOWANCE + 1,
      'Op 1 has ${gap} mm between drum and bar end for the Ø${rougher} rougher');
    final programs = [for (setup in ["op1", "op2"]) build(l, plan.ops, setup, plan.roughingCm3PerMin, tips)];
    final controller = controllerFor(l, library);
    final binding = MachineBinding("drill-tap", "xyStage/x", "xyStage/y", "zAxis/z", 0.5, ToolpathChannels("")) {
      gearJointIds = ["xyStage/x", "xyStage/y", "zAxis/z", A_JOINT],
      auxiliaryJoints = [A_JOINT]
    };
    binding.setTravel(travel(l));
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    final summary:Array<{
      setup:String,
      workOffset:String,
      offsetMm:Array<Float>,
      operations:Int,
      indexMoves:Int,
      cuttingMoves:Int,
      cuttingMetres:Float,
      lines:Int
    }> = [];
    for (p in programs) {
      std.fs.Files.writeText('$dir/housing-${p.setup}.ngc', p.source).unwrap();
      // The G-code reads back to the same moves and indexes.
      final start = Vec3(0, 0, 0);
      final compiled = CncCompiler.compileDetailed(p.source, controller, start, travel(l));
      check(compiled.diagnostics.length == 0, '${p.setup} G-code compiles back: ${compiled.diagnostics}');
      final written = motions(p.program.ops);
      final read = motions(compiled.program.ops);
      check(written.length == read.length,
        '${p.setup}: ${written.length} moves and indexes written, ${read.length} read');
      for (i in 0...written.length) {
        switch [written[i], read[i]] {
          case [Move(_, a, _, _, _), Move(_, b, _, _, _)]:
            check(end(a).distanceTo(end(b)) < 1e-9, '${p.setup} move $i reads back where it was written');
          case [PositionJoint(ja, pa, _), PositionJoint(jb, pb, _)]:
            check(ja == jb && Math.abs(pa - pb) < 1e-9, '${p.setup} index $i reads back');
          case _: throw '${p.setup}: operation $i changed kind in the round trip';
        }
      }
      // Lowered on the machine's axes, with A an auxiliary joint, inside the travel.
      final lowered = ToolpathMotion.lower(compiled.program, binding);
      check(lowered.program != null, '${p.setup} lowers onto the machine');
      var indexes = 0;
      var cuts = 0;
      var length = 0.0;
      for (op in p.program.ops) {
        switch op {
          case PositionJoint(_, _, _): indexes++;
          case Move(kind, g, _, _, _):
            if (kind != Rapid && kind != Link && kind != Retract) {
              cuts++;
              length += GeometryTools.length(g);
            }
          case _:
        }
      }
      final planned = [for (op in plan.ops) if (op.setup == p.setup) op];
      summary.push({
        setup: p.setup,
        workOffset: 'G${p.code}',
        offsetMm: p.workOffset,
        operations: planned.length,
        indexMoves: indexes,
        cuttingMoves: cuts,
        cuttingMetres: length,
        lines: p.source.split("\n").length
      });
      println('${p.setup}: G${p.code} at [${[for (v in p.workOffset) v.roundTo(1)].join(", ")}] mm, ${planned.length} operations, '
        + '$indexes index moves, $cuts cutting moves over ${length.roundTo(1)} m, ${p.source.split("\n").length} lines');
    }
    checkOnMachine(l, programs, tips);
    std.fs.Files.writeText('$dir/housing-program.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT9b indexed programs; motion timing and the editor cut follow",
        joint: A_JOINT,
        programs: summary,
        holeTips: tips.length
      }), "  ")).unwrap();
    println('Drill-tap housing programs: $assertions assertions, ${tips.length} hole tips checked on the machine model');
  }

  static function motions(ops:Array<ToolpathOp>):Array<ToolpathOp> {
    final out:Array<ToolpathOp> = [];
    for (op in ops) {
      switch op {
        case Move(_, _, _, _, _), PositionJoint(_, _, _): out.push(op);
        case _:
      }
    }
    return out;
  }

  static function end(g:materia.toolpath.geometry.PathGeometry):Vec3
    return GeometryTools.pointAt(g, GeometryTools.length(g));

  /**
    Every hole tip through the machine model: X, Y and Z at the program's machine coordinates for it and A at its index
    put the tool tip (gauge line less the tool length) on the feature's tip as the turned faceplate carries it.
   **/
  static function checkOnMachine(l:DrillTapLayout, programs:Array<HousingProgram>, tips:Array<HoleTip>):Void {
    final a = DrillTapStudy.build(l);
    final model = AssemblyModel("mm");
    a.addTo(model, "");
    final state = AssemblyState(model.definition("drill-tap-program"));
    function at(x:Float, y:Float, z:Float, angle:Float):Void {
      state.setJoint("xyStage/x", x);
      state.setJoint("xyStage/y", y);
      state.setJoint("zAxis/z", z);
      state.setJoint(A_JOINT, angle);
      state.forwardKinematics();
    }
    at(0, 0, 0, 0);
    final table0:AssemblyFrame = state.worldPose("xyStage/table");
    final plate0:AssemblyFrame = state.worldPose("fourthAxis/faceplate");
    // The faceplate at A = 0 relative to the table: the part frame at index 0 hangs off it.
    final indexer = F.translation(l.faceplateX, l.axisY, l.capacity.tableThickness);
    for (t in tips) {
      final setup = l.housing.feature(t.feature).setup;
      final p = programs[setup == "op1" ? 0 : 1];
      final offset = p.workOffset;
      final length = l.tooling.get(t.tool).length;
      final w = F.transformPoint(workFrame(l, setup, t.degrees), t.tip.x, t.tip.y, t.tip.z);
      final x = w.x + offset[0];
      final y = w.y + offset[1];
      final z = w.z + offset[2] + length;
      at(x, y, z, aFor(t.degrees));
      final table:AssemblyFrame = state.worldPose("xyStage/table");
      final plate:AssemblyFrame = state.worldPose("fourthAxis/faceplate");
      // Part frame to world: the faceplate's turn since A = 0, applied to the table-mounted part frame at index 0.
      final turn = F.compose(F.compose(F.inverse(table), plate), F.inverse(F.compose(F.inverse(table0), plate0)));
      final partToTable = F.compose(turn, F.compose(indexer, l.partFrame(setup, 0)));
      final tip = F.transformPoint(F.compose(table, partToTable), t.tip.x, t.tip.y, t.tip.z);
      final gauge:AssemblyFrame = state.worldPose("spindle/spindle");
      final error = Math.sqrt(Math.pow(tip.x - gauge.x, 2) + Math.pow(tip.y - gauge.y,
        2) + Math.pow(tip.z - (gauge.z - length), 2));
      check(error < 1e-6, '${t.feature} ${t.tool} at ${t.degrees}°: tool tip misses the feature by ${error} mm');
    }
  }
}
