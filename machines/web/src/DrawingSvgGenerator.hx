package machines.web;

import materia.cad.ir.FeatureGraphProgram;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.AssemblyMassSummary;
import materia.drawing.Sheet;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.Sheet.TitleBlock;
import materia.drawing.Sheet.Viewport;
import materia.drawing.SheetAnnotations;
import materia.drawing.SheetAnnotations.AutoBalloonAnchor;
import materia.drawing.SheetAnnotations.LinearDimSpec;
import materia.drawing.SheetSvg;
import materia.drawing.Table;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.Comparison;

private typedef WorldBox = {
  final occId:String;
  final topOccId:String;
  final label:String;
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
  final color:String;
}

private typedef BoxTarget = {
  final pathId:String;
  final topOccId:String;
  final label:String;
  final componentId:String;
  final worldPose:BlueprintPose;
}

private typedef ViewRect = {
  final x:Float;
  final y:Float;
  final w:Float;
  final h:Float;
}

private typedef ProjBounds = {
  final minU:Float;
  final maxU:Float;
  final minV:Float;
  final maxV:Float;
}

private typedef OrthoProj = {
  final title:String;
  final id:String;
  final rect:ViewRect;
  final axisU:String;
  final axisV:String;
  final bounds:ProjBounds;
  final scaleLabel:String;
  final scaleFactor:Float;
  final cx:Float;
  final cy:Float;
  final midU:Float;
  final midV:Float;
}

/**
 * Pure Layer-1 client-side engineering drawing SVG generator powered by `materia-drawing`.
 *
 * Produces an A3 landscape multi-view orthographic sheet (Front XZ, Right YZ, Top XY,
 * Isometric 3D) with occurrence silhouettes, overall dimensions, auto-placed BOM perimeter
 * balloons (`SheetAnnotations.layoutAutoBalloons`), structured BOM parts table (`Table.layout`),
 * and title block — 100% zero-OCCT and Wasm-GC safe.
 */
class DrawingSvgGenerator {
  static inline final MAX_SUBASSEMBLY_DEPTH:Int = 8;
  static inline final MAX_BALLOONS:Int = 16;
  static inline final MAX_BOM_ROWS:Int = 26;
  static inline final SHEET_FORMAT:String = "A3";

