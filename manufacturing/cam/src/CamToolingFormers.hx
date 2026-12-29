package materia.cam;

import materia.casting.CastingProfileOffsets;
import materia.casting.CastingProfiles;
import materia.casting.CastingSection.CastingSectionBand;
import materia.casting.CastingSection.CastingSectionContour;
import materia.spatial.LengthUnit;
import materia.spatial.Vec3;
import materia.tooling.casting.FormerConstruction;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelPlan.PanelOperationKind;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;

typedef FormerCamProgram = {
  var id:String;
  var program:ToolpathProgram;
}

private typedef FormerBlank = {
  width:Float,
  depth:Float,
  margin:Float,
  base:Float
}

/** Board former machining through the same contour conversion, compensated
 * profiles and island clearing as panels. There is no separate CAM engine.
 * Coordinates in the neutral record are mm; CamJob receives metres.
 */
class CamToolingFormers {
  public static function build(plan:FormerMachiningPlan,
      settings:CamToolingPanels.PanelCamSettings,
      ?measuredTools:Map<String, Tool>):Array<FormerCamProgram> {
    final blankHeight = LengthUnit.mmToMetres(plan.stock.measuredThickness);
    final finishedHeight = LengthUnit.mmToMetres(plan.heightMm);
    final declaredPlane = settings.spoilboardPlane;
    if (declaredPlane == null) throw "Former CAM needs a declared spoilboard plane: " + plan.id;
    final base:Float = declaredPlane;
    final top = base + blankHeight;
    final height = base + finishedHeight;
    final breakthrough = settings.breakthroughAllowance;
    if (blankHeight < finishedHeight - 1e-10 || finishedHeight <= 0
      || plan.bands.length == 0 || plan.toleranceMm <= 0) {
      throw "Invalid former machining stock/bands: " + plan.id;
    }
    final rough = tool(plan.roughingCutter, 1, settings, measuredTools);
    final finish = tool(plan.cutter, plan.draftDegrees == 0 ? 1 : 2, settings, measuredTools);
    if (!settings.singleToolPrograms && (rough.length <= 0 || finish.length
      <= 0)) {
      throw "Former programs need measured tool lengths or declared per-tool touch-off: " + plan.id;
    }
    if (plan.roughingCutter.taperDegrees != 0 || Math.abs(plan.cutter.taperDegrees - plan.draftDegrees)
      > 1e-7) {
      throw "Former cutter does not match the declared source draft: " + plan.id;
    }
    for (cutter in [rough, finish]) {
      final flutes = cutter.fluteLength;
      final stickOut = cutter.stickOut;
      if (flutes == null || stickOut == null || flutes < finishedHeight + breakthrough - 1e-10
        || stickOut < blankHeight + settings.approachClearance) {
        throw "Former cutter reach is insufficient: " + plan.id;
      }
    }
    final safe = top + settings.safeZ;
    final margin = settings.blankMargin;
    final width = LengthUnit.mmToMetres(plan.widthMm) + 2 * margin;
    final depth = LengthUnit.mmToMetres(plan.depthMm) + 2 * margin;
    final fits = (plan.stock.allowedRotations.contains(0) && LengthUnit.metresToMm(width) <= plan.stock.width
      && LengthUnit.metresToMm(depth) <= plan.stock.height) || (plan.stock.allowedRotations.contains(90)
      && LengthUnit.metresToMm(depth) <= plan.stock.width && LengthUnit.metresToMm(width) <= plan.stock.height);
    if (!fits) throw "Former raw blank and machining margin exceed the declared sheet: " + plan.id;
    // Vertical error on a shallow drafted wall amplifies radial chord error.
    final contourTolerance = plan.draftDegrees == 0 ? settings.chordTolerance : Math.min(settings.chordTolerance,
      LengthUnit.mmToMetres(plan.toleranceMm) * Math.tan(plan.draftDegrees * Math.PI / 180) / 20);
    final setup = Setup("1",
      settings.workOrigin,
      SetupStock({
        minX: 0,
        maxX: width,
        minY: 0,
        maxY: depth,
        top: top,
        bottom: base,
        safeZ: safe,
        fixtures: settings.fixtures,
        spoilboardPlane: base,
        breakthroughAllowance: breakthrough
      }));
    function job():CamJob return CamJob(safe,
      settings.spindleRpm,
      Vec3(0, 0, safe),
      Math.min(settings.blendTolerance, contourTolerance),
      Math.min(settings.arcTolerance, contourTolerance),
      {
        spindleSpinUpSeconds: settings.spindleSpinUpSeconds,
        initialRetract: true,
        cutDirection: settings.cutDirection,
        approachClearance: settings.approachClearance
      });
    final roughing = job();
    if (top > height + 1e-10) {
      roughing.surface(Vec3(0, 0, top),
        Vec3(width, depth, top),
        rough,
        height,
        settings.feed,
        rough.diameter * settings.stepOverFraction,
        {
          stepDown: settings.stepDown,
          plungeFeed: settings.plungeFeed,
          featureRef: materia.tooling.ToolingIds.derive("", plan.id, "-facing")
        });
    }
    final blank:FormerBlank = {width: width, depth: depth, margin: margin, base: base};
    for (band in plan.bands) {
      if (band.topMm <= band.bottomMm
        || band.bottomMm < 0 || band.topMm > plan.heightMm + 1e-7) {
        throw "Invalid former band depth: " + plan.id;
      }
      for (row in band.contours) {
        final operation = PanelJoints.operation("former-profile",
          row.depth % 2 == 0 ? OutsideProfile : InsideProfile,
          row.contour,
          band.topMm - band.bottomMm,
          LengthUnit.metresToMm(tipDiameter(finish)));
        try materia.tooling.panel.PanelCodec.cutterFit(operation,
          []) catch (error:Exception) throw "Former " + plan.id + ": " + '$error';
      }
      clear(roughing, plan, band, rough, settings, blank, plan.finishingStockMm);
      if (plan.draftDegrees == 0) clear(roughing, plan, band, rough, settings, blank, 0);
    }
    final result:Array<FormerCamProgram> = [{
      id: materia.tooling.ToolingIds.derive("", plan.id, "-rough"),
      program: roughing.finish(setup)
    }];
    if (plan.draftDegrees > 0) {
      if (plan.bands.length != 1) throw "Drafted former needs one source wall contour: " + plan.id;
      final finishing = job();
      for (row in plan.bands[0].contours) {
        final contour = CamCastingContours.fromProfile(row.contour,
          contourTolerance, {
            margin: margin,
            z: height,
            context: "Former " + plan.id
          });
        finishing.profile(contour,
          finish,
          base - breakthrough,
          settings.feed,
          row.depth % 2 == 0 ? "outside" : "inside",
          finishedHeight + breakthrough,
          {
            plungeFeed: settings.plungeFeed,
            featureRef: materia.tooling.ToolingIds.derive("", plan.id, "-draft-finish"),
            startDepth: height,
            contactHeight: breakthrough
          });
      }
      result.push({id: materia.tooling.ToolingIds.derive("", plan.id, "-finish"), program: finishing.finish(setup)});
    }
    return result;
  }

