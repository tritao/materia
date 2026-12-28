package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry as G;
import materia.casting.CastingProfileOffsets as Offset;
import materia.casting.CastingRegion;
import materia.tooling.ToolingRecipe;
import materia.tooling.casting.CastingMoldPlan.CastingMoldCore;
import materia.tooling.casting.CoreSupport.CoreCutting;

/** Exact ruled cores, with lining and explicit glue gaps between stock pieces. */
class MoldCoreLayers {
  static inline final EPS = 1e-7;

  public static function box(cavity:materia.casting.Box3,
      featureId:String,
      r:ToolingRecipe,
      kind:CoreSupport.CoreSupportKind,
      singleBlock:Bool = false):CastingMoldCore {
    final bridge = kind == CoreSupport.CoreSupportKind.Bridge;
    final cover = r.linerThickness;
    final g = r.adhesiveLineThickness;
    final foam:materia.casting.Box3 = {
      x: cavity.x + cover,
      y: cavity.y + cover,
      z: cavity.z + (bridge ? cover : 0),
      width: cavity.width - 2 * cover,
      depth: cavity.depth - 2 * cover,
      height: cavity.height - cover - (bridge ? g : 0)
    };
    if (foam.width <= 0 || foam.depth <= 0 || foam.height <= 0 || foam.width > r.core.width
      || foam.depth > r.core.depth || (singleBlock && foam.height > r.core.height)) {
      throw "EPS block exceeds stock";
    }
    final count = Math.ceil((foam.height + g) / (r.core.height + g));
    if (count < 1 || count > (singleBlock ? 1 : 32)) throw "Too many EPS layers";
    final layerHeight = (foam.height - g * (count - 1)) / count;
    if (layerHeight <= 0) throw "EPS adhesive consumes layer height";
    final layers:Array<CoreCutting> = [];
    for (index in 0...count) {
      layers.push(CoreSupports.cutting({
        x: foam.x,
        y: foam.y,
        z: foam.z + index * (layerHeight + g),
        width: foam.width,
        depth: foam.depth,
        height: layerHeight
      },
        r.coreWireAxis));
    }
    return {
      id: materia.tooling.ToolingIds.derive("core-", featureId),
      featureId: featureId,
      cavity: MoldRegions.box(cavity),
      foamEnvelope: MoldRegions.box(foam),
      layers: layers,
      coveringThickness: cover,
      support: CoreSupports.specification(kind, r)
    };
  }

  public static function supported(region:CastingRegion, id:String):Bool {
    final kernel = CastingMoldPlanner.geometry;
    if (kernel == null) return false;
    return MoldCoreDrafts.hasDraft(region,
      id) ? MoldCoreDrafts.section(region, id, EPS) != null : kernel.prismaticSection(region,
      {x: 0, y: 0, z: 1},
      EPS,
      id) != null;
  }

  static function prism(profile:Array<CastingSegment>,
      pose:materia.assembly.AssemblyRecord.AssemblyFrame, depth:Float):CastingRegion return CastingRegion.Placed({
        solid: Prism(profile, depth),
        pose: pose
      });

  public static function build(region:CastingRegion, featureId:String, recipe:ToolingRecipe):Array<CastingMoldCore> {
    try return buildRuled(region,
      featureId, recipe) catch (error:Exception) throw "EPS core " + featureId + ": " + '$error';
  }

