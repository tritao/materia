package materia.machine.milling;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.assembly.Diagnostics;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;
import materia.machine.structural.FoundationIntegrity;

/** Conservative CAD swept envelopes for all translating Z structural parts.
 * Checks the entire interval against castings, inserts and stationary Z mounts.
 * Thread engagement, guide contact and spindle/work contact are separate checks;
 * this is a geometric audit, not a load-capacity or machine safety assessment.
 */
class MillZAxisIntegrity {
  public static function check(axis:MillZAxis, frame:MillFrame, overtravel:Float = 0):Diagnostics {
    if (axis == null || frame == null
      || axis.layout.frame != frame.layout) {
      throw "Z clearance audit needs matching frame and axis datums";
    }
    final owned:Array<Part> = [];
    var result:Diagnostics;
    if (!Math.isFinite(overtravel)
      || overtravel < 0 || overtravel > axis.layout.overtravel) {
      throw "Z audit overtravel exceeds the guide reserve";
    }
    {
      defer close(owned);
      result = run(axis, frame, owned, overtravel);
    }
    return result;
  }
  static function run(axis:MillZAxis, frame:MillFrame, owned:Array<Part>, margin:Float):Diagnostics {
    final out = Diagnostics();
    final l = axis.layout;
    final f = l.frame;
    final cache = PosedParts();
    defer cache.close();
    final poses:Map<String, AssemblyFrame> = axis.solvedPoses();
    // Swept boxes enclose every moving structural part throughout the
    // complete stroke. No discrete sampling is used for the CAD clearance proof.
    final lower = l.lower - margin;
    final travel = -l.lower + 2 * margin;
    final face = l.headCentre + l.nut.bodyLength / 2 - l.nut.flangeOffset - l.nut.flangeThickness;
    final shelfDepth = l.screwY - l.carriageBack + l.bracketWidth / 2;
    final swept = [
      box(owned,
        l.carriageWidth,
        l.carriageThickness,
        l.carriageHeight + travel,
        0,
        l.carriageBack - l.carriageThickness / 2,
        l.headCentre - l.carriageHeight / 2 + lower),
      box(owned,
        l.bracketWidth,
        shelfDepth,
        l.nutPlateThickness + MillZCarriage.GUSSET_HEIGHT + travel,
        0,
        l.carriageBack + shelfDepth / 2,
        face - l.nutPlateThickness - MillZCarriage.GUSSET_HEIGHT + lower),
      box(owned,
        l.nut.flangeDiameter,
        l.nut.flangeDiameter,
        l.nut.overallLength + travel,
        0,
        l.screwY,
        l.headCentre + l.nut.bodyLength / 2 - l.nut.overallLength + lower),
      headSweep(axis, owned, margin)
    ];
    for (side in [-1, 1]) {
      for (span in [-l.blockSpan, l.blockSpan]) {
        swept.push(box(owned,
          l.block.spec.blockWidth,
          l.block.spec.blockHeight - l.block.spec.railHeight,
          l.block.spec.blockLength + travel,
          side * f.zRailSpacing / 2,
          (l.carriageBack + f.columnFront - l.block.spec.railHeight) / 2,
          l.headCentre + span - l.block.spec.blockLength / 2 + lower));
      }
    }
    for (member in axis.components()) {
      if (member.id.startsWith("headBolt")) {
        final pose = poses.get(member.id);
        if (pose == null) throw 'Missing solved pose for "${member.id}"';
        final part = cache.posed(member.component, pose);
        owned.push(part);
        final b = PosedParts.boxOf(part);
        swept.push(box(owned,
          b.maxX - b.minX,
          b.maxY - b.minY,
          b.maxZ - b.minZ + travel,
          (b.minX + b.maxX) / 2,
          (b.minY + b.maxY) / 2,
          b.minZ + lower));
      }
    }
    final framePoses:Map<String, AssemblyFrame> = frame.solvedPoses();
    for (member in frame.components()) {
      final framePose = framePoses.get(member.id);
      if (framePose == null) throw 'Missing solved frame pose for "${member.id}"';
      final fixed = cache.posed(member.component, framePose);
      owned.push(fixed);
      for (sweep in swept) noOverlap(out, sweep, fixed, 'full-stroke clearance to ${member.id}');
      if (member.id == "column/casting"
        && swept[1].distance(fixed) < l.clearance - 1e-6) {
        out.error("mill-z.channel-clearance",
          member.id,
          "Central nut shelf does not retain its specified casting clearance over full travel");
      }
      fixed.close();
    }
    final barrels = [for (m in axis.components()) if (m.id.startsWith("counterbalanceBarrel")) m.id];
    for (id in l.drive.stationary().concat(["railLeft", "railRight"]).concat(barrels)) {
      final pose = poses.get(id);
      if (pose == null) throw 'Missing solved pose for "$id"';
      final fixed = cache.posed(axis.components().filter(m -> m.id == id)[0].component, pose);
      owned.push(fixed);
      for (sweep in swept) noOverlap(out, sweep, fixed, 'full-stroke clearance to $id');
      fixed.close();
    }
    final mounts = FoundationIntegrity.checkMounts(frame,
      [for (end in ["Lower", "Upper"]) for (side in ["Left", "Right"]) {
        name: 'Z $end bearing plate $side', parent: 'column/railZ$side'
      }]);
    for (item in mounts.items) out.add(item.severity, item.code, item.subject, item.message);
    return out;
  }
  static function box(owned:Array<Part>, w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Part {
    final moved = PartRecordings.evaluate(doc -> doc.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h));
    owned.push(moved);
    return moved;
  }
  static function headSweep(axis:MillZAxis, owned:Array<Part>, margin:Float):Part {
    final head = axis.head.geometry();
    owned.push(head);
    final bounds = head.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    final pose = axis.zeroPose("head");
    final l = axis.layout;
    return box(owned,
      high.get_x() - low.get_x(),
      high.get_y() - low.get_y(),
      high.get_z() - low.get_z() - l.lower + 2 * margin,
      pose.x + (low.get_x() + high.get_x()) / 2,
      pose.y + (low.get_y() + high.get_y()) / 2,
      pose.z + low.get_z() + l.lower - margin);
  }
  static function close(owned:Array<Part>):Void {
    for (part in owned) {
      if (!part.shape.isClosed()) part.close();
    }
  }

  static function noOverlap(out:Diagnostics, a:Part, b:Part, subject:String):Void {
    final common = a.intersect(b);
    var volume:Float;
    {
      defer common.close();
      volume = common.volume();
    }
    if (volume > 1e-5) {
      out.error("mill-z.full-stroke-collision",
        subject,
        'Swept envelope intersects $subject ($volume mm3)');
    }
  }
}
