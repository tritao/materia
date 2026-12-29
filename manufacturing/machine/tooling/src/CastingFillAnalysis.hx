package materia.machine.tooling;

import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingIds;
import materia.tooling.ToolingValidation;
import materia.tooling.process.FillAnalysis;

/** Boundary owners supplement the globally unique member ID. Anchor IDs are
 * local to their insert, so both source IDs accompany the hardware member. */
typedef NativeFillPart = {
  var id:String;
  var part:Part;
  var ?sourceIds:Array<String>;
}

/** The native BREP backend of the shared flat-free-surface process model.
 * Input parts are borrowed. Pocket geometry names an exact source component,
 * never a box approximation. Additional output levels cannot affect trap IDs.
 */
class CastingFillAnalysis {
  static inline final EPS = 1e-7;

  static function own<T:Model>(resources:Array<Model>, value:T):T {
    resources.push(value);
    return value;
  }

  static function commonMeasure(a:Model, b:Model, volume:Bool):Float {
    if (volume) return a.shape.commonVolume(b.shape);
    final common = Model(a.shape.common(b.shape));
    defer common.close();
    final result = common.shape.area();
    return result;
  }

  static function unique(values:Array<Float>):Array<Float> {
    std.Comparison.sort(values);
    final result:Array<Float> = [];
    for (value in values) {
      if (result.length == 0 || value - result[result.length - 1] > EPS) result.push(value);
    }
    return result;
  }

  /** Solid/solid common deliberately discards a touching face. Attribution
   * needs the common of the boundary faces instead, without expanding either
   * shape or treating a near miss as contact. Input parts remain borrowed. */
  static function boundaryArea(a:Model, b:Model):Float {
    // Bounds reject disjoint candidates only. A global surface-distance
    // minimization is unnecessary: the face Boolean below decides contact.
    final leftBounds = a.shape.bounds();
    final rightBounds = b.shape.bounds();
    final lo = leftBounds.get_min();
    final hi = leftBounds.get_max();
    final otherLo = rightBounds.get_min();
    final otherHi = rightBounds.get_max();
    if (hi.get_x() < otherLo.get_x() || otherHi.get_x() < lo.get_x() || hi.get_y() < otherLo.get_y()
      || otherHi.get_y() < lo.get_y() || hi.get_z() < otherLo.get_z() || otherHi.get_z() < lo.get_z()) {
      return 0;
    }
    final scope = materia.cad.modeling.Scope();
    defer scope.close();
    @:borrowed function faces(part:Model):Model {
      final shapes:Array<materia.cad.Shape> = [];
      for (index in 0
        ...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        shapes.push(scope.own(Model(part.shape.subshape(CadKit.ShapeKind.Face,
          index))).shape);
      }
      return scope.own(Model(materia.cad.Shape.compound(shapes)));
    }
    final left = faces(a);
    final right = faces(b);
    final common = scope.own(Model(left.shape.common(right.shape)));
    final area = common.shape.area();
    return area;
  }

  static function boundaryIds(part:Model, boundaries:Null<Array<NativeFillPart>>, sourceId:String):Array<String> {
    final ids:Array<String> = [];
    if (boundaries != null) {
      for (boundary in boundaries) {
        if (boundaryArea(part, boundary.part) > EPS) {
          final owners = boundary.sourceIds ?? [];
          for (id in [boundary.id].concat(owners)) {
            ToolingIds.validate(id);
            if (!ids.contains(id)) ids.push(id);
          }
        }
      }
    }
    if (ids.length == 0) ids.push(sourceId);
    std.Comparison.sort(ids);
    return ids;
  }