  static function buildRuled(region:CastingRegion, featureId:String, r:ToolingRecipe):Array<CastingMoldCore> {
    final kernel = CastingMoldPlanner.geometry;
    if (kernel == null) throw "Exact geometry kernel required";
    final section = MoldCoreDrafts.hasDraft(region, featureId) ? null : kernel.prismaticSection(region,
      {x: 0, y: 0, z: 1},
      EPS,
      featureId);
    if (section == null) {
      final draft = MoldCoreDrafts.section(region, featureId, EPS);
      if (draft == null) throw "Unsupported non-ruled core in fill direction";
      final foam = MoldCoreDrafts.foam(draft, r.linerThickness, r.adhesiveLineThickness);
      return [core(region, foam, featureId, materia.tooling.ToolingIds.derive("core-", featureId), r, false)];
    }
    final outers = section.contours.filter(row -> row.depth % 2 == 0);
    final result:Array<CastingMoldCore> = [];
    final cover = r.linerThickness;
    final glue = r.adhesiveLineThickness;
    final height = section.depth - cover - glue;
    if (height <= 0) throw "Covering and adhesive consume foam height";
    for (index in 0...outers.length) {
      final outer = outers[index];
      final holes = section.contours.filter(row -> row.depth == outer.depth + 1 && G.inside(outer.contour,
        row.contour[0].start.x,
        row.contour[0].start.y));
      final sourcePiece = CastingRegion.Difference(prism(outer.contour, section.pose, section.depth),
        [for (hole in holes) prism(hole.contour, section.pose, section.depth)]);
      final cavity = outers.length == 1 ? region : CastingRegion.Intersection([region, sourcePiece]);
      final pose = F.compose(section.pose, F.translation(0, 0, cover));
      final foam = CastingRegion.Difference(prism(Offset.inward(outer.contour, cover), pose, height),
        [for (hole in holes) prism(Offset.outward(hole.contour, cover), pose, height)]);
      final id = materia.tooling.ToolingIds.derive("core-", featureId, outers.length == 1 ? "" : "-piece-" + index);
      result.push(core(cavity, foam, featureId, id, r, true));
    }
    return result;
  }

  /** An EPS access former retains the already-proved neck and flange geometry.
   * Erosion uses the profile metric times the withdrawal-axis interval. Across
   * a step, intersect every neighbouring eroded section within covering reach;
   * internal stock boundaries therefore receive glue, never spurious lining.
   */
  public static function registeredFlange(region:CastingRegion,
      featureId:String,
      id:String,
      r:ToolingRecipe,
      frame:materia.assembly.AssemblyRecord.AssemblyFrame,
      panelId:String):CastingMoldCore {
    return layered(region, featureId, id, r, frame, CoreSupport.CoreSupportKind.RegisteredFlange, [panelId]);
  }

  /** A connected source-void unit shares one declared bed or fill access. */
  public static function network(region:CastingRegion,
      featureId:String,
      id:String,
      r:ToolingRecipe,
      kind:CoreSupport.CoreSupportKind):CastingMoldCore {
    if (kind != CoreSupport.CoreSupportKind.Bridge && kind
      != CoreSupport.CoreSupportKind.RoutedSocket) {
      throw "EPS network needs a bed or fill receiver: " + featureId;
    }
    final core = layered(region, featureId, id, r, F.identity(), kind, []);
    final support = core.support;
    return {
      id: core.id,
      featureId: core.featureId,
      cavity: core.cavity,
      foamEnvelope: core.foamEnvelope,
      layers: core.layers,
      coveringThickness: core.coveringThickness,
      support: {
        kind: support.kind,
        assemblyByLayer: true,
        breakoutAfterLift: true,
        adhesiveSpec: support.adhesiveSpec,
        adhesiveThickness: support.adhesiveThickness,
        fitClearance: support.fitClearance,
        embedDepth: support.embedDepth,
        bondAreaMm2: support.bondAreaMm2,
        bridgeBondAreaMm2: support.bridgeBondAreaMm2,
        clampBearingAreaMm2: support.clampBearingAreaMm2,
        socketOperationId: support.socketOperationId,
        registrationProfiles: support.registrationProfiles,
        foot: support.foot,
        panelIds: support.panelIds,
        bondedPanelIds: support.bondedPanelIds,
        hardware: support.hardware,
        padClosure: support.padClosure
      }
    };
  }

