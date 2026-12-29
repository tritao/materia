package materia.machine.milling;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;
import materia.machine.structural.FoundationIntegrity;

/** Continuous conservative structural sweeps. Y carries the whole X axis, and
 * table members sweep the Cartesian product of both strokes against the frame.
 * Intended nut/thread engagement is checked by layout, not a solid box around the nut.
 * No claim of strength, braking distance or fastener qualification is made here.
 */
class MillXYStageIntegrity {
  public static function check(axis:MillXYStage, frame:MillFrame):Diagnostics {
    if (axis == null || frame == null || axis.layout.frame != frame.layout) throw "XY audit needs matching datums";
    final owned:Array<Part> = [];
    final cache = PosedParts();
    var out:Diagnostics;
    {
      defer {
        dispose(owned);
        cache.close();
      }
      out = run(axis, frame, owned, cache);
    }
    return out;
  }

  public static function tableMember(id:String):Bool return id == "table" || id.startsWith("riser")
    || id.startsWith("blockX") || id == "nutX" || id == "nutBracketX";

  public static function yFixed(id:String):Bool return !tableMember(id) && id != "saddle" && !id.startsWith("nutY")
    && !id.startsWith("nutBracketY") && !id.startsWith("blockY") && !id.contains("X");

  static function sweep(axis:MillXYStage, id:String, dx:Float, dy:Float, owned:Array<Part>, cache:PosedParts):Part {
    final l = axis.layout;
    if (id == "table") {
      // Split the swept ribbed section to preserve the central drive corridor.
      final moved = PartRecordings.evaluate(doc -> {
        final halfX = (400 + dx) / 2, halfY = (l.tableDepth + dy) / 2, riserHalfY = (34 + dy) / 2;
        final pieces:Array<materia.cad.parametric.Feature> = [
          doc.boxBetween(-halfX, halfX, l.centreY - halfY, l.centreY + halfY, l.tableBottom,
            l.tableBottom + MillXYStageLayout.TABLE_HEIGHT)
        ];
        for (side in [-1, 1]) {
          final y = l.centreY + side * l.xRailSpacing / 2;
          pieces.push(doc.boxBetween(-halfX, halfX, y - riserHalfY, y + riserHalfY,
            l.tableBottom - MillXYStageLayout.RISER_HEIGHT, l.tableBottom));
        }
        return doc.unionAll(pieces);
      });
      owned.push(moved);
      return moved;
    }
    if (id == "saddle") {
      // Extrude the saddle section over the full Y interval.
      final saddle = MillCrossSaddle(axis.saddle.values().setNumber("depth",
        l.saddleDepth + dy).setBoolean("motorPocket",
        false).setBoolean("ribbed",
        false).setBoolean("blockAccess",
        false).setBoolean("nutBoss",
        false).setBoolean("nutServiceAccess",
        false));
      final part = cache.posed(saddle, axis.zeroPose(id));
      owned.push(part);
      return part;
    }
    final b = cache.box(axis.component(id), axis.zeroPose(id));
    final part = PartRecordings.evaluate(doc -> doc.boxBetween(b.minX - dx / 2, b.maxX + dx / 2, b.minY - dy / 2,
      b.maxY + dy / 2, b.minZ, b.maxZ));
    owned.push(part);
    return part;
  }

