package machines.web;

import componentkit.Blueprint.BlueprintPose;
import componentkit.extensions.CamPostProcessor;
import componentkit.extensions.DocumentKindContribution;
import componentkit.extensions.ExtensionCapability;
import componentkit.extensions.JobDocumentCatalog;
import componentkit.extensions.MachiningJobExtension.MachiningJobAttachment;
import componentkit.extensions.MissionJobExtension.MissionJobAttachment;
import componentkit.extensions.PressBrakeJobExtension.PressBrakeJobAttachment;
import componentkit.extensions.PrintJobExtension.PrintJobAttachment;
import componentkit.extensions.WireCutJobExtension.WireCutJobAttachment;
import machines.web.MachineCatalog.EmbeddedVariantEntry;
import machines.web.MachineCatalog.MachineCatalogEntry;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.Int64;
import std.document.Document;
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

private typedef OverlayBuildContext = {
  final variant:EmbeddedVariantEntry;
  final jobPath:String;
  final assembly:EvaluatedAssembly;
  final valid:Bool;
  final errors:Array<String>;
  final defaultCamFormat:Null<String>;
  final defaultCamExtension:Null<String>;
}

private typedef OverlayBuildResult = {
  final kind:String;
  final title:String;
  final units:String;
  final anchorPose:BlueprintPose;
  final stockBox:OverlayStockBox;
  final segments:Array<OverlaySegment>;
  final markers:Array<OverlayMarker>;
  final metrics:Array<OverlayMetric>;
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
  final defaultCamFormat:Null<String>;
  final defaultCamExtension:Null<String>;
}

private typedef ResolvedJobDocument = {
  final variant:EmbeddedVariantEntry;
  final jobPath:String;
  final source:String;
  final contribution:DocumentKindContribution;
}

/**
 * Pure-data Wasm-GC 3D preview overlay generator for declarative `.job.hxon` project variants.
 *
 * Delegates 100% of `.job.hxon` parsing, schema checks, and live assembly envelope validation to
 * `componentkit.extensions.JobDocumentCatalog` (the exact same single source of truth used by
 * Desktop, Headless CLI, and MCP) and converts the resulting typed `*JobAttachment` structs into
 * world-space 3D polylines, stock envelopes, waypoint markers, and process metrics.
 */
class JobOverlayEvaluator {
  static inline final PI = 3.141592653589793;

  /**
   * Validate and build a live-assembly-checked `ExtensionCapability` attachment for `variantId`
   * suitable for shop-floor CAM post-processing (`CamPostProcessor.post`). Refuses out-of-envelope
   * jobs cleanly, matching Desktop and CLI behavior.
   */
  public static function buildValidatedAttachment(entry:MachineCatalogEntry, assembly:EvaluatedAssembly,
      variantId:Null<String>):Result<{
        variant:EmbeddedVariantEntry,
        payload:ExtensionCapability
      }, String> {
    final resolved = try resolveJobDocument(entry, variantId);
    if (resolved == null) {
      return Err('Machine "${entry.id}" has no attached .job.hxon document for variant "${variantId ?? "assembly"}"');
    }
    final payload = try resolved.contribution.buildAttachmentPayload(resolved.jobPath, resolved.source, assembly);
    if (payload == null) {
      return Err('Document kind "${resolved.contribution.kind()}" does not produce an exportable CAM attachment');
    }
    return Ok({variant: resolved.variant, payload: payload});
  }