  /** Bridge actual source and actual mold members into the one process pipeline. */
  public static function fromPlan(plan:materia.tooling.casting.CastingMoldPlan,
      settings:FillSourceSettings):FillAssessment {
    materia.tooling.casting.CastingMoldPlanner.validate(plan);
    final resources:Array<Model> = [];
    try {
      final source = own(resources, CastingMoldCad.source(plan));
      final bounds = source.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      final boundaries:Array<NativeFillPart> = [];
      final blockers:Array<NativeFillPart> = [];
      final cores:Array<NativeFillPart> = [];
      for (cavity in materia.casting.CastingCavities.derive(plan.document.input.envelope,
        plan.document.input.features)) {
        final local = own(resources, materia.machine.structural.CastingCavityCad.part(cavity));
        boundaries.push({
          id: cavity.featureId,
          part: own(resources, materia.machine.assembly.PosedParts.moved(local, plan.document.setup.sourceToMold))
        });
      }
      final owners = Map<String, Array<String>>();
      for (anchor in CastingMoldCad.anchorComponents(plan)) owners.set(anchor.id, [anchor.insertId, anchor.anchorId]);
      final assembly = CastingMoldCad.assembly(plan);
      final poses = assembly.solvedPoses();
      final posed = materia.machine.assembly.PosedParts();
      defer posed.close();
      for (member in assembly.components()) {
        if (member.component.hasGeometry()) {
          final memberPose = poses.get(member.id);
          if (memberPose == null) throw 'Missing solved pose for "${member.id}"';
          final world = own(resources, posed.posed(member.component, memberPose));
          world.shape.setThreadedFaces([]);
          if (owners.exists(member.id)) boundaries.push({id: member.id, sourceIds: owners.get(member.id), part: world});
          final box = world.shape.bounds();
          final a = box.get_min();
          final b = box.get_max();
          if (b.get_z() >= plan.document.setup.fillHeightMm - EPS && b.get_x() > lo.get_x() - EPS && a.get_x()
            < hi.get_x() + EPS && b.get_y() > lo.get_y() - EPS && a.get_y() < hi.get_y() + EPS) {
            blockers.push({
              id: member.id,
              part: world
            });
          }
        }
      }
      // Gross displacement is the finished, lined/glued core, not the foam
      // stock pieces with their fabrication gaps. The authoritative cavity
      // region remains exact for box and non-box geometry alike.
      for (core in plan.cores) {
        cores.push({
          id: core.id,
          part: own(resources, materia.machine.structural.CastingRegionCad.part(core.cavity))
        });
      }
      final report = analyze(plan.document.input.id,
        source,
        plan.document.setup.fillHeightMm,
        settings,
        boundaries,
        blockers,
        cores);
      for (resource in resources) resource.close();
      return {report: report, validation: report.validation.copy()};
    } catch (error:Exception) {
      for (resource in resources) resource.close();
      final message = '$error';
      if (!message.startsWith("Unsupported fill critical-height curve:")
        && !message.startsWith("Unsupported exact fill ceiling point:")
        && message != "Unsupported removal boundary surface") {
        throw error;
      }
      final ids = [plan.document.input.id];
      for (feature in plan.document.input.features) ids.push(feature.id);
      for (insert in plan.document.input.inserts) ids.push(insert.id);
      final check = FillAnalysis.check("process.fill.geometry", ids, Unsupported, message,
        [settings.sourceFingerprint]);
      return {report: null, validation: [check]};
    }
  }

