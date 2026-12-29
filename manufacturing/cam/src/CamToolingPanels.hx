package materia.cam;

import materia.casting.CastingProfile.CastingCurveKind;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelPlan;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.Tool;

enum abstract PanelTravelSpace(String) to String {
  var MachineCoordinates = "machine";
  var WorkCoordinates = "work";
}

/** Explicit shop choices, in metres and metres/second. No inferred cutting feeds. */
typedef PanelCamSettings = {
  var chordTolerance:Float;
  var arcTolerance:Float;
  var blendTolerance:Float;
  var cutDirection:CamCutDirection;
  var spindleSpinUpSeconds:Float;
  var nominalDiameters:Array<{number:Int, diameter:Float}>;
  var diameterMatchTolerance:Float;
  var toolMeasurementReference:Null<String>;
  var singleToolPrograms:Bool;
  var spoilboardPlane:Null<Float>;
  var breakthroughAllowance:Float;
  var onionSkinDepth:Null<Float>;
  var vacuumHold:Null<{reference:String, areaMm2:Float, holdingForceN:Float, cuttingForceN:Float, safetyFactor:Float}>;
  var approachClearance:Float;
  var drillPeckRatio:Float;
  var drillPeckDepth:Float;
  var travelSpace:PanelTravelSpace;
  var workOriginReference:Null<String>;
  var safeZ:Float;
  var spindleRpm:Float;
  var feed:Float;
  var plungeFeed:Float;
  var stepDown:Float;
  var stepOverFraction:Float;
  var blankMargin:Float;
  var tools:Array<Tool>;
  var fixtures:Array<Fixture>;
  var travel:TravelEnvelope;
  var workOrigin:Vec3;
  var workholdingReference:Null<String>;
}

typedef PanelCamSetup = {
  var id:String;
  var side:MachiningSide;
  var sourceSetupId:String;
  var operationIds:Array<String>;
  var program:ToolpathProgram;
  var readinessPending:Array<String>;
  var setup:Setup;

  /** XY reflection about the finished blank midline when machining NegativeZ. */
  var reflectedX:Bool;

  var sourceMinX:Float;
  var sourceMinY:Float;
  var widthMm:Float;
  var heightMm:Float;
}

/** Finished panel contours -> one CamJob operation per record. Compensation stays in CamJob. */
class CamToolingPanels {
  static function declared(reference:Null<String>):Bool return reference != null
    && reference.trim() != "";

  public static function contour(op:PanelOperation,
      tolerance:Float,
      mirrorX:Bool = false,
      minX:Float = 0,
      minY:Float = 0,
      widthMm:Float = 0,
      margin:Float = 0):CamContour {
    if (!Math.isFinite(tolerance) || tolerance <= 0) throw "Panel CAM needs positive chord tolerance";
    return CamCastingContours.fromProfile(PanelContours.operation(op),
      tolerance, {
        mirrorX: mirrorX,
        minX: minX,
        minY: minY,
        widthMm: widthMm,
        margin: margin,
        context: "Panel CAM"
      });
  }

  /** Extend only outside the finished panel; neutral operation geometry is untouched. */
  public static function openRebate(op:PanelOperation, outline:Array<CastingSegment>, radiusMm:Float):PanelOperation {
    final segments:Array<CastingSegment> = [];
    for (segment in op.contour) {
      final shared = outline.filter(edge -> edge.center == null && segment.center == null
        && CastingProfileGeometry.on(edge,
        segment.start) && CastingProfileGeometry.on(edge,
        segment.end));
      if (shared.length == 0) {
        segments.push(segment);
        continue;
      }
      final edge = shared[0];
      final dx = edge.end.x - edge.start.x;
      final dy = edge.end.y - edge.start.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      final nx = dy / length * radiusMm;
      final ny = -dx / length * radiusMm;
      final a = {x: segment.start.x + nx, y: segment.start.y + ny};
      final b = {x: segment.end.x + nx, y: segment.end.y + ny};
      segments.push({kind: CastingCurveKind.Line, start: segment.start, end: a, center: null, sweep: 0});
      segments.push({kind: CastingCurveKind.Line, start: a, end: b, center: null, sweep: 0});
      segments.push({kind: CastingCurveKind.Line, start: b, end: segment.end, center: null, sweep: 0});
    }
    return {
      id: op.id,
      kind: op.kind,
      contour: segments,
      side: op.side,
      setupId: op.setupId,
      depth: op.depth,
      through: op.through,
      toolDiameter: op.toolDiameter,
      reliefToolDiameter: op.reliefToolDiameter,
      accessVia: op.accessVia
    };
  }