  static function layered(region:CastingRegion,
      featureId:String,
      id:String,
      r:ToolingRecipe,
      frame:materia.assembly.AssemblyRecord.AssemblyFrame,
      kind:CoreSupport.CoreSupportKind,
      panelIds:Array<String>):CastingMoldCore {
    final kernel = CastingMoldPlanner.geometry;
    if (kernel == null) throw "Exact geometry kernel required for EPS access former: " + featureId;
    final bounds = kernel.bounds(MoldRegions.moved(region, F.inverse(frame)), featureId);
    frame = F.compose(frame, F.translation(bounds.x, bounds.y, bounds.z));
    final work = MoldRegions.moved(region, F.inverse(frame));
    final bands = kernel.prismaticBands(work, bounds.width, bounds.depth, bounds.height, featureId);
    final cover = r.linerThickness;
    final gap = r.adhesiveLineThickness;
    final low = kind == CoreSupport.CoreSupportKind.RoutedSocket ? 0.0 : cover;
    final high = bounds.height - (kind == CoreSupport.CoreSupportKind.Bridge ? gap : cover);
    if (high <= low) throw "Covering consumes EPS access former: " + featureId;
    var levels = [low, high];
    for (band in bands) {
      for (value in [
        band.bottomMm - cover,
        band.bottomMm + cover,
        band.topMm - cover,
        band.topMm + cover
      ]) {
        if (value > low + EPS && value < high - EPS) levels.push(value);
      }
    }
    std.Comparison.sort(levels);
    final unique:Array<Float> = [];
    for (value in levels) {
      if (unique.length == 0 || value - unique[unique.length - 1] > EPS) unique.push(value);
    }
    levels = unique;
    var cells:Array<{bottom:Float, top:Float, region:CastingRegion}> = [];
    for (index in 0...levels.length - 1) {
      final bottom = levels[index];
      final top = levels[index + 1];
      final middle = (bottom + top) / 2;
      final active = bands.filter(band -> band.bottomMm < middle + cover + EPS && band.topMm > middle - cover - EPS);
      final sections:Array<CastingRegion> = [];
      for (band in active) {
        final outers:Array<CastingRegion> = [];
        for (outer in band.contours) {
          if (outer.depth % 2 == 0) {
            final holes = band.contours.filter(hole -> hole.depth == outer.depth + 1 && G.inside(outer.contour,
              hole.contour[0].start.x,
              hole.contour[0].start.y));
            final pose = F.translation(0, 0, bottom);
            outers.push(CastingRegion.Difference(prism(Offset.inward(outer.contour, cover), pose, top - bottom),
              [for (hole in holes) prism(Offset.outward(hole.contour, cover), pose, top - bottom)]));
          }
        }
        sections.push(CastingRegion.Union(outers));
      }
      if (sections.length == 0) throw "Missing exact EPS erosion section: " + featureId;
      final cell = CastingRegion.Intersection(sections);
      if (MoldRegions.volume(cell, featureId) > EPS) cells.push({bottom: bottom, top: top, region: cell});
    }
    if (cells.length == 0) throw "Covering consumes EPS access former: " + featureId;
    final merged:Array<{bottom:Float, top:Float, region:CastingRegion}> = [];
    for (cell in cells) {
      final section = kernel.prismaticSection(cell.region, {x: 0, y: 0, z: 1}, EPS, featureId);
      if (section == null) throw "EPS erosion interval is not prismatic: " + featureId;
      final footprint = MoldRegions.section(section.contours, F.identity(), 1);
      if (merged.length > 0 && Math.abs(merged[merged.length - 1].top - cell.bottom) < EPS) {
        final previous = merged[merged.length - 1];
        final other = kernel.prismaticSection(previous.region, {x: 0, y: 0, z: 1}, EPS, featureId);
        if (other == null) throw "EPS stock interval is not prismatic: " + featureId;
        final old = MoldRegions.section(other.contours, F.identity(), 1);
        final difference = MoldRegions.volume(CastingRegion.Difference(footprint, [old]),
          featureId) + MoldRegions.volume(CastingRegion.Difference(old, [footprint]),
          featureId);
        if (difference <= EPS) {
          merged[merged.length - 1] = {
            bottom: previous.bottom,
            top: cell.top,
            region: MoldRegions.section(other.contours,
              F.translation(0, 0, previous.bottom),
              cell.top - previous.bottom)
          };
          continue;
        }
      }
      merged.push(cell);
    }
    cells = merged;
    final foam = CastingRegion.Union([for (cell in cells) cell.region]);
    final layers:Array<CoreCutting> = [];
    for (index in 0...cells.length) {
      final cell = cells[index];
      var bottom = cell.bottom;
      var top = cell.top;
      if (index > 0 && Math.abs(cells[index - 1].top - bottom) < EPS) bottom += gap / 2;
      if (index + 1 < cells.length && Math.abs(cells[index + 1].bottom - top) < EPS) top -= gap / 2;
      if (top
        <= bottom) {
        throw "Adhesive consumes EPS stock band " + cell.bottom + ".." + cell.top + " mm: " + featureId;
      }
      final trimmed = CastingRegion.Intersection([
        cell.region,
        MoldRegions.box({x: 0, y: 0, z: bottom, width: bounds.width, depth: bounds.depth, height: top - bottom})
      ]);
      for (cutting in tiles(trimmed, id, r, true)) {
        layers.push({
          solid: cutting.solid,
          block: cutting.block,
          stockToMold: F.compose(frame, cutting.stockToMold),
          wireDirection: cutting.wireDirection,
          entryFace: cutting.entryFace,
          exitFace: cutting.exitFace
        });
      }
    }
    if (layers.length > 32) throw "Too many EPS stock pieces: " + featureId;
    if (MoldRegions.volume(CastingRegion.Difference(foam,
      [work]), featureId) > EPS) {
      throw "EPS lining escapes its access former: " + featureId;
    }
    var support = CoreSupports.specification(kind, r);
    if (kind == CoreSupport.CoreSupportKind.RegisteredFlange) {
      final root = kernel.prismaticSection(cells[0].region, {x: 0, y: 0, z: 1}, EPS, featureId);
      if (root == null) throw "EPS flange has no certified bearing face: " + featureId;
      support = {
        kind: support.kind,
        assemblyByLayer: support.assemblyByLayer,
        breakoutAfterLift: support.breakoutAfterLift,
        adhesiveSpec: support.adhesiveSpec,
        adhesiveThickness: support.adhesiveThickness,
        fitClearance: support.fitClearance,
        embedDepth: support.embedDepth,
        bondAreaMm2: support.bondAreaMm2,
        bridgeBondAreaMm2: support.bridgeBondAreaMm2,
        clampBearingAreaMm2: MoldCores.area(root.contours),
        socketOperationId: support.socketOperationId,
        registrationProfiles: support.registrationProfiles,
        foot: support.foot,
        panelIds: panelIds.copy(),
        bondedPanelIds: support.bondedPanelIds,
        hardware: support.hardware,
        padClosure: materia.tooling.panel.PanelJoints.PanelClosure.ExternalClamps
      };
    }
    return {
      id: id,
      featureId: featureId,
      cavity: region,
      foamEnvelope: MoldRegions.moved(foam, frame),
      layers: layers,
      coveringThickness: cover,
      support: support
    };
  }