  /** Evaluate the attached `.job.hxon` for `variantId` on `entry` + `assembly`, or return `null` for bare assembly. */
  public static function evaluate(entry:MachineCatalogEntry, assembly:EvaluatedAssembly,
      variantId:Null<String>):Result<Null<JsonValue>, String> {
    final resolved = try resolveJobDocument(entry, variantId);
    if (resolved == null) return Ok(null);

    final checkRes = try resolved.contribution.validateAttachment(resolved.jobPath, resolved.source, assembly);
    final errors = checkRes.errors.copy();
    final valid = checkRes.valid && errors.length == 0;

    // Build typed attachment standalone so out-of-envelope jobs still render their 3D preview + diagnostics.
    final payload = switch resolved.contribution.buildAttachmentPayload(resolved.jobPath, resolved.source, null) {
      case Ok(cap): cap;
      case Err(err):
        if (!errors.contains(err)) errors.push(err);
        null;
    };

    if (payload == null) {
      return Ok(encodePayload({
        variantId: resolved.variant.id,
        variantLabel: resolved.variant.label,
        variantSummary: resolved.variant.summary,
        kind: resolved.contribution.kind(),
        title: resolved.variant.label,
        sourcePath: resolved.jobPath,
        units: "mm",
        valid: false,
        errors: errors,
        warnings: [],
        summaryMetrics: [],
        anchor: {x: 0.0, y: 0.0, z: 0.0},
        stockBox: null,
        segments: [],
        markers: [],
        defaultCamFormat: null,
        defaultCamExtension: null
      }));
    }

    final defaultFmt = CamPostProcessor.defaultFormat(payload);
    final ctx:OverlayBuildContext = {
      variant: resolved.variant,
      jobPath: resolved.jobPath,
      assembly: assembly,
      valid: valid,
      errors: errors,
      defaultCamFormat: defaultFmt,
      defaultCamExtension: defaultFmt == null ? null : CamPostProcessor.extensionForFormat(defaultFmt)
    };

    final overlay = if (payload is MachiningJobAttachment) {
      buildMachiningOverlay(payload, ctx);
    } else if (payload is PrintJobAttachment) {
      buildPrintOverlay(payload, ctx);
    } else if (payload is WireCutJobAttachment) {
      buildWireCutOverlay(payload, ctx);
    } else if (payload is MissionJobAttachment) {
      buildMissionOverlay(payload, ctx);
    } else if (payload is PressBrakeJobAttachment) {
      buildPressBrakeOverlay(payload, ctx);
    } else {
      return Err('Unsupported job attachment kind "${resolved.contribution.kind()}" in "${resolved.jobPath}"');
    };
    return Ok(encodePayload(overlay));
  }

  static function resolveJobDocument(entry:MachineCatalogEntry,
      variantId:Null<String>):Result<Null<ResolvedJobDocument>, String> {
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

    final rootKind = switch Document.parse(source) {
      case Ok(doc) if (doc.roots.length == 1): doc.roots[0].kind;
      case Ok(_): return Err('Expected one root block in "$jobPath"');
      case Err(e): return Err(e.describe(source));
    };

    final catalog = JobDocumentCatalog.createBuiltin();
    final contrib = catalog.resolveDocumentKind(variant.jobKind, jobPath, rootKind);
    if (contrib == null) {
      return Err('Unsupported job root kind "$rootKind" in "$jobPath"');
    }
    return Ok({variant: variant, jobPath: jobPath, source: source, contribution: contrib});
  }

  // ==================== 1. Machining Job (CNC Router) ====================