  public static function analyze(sourceId:String,
      source:Part,
      fillHeight:Float,
      settings:FillSourceSettings,
      ?boundaries:Array<NativeFillPart>,
      ?blockers:Array<NativeFillPart>,
      ?coreParts:Array<NativeFillPart>):FillReport {
    ToolingIds.validate(sourceId);
    if (!Math.isFinite(fillHeight) || !Math.isFinite(settings.densityKgM3)
      || settings.densityKgM3 <= 0 || !Math.isFinite(settings.gravityMps2) || settings.gravityMps2 <= 0
      || (settings.pourRateMm3PerSecond != null && (!Math.isFinite(settings.pourRateMm3PerSecond)
      || settings.pourRateMm3PerSecond <= 0)) || (settings.maximumAirEscapeWidthMm != null
      && (!Math.isFinite(settings.maximumAirEscapeWidthMm) || settings.maximumAirEscapeWidthMm <= 0))
      || settings.extraLevels.length > 4096) {
      throw "Invalid fill analysis inputs";
    }
    final resources:Array<Model> = [];
    final geometries:Array<CastingFillGeometry> = [];
    defer {
      for (context in geometries) context.close();
      for (resource in resources) resource.close();
    }
    final geometry = CastingFillGeometry(sourceId, source);
    geometries.push(geometry);
    var critical = geometry.criticalHeights();
    final floor = critical[0];
    if (critical[critical.length - 1] > fillHeight + EPS) throw "Invalid fill geometry or insufficient fill height";
    critical = unique(critical.concat([fillHeight]));
    var open = own(resources, geometry.section(fillHeight));
    final actualBlockers = blockers?.copy() ?? [];
    if (blockers == null) {
      final footprints = settings.fillObstructions.copy();
      footprints.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
      for (index in 0...footprints.length) {
        final box = footprints[index];
        actualBlockers.push({
          id: "fill-blocker-" + index,
          part: own(resources,
            ToolingBlock.placedBox({x: box.x, y: box.y, z: fillHeight, width: box.width, depth: box.depth,
            height: 1}))
        });
      }
    }
    actualBlockers.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final blockerIds = Map<String, Bool>();
    for (blocker in actualBlockers) {
      ToolingIds.validate(blocker.id);
      if (blockerIds.exists(blocker.id)) throw "Duplicate fill blocker ID";
      blockerIds.set(blocker.id, true);
      final context = CastingFillGeometry(blocker.id, blocker.part);
      defer context.close();
      final footprint = own(resources, context.projectedOpening(fillHeight));
      open = own(resources, Model(open.shape.cut(footprint.shape)));
    }
    final openArea = open.shape.area();
    if (openArea <= EPS) throw "Fill face has zero open area";
    final openUnnamed = own(resources, Model(GeometryNamingPolicy.applyToShape(open.shape.cloneShape(), DisplayOnly)));
    openUnnamed.shape.key = null;
    final pockets:Array<AirPocket> = [];
    final trapped:Array<Part> = [];
    final trappedBoxes:Array<materia.machine.assembly.PosedParts.PartBox> = [];
    final simpleVented = geometry.ventedAboveScreen(openUnnamed, critical);
    var currentAbove:Null<Part> = null;
    defer currentAbove?.close();
    for (hIdx => height in critical) {
      if (simpleVented[hIdx]) continue;
      final nextAbove = currentAbove == null ? geometry.above(height) : geometry.clipAboveRegion(currentAbove, height);
      currentAbove?.close();
      currentAbove = nextAbove;
      final components = CastingFillGeometry.solidComponents(currentAbove);
      final keys = Map<String, Bool>();
      for (part in components) own(resources, part);
      for (part in components) {
        final partBox = materia.machine.assembly.PosedParts.boxOf(part);
        final vented = partBox.maxZ >= fillHeight - 1e-4 && commonMeasure(part, openUnnamed, false) > EPS;
        var known = false;
        if (!vented) {
          for (tIdx in 0...trapped.length) {
            if (materia.machine.assembly.PosedParts.commonVolume(part, partBox, trapped[tIdx],
              trappedBoxes[tIdx]) > EPS) {
              known = true;
              break;
            }
          }
        }
        if (vented || known) {
          resources.remove(part);
          part.close();
          continue;
        }
        // Only newly trapped pockets need a persistent identity. Vented and
        // previously recorded regions are proven by exact geometry above.
        final key = CastingFillGeometry.componentKey(part);
        if (keys.exists(key)) throw "Ambiguous exact fill components: " + sourceId;
        keys.set(key, true);
        final ceiling = CastingFillGeometry(sourceId, part);
        geometries.push(ceiling);
        final point = ceiling.highestPoint();
        final ids = boundaryIds(part, boundaries, sourceId);
        final pocketDigest = ToolingCodec.digest({heightMm: height, componentKey: key});
        pockets.push({
          id: "air-" + pocketDigest.slice(pocketDigest.startIndex(), pocketDigest.utf8Bytes().textIndex(16)),
          sealedAtMm: height,
          volumeMm3: part.volume(),
          geometry: CadAirAbove(height, key),
          sourceIds: ids,
          proposedVentPoint: {x: point.x, y: point.y, z: point.z}
        });
        trapped.push(part);
        trappedBoxes.push(partBox);
      }
    }
    pockets.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final fluid = own(resources, source.subtractAll(trapped));
    final fluidGeometry = CastingFillGeometry(sourceId, fluid);
    geometries.push(fluidGeometry);
    final actualCores = coreParts?.copy() ?? [];
    if (coreParts == null) {
      for (core in settings.cores) {
        actualCores.push({
          id: core.id,
          part: own(resources, materia.machine.structural.CastingRegionCad.part(core.geometry))
        });
      }
    }
    actualCores.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final coreGeometries:Array<{id:String, geometry:CastingFillGeometry}> = [];
    final outputs = critical.copy();
    final coreIds = Map<String, Bool>();
    for (core in actualCores) {
      ToolingIds.validate(core.id);
      if (coreIds.exists(core.id)) throw "Duplicate fill core ID";
      coreIds.set(core.id, true);
      final context = CastingFillGeometry(core.id, core.part);
      geometries.push(context);
      for (height in context.criticalHeights()) outputs.push(height);
      coreGeometries.push({id: core.id, geometry: context});
    }
    for (height in settings.extraLevels) {
      if (!Math.isFinite(height)
        || height < floor - EPS || height > fillHeight + EPS) {
        throw "Invalid extra fill height";
      }
      outputs.push(height);
    }
    final panels = settings.panels.copy();
    panels.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final levelHeights =
      [for (height in unique(outputs)) if (height >= floor - EPS && height <= fillHeight + EPS) height];
    final fluidVols = fluidGeometry.belowVolumes(levelHeights);
    final coreVols = [for (core in coreGeometries) core.geometry.belowVolumes(levelHeights)];
    final levels:Array<FillLevel> = [];
    for (idx => height in levelHeights) {
      final volume = fluidVols[idx];
      final cores = [];
      for (cIdx => core in coreGeometries) {
        final displaced = coreVols[cIdx][idx];
        cores.push({
          id: core.id,
          submergedVolumeMm3: displaced,
          grossUpliftN: displaced * settings.densityKgM3 * settings.gravityMps2 * 1e-9
        });
      }
      levels.push({
        heightMm: height,
        mixVolumeMm3: volume,
        mixMassKg: volume * settings.densityKgM3 * 1e-9,
        timeSeconds: settings.pourRateMm3PerSecond == null ? null : volume / settings.pourRateMm3PerSecond,
        maximumHeadPa: Math.max(0,
          height - floor) * settings.densityKgM3 * settings.gravityMps2 * 0.001,
        panelHeads: [for (panel in panels) {
          id: panel.id,
          headPa: Math.max(0, height - panel.bottomMm) * settings.densityKgM3 * settings.gravityMps2 * 0.001
        }],
        cores: cores
      });
    }
    final checks:Array<ToolingValidation> = [FillAnalysis.check("process.fill.geometry",
      [sourceId],
      Pass,
      "Exact BREP sections and connected solids at critical levels; no box approximation.",
      [settings.sourceFingerprint])];
    if (pockets.length == 0) {
      checks.push(FillAnalysis.check("process.fill.connected-air",
        [sourceId],
        Pass,
        "Every air component reaches the open fill plane at every critical height.",
        [settings.sourceFingerprint]));
    }
    for (pocket in pockets) {
      checks.push(FillAnalysis.check("process.fill.trap." + pocket.id,
        pocket.sourceIds,
        Fail,
        "Air pocket closes at Z=" + pocket.sealedAtMm + " mm; limiting trapped volume=" + pocket.volumeMm3 + " mm3.",
        [settings.sourceFingerprint]));
    }
    if (settings.maximumAirEscapeWidthMm == null) {
      checks.push(FillAnalysis.check("process.fill.air-escape-width",
        [sourceId],
        Pending,
        "No recipe air-escape-width limit declared.",
        []));
    }
    else {
      final widthLimit = settings.maximumAirEscapeWidthMm;
      if (widthLimit == null) throw "Missing maximumAirEscapeWidthMm";
      try {
        final ceilings = geometry.ceilingWidths(open);
        final offending:Array<String> = [];
        for (ceiling in ceilings) own(resources, ceiling.face);
        for (ceiling in ceilings) {
          if (ceiling.widthMm > widthLimit + 1e-6) {
            final ids = boundaryIds(ceiling.face, boundaries, sourceId);
            for (id in ids) {
              if (!offending.contains(id)) offending.push(id);
            }
          }
        }
        std.Comparison.sort(offending);
        checks.push(FillAnalysis.check("process.fill.air-escape-width",
          offending.length == 0 ? [sourceId] : offending,
          offending.length == 0 ? Pass : Fail,
          "Conservative projected ceiling widths compared with the declared limit after same-domain face merging; non-axial curved patches use their full projection.",
          [settings.processFingerprint]));
      } catch (error:Exception) {
        final message = '$error';
        if (!message.startsWith("Unsupported fill ceiling surface:")) throw error;
        checks.push(FillAnalysis.check("process.fill.air-escape-width", [sourceId], Unsupported, message, []));
      }
    }
    final report:FillReport = {
      sourceFingerprint: settings.sourceFingerprint,
      processFingerprint: settings.processFingerprint,
      model: Brep,
      criticalHeightsMm: critical.copy(),
      totalMixVolumeMm3: fluid.volume(),
      geometricResinVolumeMm3: source.volume(),
      openFillAreaMm2: openArea,
      openFillGeometry: CadOpening(fillHeight, [for (blocker in actualBlockers) blocker.id]),
      levels: levels,
      trappedPockets: pockets,
      validation: checks
    };
    return report;
  }
}