  static function core(cavity:CastingRegion,
      foam:CastingRegion,
      featureId:String,
      id:String,
      r:ToolingRecipe,
      allowProfileSplit:Bool):CastingMoldCore {
    if (MoldRegions.volume(foam, featureId) <= EPS) throw "Covering consumes foam section";
    if (MoldRegions.volume(CastingRegion.Difference(foam,
      [cavity]), featureId) > EPS) {
      throw "Lined foam escapes its source cavity";
    }
    return {
      id: id,
      featureId: featureId,
      cavity: cavity,
      foamEnvelope: foam,
      layers: tiles(foam, id, r, allowProfileSplit),
      coveringThickness: r.linerThickness,
      support: CoreSupports.specification(CoreSupport.CoreSupportKind.Bridge, r)
    };
  }

  /** Prisms allow trims on every stock plane. Drafted foam retains complete
   * cross-sections and can split only between wire-normal planes. Stock
   * allocation never redefines a source design cut.
   */
  static function tiles(foam:CastingRegion, id:String, r:ToolingRecipe, allowProfileSplit:Bool):Array<CoreCutting> {
    final bounds = MoldCores.stockBounds(foam, id);
    final rectangle = materia.casting.CastingProfiles.rectangle(bounds.x, bounds.y, bounds.width, bounds.depth);
    final wholeTemplate = CoreSupports.prismCutting(rectangle, bounds.height, F.translation(0, 0, bounds.z),
      r.coreWireAxis);
    final whole:CoreCutting = {
      solid: MoldRegions.moved(foam, F.inverse(wholeTemplate.stockToMold)),
      block: wholeTemplate.block,
      stockToMold: wholeTemplate.stockToMold,
      wireDirection: wholeTemplate.wireDirection,
      entryFace: wholeTemplate.entryFace,
      exitFace: wholeTemplate.exitFace
    };
    final sizes = [whole.block.width, whole.block.depth, whole.block.height];
    final available = [r.core.width, r.core.depth, r.core.height];
    final counts:Array<Int> = [];
    final steps:Array<Float> = [];
    final gap = r.adhesiveLineThickness;
    var total = 1;
    final wireAxis = switch r.coreWireAxis {
      case X:
        0;
      case Y:
        1;
      case Z:
        2;
      default:
        throw "Invalid core wire axis";
    };
    for (axis in 0...3) {
      final count = Math.ceil((sizes[axis] + gap) / (available[axis] + gap));
      if (!allowProfileSplit && axis != wireAxis
        && count > 1) {
        throw "Unsupported drafted EPS cross-profile tiling for the declared wire axis: " + id;
      }
      if (count < 1 || count > 32 || total * count > 32) throw "Too many EPS stock pieces: " + id;
      counts.push(count);
      total *= count;
      final step = (sizes[axis] - gap * (count - 1)) / count;
      if (step <= 0 || step > available[axis] + EPS) throw "EPS glue gaps consume stock: " + id;
      steps.push(step);
    }
    if (total == 1) return [whole];
    final result:Array<CoreCutting> = [];
    for (x in 0...counts[0]) {
      for (y in 0...counts[1]) {
        for (z in 0...counts[2]) {
          final cell = {
            x: x * (steps[0] + gap),
            y: y * (steps[1] + gap),
            z: z * (steps[2] + gap),
            width: steps[0],
            depth: steps[1],
            height: steps[2]
          };
          final material = CastingRegion.Intersection([whole.solid, MoldRegions.box(cell)]);
          if (MoldRegions.volume(material, id) <= EPS) continue;
          final cutting = CoreSupports.cutting({
            x: 0,
            y: 0,
            z: 0,
            width: cell.width,
            depth: cell.depth,
            height: cell.height
          },
            r.coreWireAxis);
          result.push({
            solid: MoldRegions.moved(material, F.translation(-cell.x, -cell.y, -cell.z)),
            block: cutting.block,
            stockToMold: F.compose(whole.stockToMold, F.translation(cell.x, cell.y, cell.z)),
            wireDirection: cutting.wireDirection,
            entryFace: cutting.entryFace,
            exitFace: cutting.exitFace
          });
        }
      }
    }
    if (result.length == 0) throw "EPS stock contains no finished material: " + id;
    return result;
  }
}
