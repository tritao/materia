package machines.web;

import componentkit.Blueprint.BlueprintPose;
import machines.web.MachineCatalog.EmbeddedVariantEntry;
import machines.web.MachineCatalog.MachineCatalogEntry;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.Int64;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private typedef OverlayPoint = {
  final x:Float;
  final y:Float;
  final z:Float;
}

private typedef OverlaySegment = {
  final kind:String;
  final label:String;
  final points:Array<OverlayPoint>;
}

private typedef OverlayMarker = {
  final id:String;
  final label:String;
  final kind:String;
  final point:OverlayPoint;
  final toolActive:Bool;
}

private typedef OverlayMetric = {
  final label:String;
  final value:String;
}

private typedef OverlayStockBox = {
  final label:String;
  final material:String;
  final origin:OverlayPoint;
  final size:OverlayPoint;
}

private typedef OverlayPayload = {
  final variantId:String;
  final variantLabel:String;
  final variantSummary:String;
  final kind:String;
  final title:String;
  final sourcePath:String;
  final units:String;
  final valid:Bool;
  final errors:Array<String>;
  final warnings:Array<String>;
  final summaryMetrics:Array<OverlayMetric>;
  final anchor:OverlayPoint;
  final stockBox:Null<OverlayStockBox>;
  final segments:Array<OverlaySegment>;
  final markers:Array<OverlayMarker>;
}

/**
 * Pure-data Wasm-GC evaluator for declarative `.job.hxon` project overlays
 * (`machiningJob`, `printJob`, `wireCutJob`, `robotMission`, `pressBrakeJob`).
 *
 * Parses embedded `.job.hxon` documents via `std.document.Document.parse`, validates
 * machine port/occurrence/joint bindings and live travel/tonnage/reach envelopes against
 * the current `EvaluatedAssembly`, and emits world-space 3D preview polylines, stock boxes,
 * waypoint markers, and process metrics with zero OCCT or filesystem dependencies.
 */
class JobOverlayEvaluator {
  static inline final AIR_BEND_FACTOR = 1.33;
  static inline final KN_PER_TONNE = 9.80665;
  static inline final PI = 3.141592653589793;

  /** Evaluate the attached `.job.hxon` for `variantId` on `entry` + `assembly`, or return `null` for bare assembly. */
  public static function evaluate(entry:MachineCatalogEntry, assembly:EvaluatedAssembly,
      variantId:Null<String>):Result<Null<JsonValue>, String> {
    if (variantId == null) return Ok(null);
    final trimmed = variantId.trim();
    if (trimmed == "" || trimmed == "assembly") return Ok(null);

    final variant = entry.variantById(trimmed);
    if (variant == null) {
      return Err('Unknown project variant "$trimmed" on machine "${entry.id}"');
    }
    final jobPath = variant.jobPath;
    if (jobPath == null) return Ok(null);

    final source = entry.jobSource(jobPath);
    if (source == null) {
      return Err('Missing embedded job document "$jobPath" for variant "${variant.id}"');
    }

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1) {
      return Err('Expected one root block in "$jobPath"');
    }

