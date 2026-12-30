package materia.jobs;

import materia.jobs.CamPostProcessor;
import materia.jobs.CamPostProcessor.CamPostResult;
import materia.jobs.CamPostSupport.dist2;
import materia.jobs.CamPostSupport.f0;
import materia.jobs.CamPostSupport.f2;
import materia.jobs.CamPostSupport.f3;
import materia.jobs.CamPostSupport.f4;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobRegion;

private class PrintEmitState {
  public final lines:Array<String> = [];
  public var distanceMm:Float = 0.0;
  public var curX:Float = 0.0;
  public var curY:Float = 0.0;

  public function new(public var cycleSec:Float, public final ePerMm:Float, public final printFeed:Float,
      public final travelFeed:Float) {}
}

private struct PrintLayerBounds {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
}

/** 3D printing post-processor (`klipper`, `marlin`, `gcode`). */
class PrintPostProcessor {
  public static function post(job:PrintJobAttachment,
      format:String):Result<CamPostResult, String> {
    final dialect = format.trim().toLowerCase();
    if (dialect != "klipper" && dialect != "marlin" && dialect != "gcode") {
      return Err('Format "$format" is not supported for print-job (expected auto, klipper, marlin, or gcode)');
    }
    if (job.regions.length == 0 && job.moves.length == 0) {
      return Err("Print job has no regions or moves to post-process");
    }

    final filRadius = job.filament.diameter * 0.5;
    final filArea = Math.PI * filRadius * filRadius;
    final ePerMm = filArea > 1e-9 ? (job.extruder.lineWidth * job.extruder.layerHeight) / filArea : 0.0;
    final state = PrintEmitState(45.0, ePerMm, job.extruder.printSpeed * 60.0, job.extruder.travelSpeed * 60.0);
    final lines = state.lines;

    lines.push('; Materia CAM Post-Processor - ${dialect.toUpperCase()}');
    lines.push('; Job: ${job.label}');
    lines.push('; Filament: ${job.filament.material} D=${f2(job.filament.diameter)}mm Nozzle=${f0(job.filament.nozzleTemp)}C Bed=${f0(job.filament.bedTemp)}C');
    lines.push('; Extruder: nozzle=${f2(job.extruder.nozzleDiameter)}mm layer=${f2(job.extruder.layerHeight)}mm line=${f2(job.extruder.lineWidth)}mm');
    if (dialect == "klipper") {
      lines.push('; START_PRINT BED_TEMP=${f0(job.filament.bedTemp)} EXTRUDER_TEMP=${f0(job.filament.nozzleTemp)}');
    }
    lines.push('M140 S${f0(job.filament.bedTemp)}');
    lines.push('M104 S${f0(job.filament.nozzleTemp)}');
    lines.push("G28");
    lines.push('M190 S${f0(job.filament.bedTemp)}');
    lines.push('M109 S${f0(job.filament.nozzleTemp)}');
    lines.push("G21");
    lines.push("G90");
    lines.push("M83");
    lines.push("G92 E0");

    // Explicit moves if authored directly
    if (job.moves.length > 0) {
      var curLayer = -1;
      for (mv in job.moves) {
        if (mv.layer != curLayer) {
          curLayer = mv.layer;
          lines.push('; LAYER:$curLayer');
          lines.push('G0 Z${f3(mv.to[2])} F${f0(state.travelFeed)}');
        }
        emitPrintTravel(state, mv.from[0], mv.from[1]);
        if (mv.extrude) {
          emitPrintExtrude(state, mv.to[0], mv.to[1]);
        } else {
          emitPrintTravel(state, mv.to[0], mv.to[1]);
        }
      }
    }

    // Parametric regions sliced layer-by-layer
    if (job.regions.length > 0) {
      var maxTop = 0.0;
      for (region in job.regions) {
        final top = region.origin[2] + region.height;
        if (top > maxTop) maxTop = top;
      }
      final layerH = job.extruder.layerHeight;
      final rawLayers = Math.ceil(maxTop / layerH);
      final totalLayers = rawLayers > 1 ? rawLayers : 1;
      for (layerIdx in 1...totalLayers + 1) {
        final z = layerIdx * layerH;
        lines.push('; LAYER:$layerIdx Z=${f3(z)}');
        lines.push('G0 Z${f3(z)} F${f0(state.travelFeed)}');
        for (region in job.regions) {
          final zStart = region.origin[2];
          final zEnd = zStart + region.height;
          if (z < zStart - 1e-6 || z > zEnd + layerH * 0.5) continue;
          final isSolidLayer = layerIdx == 1 || layerIdx == totalLayers;
          emitPrintRegionLayer(state, region, job.extruder.lineWidth, layerIdx, isSolidLayer);
        }
      }
    }

    if (dialect == "klipper") {
      lines.push("; END_PRINT");
    }
    lines.push("G91");
    lines.push("G1 E-2.0000 F1800");
    lines.push("G0 Z5.000 F600");
    lines.push("G90");
    lines.push("M104 S0");
    lines.push("M140 S0");
    lines.push("G28 X Y");
    lines.push("M84");

    final text = lines.join("\n") + "\n";
    return Ok(CamPostResult(PrintJobExtension.DOCUMENT_KIND, dialect, CamPostProcessor.extensionForFormat(dialect),
      lines.length, state.cycleSec.roundTo(2), text, state.distanceMm.roundTo(2),
      job.regions.length + job.moves.length));
  }

  static function emitPrintTravel(state:PrintEmitState, x:Float, y:Float):Void {
    final d = dist2(state.curX, state.curY, x, y);
    if (d <= 1e-6) return;
    state.lines.push('G0 X${f3(x)} Y${f3(y)} F${f0(state.travelFeed)}');
    state.distanceMm += d;
    state.cycleSec += (d / Math.max(1.0, state.travelFeed)) * 60.0;
    state.curX = x;
    state.curY = y;
  }