  /** Render a multi-view A3 landscape SVG engineering drawing for `evaluated`. */
  public static function renderAssembly(machineTitle:String, machineId:String, evaluated:EvaluatedAssembly,
      registry:ComponentRegistry):Result<String, String> {
    final boxes = collectWorldBoxes(evaluated, registry);
    final overall = computeOverallBounds(boxes);
    final spanX = Math.max(1.0, overall.maxX - overall.minX);
    final spanY = Math.max(1.0, overall.maxY - overall.minY);
    final spanZ = Math.max(1.0, overall.maxZ - overall.minZ);
    final bomLines = evaluated.billOfMaterials();
    final mass = AssemblyMassEvaluator.evaluate(evaluated, registry);
    final massByPart = AssemblyMassEvaluator.massByPartNumber(evaluated, registry);

    final block = TitleBlock([
      'Machine: $machineTitle ($machineId)',
      'Units: ${evaluated.lengthUnit} · Occurrences: ${evaluated.resolved.length} · BOM lines: ${bomLines.length}',
      'MASS: ${formatMass(mass.totalMassKg)}${isEstimated(mass) ? " (estimated)" : ""}',
      'MATERIAL: ${dominantMaterial(mass)}'
    ],
      [
        'Projection: 3rd Angle (Front / Right / Top / ISO)',
        'Generated client-side via Materia Wasm-GC'
      ]);
    final details = SheetDetails("Materia Web", "Auto-Projection", "LIVE PREVIEW");
    final sheet = Sheet('sheet-$machineId',
      "Materia Machine Configurator",
      '$machineTitle — General Arrangement',
      'GA-${machineId.toUpperCase()}',
      SHEET_FORMAT,
      false,
      {block: block, details: details});

    final frontRect:ViewRect = {x: 16.0, y: 18.0, w: 122.0, h: 108.0};
    final rightRect:ViewRect = {x: 150.0, y: 18.0, w: 118.0, h: 108.0};
    final topRect:ViewRect = {x: 16.0, y: 142.0, w: 122.0, h: 108.0};
    final isoRect:ViewRect = {x: 150.0, y: 142.0, w: 118.0, h: 108.0};

    final frontProj = buildOrthoProj("front", "FRONT (XZ)", frontRect, "X", "Z", {
      minU: overall.minX,
      maxU: overall.maxX,
      minV: overall.minZ,
      maxV: overall.maxZ
    });
    final rightProj = buildOrthoProj("right", "RIGHT (YZ)", rightRect, "Y", "Z", {
      minU: overall.minY,
      maxU: overall.maxY,
      minV: overall.minZ,
      maxV: overall.maxZ
    });
    final topProj = buildOrthoProj("top", "TOP (XY)", topRect, "X", "Y", {
      minU: overall.minX,
      maxU: overall.maxX,
      minV: overall.minY,
      maxV: overall.maxY
    });

    final frontVp = buildOrthoViewport(frontProj, boxes);
    final rightVp = buildOrthoViewport(rightProj, boxes);
    final topVp = buildOrthoViewport(topProj, boxes);
    final isoVp = buildIsoViewport(isoRect, overall, boxes);

    sheet.views.push(frontVp);
    sheet.views.push(rightVp);
    sheet.views.push(topVp);
    sheet.views.push(isoVp);

    // Overall orthographic dimension callouts.
    final fMinX = frontProj.rect.x + frontProj.cx + (overall.minX - frontProj.midU) * frontProj.scaleFactor;
    final fMaxX = frontProj.rect.x + frontProj.cx + (overall.maxX - frontProj.midU) * frontProj.scaleFactor;
    final fMinZ = frontProj.rect.y + frontProj.cy - (overall.minZ - frontProj.midV) * frontProj.scaleFactor;
    final fMaxZ = frontProj.rect.y + frontProj.cy - (overall.maxZ - frontProj.midV) * frontProj.scaleFactor;
    SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("dim-width-x", fMinX, fMinZ, fMaxX, fMinZ, 6.0,
      'W ${formatDim(spanX)} ${evaluated.lengthUnit}'));
    SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("dim-height-z", fMinX, fMaxZ, fMinX, fMinZ, 6.0,
      'H ${formatDim(spanZ)} ${evaluated.lengthUnit}'));

    final rMinY = rightProj.rect.x + rightProj.cx + (overall.minY - rightProj.midU) * rightProj.scaleFactor;
    final rMaxY = rightProj.rect.x + rightProj.cx + (overall.maxY - rightProj.midU) * rightProj.scaleFactor;
    final rMinZ = rightProj.rect.y + rightProj.cy - (overall.minZ - rightProj.midV) * rightProj.scaleFactor;
    SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("dim-depth-y", rMinY, rMinZ, rMaxY, rMinZ, 6.0,
      'D ${formatDim(spanY)} ${evaluated.lengthUnit}'));

    final tMinX = topProj.rect.x + topProj.cx + (overall.minX - topProj.midU) * topProj.scaleFactor;
    final tMaxX = topProj.rect.x + topProj.cx + (overall.maxX - topProj.midU) * topProj.scaleFactor;
    final tMinY = topProj.rect.y + topProj.cy - (overall.minY - topProj.midV) * topProj.scaleFactor;
    final tMaxY = topProj.rect.y + topProj.cy - (overall.maxY - topProj.midV) * topProj.scaleFactor;
    SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("dim-top-x", tMinX, tMinY, tMaxX, tMinY, 6.0,
      '${formatDim(spanX)} ${evaluated.lengthUnit}'));
    SheetAnnotations.appendLinearDim(sheet, LinearDimSpec("dim-top-y", tMinX, tMaxY, tMinX, tMinY, 6.0,
      '${formatDim(spanY)} ${evaluated.lengthUnit}'));

    // Auto-placed numbered BOM perimeter balloons anchored to Front view occurrence centers.
    final boxByTopId = Map<String, WorldBox>();
    for (b in boxes) {
      if (!boxByTopId.exists(b.topOccId)) boxByTopId.set(b.topOccId, b);
    }
    final balloonAnchors:Array<AutoBalloonAnchor> = [];
    final maxItems = bomLines.length < MAX_BALLOONS ? bomLines.length : MAX_BALLOONS;
    for (i in 0...maxItems) {
      final line = bomLines[i];
      var targetBox:Null<WorldBox> = null;
      for (src in line.sources) {
        final topId = src.split("/")[0];
        final found = boxByTopId.get(topId);
        if (found != null) {
          targetBox = found;
          break;
        }
      }
      if (targetBox == null) continue;
      final cxModel = (targetBox.minX + targetBox.maxX) * 0.5;
      final czModel = (targetBox.minZ + targetBox.maxZ) * 0.5;
      final tx = frontProj.rect.x + frontProj.cx + (cxModel - frontProj.midU) * frontProj.scaleFactor;
      final ty = frontProj.rect.y + frontProj.cy - (czModel - frontProj.midV) * frontProj.scaleFactor;
      balloonAnchors.push(AutoBalloonAnchor('${i + 1}', tx, ty));
    }
    for (balloon in SheetAnnotations.layoutAutoBalloons(sheet, frontVp, balloonAnchors, "bom_balloon")) {
      SheetAnnotations.appendBalloon(sheet, balloon);
    }

    // Structured BOM parts table placed on the right margin of the A3 sheet.
    final rows:Array<Array<String>> = [];
    final shownRows = bomLines.length < MAX_BOM_ROWS ? bomLines.length : MAX_BOM_ROWS;
    for (i in 0...shownRows) {
      final line = bomLines[i];
      rows.push([
        '${i + 1}',
        truncate(line.partNumber, 16),
        truncate(line.description, 22),
        '${formatQty(line.quantity)} ${line.unit}',
        formatMass(massByPart.get(line.partNumber) ?? 0.0)
      ]);
    }
    final footer:Null<Array<String>> = if (bomLines.length > shownRows) {
      [
        '...',
        '+${bomLines.length - shownRows} more',
        'See BOM CSV/JSON',
        '${bomLines.length} lines',
        formatMass(mass.totalMassKg)
      ];
    } else {
      ['', 'TOTAL', '${bomLines.length} line item(s)', '', formatMass(mass.totalMassKg)];
    };
    final tablePages = Table.layout("BILL OF MATERIALS", ["#", "Part No", "Description", "Qty", "Mass"], rows, footer,
      238.0, true);
    switch tablePages {
      case Ok(pages) if (pages.length > 0):
        final tbl = pages[0];
        final maxTblX = 408.0 - tbl.width;
        final placeX = Math.round(Math.max(274.0, Math.min(maxTblX, 274.0)));
        final tableScale = tbl.width > 134.0 ? 134.0 / tbl.width : 1.0;
        if (tableScale < 0.999) {
          final scaled = scalePaperContent(tbl, tableScale);
          sheet.views.push(Viewport.paper("bom-table", 274.0, 18.0, scaled));
        } else {
          sheet.views.push(Viewport.paper("bom-table", placeX, 18.0, tbl));
        }
      default:
    }

    // Compact summary callout badge above bottom border.
    sheet.addMark(Label(209.0, 261.0,
      'Overall Envelope: ${formatDim(spanX)} × ${formatDim(spanY)} × ${formatDim(spanZ)} ${evaluated.lengthUnit}   |   '
      + 'DOFs: ${evaluated.freeDofs} free   |   Movable: ${evaluated.movableOccurrences.length}',
      2.6, Sheet.accent));

    return SheetSvg.render(sheet);
  }

  static function collectWorldBoxes(evaluated:EvaluatedAssembly, registry:ComponentRegistry):Array<WorldBox> {
    final out:Array<WorldBox> = [];
    for (occ in evaluated.resolved) {
      if (occ.blueprint != null) {
        collectBlueprintBoxes({
          pathId: occ.id,
          topOccId: occ.id,
          label: occ.label,
          componentId: occ.componentId,
          worldPose: occ.pose
        }, occ.blueprint, 0, registry, out);
      }
    }
    return out;
  }

  static function collectBlueprintBoxes(target:BoxTarget, blueprint:Blueprint, depth:Int,
      registry:ComponentRegistry, out:Array<WorldBox>):Void {
    final pathId = target.pathId;
    final topOccId = target.topOccId;
    final label = target.label;
    final componentId = target.componentId;
    final worldPose = target.worldPose;
    switch blueprint.body {
      case Part(source):
        final program = FeatureGraphProgramEncoder.lowerPart(source);
        final localBounds = program != null ? FeatureGraphProgram.estimateBounds(program) : null;
        if (localBounds == null) {
          final hx = 25.0;
          out.push({
            occId: pathId,
            topOccId: topOccId,
            label: label,
            minX: worldPose.ox - hx,
            minY: worldPose.oy - hx,
            minZ: worldPose.oz - hx,
            maxX: worldPose.ox + hx,
            maxY: worldPose.oy + hx,
            maxZ: worldPose.oz + hx,
            color: colorForComponent(componentId)
          });
          return;
        }
        final b = transformAabb(localBounds.minX, localBounds.minY, localBounds.minZ,
          localBounds.maxX, localBounds.maxY, localBounds.maxZ, worldPose);
        out.push({
          occId: pathId,
          topOccId: topOccId,
          label: label,
          minX: b.minX,
          minY: b.minY,
          minZ: b.minZ,
          maxX: b.maxX,
          maxY: b.maxY,
          maxZ: b.maxZ,
          color: colorForComponent(componentId)
        });

      case SubAssembly(children):
        if (depth >= MAX_SUBASSEMBLY_DEPTH) return;
        for (child in children) {
          final childPose = worldPose.compose(child.pose);
          final childPath = '$pathId/${child.id}';
          if (registry.resolve(child.componentId, child.version) is Ok(desc)) {
            if (desc.build(child.inputs) is Ok(childBp)) {
              collectBlueprintBoxes({
                pathId: childPath,
                topOccId: topOccId,
                label: child.id,
                componentId: child.componentId,
                worldPose: childPose
              }, childBp, depth + 1, registry, out);
            }
          }
        }
    }
  }

  static function transformAabb(minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float,
      pose:BlueprintPose):{
        minX:Float,
        minY:Float,
        minZ:Float,
        maxX:Float,
        maxY:Float,
        maxZ:Float
      } {
    final xs = [minX, maxX];
    final ys = [minY, maxY];
    final zs = [minZ, maxZ];
    var oMinX = 0.0;
    var oMinY = 0.0;
    var oMinZ = 0.0;
    var oMaxX = 0.0;
    var oMaxY = 0.0;
    var oMaxZ = 0.0;
    var first = true;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final p = pose.transformPoint(x, y, z);
          if (first) {
            oMinX = p.x;
            oMaxX = p.x;
            oMinY = p.y;
            oMaxY = p.y;
            oMinZ = p.z;
            oMaxZ = p.z;
            first = false;
          } else {
            if (p.x < oMinX) oMinX = p.x;
            if (p.x > oMaxX) oMaxX = p.x;
            if (p.y < oMinY) oMinY = p.y;
            if (p.y > oMaxY) oMaxY = p.y;
            if (p.z < oMinZ) oMinZ = p.z;
            if (p.z > oMaxZ) oMaxZ = p.z;
          }
        }
      }
    }
    return {minX: oMinX, minY: oMinY, minZ: oMinZ, maxX: oMaxX, maxY: oMaxY, maxZ: oMaxZ};
  }

  static function computeOverallBounds(boxes:Array<WorldBox>):{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  } {
    if (boxes.length == 0) {
      return {minX: -100.0, minY: -100.0, minZ: 0.0, maxX: 100.0, maxY: 100.0, maxZ: 100.0};
    }
    var minX = boxes[0].minX;
    var minY = boxes[0].minY;
    var minZ = boxes[0].minZ;
    var maxX = boxes[0].maxX;
    var maxY = boxes[0].maxY;
    var maxZ = boxes[0].maxZ;
    for (i in 1...boxes.length) {
      final b = boxes[i];
      if (b.minX < minX) minX = b.minX;
      if (b.minY < minY) minY = b.minY;
      if (b.minZ < minZ) minZ = b.minZ;
      if (b.maxX > maxX) maxX = b.maxX;
      if (b.maxY > maxY) maxY = b.maxY;
      if (b.maxZ > maxZ) maxZ = b.maxZ;
    }
    return {minX: minX, minY: minY, minZ: minZ, maxX: maxX, maxY: maxY, maxZ: maxZ};
  }

  static function buildOrthoProj(id:String, title:String, rect:ViewRect, axisU:String, axisV:String,
      bounds:ProjBounds):OrthoProj {
    final drawW = rect.w - 26.0;
    final drawH = rect.h - 28.0;
    final spanU = Math.max(1.0, bounds.maxU - bounds.minU);
    final spanV = Math.max(1.0, bounds.maxV - bounds.minV);
    final rawRatio = Math.min(drawW / spanU, drawH / spanV);
    final denom = chooseStandardScale(1.0 / Math.max(1e-6, rawRatio));
    final factor = 1.0 / denom;
    return {
      id: id,
      title: title,
      rect: rect,
      axisU: axisU,
      axisV: axisV,
      bounds: bounds,
      scaleLabel: denom >= 1.0 ? '1:${Math.round(denom)}' : '${formatDim(1.0 / denom)}:1',
      scaleFactor: factor,
      cx: rect.w * 0.52,
      cy: (rect.h - 10.0) * 0.5,
      midU: (bounds.minU + bounds.maxU) * 0.5,
      midV: (bounds.minV + bounds.maxV) * 0.5
    };
  }

  static function chooseStandardScale(minDenom:Float):Float {
    final choices = [
      0.25,
      0.5,
      1.0,
      2.0,
      2.5,
      4.0,
      5.0,
      10.0,
      15.0,
      20.0,
      25.0,
      40.0,
      50.0,
      75.0,
      100.0,
      150.0,
      200.0,
      250.0,
      500.0
    ];
    for (s in choices) {
      if (s >= minDenom * 0.999) return s;
    }
    return Math.ceil(minDenom / 100.0) * 100.0;
  }

  static function buildOrthoViewport(proj:OrthoProj, boxes:Array<WorldBox>):Viewport {
    final marks:Array<Mark> = [];
    final styles:Map<Int, MarkStyle> = [];
    final w = proj.rect.w;
    final h = proj.rect.h;
    final capY = h - 9.0;

    // Frame and caption rule.
    marks.push(Box(0.0, 0.0, w, h, "#f8fafc", 0.22));
    marks.push(Line(0.0, capY, w, capY, Sheet.accent, 0.3));
    marks.push(Label(w * 0.40, h - 4.5, proj.title, 3.0, Sheet.dark));
    marks.push(Label(w - 11.0, h - 4.5, proj.scaleLabel, 2.7, Sheet.accent));

    // Faint axis centerlines.
    final centerStyle = MarkStyle(dashArray: "3 2", styleName: "centerline");
    styles.set(marks.length, centerStyle);
    marks.push(Line(6.0, proj.cy, w - 6.0, proj.cy, "#cbd5e1", 0.14));
    styles.set(marks.length, centerStyle);
    marks.push(Line(proj.cx, 5.0, proj.cx, capY - 3.0, "#cbd5e1", 0.14));

    // Sort back-to-front by perpendicular depth axis so nearer boxes sit on top.
    final sorted = boxes.copy();
    sorted.sort((a, b) -> Comparison.compare(depthOf(a, proj.id), depthOf(b, proj.id)));

    for (b in sorted) {
      final u0 = axisMin(b, proj.axisU);
      final u1 = axisMax(b, proj.axisU);
      final v0 = axisMin(b, proj.axisV);
      final v1 = axisMax(b, proj.axisV);
      final x0 = proj.cx + (u0 - proj.midU) * proj.scaleFactor;
      final x1 = proj.cx + (u1 - proj.midU) * proj.scaleFactor;
      final y0 = proj.cy - (v1 - proj.midV) * proj.scaleFactor;
      final y1 = proj.cy - (v0 - proj.midV) * proj.scaleFactor;
      final rw = Math.max(0.4, x1 - x0);
      final rh = Math.max(0.4, y1 - y0);
      final fill = tintFill(b.color);
      marks.push(Box(x0, y0, rw, rh, fill, 0.2));
    }

    return Viewport.paper(proj.id, proj.rect.x, proj.rect.y, PaperContent(w, h, marks, styles));
  }

  static function buildIsoViewport(rect:ViewRect,
      overall:{minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float},
      boxes:Array<WorldBox>):Viewport {
    final marks:Array<Mark> = [];
    final styles:Map<Int, MarkStyle> = [];
    final w = rect.w;
    final h = rect.h;
    final capY = h - 9.0;

    marks.push(Box(0.0, 0.0, w, h, "#f8fafc", 0.22));
    marks.push(Line(0.0, capY, w, capY, Sheet.accent, 0.3));
    marks.push(Label(w * 0.42, h - 4.5, "ISOMETRIC (3D)", 3.0, Sheet.dark));
    marks.push(Label(w - 11.0, h - 4.5, "NTS", 2.7, Sheet.accent));

    final midX = (overall.minX + overall.maxX) * 0.5;
    final midY = (overall.minY + overall.maxY) * 0.5;
    final midZ = (overall.minZ + overall.maxZ) * 0.5;
    final cos30 = 0.8660254;
    final sin30 = 0.5;

    function rawIso(x:Float, y:Float, z:Float):{u:Float, v:Float} {
      final dx = x - midX;
      final dy = y - midY;
      final dz = z - midZ;
      return {u: (dx - dy) * cos30, v: (dx + dy) * sin30 + dz};
    }

    var minU = 0.0;
    var maxU = 0.0;
    var minV = 0.0;
    var maxV = 0.0;
    var first = true;
    for (x in [overall.minX, overall.maxX]) {
      for (y in [overall.minY, overall.maxY]) {
        for (z in [overall.minZ, overall.maxZ]) {
          final p = rawIso(x, y, z);
          if (first) {
            minU = p.u;
            maxU = p.u;
            minV = p.v;
            maxV = p.v;
            first = false;
          } else {
            if (p.u < minU) minU = p.u;
            if (p.u > maxU) maxU = p.u;
            if (p.v < minV) minV = p.v;
            if (p.v > maxV) maxV = p.v;
          }
        }
      }
    }
    final scale = Math.min((w - 18.0) / Math.max(1.0, maxU - minU),
      (capY - 14.0) / Math.max(1.0, maxV - minV));
    final uMid = (minU + maxU) * 0.5;
    final vMid = (minV + maxV) * 0.5;
    final ox = w * 0.5;
    final oy = capY * 0.5;

    function project(x:Float, y:Float, z:Float):{x:Float, y:Float} {
      final r = rawIso(x, y, z);
      return {x: ox + (r.u - uMid) * scale, y: oy - (r.v - vMid) * scale};
    }

    final sorted = boxes.copy();
    sorted.sort((a, b) -> {
      final da = (a.minX + a.maxX) + (a.minY + a.maxY) + (a.minZ + a.maxZ) * 0.5;
      final db = (b.minX + b.maxX) + (b.minY + b.maxY) + (b.minZ + b.maxZ) * 0.5;
      return Comparison.compare(da, db);
    });

    for (b in sorted) {
      final c0 = project(b.minX, b.minY, b.minZ);
      final c1 = project(b.maxX, b.minY, b.minZ);
      final c2 = project(b.maxX, b.maxY, b.minZ);
      final c3 = project(b.minX, b.maxY, b.minZ);
      final c4 = project(b.minX, b.minY, b.maxZ);
      final c5 = project(b.maxX, b.minY, b.maxZ);
      final c6 = project(b.maxX, b.maxY, b.maxZ);
      final c7 = project(b.minX, b.maxY, b.maxZ);

      // Visible top/front/right shaded isometric faces + clean edges.
      marks.push(Polygon([c4, c5, c6, c7], tintFill(b.color), 0.16));
      marks.push(Polygon([c1, c2, c6, c5], "#dce7ee", 0.16));
      marks.push(Polygon([c2, c3, c7, c6], "#eef4f8", 0.16));
      final edgeInk = Sheet.dark;
      marks.push(Line(c0.x, c0.y, c1.x, c1.y, edgeInk, 0.12));
      marks.push(Line(c1.x, c1.y, c2.x, c2.y, edgeInk, 0.12));
      marks.push(Line(c0.x, c0.y, c4.x, c4.y, edgeInk, 0.12));
    }

    return Viewport.paper("iso", rect.x, rect.y, PaperContent(w, h, marks, styles));
  }

  static function scalePaperContent(content:PaperContent, factor:Float):PaperContent {
    final scaled:Array<Mark> = [];
    for (m in content.marks) {
      switch m {
        case Polygon(pts, ink, stroke):
          scaled.push(Polygon([for (p in pts) {x: p.x * factor, y: p.y * factor}], ink, stroke * factor));
        case Box(x, y, bw, bh, ink, stroke):
          scaled.push(Box(x * factor, y * factor, bw * factor, bh * factor, ink, stroke * factor));
        case Line(x, y, ex, ey, ink, stroke):
          scaled.push(Line(x * factor, y * factor, ex * factor, ey * factor, ink, stroke * factor));
        case Circle(cx, cy, r, ink, stroke):
          scaled.push(Circle(cx * factor, cy * factor, r * factor, ink, stroke * factor));
        case Arc(cx, cy, r, startDeg, sweepDeg, ink, stroke):
          scaled.push(Arc(cx * factor, cy * factor, r * factor, startDeg, sweepDeg, ink, stroke * factor));
        case VerticalLabel(x, y, text, size, ink):
          scaled.push(VerticalLabel(x * factor, y * factor, text, Math.max(1.6, size * factor), ink));
        case Label(x, y, text, size, ink):
          scaled.push(Label(x * factor, y * factor, text, Math.max(1.6, size * factor), ink));
      }
    }
    return PaperContent(content.width * factor, content.height * factor, scaled, content.markStyles);
  }

  static function axisMin(b:WorldBox, axis:String):Float {
    return switch axis {
      case "X": b.minX;
      case "Y": b.minY;
      default: b.minZ;
    };
  }

  static function axisMax(b:WorldBox, axis:String):Float {
    return switch axis {
      case "X": b.maxX;
      case "Y": b.maxY;
      default: b.maxZ;
    };
  }

  static function depthOf(b:WorldBox, viewId:String):Float {
    return switch viewId {
      case "front": (b.minY + b.maxY) * 0.5;
      case "right": (b.minX + b.maxX) * 0.5;
      default: (b.minZ + b.maxZ) * 0.5;
    };
  }

  static function colorForComponent(componentId:String):String {
    final lower = componentId.toLowerCase();
    if (lower.contains("frame") || lower.contains("rail") || lower.contains("gantry")) return "#94a3b8";
    if (lower.contains("motor") || lower.contains("servo") || lower.contains("spindle")) return "#64748b";
    if (lower.contains("sensor") || lower.contains("camera") || lower.contains("laser")) return "#38bdf8";
    if (lower.contains("enclosure") || lower.contains("guard") || lower.contains("panel")) return "#cbd5e1";
    return "#93c5fd";
  }

  static function tintFill(hex:String):String {
    return switch hex {
      case "#94a3b8": "#e2e8f0";
      case "#64748b": "#cbd5e1";
      case "#38bdf8": "#dbeafe";
      case "#cbd5e1": "#f1f5f9";
      default: "#e0f2fe";
    };
  }

  static function formatDim(v:Float):String {
    final absV = Math.abs(v);
    if (absV >= 100.0) return '${Math.round(v)}';
    final tenths = v.roundTo(1);
    return '$tenths';
  }

  /** Whether any part was weighed from its bounding box rather than a stated mass. */
  static function isEstimated(mass:AssemblyMassSummary):Bool
    return mass.bodies.any(b -> b.source == AnalyticEstimate && b.massKg > 0.0);

  /** The material that carries the most mass. */
  static function dominantMaterial(mass:AssemblyMassSummary):String
    return mass.byMaterial.length > 0 ? mass.byMaterial[0].materialName : "—";

  static function formatMass(massKg:Float):String {
    if (massKg <= 0.0) return "—";
    if (massKg < 1.0) return '${(massKg * 1000.0).roundTo(1)} g';
    return '${massKg.roundTo(massKg < 100.0 ? 2 : 1)} kg';
  }

  static function formatQty(v:Float):String {
    final rounded = Math.round(v);
    if (Math.abs(v - rounded) < 1e-4) return '$rounded';
    return '${v.roundTo(2)}';
  }

  static function truncate(text:String, maxLen:Int):String {
    if (text.codePointCount() <= maxLen) return text;
    var out = "";
    var count = 0;
    for (cp in text.codePoints()) {
      if (count >= maxLen - 1) break;
      out += String.fromCharCode(cp);
      count++;
    }
    return out + "…";
  }
}