  static function run(axis:MillXYStage, frame:MillFrame, owned:Array<Part>, cache:PosedParts):Diagnostics {
    final out = Diagnostics();
    final l = axis.layout;
    final components = axis.components();
    final fixedY = [for (m in components) if (yFixed(m.id)
      && m.id != "screwY" && m.id != "motorShaftY" && m.id != "couplingY") m];
    final fixedX = [for (m in components) if (!tableMember(m.id) && (m.id.contains("X")
      || m.id == "saddle") && m.id != "screwX" && m.id != "motorShaftX" && m.id != "couplingX") m];
    // X moving parts against their stationary saddle and drive.
    for (m in components) {
      if (tableMember(m.id)) {
        final moving = sweep(axis, m.id, 2 * l.xHalfTravel, 0, owned, cache);
        for (other in fixedX) {
          if (checkedRunningPair(axis, m.id, other.id, out, cache)) continue;
          final fixed = cache.posed(other.component, axis.zeroPose(other.id));
          owned.push(fixed);
          noOverlap(out, moving, fixed, 'X sweep ${m.id}/${other.id}');
          fixed.close();
        }
        moving.close();
      }
    }
    final poses:Map<String, AssemblyFrame> = frame.solvedPoses();
    final frameParts:Array<{id:String, part:Part}> = [];
    for (member in frame.components()) {
      final pose = poses.get(member.id);
      if (pose == null) throw 'Missing solved pose for "${member.id}"';
      final part = cache.posed(member.component, pose);
      owned.push(part);
      frameParts.push({id: member.id, part: part});
    }
    // Stationary Y hardware is now inside the casting: prove the bays and shaft tunnel, too.
    for (m in components) {
      if (yFixed(m.id)) {
        final part = cache.posed(m.component, axis.zeroPose(m.id));
        owned.push(part);
        for (other in frameParts) {
          // Nominal threads intentionally engage their matching steel hatch anchor.
          if (expectedHatchThread(m.id, other.id)) continue;
          noOverlap(out, part, other.part, 'stationary Y ${m.id}/frame/${other.id}');
        }
        part.close();
      }
    }

    for (m in components) {
      if (!yFixed(m.id)) {
        final moving = sweep(axis, m.id, tableMember(m.id) ? 2 * l.xHalfTravel : 0, 2 * l.yHalfTravel, owned, cache);
        for (other in fixedY) {
          if (checkedRunningPair(axis, m.id, other.id, out, cache)) continue;
          final fixed = cache.posed(other.component, axis.zeroPose(other.id));
          owned.push(fixed);
          noOverlap(out, moving, fixed, 'XY sweep ${m.id}/${other.id}');
          fixed.close();
        }
        for (other in frameParts) noOverlap(out, moving, other.part, 'XY sweep ${m.id}/frame/${other.id}');
        if (m.id == "saddle") {
          final shaft = cache.posed(l.yDriveScrew, axis.zeroPose("screwY"));
          owned.push(shaft);
          noOverlap(out, moving, shaft, "Y shaft clears the complete saddle sweep");
          shaft.close();
        }
        moving.close();
      }
    }
    if (frame.zAxis != null) {
      final zAxis = MillZAxis(frame.zAxis);
      final zParts:Array<{id:String, part:Part}> = [];
      for (member in zAxis.components()) {
        final pose = zAxis.zeroPose(member.id);
        var part:Part;
        if (MillZAxis.isTranslating(member.id)) {
          final b = cache.box(member.component, pose);
          part = PartRecordings.evaluate(doc -> doc.boxBetween(b.minX, b.maxX, b.minY, b.maxY,
            b.minZ + zAxis.layout.lower, b.maxZ));
        } else {
          part = cache.posed(member.component, pose);
        }
        owned.push(part);
        zParts.push({id: member.id, part: part});
      }
      for (member in components) {
        final part = yFixed(member.id) ? cache.posed(member.component, axis.zeroPose(member.id)) : sweep(axis,
          member.id,
          tableMember(member.id) ? 2 * l.xHalfTravel : 0,
          2 * l.yHalfTravel,
          owned,
          cache);
        owned.push(part);
        for (other in zParts) noOverlap(out, part, other.part, 'XYZ structural sweep ${member.id}/zAxis/${other.id}');
        part.close();
      }
    }
    if (frame.zAxis != null
      && l.tableTop + l.clearance > frame.zAxis.headBottom + frame.zAxis.lower) {
      out.error("mill-xy.z-envelope",
        "table/head",
        "Table enters the lower Z head envelope");
    }
    final design = MillYNutDesignChecks.check(axis, frame);
    for (item in design.items) out.add(item.severity, item.code, item.subject, item.message);
    final mounts = FoundationIntegrity.checkMounts(frame,
      [
        {name: "Y fixed bearing pedestal", parent: "base/driveYFixed"},
        {name: "Y floating bearing pedestal", parent: "base/driveYFloating"}
      ]);
    for (item in mounts.items) out.add(item.severity, item.code, item.subject, item.message);
    return out;
  }