  static function buildMachiningOverlay(job:MachiningJobAttachment, ctx:OverlayBuildContext):OverlayPayload {
    final anchorPose = resolveTableOrWorkAnchor(ctx.assembly, job.machine?.workOriginPort, "frame");
    final stock = job.stock;
    final sx0 = stock.origin[0] - stock.x * 0.5;
    final sy0 = stock.origin[1] - stock.y * 0.5;
    final sz0 = stock.origin[2];
    final topZ = sz0 + stock.z;
    final safeZ = topZ + 18.0;

    final stockBox:OverlayStockBox = {
      label: stock.label,
      material: stock.material,
      origin: transformPoint(anchorPose, sx0, sy0, sz0),
      size: {x: stock.x, y: stock.y, z: stock.z}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    var curX = stock.origin[0];
    var curY = stock.origin[1];

    function addSeg(kind:String, label:String, localPts:Array<Array<Float>>):Void {
      if (localPts.length < 2) return;
      segments.push({
        kind: kind,
        label: label,
        points: [for (p in localPts) transformPoint(anchorPose, p[0], p[1], p[2])]
      });
      final last = localPts[localPts.length - 1];
      curX = last[0];
      curY = last[1];
    }

    final cx = stock.origin[0];
    final cy = stock.origin[1];

    for (op in job.operations) {
      final tool = job.toolById(op.toolId);
      // A preview only: values left to CAM draw as a 6 mm tool cutting through the stock.
      final toolDia = tool?.diameter ?? 6.0;
      final depth = op.depth ?? stock.z;
      final bx = op.boundsX ?? stock.x;
      final by = op.boundsY ?? stock.y;
      final stepdown = op.stepdown ?? depth;
      final rawPasses = Math.ceil(depth / Math.max(0.5, stepdown));
      final passCount = if (rawPasses < 1) 1 else if (rawPasses > 4) 4 else rawPasses;

      markers.push({
        id: op.id,
        label: op.label,
        kind: op.kind,
        point: transformPoint(anchorPose, cx, cy, topZ - depth),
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
            final cutZ = topZ - (depth * pass) / passCount;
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
            final cutZ = topZ - (depth * pass) / passCount;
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
          final bottomZ = topZ - depth;
          for (hIdx in 0...holes.length) {
            final h = holes[hIdx];
            addSeg("rapid", '${op.label} rapid',
              [[curX, curY, safeZ], [h[0], h[1], safeZ], [h[0], h[1], topZ + 2.0]]);
            addSeg("cut", '${op.label} #${hIdx + 1}', [
              [h[0], h[1], topZ + 2.0],
              [h[0], h[1], bottomZ],
              [h[0], h[1], topZ + 2.0]
            ]);
            addSeg("rapid", '${op.label} retract', [[h[0], h[1], topZ + 2.0], [h[0], h[1], safeZ]]);
          }

        default:
          final hx = bx * 0.5;
          final hy = by * 0.5;
          for (pass in 1...(passCount + 1)) {
            final cutZ = topZ - (depth * pass) / passCount;
            addSeg("rapid", '${op.label} rapid',
              [[curX, curY, safeZ], [cx - hx, cy - hy, safeZ], [cx - hx, cy - hy, cutZ]]);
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
    for (t in job.tools) {
      final rpm = t.rpm ?? 0.0;
      if (rpm > maxRpm) maxRpm = rpm;
    }
    final metrics:Array<OverlayMetric> = [
      {label: "Stock", value: '${round1(stock.x)} × ${round1(stock.y)} × ${round1(stock.z)} mm (${stock.material})'},
      {label: "Operations", value: '${job.operations.length} ops · ${job.tools.length} tools'},
      {label: "Max Spindle", value: '${Math.round(maxRpm)} rpm'},
      {label: "Envelope", value: '${round1(job.envelopeX)} × ${round1(job.envelopeY)} × ${round1(job.envelopeZ)} mm'}
    ];

    return makePayload(ctx, {
      kind: "machining-job",
      title: job.label,
      units: job.units,
      anchorPose: anchorPose,
      stockBox: stockBox,
      segments: segments,
      markers: markers,
      metrics: metrics
    });
  }

  // ==================== 2. Print Job (3D Printer) ====================

  static function buildPrintOverlay(job:PrintJobAttachment, ctx:OverlayBuildContext):OverlayPayload {
    final anchorPose = resolvePortPose(ctx.assembly, job.machine?.buildSurfacePort) ?? BlueprintPose.identity();
    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    final bed = job.bed;

    // Subtle build-plate perimeter outline at Z = 0.5mm
    final halfBedX = bed.x * 0.5;
    final halfBedY = bed.y * 0.5;
    segments.push({
      kind: "travel",
      label: "Build Plate Boundary",
      points: [
        transformPoint(anchorPose, bed.origin[0] - halfBedX, bed.origin[1] - halfBedY, 0.5),
        transformPoint(anchorPose, bed.origin[0] + halfBedX, bed.origin[1] - halfBedY, 0.5),
        transformPoint(anchorPose, bed.origin[0] + halfBedX, bed.origin[1] + halfBedY, 0.5),
        transformPoint(anchorPose, bed.origin[0] - halfBedX, bed.origin[1] + halfBedY, 0.5),
        transformPoint(anchorPose, bed.origin[0] - halfBedX, bed.origin[1] - halfBedY, 0.5)
      ]
    });

    final layerH = Math.max(0.05, job.extruder.layerHeight);
    final rawLayers = Math.round(job.envelopeZ / layerH);
    final totalLayers = rawLayers < 1 ? 1 : rawLayers;
    final sampledLayers = totalLayers > 16 ? 16 : totalLayers;

    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;

    for (r in job.regions) {
      final rx0 = r.origin[0] - r.x * 0.5;
      final rx1 = r.origin[0] + r.x * 0.5;
      final ry0 = r.origin[1] - r.y * 0.5;
      final ry1 = r.origin[1] + r.y * 0.5;
      final rz0 = r.origin[2];
      if (rx0 < minX) minX = rx0;
      if (rx1 > maxX) maxX = rx1;
      if (ry0 < minY) minY = ry0;
      if (ry1 > maxY) maxY = ry1;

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
        final z = rz0 + Math.max(layerH, r.height * frac);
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

    if (!Math.isFinite(minX)) {
      minX = -10.0;
      maxX = 10.0;
      minY = -10.0;
      maxY = 10.0;
    }

    final fil = job.filament;
    final stockBox:OverlayStockBox = {
      label: job.regions.length > 0 ? job.regions[0].label : "Print Envelope",
      material: fil.material.toUpperCase(),
      origin: transformPoint(anchorPose, minX, minY, bed.origin[2]),
      size: {x: Math.max(1.0, maxX - minX), y: Math.max(1.0, maxY - minY), z: Math.max(1.0, job.envelopeZ)}
    };

    final metrics:Array<OverlayMetric> = [
      {label: "Part Volume", value: '${round1(maxX - minX)} × ${round1(maxY - minY)} × ${round1(job.envelopeZ)} mm'},
      {label: "Layers", value: '$totalLayers layers @ ${round2(job.extruder.layerHeight)} mm'},
      {
        label: "Material",
        value: '${fil.material.toUpperCase()} (${Math.round(fil.nozzleTemp)}°C / ${Math.round(fil.bedTemp)}°C)'
      },
      {
        label: "Extruder",
        value: 'Ø${round2(job.extruder.nozzleDiameter)} mm · ${Math.round(job.extruder.printSpeed)} mm/s'
      }
    ];

    return makePayload(ctx, {
      kind: "print-job",
      title: job.label,
      units: job.units,
      anchorPose: anchorPose,
      stockBox: stockBox,
      segments: segments,
      markers: markers,
      metrics: metrics
    });
  }

  // ==================== 3. Wire-Cut Job (4-Axis Foam Cutter) ====================

  static function buildWireCutOverlay(job:WireCutJobAttachment, ctx:OverlayBuildContext):OverlayPayload {
    final tableOcc = job.machine?.tableOccurrence ?? "table";
    final anchorPose = resolveTableOrWorkAnchor(ctx.assembly, job.machine?.workOriginPort, tableOcc);
    final stock = job.stock;
    final halfX = stock.x * 0.5;
    final halfSpan = stock.span * 0.5;
    final ox = stock.origin[0];
    final oy = stock.origin[1];
    final oz = stock.origin[2];

    final stockBox:OverlayStockBox = {
      label: stock.label,
      material: stock.material,
      origin: transformPoint(anchorPose, ox - halfX, oy - halfSpan, oz),
      size: {x: stock.x, y: stock.span, z: stock.y}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    var totalWaypoints = 0;

    for (cut in job.cuts) {
      final leftPts:Array<OverlayPoint> = [];
      final rightPts:Array<OverlayPoint> = [];
      final midPts:Array<OverlayPoint> = [];
      for (wp in cut.waypoints) {
        totalWaypoints++;
        final lp = transformPoint(anchorPose, ox - halfX + wp.left[0], oy - halfSpan, oz + wp.left[1]);
        final rp = transformPoint(anchorPose, ox - halfX + wp.right[0], oy + halfSpan, oz + wp.right[1]);
        final mp:OverlayPoint = {x: (lp.x + rp.x) * 0.5, y: (lp.y + rp.y) * 0.5, z: (lp.z + rp.z) * 0.5};
        leftPts.push(lp);
        rightPts.push(rp);
        midPts.push(mp);
        segments.push({kind: "wire", label: '${cut.label} ${wp.id} wire', points: [lp, rp]});
        markers.push({id: wp.id, label: '${cut.label} ${wp.id}', kind: "wire", point: mp, toolActive: true});
      }
      if (leftPts.length >= 2) segments.push({kind: "cut", label: '${cut.label} (Left XY)', points: leftPts});
      if (rightPts.length >= 2) segments.push({kind: "cut", label: '${cut.label} (Right UV)', points: rightPts});
      if (midPts.length >= 2) segments.push({kind: "wire", label: '${cut.label} (Wire Centerline)', points: midPts});
    }

    final wire = job.wire;
    final metrics:Array<OverlayMetric> = [
      {
        label: "Foam Blank",
        value: '${round1(stock.x)} × ${round1(stock.span)} × ${round1(stock.y)} mm (${stock.material})'
      },
      {label: "4-Axis Path", value: '${job.cuts.length} cut · $totalWaypoints synced XY/UV waypoints'},
      {
        label: "Hot Wire",
        value: 'Ø${round2(wire.diameter)} mm · ${Math.round(wire.temperature)}°C · kerf ${round2(wire.kerf)} mm'
      },
      {label: "Feedrate", value: '${Math.round(wire.feedrate)} mm/min'}
    ];

    return makePayload(ctx, {
      kind: "wirecut-job",
      title: job.label,
      units: job.units,
      anchorPose: anchorPose,
      stockBox: stockBox,
      segments: segments,
      markers: markers,
      metrics: metrics
    });
  }

  // ==================== 4. Robot Mission (6 Robotic & Workcell Machines) ====================

  static function buildMissionOverlay(job:MissionJobAttachment, ctx:OverlayBuildContext):OverlayPayload {
    final anchorPose = resolveTableOrWorkAnchor(ctx.assembly, job.machine?.workOriginPort, "frame");
    final ws = job.workspace;

    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var hasPose = false;
    for (s in job.steps) {
      final p = s.pose;
      if (p == null) continue;
      hasPose = true;
      if (p[2] < minZ) minZ = p[2];
      if (p[2] > maxZ) maxZ = p[2];
    }

    final boxMinZ = hasPose && minZ < ws.origin[2] ? minZ : ws.origin[2];
    final boxHeight = Math.max(ws.z, hasPose ? (maxZ - boxMinZ) : ws.z);
    final stockBox:OverlayStockBox = {
      label: ws.label,
      material: job.tool.mode,
      origin: transformPoint(anchorPose, ws.origin[0] - ws.x * 0.5, ws.origin[1] - ws.y * 0.5, boxMinZ),
      size: {x: ws.x, y: ws.y, z: boxHeight}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];
    var prevPt:Null<OverlayPoint> = null;
    var activeSteps = 0;

    for (s in job.steps) {
      if (s.toolActive) activeSteps++;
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

    final metrics:Array<OverlayMetric> = [
      {label: "Workspace", value: '${round1(ws.x)} × ${round1(ws.y)} × ${round1(ws.z)} mm'},
      {label: "Mission", value: '${job.steps.length} steps ($activeSteps active · ${job.tool.mode})'},
      {label: "Tool", value: '${job.tool.label} @ ${Math.round(job.tool.defaultSpeedMmS)} mm/s'}
    ];
    if (ws.maxReachMm != null) {
      metrics.push({label: "Reach", value: '${round1(job.maxRadiusMm)} / ${round1(ws.maxReachMm)} mm'});
    } else {
      metrics.push({
        label: "Path Span",
        value: '${round1(job.envelopeX)} × ${round1(job.envelopeY)} × ${round1(job.envelopeZ)} mm'
      });
    }

    return makePayload(ctx, {
      kind: "robot-mission",
      title: job.label,
      units: job.units,
      anchorPose: anchorPose,
      stockBox: stockBox,
      segments: segments,
      markers: markers,
      metrics: metrics
    });
  }

  // ==================== 5. Press-Brake Job ====================

  static function buildPressBrakeOverlay(job:PressBrakeJobAttachment, ctx:OverlayBuildContext):OverlayPayload {
    final anchorPose = resolvePortPose(ctx.assembly, job.machine?.diePort) ?? BlueprintPose.identity();
    final sheet = job.sheet;
    final halfW = sheet.widthMm * 0.5;
    final frontExt = job.bends.length > 0
      ? Math.max(40.0, sheet.lengthMm - job.bends[0].backgaugeXMm) : sheet.lengthMm * 0.5;

    final stockBox:OverlayStockBox = {
      label: sheet.label,
      material: sheet.material,
      origin: transformPoint(anchorPose, -halfW, -frontExt, 0.0),
      size: {x: sheet.widthMm, y: sheet.lengthMm, z: Math.max(sheet.thicknessMm, 4.0)}
    };

    final segments:Array<OverlaySegment> = [];
    final markers:Array<OverlayMarker> = [];

    for (bIdx in 0...job.bends.length) {
      final b = job.bends[bIdx];
      final hLen = b.bendLengthMm * 0.5;
      final yOff = bIdx == 0 ? 0.0 : -(b.backgaugeXMm - job.bends[0].backgaugeXMm);
      final halfV = b.vDieOpeningMm * 0.5;
      final zBase = sheet.thicknessMm + 2.0;

      segments.push({
        kind: "bend",
        label: b.label,
        points: [transformPoint(anchorPose, -hLen, yOff, zBase), transformPoint(anchorPose, hLen, yOff, zBase)]
      });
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
        points: [transformPoint(anchorPose, 0.0, yOff, zBase + 15.0), transformPoint(anchorPose, 0.0, yOff, zBase)]
      });
      segments.push({
        kind: "travel",
        label: '${b.label} backgauge stop',
        points: [
          transformPoint(anchorPose, -hLen * 0.6, yOff + b.backgaugeXMm, zBase + b.backgaugeRMm),
          transformPoint(anchorPose, hLen * 0.6, yOff + b.backgaugeXMm, zBase + b.backgaugeRMm)
        ]
      });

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
        label: '${b.label} (${round2(b.requiredTonnageT)}t)',
        kind: "bend",
        point: transformPoint(anchorPose, 0.0, yOff, zBase),
        toolActive: true
      });
    }

    final metrics:Array<OverlayMetric> = [
      {
        label: "Sheet Blank",
        value: '${round1(sheet.widthMm)} × ${round1(sheet.lengthMm)} × ${round1(sheet.thicknessMm)} mm (${sheet.material})'
      },
      {label: "Bend Sequence", value: '${job.bends.length} bends · max length ${round1(job.maxBendLengthMm)} mm'},
      {label: "Peak Tonnage", value: '${round2(job.maxTonnageT)} t (UTS ${Math.round(sheet.tensileMpa)} MPa)'},
      {label: "Ram Stroke", value: '${round1(job.maxStrokeMm)} mm'}
    ];

    return makePayload(ctx, {
      kind: "press-brake-job",
      title: job.label,
      units: job.units,
      anchorPose: anchorPose,
      stockBox: stockBox,
      segments: segments,
      markers: markers,
      metrics: metrics
    });
  }

  // ==================== Shared Helpers ====================

  static function makePayload(ctx:OverlayBuildContext, res:OverlayBuildResult):OverlayPayload {
    return {
      variantId: ctx.variant.id,
      variantLabel: ctx.variant.label,
      variantSummary: ctx.variant.summary,
      kind: res.kind,
      title: res.title,
      sourcePath: ctx.jobPath,
      units: res.units,
      valid: ctx.valid,
      errors: ctx.errors,
      warnings: [],
      summaryMetrics: res.metrics,
      anchor: transformPoint(res.anchorPose, 0.0, 0.0, 0.0),
      stockBox: res.stockBox,
      segments: res.segments,
      markers: res.markers,
      defaultCamFormat: ctx.defaultCamFormat,
      defaultCamExtension: ctx.defaultCamExtension
    };
  }

  static function resolveTableOrWorkAnchor(assembly:EvaluatedAssembly, portRef:Null<String>,
      surfaceOccId:String):BlueprintPose {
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
      JsonField("defaultCamFormat", p.defaultCamFormat == null ? Null : Text(p.defaultCamFormat)),
      JsonField("defaultCamExtension", p.defaultCamExtension == null ? Null : Text(p.defaultCamExtension)),
      JsonField("bounds", obj([
        JsonField("min", List([numJson(minX), numJson(minY), numJson(minZ)])),
        JsonField("max", List([numJson(maxX), numJson(maxY), numJson(maxZ)]))
      ]))
    ]);
  }

  static function pointJson(pt:OverlayPoint):JsonValue return List([numJson(pt.x), numJson(pt.y), numJson(pt.z)]);

  static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  static function numJson(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v.roundTo(3) : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }

  static function round1(v:Float):Float return v.roundTo(1);

  static function round2(v:Float):Float return v.roundTo(2);
}