  public static function build(input:PanelPlan, settings:PanelCamSettings):Array<PanelCamSetup> {
    final p = PanelCodec.copy(input);
    if (settings.cutDirection != CamCutDirection.Climb
      && settings.cutDirection != CamCutDirection.Conventional) {
      throw "Invalid panel CAM cut direction";
    }
    if (settings.travelSpace != MachineCoordinates
      && settings.travelSpace != WorkCoordinates) {
      throw "Invalid panel CAM travel space";
    }
    if (!Math.isFinite(settings.diameterMatchTolerance)
      || settings.diameterMatchTolerance < 0 || !Math.isFinite(settings.breakthroughAllowance)
      || settings.breakthroughAllowance < 0 || !Math.isFinite(settings.arcTolerance) || settings.arcTolerance <= 0
      || !Math.isFinite(settings.blendTolerance) || settings.blendTolerance <= 0) {
      throw "Invalid panel CAM tolerances";
    }
    final matchedTools = Map<Int, Tool>();
    function matched(op:PanelOperation):Tool {
      final nominal = settings.nominalDiameters.filter(t -> Math.abs(t.diameter
        - LengthUnit.mmToMetres(op.toolDiameter)) < 1e-10);
      if (nominal.length != 1) throw 'Panel CAM needs exactly one tool for ${op.id} (${op.toolDiameter} mm)';
      final candidates = settings.tools.filter(t -> t.number == nominal[0].number);
      if (candidates.length != 1
        || Math.abs(candidates[0].diameter - nominal[0].diameter) > settings.diameterMatchTolerance
        + 1e-12) {
        throw "Panel CAM measured diameter exceeds matching tolerance: " + op.id;
      }
      final tool = candidates[0];
      var found = matchedTools.get(tool.number);
      if (found == null) {
        found = Tool(tool.number,
          tool.length,
          tool.diameter,
          tool.cutter,
          tool.fluteLength,
          tool.stickOut,
          {nominalDiameter: nominal[0].diameter});
        matchedTools.set(tool.number, found);
      }
      return found;
    }
    final nominalNumbers = Map<Int, Bool>();
    for (nominal in settings.nominalDiameters) {
      if (nominal.number <= 0 || nominalNumbers.exists(nominal.number) || !Math.isFinite(nominal.diameter)
        || nominal.diameter <= 0) {
        throw "Invalid/duplicate nominal panel tool declaration";
      }
      nominalNumbers.set(nominal.number, true);
    }
    final toolNumbers = Map<Int, Bool>();
    for (tool in settings.tools) {
      if (!Math.isFinite(tool.diameter) || tool.diameter <= 0 || tool.number <= 0 || tool.length < 0
        || toolNumbers.exists(tool.number)) {
        throw "Panel CAM tool numbers must be unique and diameters positive";
      }
      toolNumbers.set(tool.number, true);
    }

    for (v in [
      settings.chordTolerance,
      settings.safeZ,
      settings.spindleRpm,
      settings.feed,
      settings.plungeFeed,
      settings.stepDown,
      settings.stepOverFraction,
      settings.spindleSpinUpSeconds,
      settings.approachClearance,
      settings.drillPeckRatio,
      settings.drillPeckDepth
    ]) {
      if (!Math.isFinite(v) || v <= 0) throw "Invalid panel CAM settings";
    }
    if (!Math.isFinite(settings.blankMargin) || settings.blankMargin < 0 || settings.stepOverFraction > 1
      || settings.plungeFeed > settings.feed || settings.travel == null) {
      throw "Invalid panel CAM setup";
    }
    if (settings.onionSkinDepth != null && (!Math.isFinite(settings.onionSkinDepth) || settings.onionSkinDepth <= 0
      || settings.onionSkinDepth
      >= LengthUnit.mmToMetres(p.stock.measuredThickness))) {
      throw "Invalid panel onion-skin depth";
    }
    final vacuum = settings.vacuumHold;
    if (vacuum != null) {
      for (value in [vacuum.areaMm2, vacuum.holdingForceN, vacuum.cuttingForceN,
        vacuum.safetyFactor]) {
        if (!Math.isFinite(value) || value <= 0) throw "Invalid vacuum capacity declaration";
      }
      if (!declared(vacuum.reference) || vacuum.safetyFactor < 1 || vacuum.holdingForceN < vacuum.cuttingForceN
        * vacuum.safetyFactor) {
        throw "Vacuum holding force is inadequate for declared cutting force";
      }
    }
    final bounds = CastingProfileGeometry.bounds(PanelContours.outside(p));
    final groups = Map<String, Array<PanelOperation>>();
    for (op in p.operations) {
      final key = op.side + "-" + op.setupId;
      var group = groups.get(key);
      if (group == null) {
        group = [];
        groups.set(key, group);
      }
      group.push(op);
      if (op.accessVia != null) {
        final parent = p.operations.filter(o -> o.id == op.accessVia)[0];
        if (parent.side != op.side
          || parent.setupId != op.setupId) {
          throw "Panel CAM access pocket must be in the same setup";
        }
      }
    }
    final keys = [for (k in groups.keys()) k];
    keys.sort((a, b) -> {
      final aOps = groups.get(a);
      final bOps = groups.get(b);
      final ao = aOps?.filter(o -> o.kind == OutsideProfile)?.length ?? 0;
      final bo = bOps?.filter(o -> o.kind == OutsideProfile)?.length ?? 0;
      return ao == bo ? std.Comparison.compare(a, b) : ao - bo;
    });
    final result:Array<PanelCamSetup> = [];
    for (key in keys) {
      final operations = groups.get(key);
      if (operations == null) continue;
      var ordered:Array<PanelOperation> = [];
      operations.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      ordered = PanelToolOrder.order(operations, op -> matched(op).number);
      final batches:Array<Array<PanelOperation>> = [];
      for (op in ordered) {
        if (batches.length == 0 || (settings.singleToolPrograms
          && matched(op).number != matched(batches[batches.length - 1][0]).number)) {
          batches.push([]);
        }
        batches[batches.length - 1].push(op);
      }
      for (batchIndex in 0...batches.length) {
        ordered = batches[batchIndex];
        final selected = [for (tool in settings.tools) if (ordered.any(op -> matched(op).number
          == tool.number)) matched(ordered.filter(op -> matched(op).number == tool.number)[0])];
        if (selected.length > 1 && selected.any(t -> t.length
          <= 0)) {
          throw "Panel CAM multi-tool programs require measured positive tool lengths";
        }
        final stock = SetupStock({
          minX: 0,
          maxX: LengthUnit.mmToMetres(bounds.width) + 2 * settings.blankMargin,
          minY: 0,
          maxY: LengthUnit.mmToMetres(bounds.height) + 2 * settings.blankMargin,
          top: 0,
          bottom: -LengthUnit.mmToMetres(p.stock.measuredThickness),
          safeZ: settings.safeZ,
          fixtures: settings.fixtures,
          spoilboardPlane: settings.spoilboardPlane,
          breakthroughAllowance: ordered.any(op -> op.through) ? settings.breakthroughAllowance : 0
        });
        final setup = Setup("1", settings.workOrigin, stock);
        var longest = 0.0;
        for (tool in selected) longest = Math.max(longest, tool.length);
        final job = CamJob(settings.safeZ,
          settings.spindleRpm,
          Vec3(0, 0, settings.safeZ + longest),
          settings.blendTolerance,
          settings.arcTolerance,
          {
            spindleSpinUpSeconds: settings.spindleSpinUpSeconds,
            initialRetract: true,
            cutDirection: settings.cutDirection,
            approachClearance: settings.approachClearance
          });
        final mirrored = operations[0].side == NegativeZ;
        for (op in ordered) {
          final tool = matched(op);
          if (tool.fluteLength == null
            || tool.stickOut == null) {
            throw "Panel CAM requires declared flute length and stick-out";
          }
          final depth = -(LengthUnit.mmToMetres(op.depth) + (op.through ? settings.breakthroughAllowance : 0));
          if (-depth > tool.fluteLength + 1e-10 || -depth + settings.approachClearance
            > tool.stickOut + 1e-10) {
            throw "Panel CAM depth exceeds flute length/stick-out: " + op.id;
          }
          final source = op.kind == Rebate ? openRebate(op, PanelContours.outside(p),
            LengthUnit.metresToMm(tool.diameter) * 0.5) : op;
          final c = contour(source,
            settings.chordTolerance,
            mirrored,
            bounds.x,
            bounds.y,
            bounds.width,
            settings.blankMargin);
          switch op.kind {
            case OutsideProfile, InsideProfile:
              final onionSkinDepth = settings.onionSkinDepth;
              if (op.kind == OutsideProfile && onionSkinDepth != null) {
                final skinPlane = -LengthUnit.mmToMetres(p.stock.measuredThickness) + onionSkinDepth;
                job.profile(c,
                  tool, skinPlane, settings.feed, "outside", settings.stepDown,
                  {plungeFeed: settings.plungeFeed, featureRef: op.id});
                job.profile(c,
                  tool,
                  depth,
                  settings.feed,
                  "outside",
                  skinPlane - depth,
                  {plungeFeed: settings.plungeFeed, featureRef: op.id, startDepth: skinPlane});
              } else {
                job.profile(c,
                  tool,
                  depth,
                  settings.feed,
                  op.kind == OutsideProfile ? "outside" : "inside",
                  settings.stepDown,
                  {plungeFeed: settings.plungeFeed, featureRef: op.id});
              }
            case Pocket, Rebate:
              job.pocket(c,
                tool,
                depth,
                settings.feed,
                tool.diameter * settings.stepOverFraction,
                settings.stepDown,
                {plungeFeed: settings.plungeFeed, featureRef: op.id});
            case Drill:
              final b = CastingProfileGeometry.bounds(PanelContours.operation(op));
              final x = b.x + b.width / 2 - bounds.x;
              job.drill([Vec3(LengthUnit.mmToMetres(mirrored ? bounds.width - x : x) + settings.blankMargin,
                LengthUnit.mmToMetres(b.y + b.height / 2 - bounds.y) + settings.blankMargin,
                0)],
                tool,
                depth,
                Math.min(settings.safeZ, settings.approachClearance),
                settings.plungeFeed,
                op.id,
                -depth > settings.drillPeckRatio * tool.diameter ? settings.drillPeckDepth : 0);
            default:
              throw "Unsupported panel CAM operation kind";
          }
        }
        final program = job.finish(setup);
        setup.validate(program.ops, program.tools);
        final violations = settings.travelSpace == MachineCoordinates ? settings.travel.check(program) : [];
        if (violations.length > 0) throw 'Panel CAM travel: ${violations[0].message()}';
        final pending:Array<String> = [];
        if (settings.fixtures.length == 0) pending.push("No fixture geometry declared");
        if (selected.any(t -> t.length <= 0) || !declared(settings.toolMeasurementReference))
          pending.push("Tool lengths/measurement evidence are unqualified");
        if (settings.travelSpace != MachineCoordinates || !declared(settings.workOriginReference))
          pending.push("Travel/work origin is not qualified in machine coordinates");
        if (ordered.any(op -> op.kind == OutsideProfile)
          && settings.onionSkinDepth == null && settings.vacuumHold
          == null) {
          pending.push("Final outside profile requires onion-skin removal or evidenced vacuum force capacity");
        }
        result.push({
          id: materia.tooling.ToolingIds.derive("",
            p.id,
            "-" + key + (batches.length > 1 ? "-part-" + (batchIndex + 1) : "")),
          side: operations[0].side,
          sourceSetupId: operations[0].setupId,
          operationIds: [for (o in ordered) o.id],
          program: program,
          readinessPending: pending,
          setup: setup,
          reflectedX: mirrored,
          sourceMinX: bounds.x,
          sourceMinY: bounds.y,
          widthMm: bounds.width,
          heightMm: bounds.height
        });
      }
    }
    return result;
  }
}