  static function emitPrintExtrude(state:PrintEmitState, x:Float, y:Float):Void {
    final d = dist2(state.curX, state.curY, x, y);
    if (d <= 1e-6) return;
    final eVal = d * state.ePerMm;
    state.lines.push('G1 X${f3(x)} Y${f3(y)} E${f4(eVal)} F${f0(state.printFeed)}');
    state.distanceMm += d;
    state.cycleSec += (d / Math.max(1.0, state.printFeed)) * 60.0;
    state.curX = x;
    state.curY = y;
  }

  static function emitPrintRegionLayer(state:PrintEmitState, region:PrintJobRegion, lineWidth:Float,
      layerIdx:Int, isSolidLayer:Bool):Void {
    final cx = region.origin[0];
    final cy = region.origin[1];
    final halfX = region.x * 0.5;
    final halfY = region.y * 0.5;

    // Emit walls (outer to inner)
    for (w in 0...region.walls) {
      final inset = (w + 0.5) * lineWidth;
      final rx = halfX - inset;
      final ry = halfY - inset;
      if (rx <= 0.1 || ry <= 0.1) break;
      if (region.kind == "cylinder") {
        emitPrintEllipseLoop(state, cx, cy, rx, ry, 24);
      } else {
        emitPrintRectLoop(state, cx - rx, cx + rx, cy - ry, cy + ry);
      }
    }

    // Emit rectilinear infill inside inner wall
    final effectiveInfill = isSolidLayer ? 100.0 : region.infill;
    if (effectiveInfill <= 0.0) return;

    final innerInset = (region.walls + 0.5) * lineWidth;
    final inHalfX = halfX - innerInset;
    final inHalfY = halfY - innerInset;
    if (inHalfX <= 0.2 || inHalfY <= 0.2) return;

    final density = Math.min(1.0, Math.max(0.05, effectiveInfill / 100.0));
    final spacing = lineWidth / density;
    final bounds = PrintLayerBounds(cx - inHalfX, cx + inHalfX, cy - inHalfY, cy + inHalfY);
    final horizontal = (layerIdx % 2) == 1;
    if (region.kind == "cylinder") {
      emitCylinderInfill(state, cx, cy, inHalfX, inHalfY, spacing, horizontal);
    } else {
      emitBoxInfill(state, bounds, spacing, horizontal);
    }
  }

  static function emitPrintRectLoop(state:PrintEmitState, x0:Float, x1:Float, y0:Float, y1:Float):Void {
    emitPrintTravel(state, x0, y0);
    emitPrintExtrude(state, x1, y0);
    emitPrintExtrude(state, x1, y1);
    emitPrintExtrude(state, x0, y1);
    emitPrintExtrude(state, x0, y0);
  }

  static function emitPrintEllipseLoop(state:PrintEmitState, cx:Float, cy:Float, rx:Float, ry:Float,
      segments:Int):Void {
    final startX = cx + rx;
    final startY = cy;
    emitPrintTravel(state, startX, startY);
    for (s in 1...segments + 1) {
      final angle = (2.0 * Math.PI * s) / segments;
      emitPrintExtrude(state, cx + rx * Math.cos(angle), cy + ry * Math.sin(angle));
    }
  }

  static function emitBoxInfill(state:PrintEmitState, b:PrintLayerBounds, spacing:Float,
      horizontal:Bool):Void {
    var flip = false;
    if (horizontal) {
      var y = b.minY;
      while (y <= b.maxY + 1e-6) {
        final xStart = flip ? b.maxX : b.minX;
        final xEnd = flip ? b.minX : b.maxX;
        emitPrintTravel(state, xStart, y);
        emitPrintExtrude(state, xEnd, y);
        flip = !flip;
        y += spacing;
      }
    } else {
      var x = b.minX;
      while (x <= b.maxX + 1e-6) {
        final yStart = flip ? b.maxY : b.minY;
        final yEnd = flip ? b.minY : b.maxY;
        emitPrintTravel(state, x, yStart);
        emitPrintExtrude(state, x, yEnd);
        flip = !flip;
        x += spacing;
      }
    }
  }

  static function emitCylinderInfill(state:PrintEmitState, cx:Float, cy:Float, rx:Float, ry:Float,
      spacing:Float, horizontal:Bool):Void {
    var flip = false;
    if (horizontal) {
      var dy = -ry + spacing * 0.5;
      while (dy < ry) {
        final ratio = dy / ry;
        final chord = rx * Math.sqrt(Math.max(0.0, 1.0 - ratio * ratio));
        if (chord > 0.2) {
          final y = cy + dy;
          final xStart = flip ? cx + chord : cx - chord;
          final xEnd = flip ? cx - chord : cx + chord;
          emitPrintTravel(state, xStart, y);
          emitPrintExtrude(state, xEnd, y);
          flip = !flip;
        }
        dy += spacing;
      }
    } else {
      var dx = -rx + spacing * 0.5;
      while (dx < rx) {
        final ratio = dx / rx;
        final chord = ry * Math.sqrt(Math.max(0.0, 1.0 - ratio * ratio));
        if (chord > 0.2) {
          final x = cx + dx;
          final yStart = flip ? cy + chord : cy - chord;
          final yEnd = flip ? cy - chord : cy + chord;
          emitPrintTravel(state, x, yStart);
          emitPrintExtrude(state, x, yEnd);
          flip = !flip;
        }
        dx += spacing;
      }
    }
  }
}