  /** A translating detailed block surrounds its rail, so its bounding box cannot
   * prove running clearance. Check the exact block against an undrilled, uniform
   * rail section longer than the block: this is a superset of the real rail at
   * every travel position. Other parts still use the conservative swept boxes.
   */
  static function checkedRunningPair(axis:MillXYStage,
      blockId:String, railId:String, out:Diagnostics, cache:PosedParts):Bool {
    final carriage = axis.component(blockId) as? materia.machine.motion.LinearRailBlock;
    final rail = axis.component(railId) as? materia.machine.motion.LinearRail;
    if (carriage == null || rail == null) return false;
    if (carriage.drawing != materia.machine.motion.LinearRailBlock.SUPPLIER || carriage.spec.rail != rail.spec.rail
      || !materia.machine.motion.LinearRail.hasMeasuredSection(rail.spec)) {
      return false;
    }
    final railPose = axis.zeroPose(railId);
    final blockPose = axis.zeroPose(blockId);
    final relative = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(railPose),
      blockPose);
    final along = materia.assembly.AssemblyFrames.transformVector(relative,
      0, 0, 1);
    final up = materia.assembly.AssemblyFrames.transformVector(relative,
      0,
      1,
      0);
    if (Math.abs(relative.x) > 1e-6
      || Math.abs(relative.y) > 1e-6 || Math.abs(along.z - 1) > 1e-6 || Math.abs(up.y - 1) > 1e-6) {
      return false;
    }
    final raw = materia.machine.motion.LinearRail.measuredSection(rail.spec.rail, 200);
    final uniform = PosedParts.moved(raw,
      materia.assembly.AssemblyFrames.compose(railPose,
      materia.assembly.AssemblyFrames.translation(0, 0, relative.z - 100)));
    raw.close();
    final detailed = cache.posed(carriage, blockPose);
    {
      defer {
        detailed.close();
        uniform.close();
      }
      noOverlap(out, detailed, uniform, 'Continuous running section $blockId/$railId');
    }
    return true;
  }

  static function expectedHatchThread(bolt:String, insert:String):Bool {
    for (floating in [false, true]) {
      for (x in [-42.0, 42]) {
        if (bolt == 'seatYAnchor${floating}$x'
          && insert == (floating ? "base/driveYFloating" : "base/driveYFixed")) {
          return true;
        }
      }
    }
    for (end in ["Front", "Rear"]) {
      for (side in [-1, 1]) {
        for (name in ["Lower", "Upper"]) {
          final prefix = end == "Front" ? "frontCoverBoltY" : "rearCoverBoltY";
          if (bolt == '$prefix$side$name'
            && insert == '${end == "Rear" ? "column" : "base"}/hatch$end${side < 0 ? "Left" : "Right"}${name}') {
            return true;
          }
        }
      }
    }
    return false;
  }

  static function noOverlap(out:Diagnostics, a:Part, b:Part, subject:String):Void {
    if (PosedParts.apart(PosedParts.boxOf(a), PosedParts.boxOf(b))) return;
    final common = a.intersect(b);
    var volume:Float;
    {
      defer common.close();
      volume = common.volume();
    }
    if (volume > 1e-5) out.error("mill-xy.full-stroke-collision", subject, '$subject intersects ($volume mm3)');
  }

  static function dispose(parts:Array<Part>):Void for (p in parts) if (!p.shape.isClosed()) p.close();
}