  static function tipDiameter(tool:Tool):Float return switch tool.profile().segments[0] {
    case Line(_, z0, r, z1, zone) if (z0 == 0 && z1 == 0 && zone == Cutting):
      2 * r;
    default:
      throw "Former contour finishing needs a flat cutting tip";
  };

  static function tool(spec:FormerCutter,
      number:Int,
      settings:CamToolingPanels.PanelCamSettings,
      measuredTools:Null<Map<String, Tool>>):Tool {
    final radius = LengthUnit.mmToMetres(spec.tipDiameterMm) * 0.5;
    final flute = LengthUnit.mmToMetres(spec.fluteLengthMm);
    final outer = radius + flute * Math.tan(spec.taperDegrees * Math.PI / 180);
    if (measuredTools != null) {
      final measured = measuredTools.get(spec.id);
      if (measured == null) throw "Missing measured former cutter: " + spec.id;
      if (Math.abs(measured.nominalDiameter - 2 * outer) > settings.diameterMatchTolerance
        || Math.abs(tipDiameter(measured) - 2 * radius)
        > settings.diameterMatchTolerance) {
        throw "Measured former cutter differs from recipe dimensions: " + spec.id;
      }
      final angle = switch measured.profile().segments[1] {
        case Line(r0, z0, r1, z1, zone) if (z1 > z0 && zone == Cutting):
          Math.atan2(r1 - r0, z1 - z0) * 180 / Math.PI;
        default:
          throw "Measured former cutter is not a straight tapered edge: " + spec.id;
      };
      if (Math.abs(angle - spec.taperDegrees)
        > 1e-7) {
        throw "Measured former cutter taper differs from recipe: " + spec.id;
      }
      return measured;
    }
    final profile = spec.taperDegrees == 0 ? CutterProfile.flat(2 * radius, flute) : CutterProfile([
      Line(0, 0, radius, 0, Cutting),
      Line(radius, 0, outer, flute, Cutting)
    ]);
    return Tool(number, 0, 2 * outer, profile, flute, LengthUnit.mmToMetres(spec.stickOutMm),
      {nominalDiameter: 2 * outer});
  }