    final root = doc.roots[0];
    final payload = switch root.kind {
      case "machiningJob": try evaluateMachiningJob(root, variant, jobPath, assembly);
      case "printJob": try evaluatePrintJob(root, variant, jobPath, assembly);
      case "wireCutJob": try evaluateWireCutJob(root, variant, jobPath, assembly);
      case "robotMission": try evaluateRobotMission(root, variant, jobPath, assembly);
      case "pressBrakeJob": try evaluatePressBrakeJob(root, variant, jobPath, assembly);
      default: return Err('Unsupported job root kind "${root.kind}" in "$jobPath"');
    };
    return Ok(encodePayload(payload));
  }

  // ==================== 1. Machining Job (CNC Router) ====================

  static function evaluateMachiningJob(root:Block, variant:EmbeddedVariantEntry, jobPath:String,
      assembly:EvaluatedAssembly):Result<OverlayPayload, String> {
    final title = rootLabel(root, variant.label);
    final units = optionalString(root, "units") ?? "mm";
    final unitScale = units == "in" ? 25.4 : 1.0;

    var toolPort:Null<String> = null;
    var workOriginPort:Null<String> = null;
    var spindleOcc:Null<String> = null;
    final axes:Array<{name:String, joint:Null<String>, stage:Null<String>}> = [];
    var stockLabel = "Stock";
    var stockMaterial = "aluminum";
    var stockX = 100.0;
    var stockY = 100.0;
    var stockZ = 20.0;
    var stockOrigin = [0.0, 0.0, 0.0];
    var hasStock = false;
    final tools:Array<{id:String, label:String, diameter:Float, flutes:Int, rpm:Float}> = [];
    final toolsById = Map<String, {id:String, label:String, diameter:Float, flutes:Int, rpm:Float}>();
    final ops:Array<{
      id:String,
      label:String,
      kind:String,
      toolId:String,
      feedrate:Float,
      depth:Float,
      stepdown:Null<Float>,
      boundsX:Null<Float>,
      boundsY:Null<Float>
    }> = [];

    for (child in root.children) {
      switch child.kind {
        case "machine":
          toolPort = optionalString(child, "tool_port");
          workOriginPort = optionalString(child, "work_origin_port");
          spindleOcc = optionalStringOrRef(child, "spindle_occurrence");
        case "axis":
          if (child.labels.length == 1) {
            axes.push({
              name: child.labels[0].trim().toLowerCase(),
              joint: optionalStringOrRef(child, "joint"),
              stage: optionalStringOrRef(child, "stage")
            });
          }
        case "stock":
          hasStock = true;
          stockLabel = child.labels.length > 0 ? child.labels[0].trim() : "Stock";
          stockMaterial = optionalString(child, "material") ?? "aluminum";
          stockX = try requireLengthMm(child, "x", "stock", unitScale);
          stockY = try requireLengthMm(child, "y", "stock", unitScale);
          stockZ = try requireLengthMm(child, "z", "stock", unitScale);
          stockOrigin = try optionalVec3Mm(child, "origin", "stock", unitScale);
        case "tool":
          final tid = child.id ?? 't${tools.length + 1}';
          final tLabel = child.labels.length > 0 ? child.labels[0].trim() : tid;
          final dia = try requireLengthMm(child, "diameter", 'tool #$tid', unitScale);
          final flutes = Math.round((try optionalFloat(child, "flutes", 'tool #$tid')) ?? 2.0);
          final rpm = try requireFloat(child, "rpm", 'tool #$tid');
          final t = {id: tid, label: tLabel, diameter: dia, flutes: flutes, rpm: rpm};
          tools.push(t);
          toolsById.set(tid, t);
        case "operation":
          final opId = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim()
            else 'op_${ops.length + 1}';
          final opLabel = child.labels.length > 0 ? child.labels[0].trim() : opId;
          final opKind = (optionalString(child, "kind") ?? "profile").toLowerCase();
          final toolRef = optionalStringOrRef(child, "tool") ?? "";
          final feed = try requireFloat(child, "feedrate", 'operation "$opId"');
          final depth = try requireLengthMm(child, "depth", 'operation "$opId"', unitScale);
          final stepdown = try optionalLengthMm(child, "stepdown", 'operation "$opId"', unitScale);
          final bx = try optionalLengthMm(child, "bounds_x", 'operation "$opId"', unitScale);
          final by = try optionalLengthMm(child, "bounds_y", 'operation "$opId"', unitScale);
          ops.push({
            id: opId,
            label: opLabel,
            kind: opKind,
            toolId: toolRef,
            feedrate: feed,
            depth: depth,
            stepdown: stepdown,
            boundsX: bx,
            boundsY: by
          });
        default:
      }
    }

    if (!hasStock) return Err("machiningJob requires a stock block");

    var envX = stockX;
    var envY = stockY;
    var envZ = stockZ;
    for (op in ops) {
      if (op.boundsX != null && op.boundsX > envX) envX = op.boundsX;
      if (op.boundsY != null && op.boundsY > envY) envY = op.boundsY;
      if (op.depth > envZ) envZ = op.depth;
    }

    // Live assembly validation
    final errors:Array<String> = [];
    final warnings:Array<String> = [];
    if (toolPort != null && !portExists(assembly, toolPort)) {
      errors.push('Unknown tool_port "$toolPort" in assembly "${assembly.name}"');
    }
    if (workOriginPort != null && !portExists(assembly, workOriginPort)) {
      errors.push('Unknown work_origin_port "$workOriginPort" in assembly "${assembly.name}"');
    }
    if (spindleOcc != null) {
      final occ = assembly.occurrence(spindleOcc);
      if (occ == null) {
        errors.push('Unknown spindle_occurrence "#$spindleOcc"');
      } else {
        final maxRpm = numericInput(occ.resolvedInputs.get("maxRpm"));
        if (maxRpm != null) {
          for (t in tools) {
            if (t.rpm > maxRpm + 1e-6) {
              errors.push('Tool #${t.id} (${round1(t.rpm)} rpm) exceeds spindle #$spindleOcc maxRpm (${round1(maxRpm)} rpm)');
            }
          }
        }
      }
    }

    // Also validate against frame bed dimensions when a frame occurrence exists
    final frameOcc = assembly.occurrence("frame");
    if (frameOcc != null) {
      final frameW = numericInput(frameOcc.resolvedInputs.get("width"));
      final frameD = numericInput(frameOcc.resolvedInputs.get("depth"));
      if (frameW != null && envX > frameW + 1e-6) {
        errors.push('Machining X envelope (${round1(envX)}mm) exceeds #frame width (${round1(frameW)}mm)');
      }
      if (frameD != null && envY > frameD + 1e-6) {
        errors.push('Machining Y envelope (${round1(envY)}mm) exceeds #frame depth (${round1(frameD)}mm)');
      }
    }

    for (axis in axes) {
      final req = switch axis.name {
        case "x": envX;
        case "y": envY;
        case "z": envZ;
        default: 0.0;
      };
      validateAxisSpan(assembly, axis.name, axis.joint, axis.stage, req, errors);
    }

    // Anchor on frame top_center when work_origin_port is floor-level "base"
    final anchorPose = resolveTableOrWorkAnchor(assembly, workOriginPort, "frame");
    final sx0 = stockOrigin[0] - stockX * 0.5;
    final sy0 = stockOrigin[1] - stockY * 0.5;
    final sz0 = stockOrigin[2];
    final topZ = sz0 + stockZ;
    final safeZ = topZ + 18.0;

    final stockOriginW = transformPoint(anchorPose, sx0, sy0, sz0);
    final stockBox:OverlayStockBox = {
      label: stockLabel,
      material: stockMaterial,
      origin: stockOriginW,
      size: {x: stockX, y: stockY, z: stockZ}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    var curX = stockOrigin[0];
    var curY = stockOrigin[1];

    function addSeg(kind:String, label:String, localPts:Array<Array<Float>>):Void {
      if (localPts.length < 2) return;
      final worldPts:Array<OverlayPoint> = [];
      for (p in localPts) {
        worldPts.push(transformPoint(anchorPose, p[0], p[1], p[2]));
      }
      segments.push({kind: kind, label: label, points: worldPts});
      final last = localPts[localPts.length - 1];
      curX = last[0];
      curY = last[1];
    }

    final cx = stockOrigin[0];
    final cy = stockOrigin[1];

    for (op in ops) {
      final tool = toolsById.get(op.toolId);
      final toolDia = tool != null ? tool.diameter : 6.0;
      final bx = op.boundsX ?? stockX;
      final by = op.boundsY ?? stockY;
      final stepdown = op.stepdown ?? op.depth;
      final rawPasses = Math.ceil(op.depth / Math.max(0.5, stepdown));
      final passCount = if (rawPasses < 1) 1 else if (rawPasses > 4) 4 else rawPasses;

      markers.push({
        id: op.id,
        label: op.label,
        kind: op.kind,
        point: transformPoint(anchorPose, cx, cy, topZ - op.depth),
        toolActive: true
      });

      switch op.kind {
        case "facing":
          final stepover = Math.max(toolDia * 1.4, by / 5.0);
          final yMin = cy - by * 0.5;
          final yMax = cy + by * 0.5;
          final xMin = cx - bx * 0.5;
          final xMax = cx + bx * 0.5;
          for (pass in 1...(passCount + 1)) {
            final cutZ = topZ - (op.depth * pass) / passCount;
            addSeg("rapid", '${op.label} rapid', [[curX, curY, safeZ], [xMin, yMin, safeZ], [xMin, yMin, cutZ]]);
            final pts:Array<Array<Float>> = [];
            var y = yMin;
            var dir = 1;
            var guard = 0;
            while (y <= yMax + 1e-3 && guard < 24) {
              final clampedY = Math.min(y, yMax);
              if (dir > 0) {
                pts.push([xMin, clampedY, cutZ]);
                pts.push([xMax, clampedY, cutZ]);
              } else {
                pts.push([xMax, clampedY, cutZ]);
                pts.push([xMin, clampedY, cutZ]);
              }
              y += stepover;
              dir = -dir;
              guard++;
            }
            addSeg("cut", op.label, pts);
            addSeg("rapid", '${op.label} retract', [[curX, curY, cutZ], [curX, curY, safeZ]]);
          }

        case "pocket":
          final rings = 3;
          for (pass in 1...(passCount + 1)) {
            final cutZ = topZ - (op.depth * pass) / passCount;
            final startX = cx - bx * 0.18;
            final startY = cy - by * 0.18;
            addSeg("rapid", '${op.label} rapid',
              [[curX, curY, safeZ], [startX, startY, safeZ], [startX, startY, cutZ]]);
            final pts:Array<Array<Float>> = [];
            for (r in 1...(rings + 1)) {
              final frac = (r * 0.5) / rings;
              final hx = bx * frac;
              final hy = by * frac;
              pts.push([cx - hx, cy - hy, cutZ]);
              pts.push([cx + hx, cy - hy, cutZ]);
              pts.push([cx + hx, cy + hy, cutZ]);
              pts.push([cx - hx, cy + hy, cutZ]);
              pts.push([cx - hx, cy - hy, cutZ]);
            }
            addSeg("cut", op.label, pts);
            addSeg("rapid", '${op.label} retract', [[curX, curY, cutZ], [curX, curY, safeZ]]);
          }

        case "drill":
          final hx = bx * 0.5;
          final hy = by * 0.5;
          final holes = [
            [cx - hx, cy - hy],
            [cx + hx, cy - hy],
            [cx + hx, cy + hy],
            [cx - hx, cy + hy]
          ];
          final bottomZ = topZ - op.depth;
          for (hIdx in 0...holes.length) {
            final h = holes[hIdx];
            addSeg("rapid", '${op.label} rapid', [[curX, curY, safeZ], [h[0], h[1], safeZ], [h[0], h[1], topZ + 2.0]]);
            addSeg("cut", '${op.label} #${hIdx + 1}', [
              [h[0], h[1], topZ + 2.0],
              [h[0], h[1], bottomZ],
              [h[0], h[1], topZ + 2.0]
            ]);
            addSeg("rapid", '${op.label} retract', [[h[0], h[1], topZ + 2.0], [h[0], h[1], safeZ]]);
          }

        default:
          // Outer perimeter profile
          final hx = bx * 0.5;
          final hy = by * 0.5;
          for (pass in 1...(passCount + 1)) {
            final cutZ = topZ - (op.depth * pass) / passCount;
            addSeg("rapid", '${op.label} rapid', [
              [curX, curY, safeZ],
              [cx - hx, cy - hy, safeZ],
              [cx - hx, cy - hy, cutZ]
            ]);
            addSeg("cut", op.label, [
              [cx - hx, cy - hy, cutZ],
              [cx + hx, cy - hy, cutZ],
              [cx + hx, cy + hy, cutZ],
              [cx - hx, cy + hy, cutZ],
              [cx - hx, cy - hy, cutZ]
            ]);
            addSeg("rapid", '${op.label} retract', [[cx - hx, cy - hy, cutZ], [cx - hx, cy - hy, safeZ]]);
          }
      }
    }

    var maxRpm = 0.0;
    for (t in tools) {
      if (t.rpm > maxRpm) maxRpm = t.rpm;
    }
    final metrics:Array<OverlayMetric> = [
      {label: "Stock", value: '${round1(stockX)} × ${round1(stockY)} × ${round1(stockZ)} mm ($stockMaterial)'},
      {label: "Operations", value: '${ops.length} ops · ${tools.length} tools'},
      {label: "Max Spindle", value: '${Math.round(maxRpm)} rpm'},
      {label: "Envelope", value: '${round1(envX)} × ${round1(envY)} × ${round1(envZ)} mm'}
    ];

    return Ok({
      variantId: variant.id,
      variantLabel: variant.label,
      variantSummary: variant.summary,
      kind: "machining-job",
      title: title,
      sourcePath: jobPath,
      units: units,
      valid: errors.length == 0,
      errors: errors,
      warnings: warnings,
      summaryMetrics: metrics,
      anchor: transformPoint(anchorPose, 0.0, 0.0, 0.0),
      stockBox: stockBox,
      segments: segments,
      markers: markers
    });
  }

  // ==================== 2. Print Job (3D Printer) ====================

  static function evaluatePrintJob(root:Block, variant:EmbeddedVariantEntry, jobPath:String,
      assembly:EvaluatedAssembly):Result<OverlayPayload, String> {
    final title = rootLabel(root, variant.label);
    final units = optionalString(root, "units") ?? "mm";
    final unitScale = units == "in" ? 25.4 : 1.0;

    var buildSurfacePort:Null<String> = null;
    var gantryOcc:Null<String> = null;
    var bedOcc:Null<String> = null;
    final axes:Array<{name:String, joint:Null<String>, stage:Null<String>}> = [];
    var filMaterial = "pla";
    var nozzleTemp = 210.0;
    var bedTemp = 60.0;
    var nozzleDia = 0.4;
    var layerHeight = 0.2;
    var printSpeed = 60.0;
    var bedX = 350.0;
    var bedY = 350.0;
    var bedZ = 300.0;
    var bedOrigin = [0.0, 0.0, 0.0];
    final regions:Array<{
      id:String,
      label:String,
      kind:String,
      x:Float,
      y:Float,
      height:Float,
      walls:Int,
      infill:Float,
      origin:Array<Float>
    }> = [];

    for (child in root.children) {
      switch child.kind {
        case "machine":
          buildSurfacePort = optionalString(child, "build_surface_port");
          gantryOcc = optionalStringOrRef(child, "gantry_occurrence");
          bedOcc = optionalStringOrRef(child, "bed_occurrence");
        case "axis":
          if (child.labels.length == 1) {
            axes.push({
              name: child.labels[0].trim().toLowerCase(),
              joint: optionalStringOrRef(child, "joint"),
              stage: optionalStringOrRef(child, "stage")
            });
          }
        case "filament":
          filMaterial = optionalString(child, "material") ?? "pla";
          nozzleTemp = (try optionalFloat(child, "nozzle_temp", "filament")) ?? 210.0;
          bedTemp = (try optionalFloat(child, "bed_temp", "filament")) ?? 60.0;
        case "extruder":
          nozzleDia = (try optionalLengthMm(child, "nozzle_diameter", "extruder", unitScale)) ?? 0.4;
          layerHeight = (try optionalLengthMm(child, "layer_height", "extruder", unitScale)) ?? 0.2;
          printSpeed = (try optionalFloat(child, "print_speed", "extruder")) ?? 60.0;
        case "bed":
          bedX = try requireLengthMm(child, "x", "bed", unitScale);
          bedY = try requireLengthMm(child, "y", "bed", unitScale);
          bedZ = try requireLengthMm(child, "z", "bed", unitScale);
          bedOrigin = try optionalVec3Mm(child, "origin", "bed", unitScale);
        case "region":
          final rid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim()
            else 'region_${regions.length + 1}';
          final rLabel = child.labels.length > 0 ? child.labels[0].trim() : rid;
          final rKind = (optionalString(child, "kind") ?? "box").toLowerCase();
          final rx = try requireLengthMm(child, "x", 'region "$rid"', unitScale);
          final ry = try requireLengthMm(child, "y", 'region "$rid"', unitScale);
          final rh = try requireLengthMm(child, "height", 'region "$rid"', unitScale);
          final walls = Math.round((try optionalFloat(child, "walls", 'region "$rid"')) ?? 2.0);
          final infill = (try optionalFloat(child, "infill", 'region "$rid"')) ?? 20.0;
          final origin = try optionalVec3Mm(child, "origin", 'region "$rid"', unitScale);
          regions.push({
            id: rid,
            label: rLabel,
            kind: rKind,
            x: rx,
            y: ry,
            height: rh,
            walls: walls,
            infill: infill,
            origin: origin
          });
        default:
      }
    }

    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = 0.0;
    for (r in regions) {
      final x0 = r.origin[0] - r.x * 0.5;
      final x1 = r.origin[0] + r.x * 0.5;
      final y0 = r.origin[1] - r.y * 0.5;
      final y1 = r.origin[1] + r.y * 0.5;
      if (x0 < minX) minX = x0;
      if (x1 > maxX) maxX = x1;
      if (y0 < minY) minY = y0;
      if (y1 > maxY) maxY = y1;
      if (r.origin[2] + r.height > maxZ) maxZ = r.origin[2] + r.height;
    }
    if (!Math.isFinite(minX)) {
      minX = -10.0;
      maxX = 10.0;
      minY = -10.0;
      maxY = 10.0;
      maxZ = 20.0;
    }

    final spanX = maxX - minX;
    final spanY = maxY - minY;
    final centeredX = 2.0 * Math.max(Math.abs(minX - bedOrigin[0]), Math.abs(maxX - bedOrigin[0]));
    final centeredY = 2.0 * Math.max(Math.abs(minY - bedOrigin[1]), Math.abs(maxY - bedOrigin[1]));
    final envX = Math.max(spanX, centeredX);
    final envY = Math.max(spanY, centeredY);
    final envZ = Math.max(0.0, maxZ - bedOrigin[2]);

    final errors:Array<String> = [];
    final warnings:Array<String> = [];

    if (envZ > bedZ + 1e-6) {
      errors.push('Print Z height (${round1(envZ)}mm) exceeds bed build height (${round1(bedZ)}mm)');
    }

    if (buildSurfacePort != null && !portExists(assembly, buildSurfacePort)) {
      errors.push('Unknown build_surface_port "$buildSurfacePort" in assembly "${assembly.name}"');
    }
    if (gantryOcc != null && assembly.occurrence(gantryOcc) == null) {
      errors.push('Unknown gantry_occurrence "#$gantryOcc"');
    }
    if (bedOcc != null) {
      final occ = assembly.occurrence(bedOcc);
      if (occ == null) {
        errors.push('Unknown bed_occurrence "#$bedOcc"');
      } else {
        final bw = numericInput(occ.resolvedInputs.get("width"));
        final bd = numericInput(occ.resolvedInputs.get("depth"));
        if (bw != null && envX > bw + 1e-6) {
          errors.push('Print X envelope (${round1(envX)}mm) exceeds bed #$bedOcc width (${round1(bw)}mm)');
        }
        if (bd != null && envY > bd + 1e-6) {
          errors.push('Print Y envelope (${round1(envY)}mm) exceeds bed #$bedOcc depth (${round1(bd)}mm)');
        }
        if (bw != null && bedX > bw + 1e-6) {
          warnings.push('Declared bed profile (${round1(bedX)}mm) exceeds current print bed width (${round1(bw)}mm)');
        }
      }
    }

    for (axis in axes) {
      final req = switch axis.name {
        case "x": envX;
        case "y": envY;
        case "z": envZ;
        default: 0.0;
      };
      validateAxisSpan(assembly, axis.name, axis.joint, axis.stage, req, errors);
    }

    final anchorPose = resolvePortPose(assembly, buildSurfacePort) ?? BlueprintPose.identity();
    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];

    // Subtle build-plate perimeter outline at Z = 0.5mm
    final halfBedX = bedX * 0.5;
    final halfBedY = bedY * 0.5;
    segments.push({
      kind: "travel",
      label: "Build Plate Boundary",
      points: [
        transformPoint(anchorPose, bedOrigin[0] - halfBedX, bedOrigin[1] - halfBedY, 0.5),
        transformPoint(anchorPose, bedOrigin[0] + halfBedX, bedOrigin[1] - halfBedY, 0.5),
        transformPoint(anchorPose, bedOrigin[0] + halfBedX, bedOrigin[1] + halfBedY, 0.5),
        transformPoint(anchorPose, bedOrigin[0] - halfBedX, bedOrigin[1] + halfBedY, 0.5),
        transformPoint(anchorPose, bedOrigin[0] - halfBedX, bedOrigin[1] - halfBedY, 0.5)
      ]
    });

    final rawLayers = Math.round(envZ / Math.max(0.05, layerHeight));
    final totalLayers = rawLayers < 1 ? 1 : rawLayers;
    final sampledLayers = totalLayers > 16 ? 16 : totalLayers;

    for (r in regions) {
      final rx0 = r.origin[0] - r.x * 0.5;
      final rx1 = r.origin[0] + r.x * 0.5;
      final ry0 = r.origin[1] - r.y * 0.5;
      final ry1 = r.origin[1] + r.y * 0.5;
      final rz0 = r.origin[2];

      markers.push({
        id: r.id,
        label: '${r.label} (Z=0)',
        kind: "start",
        point: transformPoint(anchorPose, r.origin[0], r.origin[1], rz0),
        toolActive: true
      });
      markers.push({
        id: '${r.id}_top',
        label: '${r.label} (Top ${round1(r.height)}mm)',
        kind: "end",
        point: transformPoint(anchorPose, r.origin[0], r.origin[1], rz0 + r.height),
        toolActive: true
      });

      for (li in 0...sampledLayers) {
        final frac = sampledLayers <= 1 ? 1.0 : (li * 1.0) / ((sampledLayers - 1) * 1.0);
        final z = rz0 + Math.max(layerHeight, r.height * frac);
        final pts:Array<OverlayPoint> = [];

        if (r.kind == "cylinder") {
          final segs = 24;
          final radX = r.x * 0.5;
          final radY = r.y * 0.5;
          for (s in 0...(segs + 1)) {
            final ang = (2.0 * PI * s) / segs;
            pts.push(transformPoint(anchorPose, r.origin[0] + radX * Math.cos(ang),
              r.origin[1] + radY * Math.sin(ang), z));
          }
        } else {
          // Outer perimeter + inner wall + alternating infill pass
          pts.push(transformPoint(anchorPose, rx0, ry0, z));
          pts.push(transformPoint(anchorPose, rx1, ry0, z));
          pts.push(transformPoint(anchorPose, rx1, ry1, z));
          pts.push(transformPoint(anchorPose, rx0, ry1, z));
          pts.push(transformPoint(anchorPose, rx0, ry0, z));

          if (r.infill > 0.0 && (li % 2 == 0)) {
            final inset = Math.min(r.x, r.y) * 0.14;
            pts.push(transformPoint(anchorPose, rx0 + inset, ry0 + inset, z));
            pts.push(transformPoint(anchorPose, rx1 - inset, ry1 - inset, z));
            pts.push(transformPoint(anchorPose, rx0 + inset, ry1 - inset, z));
            pts.push(transformPoint(anchorPose, rx1 - inset, ry0 + inset, z));
          }
        }
        segments.push({kind: "deposit", label: '${r.label} Layer ${li + 1}', points: pts});
      }
    }

    final stockBox:OverlayStockBox = {
      label: regions.length > 0 ? regions[0].label : "Print Envelope",
      material: filMaterial.toUpperCase(),
      origin: transformPoint(anchorPose, minX, minY, bedOrigin[2]),
      size: {x: Math.max(1.0, maxX - minX), y: Math.max(1.0, maxY - minY), z: Math.max(1.0, envZ)}
    };

    final metrics:Array<OverlayMetric> = [
      {label: "Part Volume", value: '${round1(maxX - minX)} × ${round1(maxY - minY)} × ${round1(envZ)} mm'},
      {label: "Layers", value: '$totalLayers layers @ ${round2(layerHeight)} mm'},
      {
        label: "Material",
        value: '${filMaterial.toUpperCase()} (${Math.round(nozzleTemp)}°C / ${Math.round(bedTemp)}°C)'
      },
      {label: "Extruder", value: 'Ø${round2(nozzleDia)} mm · ${Math.round(printSpeed)} mm/s'}
    ];

    return Ok({
      variantId: variant.id,
      variantLabel: variant.label,
      variantSummary: variant.summary,
      kind: "print-job",
      title: title,
      sourcePath: jobPath,
      units: units,
      valid: errors.length == 0,
      errors: errors,
      warnings: warnings,
      summaryMetrics: metrics,
      anchor: transformPoint(anchorPose, 0.0, 0.0, 0.0),
      stockBox: stockBox,
      segments: segments,
      markers: markers
    });
  }

  // ==================== 3. Wire-Cut Job (4-Axis Foam Cutter) ====================

  static function evaluateWireCutJob(root:Block, variant:EmbeddedVariantEntry, jobPath:String,
      assembly:EvaluatedAssembly):Result<OverlayPayload, String> {
    final title = rootLabel(root, variant.label);
    final units = optionalString(root, "units") ?? "mm";
    final unitScale = units == "in" ? 25.4 : 1.0;

    var wirePort:Null<String> = null;
    var workOriginPort:Null<String> = null;
    var bowOcc:Null<String> = null;
    var tableOcc:Null<String> = null;
    final axes:Array<{name:String, joint:Null<String>, stage:Null<String>}> = [];
    var stockLabel = "Foam Blank";
    var stockMaterial = "eps-foam";
    var stockX = 300.0;
    var stockY = 120.0;
    var stockSpan = 600.0;
    var stockOrigin = [0.0, 0.0, 0.0];
    var wireDia = 0.35;
    var wireTemp = 280.0;
    var wireKerf = 1.2;
    var wireFeed = 240.0;
    final cuts:Array<{id:String, label:String,
      waypoints:Array<{id:String, left:Array<Float>, right:Array<Float>}>}> = [];

    for (child in root.children) {
      switch child.kind {
        case "machine":
          wirePort = optionalString(child, "wire_port");
          workOriginPort = optionalString(child, "work_origin_port");
          bowOcc = optionalStringOrRef(child, "bow_occurrence");
          tableOcc = optionalStringOrRef(child, "table_occurrence");
        case "axis":
          if (child.labels.length == 1) {
            axes.push({
              name: child.labels[0].trim().toLowerCase(),
              joint: optionalStringOrRef(child, "joint"),
              stage: optionalStringOrRef(child, "stage")
            });
          }
        case "stock":
          stockLabel = child.labels.length > 0 ? child.labels[0].trim() : "Foam Blank";
          stockMaterial = optionalString(child, "material") ?? "eps-foam";
          stockX = try requireLengthMm(child, "x", "stock", unitScale);
          stockY = try requireLengthMm(child, "y", "stock", unitScale);
          stockSpan = try requireLengthMm(child, "span", "stock", unitScale);
          stockOrigin = try optionalVec3Mm(child, "origin", "stock", unitScale);
        case "wire":
          wireDia = (try optionalLengthMm(child, "diameter", "wire", unitScale)) ?? 0.35;
          wireTemp = (try optionalFloat(child, "temperature", "wire")) ?? 280.0;
          wireKerf = (try optionalLengthMm(child, "kerf", "wire", unitScale)) ?? 1.2;
          wireFeed = (try optionalFloat(child, "feedrate", "wire")) ?? 240.0;
        case "cut":
          final cid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim()
            else 'cut_${cuts.length + 1}';
          final cLabel = child.labels.length > 0 ? child.labels[0].trim() : cid;
          final wps:Array<{id:String, left:Array<Float>, right:Array<Float>}> = [];
          for (wpBlock in child.children) {
            if (wpBlock.kind != "waypoint") continue;
            final wpid = wpBlock.id ?? 'wp_${wps.length + 1}';
            final left = try requireVec2Mm(wpBlock, "left", 'waypoint "$wpid"', unitScale);
            final right = try requireVec2Mm(wpBlock, "right", 'waypoint "$wpid"', unitScale);
            wps.push({id: wpid, left: left, right: right});
          }
          cuts.push({id: cid, label: cLabel, waypoints: wps});
        default:
      }
    }

    var minLX = Math.POSITIVE_INFINITY;
    var maxLX = Math.NEGATIVE_INFINITY;
    var minLY = Math.POSITIVE_INFINITY;
    var maxLY = Math.NEGATIVE_INFINITY;
    var minRU = Math.POSITIVE_INFINITY;
    var maxRU = Math.NEGATIVE_INFINITY;
    var minRV = Math.POSITIVE_INFINITY;
    var maxRV = Math.NEGATIVE_INFINITY;
    var totalWaypoints = 0;

    for (cut in cuts) {
      for (wp in cut.waypoints) {
        totalWaypoints++;
        if (wp.left[0] < minLX) minLX = wp.left[0];
        if (wp.left[0] > maxLX) maxLX = wp.left[0];
        if (wp.left[1] < minLY) minLY = wp.left[1];
        if (wp.left[1] > maxLY) maxLY = wp.left[1];
        if (wp.right[0] < minRU) minRU = wp.right[0];
        if (wp.right[0] > maxRU) maxRU = wp.right[0];
        if (wp.right[1] < minRV) minRV = wp.right[1];
        if (wp.right[1] > maxRV) maxRV = wp.right[1];
      }
    }

    final envX = Math.max(stockX, Math.isFinite(maxLX) ? maxLX - Math.min(0.0, minLX) : stockX);
    final envY = Math.max(stockY, Math.isFinite(maxLY) ? maxLY - Math.min(0.0, minLY) : stockY);
    final envU = Math.max(stockX, Math.isFinite(maxRU) ? maxRU - Math.min(0.0, minRU) : stockX);
    final envV = Math.max(stockY, Math.isFinite(maxRV) ? maxRV - Math.min(0.0, minRV) : stockY);

    final errors:Array<String> = [];
    final warnings:Array<String> = [];

    if (wirePort != null && !portExists(assembly, wirePort)) {
      errors.push('Unknown wire_port "$wirePort" in assembly "${assembly.name}"');
    }
    if (workOriginPort != null && !portExists(assembly, workOriginPort)) {
      errors.push('Unknown work_origin_port "$workOriginPort" in assembly "${assembly.name}"');
    }
    if (bowOcc != null) {
      final bow = assembly.occurrence(bowOcc);
      if (bow == null) {
        errors.push('Unknown bow_occurrence "#$bowOcc"');
      } else {
        final wireSpan = numericInput(bow.resolvedInputs.get("wireSpanMm"));
        if (wireSpan != null && stockSpan > wireSpan + 1e-6) {
          errors.push('Wire span exceeded: stock span (${round1(stockSpan)}mm) exceeds bow #$bowOcc wireSpanMm (${round1(wireSpan)}mm)');
        }
        final bowWireDia = numericInput(bow.resolvedInputs.get("wireDiameterMm"));
        if (bowWireDia != null && wireKerf < bowWireDia - 1e-6) {
          errors.push('Wire kerf (${round2(wireKerf)}mm) is narrower than bow #$bowOcc wire diameter (${round2(bowWireDia)}mm)');
        }
      }
    }
    if (tableOcc != null) {
      final table = assembly.occurrence(tableOcc);
      if (table == null) {
        errors.push('Unknown table_occurrence "#$tableOcc"');
      } else {
        final tableW = numericInput(table.resolvedInputs.get("widthMm"));
        final tableD = numericInput(table.resolvedInputs.get("depthMm"));
        final maxHoriz = Math.max(envX, envU);
        if (tableW != null && maxHoriz > tableW + 1e-6) {
          errors.push('Foam stock horizontal span (${round1(maxHoriz)}mm) exceeds table #$tableOcc widthMm (${round1(tableW)}mm)');
        }
        if (tableD != null && stockSpan > tableD + 1e-6) {
          errors.push('Foam stock span (${round1(stockSpan)}mm) exceeds table #$tableOcc depthMm (${round1(tableD)}mm)');
        }
      }
    }
    for (axis in axes) {
      final req = switch axis.name {
        case "x": envX;
        case "y": envY;
        case "u": envU;
        case "v": envV;
        default: 0.0;
      };
      validateAxisSpan(assembly, axis.name, axis.joint, axis.stage, req, errors);
    }

    // Place foam blank cleanly on top of the worktable aligned with the Y-axis hot-wire bow
    final anchorPose = resolveTableOrWorkAnchor(assembly, workOriginPort, tableOcc ?? "table");
    final halfX = stockX * 0.5;
    final halfSpan = stockSpan * 0.5;
    final ox = stockOrigin[0];
    final oy = stockOrigin[1];
    final oz = stockOrigin[2];

    final stockBox:OverlayStockBox = {
      label: stockLabel,
      material: stockMaterial,
      origin: transformPoint(anchorPose, ox - halfX, oy - halfSpan, oz),
      size: {x: stockX, y: stockSpan, z: stockY}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];

    for (cut in cuts) {
      final leftPts:Array<OverlayPoint> = [];
      final rightPts:Array<OverlayPoint> = [];
      final midPts:Array<OverlayPoint> = [];
      for (wp in cut.waypoints) {
        final lp = transformPoint(anchorPose, ox - halfX + wp.left[0], oy - halfSpan, oz + wp.left[1]);
        final rp = transformPoint(anchorPose, ox - halfX + wp.right[0], oy + halfSpan, oz + wp.right[1]);
        final mp:OverlayPoint = {x: (lp.x + rp.x) * 0.5, y: (lp.y + rp.y) * 0.5, z: (lp.z + rp.z) * 0.5};
        leftPts.push(lp);
        rightPts.push(rp);
        midPts.push(mp);
        // Ruled hot-wire line spanning left tower -> right tower at this waypoint
        segments.push({kind: "wire", label: '${cut.label} ${wp.id} wire', points: [lp, rp]});
        markers.push({id: wp.id, label: '${cut.label} ${wp.id}', kind: "wire", point: mp, toolActive: true});
      }
      if (leftPts.length >= 2) segments.push({kind: "cut", label: '${cut.label} (Left XY)', points: leftPts});
      if (rightPts.length >= 2) segments.push({kind: "cut", label: '${cut.label} (Right UV)', points: rightPts});
      if (midPts.length >= 2) segments.push({kind: "wire", label: '${cut.label} (Wire Centerline)', points: midPts});
    }

    final metrics:Array<OverlayMetric> = [
      {label: "Foam Blank", value: '${round1(stockX)} × ${round1(stockSpan)} × ${round1(stockY)} mm ($stockMaterial)'},
      {label: "4-Axis Path", value: '${cuts.length} cut · $totalWaypoints synced XY/UV waypoints'},
      {label: "Hot Wire", value: 'Ø${round2(wireDia)} mm · ${Math.round(wireTemp)}°C · kerf ${round2(wireKerf)} mm'},
      {label: "Feedrate", value: '${Math.round(wireFeed)} mm/min'}
    ];

    return Ok({
      variantId: variant.id,
      variantLabel: variant.label,
      variantSummary: variant.summary,
      kind: "wirecut-job",
      title: title,
      sourcePath: jobPath,
      units: units,
      valid: errors.length == 0,
      errors: errors,
      warnings: warnings,
      summaryMetrics: metrics,
      anchor: transformPoint(anchorPose, 0.0, 0.0, 0.0),
      stockBox: stockBox,
      segments: segments,
      markers: markers
    });
  }

  // ==================== 4. Robot Mission (6 Robotic & Workcell Machines) ====================

  static function evaluateRobotMission(root:Block, variant:EmbeddedVariantEntry, jobPath:String,
      assembly:EvaluatedAssembly):Result<OverlayPayload, String> {
    final title = rootLabel(root, variant.label);
    final units = optionalString(root, "units") ?? "mm";
    final unitScale = units == "in" ? 25.4 : 1.0;

    var toolPort:Null<String> = null;
    var workOriginPort:Null<String> = null;
    var robotOcc:Null<String> = null;
    var toolOcc:Null<String> = null;
    var tableOcc:Null<String> = null;
    final joints:Array<{name:String, joint:Null<String>, stage:Null<String>, kind:String}> = [];
    final jointsByName = Map<String, {name:String, joint:Null<String>, stage:Null<String>, kind:String}>();
    var wsLabel = "Workspace";
    var wsX = 600.0;
    var wsY = 600.0;
    var wsZ = 300.0;
    var wsMaxReach:Null<Float> = null;
    var wsOrigin = [0.0, 0.0, 0.0];
    var toolLabel = "End Effector";
    var toolMode = "gripper";
    var toolSpeed = 200.0;
    var toolMaxTorque:Null<Float> = null;
    var toolVacKpa:Null<Float> = null;
    var toolPayloadKg:Null<Float> = null;
    final steps:Array<{
      id:String,
      label:String,
      kind:String,
      pose:Null<Array<Float>>,
      targets:Array<{axis:String, value:Float}>,
      torqueNm:Null<Float>,
      toolActive:Bool
    }> = [];

    for (child in root.children) {
      switch child.kind {
        case "machine":
          toolPort = optionalString(child, "tool_port");
          workOriginPort = optionalString(child, "work_origin_port");
          robotOcc = optionalStringOrRef(child, "robot_occurrence");
          toolOcc = optionalStringOrRef(child, "tool_occurrence");
          tableOcc = optionalStringOrRef(child, "worktable_occurrence");
        case "joint", "axis":
          if (child.labels.length == 1) {
            final name = child.labels[0].trim().toLowerCase();
            final binding = {
              name: name,
              joint: optionalStringOrRef(child, "joint"),
              stage: optionalStringOrRef(child, "stage"),
              kind: (optionalString(child, "kind") ?? "prismatic").toLowerCase()
            };
            joints.push(binding);
            jointsByName.set(name, binding);
          }
        case "workspace":
          wsLabel = child.labels.length > 0 ? child.labels[0].trim() : "Workspace";
          wsX = try requireLengthMm(child, "x", "workspace", unitScale);
          wsY = try requireLengthMm(child, "y", "workspace", unitScale);
          wsZ = try requireLengthMm(child, "z", "workspace", unitScale);
          wsMaxReach = try optionalLengthMm(child, "max_reach", "workspace", unitScale);
          wsOrigin = try optionalVec3Mm(child, "origin", "workspace", unitScale);
        case "tool":
          toolLabel = child.labels.length > 0 ? child.labels[0].trim() : "End Effector";
          toolMode = (optionalString(child, "mode") ?? "gripper").toLowerCase();
          toolSpeed = (try optionalQuantity(child, "speed", "tool", "linear_velocity", 1000.0)) ?? 200.0;
          toolMaxTorque = try optionalQuantity(child, "max_torque", "tool", "torque");
          toolVacKpa = try optionalQuantity(child, "vacuum", "tool", "pressure");
          toolPayloadKg = try optionalQuantity(child, "payload", "tool", "mass");
        case "step":
          final sid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim()
            else 's${steps.length + 1}';
          final sLabel = child.labels.length > 0 ? child.labels[0].trim() : sid;
          final sKind = (optionalString(child, "kind") ?? "move").toLowerCase();
          final pose = try optionalVec3MmOrNull(child, "pose", 'step "$sid"', unitScale);
          final torque = try optionalQuantity(child, "torque", 'step "$sid"', "torque");
          final defaultActive = sKind == "weld" || sKind == "fasten" || sKind == "pick" || sKind == "tend";
          final active = optionalBool(child, "tool_active", defaultActive);
          final targets:Array<{axis:String, value:Float}> = [];
          for (sub in child.children) {
            if (sub.kind != "target" && sub.kind != "jointTarget") continue;
            if (sub.labels.length != 1) continue;
            final axisName = sub.labels[0].trim().toLowerCase();
            final binding = jointsByName.get(axisName);
            final val = binding != null && binding.kind == "revolute"
              ? (try optionalQuantity(sub, "value", 'target "$axisName"', "angle")) ?? 0.0
              : (try optionalLengthMm(sub, "value", 'target "$axisName"', unitScale)) ?? 0.0;
            targets.push({axis: axisName, value: val});
          }
          steps.push({
            id: sid,
            label: sLabel,
            kind: sKind,
            pose: pose,
            targets: targets,
            torqueNm: torque,
            toolActive: active
          });
        default:
      }
    }

    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var maxRadius = 0.0;
    var hasPose = false;

    for (s in steps) {
      final p = s.pose;
      if (p == null) continue;
      hasPose = true;
      if (p[0] < minX) minX = p[0];
      if (p[0] > maxX) maxX = p[0];
      if (p[1] < minY) minY = p[1];
      if (p[1] > maxY) maxY = p[1];
      if (p[2] < minZ) minZ = p[2];
      if (p[2] > maxZ) maxZ = p[2];
      final dx = p[0] - wsOrigin[0];
      final dy = p[1] - wsOrigin[1];
      final dz = p[2] - wsOrigin[2];
      final r = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (r > maxRadius) maxRadius = r;
    }

    final envX = hasPose ? (maxX - minX) : 0.0;
    final envY = hasPose ? (maxY - minY) : 0.0;
    final envZ = hasPose ? Math.max(0.0, maxZ - Math.min(wsOrigin[2], minZ)) : 0.0;

    final errors:Array<String> = [];
    final warnings:Array<String> = [];

    if (toolPort != null && !portExists(assembly, toolPort)) {
      errors.push('Unknown tool_port "$toolPort" in assembly "${assembly.name}"');
    }
    if (workOriginPort != null && !portExists(assembly, workOriginPort)) {
      errors.push('Unknown work_origin_port "$workOriginPort" in assembly "${assembly.name}"');
    }
    if (robotOcc != null) {
      final occ = assembly.occurrence(robotOcc);
      if (occ == null) {
        errors.push('Unknown robot_occurrence "#$robotOcc"');
      } else {
        final reach = numericInput(occ.resolvedInputs.get("reachMm"))
          ?? numericInput(occ.resolvedInputs.get("reach_mm"));
        if (reach != null && maxRadius > reach + 1e-6) {
          errors.push('Mission reach (${round1(maxRadius)}mm) exceeds robot #$robotOcc reach (${round1(reach)}mm)');
        }
        final maxPayload = numericInput(occ.resolvedInputs.get("payloadKg"));
        if (maxPayload != null && toolPayloadKg != null && toolPayloadKg > maxPayload + 1e-6) {
          errors.push('Mission payload (${round1(toolPayloadKg)}kg) exceeds robot #$robotOcc payloadKg (${round1(maxPayload)}kg)');
        }
      }
    }
    if (toolOcc != null) {
      final occ = assembly.occurrence(toolOcc);
      if (occ == null) {
        errors.push('Unknown tool_occurrence "#$toolOcc"');
      } else {
        final maxTorque = numericInput(occ.resolvedInputs.get("maxTorqueNm"));
        if (maxTorque != null) {
          if (toolMaxTorque != null && toolMaxTorque > maxTorque + 1e-6) {
            errors.push('Tool max_torque (${round2(toolMaxTorque)}Nm) exceeds #$toolOcc maxTorqueNm (${round2(maxTorque)}Nm)');
          }
          for (s in steps) {
            if (s.torqueNm != null && s.torqueNm > maxTorque + 1e-6) {
              errors.push('Step "${s.id}" torque (${round2(s.torqueNm)}Nm) exceeds #$toolOcc maxTorqueNm (${round2(maxTorque)}Nm)');
            }
          }
        }
        final maxVac = numericInput(occ.resolvedInputs.get("vacuumKpa"));
        if (maxVac != null && toolVacKpa != null && toolVacKpa > maxVac + 1e-6) {
          errors.push('Tool vacuum (${round1(toolVacKpa)}kPa) exceeds #$toolOcc vacuumKpa (${round1(maxVac)}kPa)');
        }
      }
    }
    if (tableOcc != null) {
      final occ = assembly.occurrence(tableOcc);
      if (occ == null) {
        errors.push('Unknown worktable_occurrence "#$tableOcc"');
      } else {
        final tw = numericInput(occ.resolvedInputs.get("widthMm")) ?? numericInput(occ.resolvedInputs.get("width"));
        final td = numericInput(occ.resolvedInputs.get("depthMm")) ?? numericInput(occ.resolvedInputs.get("depth"));
        if (tw != null && envX > tw + 1e-6) {
          errors.push('Mission X envelope (${round1(envX)}mm) exceeds worktable #$tableOcc width (${round1(tw)}mm)');
        }
        if (td != null && envY > td + 1e-6) {
          errors.push('Mission Y envelope (${round1(envY)}mm) exceeds worktable #$tableOcc depth (${round1(td)}mm)');
        }
      }
    }

    for (binding in joints) {
      var jointMin:Null<Float> = null;
      var jointMax:Null<Float> = null;
      var stageTravel:Null<Float> = null;
      if (binding.joint != null) {
        final jid = binding.joint;
        final mate = assembly.mates.find(m -> m.id == jid || m.label == jid);
        if (mate == null) {
          errors.push('Joint "${binding.name}" references unknown joint "#$jid"');
        } else if (mate.hasLimits() && mate.min != null && mate.max != null) {
          jointMin = mate.min;
          jointMax = mate.max;
        }
      }
      if (binding.stage != null) {
        final sid = binding.stage;
        final occ = assembly.occurrence(sid);
        if (occ == null) {
          errors.push('Joint "${binding.name}" references unknown stage "#$sid"');
        } else {
          stageTravel = numericInput(occ.resolvedInputs.get("travel"));
        }
      }
      var lo = Math.POSITIVE_INFINITY;
      var hi = Math.NEGATIVE_INFINITY;
      var hasExplicit = false;
      for (s in steps) {
        for (t in s.targets) {
          if (t.axis != binding.name) continue;
          hasExplicit = true;
          if (t.value < lo) lo = t.value;
          if (t.value > hi) hi = t.value;
          if (jointMin != null && jointMax != null && (t.value < jointMin - 1e-6 || t.value > jointMax + 1e-6)) {
            errors.push('Joint "${binding.name}" limit exceeded at step "${s.id}" (${round1(t.value)} outside [${round1(jointMin)}, ${round1(jointMax)}])');
          }
        }
      }
      if (!hasExplicit && binding.kind == "prismatic" && hasPose) {
        switch binding.name {
          case "x":
            lo = minX;
            hi = maxX;
          case "y":
            lo = minY;
            hi = maxY;
          case "z":
            lo = minZ;
            hi = maxZ;
          default:
        }
        if (jointMin != null && jointMax != null && lo <= hi
          && (lo < jointMin - 1e-6 || hi > jointMax + 1e-6)) {
          errors.push('Axis "${binding.name}" pose range [${round1(lo)}, ${round1(hi)}]mm outside joint limits [${round1(jointMin)}, ${round1(jointMax)}]mm');
        }
      }
      final reqSpan = lo <= hi ? (hi - lo) : 0.0;
      final availSpan:Null<Float> = if (jointMin != null && jointMax != null && stageTravel != null) {
        Math.min(jointMax - jointMin, stageTravel);
      } else if (jointMin != null && jointMax != null) {
        jointMax - jointMin;
      } else {
        stageTravel;
      };
      if (availSpan != null && reqSpan > availSpan + 1e-6) {
        errors.push('Joint "${binding.name}" travel envelope exceeded: requires ${round1(reqSpan)}mm, provides ${round1(availSpan)}mm');
      }
    }

    // Anchor: for gantry-picker ("base"), elevate to frame.top_center so pick/place sits cleanly in gantry envelope
    final anchorPose = resolveTableOrWorkAnchor(assembly, workOriginPort, "frame");
    final boxMinZ = hasPose && minZ < wsOrigin[2] ? minZ : wsOrigin[2];
    final boxHeight = Math.max(wsZ, hasPose ? (maxZ - boxMinZ) : wsZ);
    final stockBox:OverlayStockBox = {
      label: wsLabel,
      material: toolMode,
      origin: transformPoint(anchorPose, wsOrigin[0] - wsX * 0.5, wsOrigin[1] - wsY * 0.5, boxMinZ),
      size: {x: wsX, y: wsY, z: boxHeight}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    var prevPt:Null<OverlayPoint> = null;

    for (s in steps) {
      final p = s.pose;
      if (p == null) continue;
      final wp = transformPoint(anchorPose, p[0], p[1], p[2]);
      markers.push({id: s.id, label: s.label, kind: s.kind, point: wp, toolActive: s.toolActive});
      if (prevPt != null) {
        final segKind = switch s.kind {
          case "weld": "weld";
          case "fasten": "cut";
          case "pick", "place", "tend": "deposit";
          case "home": "rapid";
          default: "travel";
        };
        segments.push({kind: segKind, label: s.label, points: [prevPt, wp]});
      }
      prevPt = wp;
    }

    var activeSteps = 0;
    for (s in steps) {
      if (s.toolActive) activeSteps++;
    }
    final metrics:Array<OverlayMetric> = [
      {label: "Workspace", value: '${round1(wsX)} × ${round1(wsY)} × ${round1(wsZ)} mm'},
      {label: "Mission", value: '${steps.length} steps ($activeSteps active · $toolMode)'},
      {label: "Tool", value: '$toolLabel @ ${Math.round(toolSpeed)} mm/s'}
    ];
    if (wsMaxReach != null) {
      metrics.push({label: "Reach", value: '${round1(maxRadius)} / ${round1(wsMaxReach)} mm'});
    } else {
      metrics.push({label: "Path Span", value: '${round1(envX)} × ${round1(envY)} × ${round1(envZ)} mm'});
    }

    return Ok({
      variantId: variant.id,
      variantLabel: variant.label,
      variantSummary: variant.summary,
      kind: "robot-mission",
      title: title,
      sourcePath: jobPath,
      units: units,
      valid: errors.length == 0,
      errors: errors,
      warnings: warnings,
      summaryMetrics: metrics,
      anchor: transformPoint(anchorPose, 0.0, 0.0, 0.0),
      stockBox: stockBox,
      segments: segments,
      markers: markers
    });
  }

  // ==================== 5. Press-Brake Job ====================

  static function evaluatePressBrakeJob(root:Block, variant:EmbeddedVariantEntry, jobPath:String,
      assembly:EvaluatedAssembly):Result<OverlayPayload, String> {
    final title = rootLabel(root, variant.label);
    final units = optionalString(root, "units") ?? "mm";
    final unitScale = units == "in" ? 25.4 : 1.0;

    var diePort:Null<String> = null;
    var backgaugePort:Null<String> = null;
    var ramOcc:Null<String> = null;
    final axes:Array<{name:String, joint:Null<String>, stage:Null<String>}> = [];
    var sheetLabel = "Sheet Blank";
    var sheetMat = "steel.mild";
    var sheetT = 2.0;
    var sheetW = 800.0;
    var sheetL = 220.0;
    var sheetUts = 420.0;
    final bends:Array<{
      id:String,
      label:String,
      angleDeg:Float,
      bendLengthMm:Float,
      vDieOpeningMm:Float,
      backgaugeXMm:Float,
      backgaugeRMm:Float,
      ramStrokeMm:Float,
      tonnageT:Float
    }> = [];

    for (child in root.children) {
      switch child.kind {
        case "machine":
          diePort = optionalString(child, "die_port");
          backgaugePort = optionalString(child, "backgauge_port");
          ramOcc = optionalStringOrRef(child, "ram_occurrence");
        case "axis":
          if (child.labels.length == 1) {
            axes.push({
              name: child.labels[0].trim().toLowerCase(),
              joint: optionalStringOrRef(child, "joint"),
              stage: optionalStringOrRef(child, "stage")
            });
          }
        case "sheet":
          sheetLabel = child.labels.length > 0 ? child.labels[0].trim() : "Sheet Blank";
          sheetMat = optionalString(child, "material") ?? "steel.mild";
          sheetT = try requireLengthMm(child, "thickness", "sheet", unitScale);
          sheetW = try requireLengthMm(child, "width", "sheet", unitScale);
          sheetL = try requireLengthMm(child, "length", "sheet", unitScale);
          sheetUts = (try optionalQuantity(child, "tensile_mpa", "sheet", "pressure", 0.001)) ?? 420.0;
        case "bend":
          final bid = if (child.id != null) child.id else if (child.labels.length > 0) child.labels[0].trim()
            else 'bend_${bends.length + 1}';
          final bLabel = child.labels.length > 0 ? child.labels[0].trim() : bid;
          final angleDeg = (try optionalQuantity(child, "angle", 'bend "$bid"', "angle")) ?? 90.0;
          final bLen = (try optionalLengthMm(child, "bend_length", 'bend "$bid"', unitScale)) ?? sheetW;
          final vDie = (try optionalLengthMm(child, "v_die_opening", 'bend "$bid"', unitScale)) ?? 16.0;
          final bgX = (try optionalLengthMm(child, "backgauge_x", 'bend "$bid"', unitScale)) ?? 50.0;
          final bgR = (try optionalLengthMm(child, "backgauge_r", 'bend "$bid"', unitScale)) ?? 0.0;
          final stroke = (try optionalLengthMm(child, "ram_stroke", 'bend "$bid"', unitScale))
            ?? (vDie * 0.5 + sheetT + 25.0);
          final forceKn = (AIR_BEND_FACTOR * sheetUts * bLen * sheetT * sheetT) / (1000.0 * Math.max(0.1, vDie));
          final tonnageT = forceKn / KN_PER_TONNE;
          bends.push({
            id: bid,
            label: bLabel,
            angleDeg: angleDeg,
            bendLengthMm: bLen,
            vDieOpeningMm: vDie,
            backgaugeXMm: bgX,
            backgaugeRMm: bgR,
            ramStrokeMm: stroke,
            tonnageT: tonnageT
          });
        default:
      }
    }

    var maxTonnage = 0.0;
    var maxStroke = 0.0;
    var maxBendLen = sheetW;
    for (b in bends) {
      if (b.tonnageT > maxTonnage) maxTonnage = b.tonnageT;
      if (b.ramStrokeMm > maxStroke) maxStroke = b.ramStrokeMm;
      if (b.bendLengthMm > maxBendLen) maxBendLen = b.bendLengthMm;
    }

    final errors:Array<String> = [];
    final warnings:Array<String> = [];

    if (diePort != null && !portExists(assembly, diePort)) {
      errors.push('Unknown die_port "$diePort" in assembly "${assembly.name}"');
    }
    if (backgaugePort != null && !portExists(assembly, backgaugePort)) {
      errors.push('Unknown backgauge_port "$backgaugePort" in assembly "${assembly.name}"');
    }
    if (ramOcc != null) {
      final occ = assembly.occurrence(ramOcc);
      if (occ == null) {
        errors.push('Unknown ram_occurrence "#$ramOcc"');
      } else {
        final bedWidth = numericInput(occ.resolvedInputs.get("bendWidthMm"));
        if (bedWidth != null && maxBendLen > bedWidth + 1e-6) {
          errors.push('Sheet bend length (${round1(maxBendLen)}mm) exceeds press #$ramOcc bendWidthMm (${round1(bedWidth)}mm)');
        }
        final capTonnage = numericInput(occ.resolvedInputs.get("tonnageT"));
        if (capTonnage != null && maxTonnage > capTonnage + 1e-6) {
          errors.push('Required bending tonnage (${round2(maxTonnage)}t) exceeds press #$ramOcc capacity (${round1(capTonnage)}t)');
        }
        final capStroke = numericInput(occ.resolvedInputs.get("strokeMm"));
        if (capStroke != null && maxStroke > capStroke + 1e-6) {
          errors.push('Required ram stroke (${round1(maxStroke)}mm) exceeds press #$ramOcc strokeMm (${round1(capStroke)}mm)');
        }
      }
    }

    for (axis in axes) {
      var minVal = Math.POSITIVE_INFINITY;
      var maxVal = Math.NEGATIVE_INFINITY;
      for (b in bends) {
        final v = switch axis.name {
          case "x": b.backgaugeXMm;
          case "r": b.backgaugeRMm;
          case "ram": b.ramStrokeMm;
          default: 0.0;
        };
        if (v < minVal) minVal = v;
        if (v > maxVal) maxVal = v;
      }
      final span = minVal <= maxVal ? (maxVal - minVal) : 0.0;
      validateAxisSpan(assembly, axis.name, axis.joint, axis.stage, span, errors);
    }

    final anchorPose = resolvePortPose(assembly, diePort) ?? BlueprintPose.identity();
    final halfW = sheetW * 0.5;
    final frontExt = bends.length > 0 ? Math.max(40.0, sheetL - bends[0].backgaugeXMm) : sheetL * 0.5;

    final stockBox:OverlayStockBox = {
      label: sheetLabel,
      material: sheetMat,
      origin: transformPoint(anchorPose, -halfW, -frontExt, 0.0),
      size: {x: sheetW, y: sheetL, z: Math.max(sheetT, 4.0)}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];

    for (bIdx in 0...bends.length) {
      final b = bends[bIdx];
      final hLen = b.bendLengthMm * 0.5;
      final yOff = bIdx == 0 ? 0.0 : -(b.backgaugeXMm - bends[0].backgaugeXMm);
      final halfV = b.vDieOpeningMm * 0.5;
      final zBase = sheetT + 2.0;

      // Primary bend line across the V-die
      segments.push({
        kind: "bend",
        label: b.label,
        points: [
          transformPoint(anchorPose, -hLen, yOff, zBase),
          transformPoint(anchorPose, hLen, yOff, zBase)
        ]
      });

      // V-die opening envelope lines on +/-Y edges of bend line
      segments.push({
        kind: "wire",
        label: '${b.label} V-die front',
        points: [
          transformPoint(anchorPose, -hLen, yOff - halfV, 0.0),
          transformPoint(anchorPose, hLen, yOff - halfV, 0.0)
        ]
      });
      segments.push({
        kind: "wire",
        label: '${b.label} V-die rear',
        points: [
          transformPoint(anchorPose, -hLen, yOff + halfV, 0.0),
          transformPoint(anchorPose, hLen, yOff + halfV, 0.0)
        ]
      });

      // Ram stroke approach + forming plunge
      segments.push({
        kind: "rapid",
        label: '${b.label} ram approach',
        points: [
          transformPoint(anchorPose, 0.0, yOff, zBase + b.ramStrokeMm),
          transformPoint(anchorPose, 0.0, yOff, zBase + 15.0)
        ]
      });
      segments.push({
        kind: "bend",
        label: '${b.label} ram stroke',
        points: [
          transformPoint(anchorPose, 0.0, yOff, zBase + 15.0),
          transformPoint(anchorPose, 0.0, yOff, zBase)
        ]
      });

      // Backgauge stop target line at +backgauge_x
      segments.push({
        kind: "travel",
        label: '${b.label} backgauge stop',
        points: [
          transformPoint(anchorPose, -hLen * 0.6, yOff + b.backgaugeXMm, zBase + b.backgaugeRMm),
          transformPoint(anchorPose, hLen * 0.6, yOff + b.backgaugeXMm, zBase + b.backgaugeRMm)
        ]
      });

      // Folded flange preview at bend angle
      final flangeH = Math.min(60.0, b.backgaugeXMm);
      final rad = (b.angleDeg * PI) / 180.0;
      final fdy = Math.cos(rad) * flangeH;
      final fdz = Math.sin(rad) * flangeH;
      segments.push({
        kind: "deposit",
        label: '${b.label} formed flange',
        points: [
          transformPoint(anchorPose, -hLen, yOff, zBase),
          transformPoint(anchorPose, -hLen, yOff - fdy, zBase + fdz),
          transformPoint(anchorPose, hLen, yOff - fdy, zBase + fdz),
          transformPoint(anchorPose, hLen, yOff, zBase)
        ]
      });

      markers.push({
        id: b.id,
        label: '${b.label} (${round2(b.tonnageT)}t)',
        kind: "bend",
        point: transformPoint(anchorPose, 0.0, yOff, zBase),
        toolActive: true
      });
    }

    final metrics:Array<OverlayMetric> = [
      {label: "Sheet Blank", value: '${round1(sheetW)} × ${round1(sheetL)} × ${round1(sheetT)} mm ($sheetMat)'},
      {label: "Bend Sequence", value: '${bends.length} bends · max length ${round1(maxBendLen)} mm'},
      {label: "Peak Tonnage", value: '${round2(maxTonnage)} t (UTS ${Math.round(sheetUts)} MPa)'},
      {label: "Ram Stroke", value: '${round1(maxStroke)} mm'}
    ];

    return Ok({
      variantId: variant.id,
      variantLabel: variant.label,
      variantSummary: variant.summary,
      kind: "press-brake-job",
      title: title,
      sourcePath: jobPath,
      units: units,
      valid: errors.length == 0,
      errors: errors,
      warnings: warnings,
      summaryMetrics: metrics,
      anchor: transformPoint(anchorPose, 0.0, 0.0, 0.0),
      stockBox: stockBox,
      segments: segments,
      markers: markers
    });
  }

  // ==================== Shared Helpers ====================

  static function validateAxisSpan(assembly:EvaluatedAssembly, axisName:String, jointId:Null<String>,
      stageId:Null<String>, requiredMm:Float, errors:Array<String>):Void {
    var jointSpan:Null<Float> = null;
    var stageTravel:Null<Float> = null;
    final sources:Array<String> = [];

    if (jointId != null) {
      final mate = assembly.mates.find(m -> m.id == jointId || m.label == jointId);
      if (mate == null) {
        errors.push('Axis "$axisName" references unknown joint "#$jointId"');
      } else if (mate.hasLimits() && mate.min != null && mate.max != null) {
        final span = mate.max - mate.min;
        jointSpan = span;
        sources.push('joint #$jointId span=${round1(span)}mm');
      }
    }
    if (stageId != null) {
      final occ = assembly.occurrence(stageId);
      if (occ == null) {
        errors.push('Axis "$axisName" references unknown stage "#$stageId"');
      } else {
        final travelKey = switch axisName {
          case "x": occ.resolvedInputs.exists("spanX") ? "spanX" : "travel";
          case "y": occ.resolvedInputs.exists("spanY") ? "spanY" : "travel";
          default: "travel";
        };
        final travel = numericInput(occ.resolvedInputs.get(travelKey));
        if (travel != null) {
          stageTravel = travel;
          sources.push('stage #$stageId $travelKey=${round1(travel)}mm');
        }
      }
    }

    final available:Null<Float> = if (jointSpan != null && stageTravel != null) {
      Math.min(jointSpan, stageTravel);
    } else {
      jointSpan ?? stageTravel;
    };
    if (available != null && requiredMm > available + 1e-6) {
      errors.push('Axis "$axisName" travel envelope exceeded: job requires ${round1(requiredMm)}mm, assembly provides ${round1(available)}mm (${sources.join(", ")})');
    }
  }

  static function resolveTableOrWorkAnchor(assembly:EvaluatedAssembly, portRef:Null<String>,
      surfaceOccId:String):BlueprintPose {
    // When work_origin_port points to a floor-level datum ("base" / "floor_mount"), elevate to
    // the table/frame top surface so the 3D job overlay sits directly on the physical work surface.
    if (portRef == "base" || portRef == "floor_mount") {
      final surfaceOcc = assembly.occurrence(surfaceOccId);
      if (surfaceOcc != null && surfaceOcc.blueprint != null) {
        final topPort = surfaceOcc.blueprint.port("top_surface") ?? surfaceOcc.blueprint.port("top_center");
        if (topPort != null) {
          if (topPort.anchor is DatumFrame(localPose)) {
            return surfaceOcc.pose.compose(localPose);
          }
        }
      }
    }
    return resolvePortPose(assembly, portRef) ?? BlueprintPose.identity();
  }

  static function resolvePortPose(assembly:EvaluatedAssembly, portRef:Null<String>):Null<BlueprintPose> {
    if (portRef == null || portRef.trim() == "") return null;
    final clean = portRef.trim();
    for (p in assembly.ports) {
      final resolved = p.resolved;
      if (p.name == clean && resolved != null) {
        if (resolved.anchor is DatumFrame(pose)) {
          return pose;
        }
      }
    }
    final split = clean.splitOnce(".");
    if (split == null) return null;
    final occ = assembly.occurrence(split.before.trim());
    if (occ == null || occ.blueprint == null) return null;
    final childPort = occ.blueprint.port(split.after.trim());
    if (childPort != null) {
      if (childPort.anchor is DatumFrame(localPose)) {
        return occ.pose.compose(localPose);
      }
    }
    return null;
  }

  static function portExists(assembly:EvaluatedAssembly, portRef:String):Bool {
    if (assembly.ports.exists(p -> p.name == portRef)) return true;
    final split = portRef.splitOnce(".");
    if (split == null) return false;
    final occ = assembly.occurrence(split.before.trim());
    if (occ == null) return false;
    return occ.blueprint?.port(split.after.trim()) != null;
  }

  static function transformPoint(pose:BlueprintPose, lx:Float, ly:Float, lz:Float):OverlayPoint {
    return {
      x: pose.ox + pose.xx * lx + pose.yx * ly + pose.zx * lz,
      y: pose.oy + pose.xy * lx + pose.yy * ly + pose.zy * lz,
      z: pose.oz + pose.xz * lx + pose.yz * ly + pose.zz * lz
    };
  }

  static function encodePayload(p:OverlayPayload):JsonValue {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;

    function expand(pt:OverlayPoint):Void {
      if (!Math.isFinite(pt.x) || !Math.isFinite(pt.y) || !Math.isFinite(pt.z)) return;
      if (pt.x < minX) minX = pt.x;
      if (pt.x > maxX) maxX = pt.x;
      if (pt.y < minY) minY = pt.y;
      if (pt.y > maxY) maxY = pt.y;
      if (pt.z < minZ) minZ = pt.z;
      if (pt.z > maxZ) maxZ = pt.z;
    }

    if (p.stockBox != null) {
      expand(p.stockBox.origin);
      expand({
        x: p.stockBox.origin.x + p.stockBox.size.x,
        y: p.stockBox.origin.y + p.stockBox.size.y,
        z: p.stockBox.origin.z + p.stockBox.size.z
      });
    }
    for (seg in p.segments) {
      for (pt in seg.points) expand(pt);
    }
    for (mk in p.markers) expand(mk.point);
    if (!Math.isFinite(minX)) {
      minX = p.anchor.x;
      minY = p.anchor.y;
      minZ = p.anchor.z;
      maxX = p.anchor.x;
      maxY = p.anchor.y;
      maxZ = p.anchor.z;
    }

    final stockJson:JsonValue = if (p.stockBox == null) {
      Null;
    } else {
      final sb = p.stockBox;
      obj([
        JsonField("label", Text(sb.label)),
        JsonField("material", Text(sb.material)),
        JsonField("origin", pointJson(sb.origin)),
        JsonField("size", pointJson(sb.size))
      ]);
    };

    return obj([
      JsonField("variantId", Text(p.variantId)),
      JsonField("variantLabel", Text(p.variantLabel)),
      JsonField("variantSummary", Text(p.variantSummary)),
      JsonField("kind", Text(p.kind)),
      JsonField("title", Text(p.title)),
      JsonField("sourcePath", Text(p.sourcePath)),
      JsonField("units", Text(p.units)),
      JsonField("valid", Bool(p.valid)),
      JsonField("errors", List([for (e in p.errors) Text(e)])),
      JsonField("warnings", List([for (w in p.warnings) Text(w)])),
      JsonField("summaryMetrics", List([
        for (m in p.summaryMetrics) obj([
          JsonField("label", Text(m.label)),
          JsonField("value", Text(m.value))
        ])
      ])),
      JsonField("anchor", pointJson(p.anchor)),
      JsonField("stockBox", stockJson),
      JsonField("segments", List([
        for (s in p.segments) obj([
          JsonField("kind", Text(s.kind)),
          JsonField("label", Text(s.label)),
          JsonField("points", List([for (pt in s.points) pointJson(pt)]))
        ])
      ])),
      JsonField("markers", List([
        for (mk in p.markers) obj([
          JsonField("id", Text(mk.id)),
          JsonField("label", Text(mk.label)),
          JsonField("kind", Text(mk.kind)),
          JsonField("point", pointJson(mk.point)),
          JsonField("toolActive", Bool(mk.toolActive))
        ])
      ])),
      JsonField("segmentCount", Integer(Int64.ofInt(p.segments.length))),
      JsonField("bounds", obj([
        JsonField("min", List([numJson(minX), numJson(minY), numJson(minZ)])),
        JsonField("max", List([numJson(maxX), numJson(maxY), numJson(maxZ)]))
      ]))
    ]);
  }

  static function pointJson(pt:OverlayPoint):JsonValue {
    return List([numJson(pt.x), numJson(pt.y), numJson(pt.z)]);
  }

  static function numericInput(val:Null<Value>):Null<Float> {
    if (val == null) return null;
    return switch val {
      case Number(n, _): Math.isFinite(n) ? n : null;
      default: null;
    };
  }

  static function rootLabel(root:Block, fallback:String):String {
    if (root.labels.length > 0 && root.labels[0].trim() != "") return root.labels[0].trim();
    return fallback;
  }

  static function evalExpr(expr:Expression):Result<Value, String> {
    final eval = Evaluator(ComponentAssembly.context(), ["v" => expr]);
    return eval.resolve("v").mapErr(e -> '$e');
  }

  static function optionalString(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function optionalStringOrRef(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      case Reference(id) if (id.trim() != ""): id.trim();
      default: null;
    };
  }

  static function optionalBool(block:Block, name:String, defaultValue:Bool):Bool {
    final field = block.field(name);
    if (field == null) return defaultValue;
    return switch field.expression {
      case Boolean(b): b;
      default: defaultValue;
    };
  }

  static function requireFloat(block:Block, name:String, owner:String):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): Ok(n);
      default: Err('$owner.$name must evaluate to a finite number');
    };
  }

  static function optionalFloat(block:Block, name:String, owner:String):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): Ok((n:Null<Float>));
      default: Err('$owner.$name must evaluate to a finite number');
    };
  }

  static function requireLengthMm(block:Block, name:String, owner:String, bareScale:Float):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required length "$name"');
    return exprToLengthMm(field.expression, '$owner.$name', bareScale);
  }

  static function optionalLengthMm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return exprToLengthMm(field.expression, '$owner.$name', bareScale).map(v -> (v:Null<Float>));
  }

  static function requireVec2Mm(block:Block, name:String, owner:String, bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required 2D vector "$name"');
    return switch field.expression {
      case Items(values) if (values.length == 2):
        final out:Array<Float> = [];
        for (i in 0...2) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 2-element vector [a, b]');
    };
  }

  static function optionalVec3Mm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok([0.0, 0.0, 0.0]);
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  static function optionalVec3MmOrNull(block:Block, name:String, owner:String,
      bareScale:Float):Result<Null<Array<Float>>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  static function exprToLengthMm(expr:Expression, label:String, bareScale:Float):Result<Float, String> {
    final val = try evalExpr(expr).mapErr(e -> '$label: $e');
    return switch val {
      case Number(n, "length") if (Math.isFinite(n)): Ok(n);
      case Number(n, "") if (Math.isFinite(n)): Ok(n * bareScale);
      default: Err('$label must evaluate to a length quantity or number');
    };
  }

  static function optionalQuantity(block:Block, name:String, owner:String, dimension:String,
      dimScale:Float = 1.0):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, dim) if (dim == dimension && Math.isFinite(n)): Ok((n * dimScale:Null<Float>));
      case Number(n, "") if (Math.isFinite(n)): Ok((n:Null<Float>));
      default: Err('$owner.$name must evaluate to a $dimension quantity or number');
    };
  }

  static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  static function numJson(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v.roundTo(3) : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }

  static function round1(v:Float):Float return v.roundTo(1);

  static function round2(v:Float):Float return v.roundTo(2);
}