  static function clear(job:CamJob,
      plan:FormerMachiningPlan,
      band:CastingSectionBand,
      tool:Tool,
      settings:CamToolingPanels.PanelCamSettings,
      blank:FormerBlank,
      allowance:Float):Void {
    final z = blank.base + LengthUnit.mmToMetres(band.topMm);
    final bottom = blank.base + LengthUnit.mmToMetres(band.bottomMm)
      - (band.bottomMm == 0 ? settings.breakthroughAllowance : 0);
    function contour(row:CastingSectionContour):CamContour {
      final profile = if (allowance == 0) row.contour else if (row.depth % 2 == 0)
        CastingProfileOffsets.outward(row.contour,
        allowance) else CastingProfileOffsets.inward(row.contour,
        allowance);
      return CamCastingContours.fromProfile(profile,
        settings.chordTolerance, {
          margin: blank.margin,
          z: z,
          context: "Former " + plan.id
        });
    }
    // Clearing reaches beyond the raw edges, so it leaves no fictitious
    // corner stock from treating the blank perimeter as a pocket wall.
    final padding = 2 * tool.diameter;
    final outer = CamCastingContours.fromProfile(CastingProfiles.rectangle(
      -LengthUnit.metresToMm(padding),
      -LengthUnit.metresToMm(padding),
      LengthUnit.metresToMm(blank.width + 2 * padding),
      LengthUnit.metresToMm(blank.depth + 2 * padding)),
      settings.chordTolerance, {z: z});
    final islands = [for (row in band.contours) if (row.depth == 0) contour(row)];
    job.pocketContours(outer,
      islands,
      tool,
      bottom,
      settings.feed,
      tool.diameter * settings.stepOverFraction,
      {
        stepDown: settings.stepDown,
        plungeFeed: settings.plungeFeed,
        featureRef: materia.tooling.ToolingIds.derive("", plan.id, "-outside")
      });
    for (hole in band.contours) {
      if (hole.depth % 2 == 1) {
        final children = [for (row in band.contours) if (row.depth == hole.depth + 1
          && materia.casting.CastingProfileGeometry.inside(hole.contour,
          row.contour[0].start.x,
          row.contour[0].start.y)) contour(row)];
        job.pocketContours(contour(hole),
          children,
          tool,
          bottom,
          settings.feed,
          tool.diameter * settings.stepOverFraction,
          {
            stepDown: settings.stepDown,
            plungeFeed: settings.plungeFeed,
            featureRef: materia.tooling.ToolingIds.derive("", plan.id, "-inside")
          });
      }
    }
  }
}
