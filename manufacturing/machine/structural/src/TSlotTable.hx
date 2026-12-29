package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.FrameAssembly.CutListLine;
import materia.machine.structural.TSlotTableParts.TableAngle;
import materia.machine.structural.TSlotTableParts.TableExtrusion;
import materia.machine.structural.TSlotTableParts.TableFootPlate;
import materia.machine.structural.TSlotTableParts.TableRearBrace;
import materia.machine.structural.TSlotTableParts.TableSlotNut;
import materia.machine.structural.TSlotTableParts.TableTop;
import materia.project.Patterns;

/** Outer dimensions of the low base rails. Offsets are relative to the top's centre.
 * The footprint must contain the entire upper frame; extra depth/width can be asymmetric. */
typedef TSlotTableFootprint = {
  var width:Float;
  var depth:Float;
  @:optional var offsetX:Float;
  @:optional var offsetY:Float;
}

typedef TableBox = {
  var id:String;
  var frame:AssemblyFrame;
  var width:Float;
  var depth:Float;
  var height:Float;
}

typedef TableTopMount = {
  var x:Float;
  var y:Float;
  var clearance:Float;
  var counterbore:Float;
  var depth:Float;
}

typedef TableMachining = {
  var member:String;
  var operation:String;
  var diameter:Float;
  var depth:Float;
  var thread:String;
}

private typedef TablePoint = {
  var x:Float;
  var y:Float;
  var z:Float;
}

private typedef TableExtent = {
  var width:Float;
  var depth:Float;
  var height:Float;
}

typedef TSlotTableOptions = {
  ?topThickness:Float,
  ?frontInset:Float,
  ?footHeight:Float,
  ?lowerRailHeight:Float,
  ?hardware:TSlotTableHardware,
  ?rearBrace:Bool,
  ?footprint:TSlotTableFootprint
}

/** Floor-standing, square-profile extrusion table. Dimensions are mm, top height includes feet
 * and worktop. Front inset moves the entire front support row toward the back. Connections are derived from an explicit
 * hardware specification; optional rear bracing is selected by the caller, not load-rated. */
class TSlotTable extends MachineAssembly {
  public final profile:TSlotExtrusion;
  public final topThickness:Float;
  public final frontInset:Float;
  public final footHeight:Float;
  public final lowerRailHeight:Float;
  public final rearBrace:Bool;
  public final hardware:TSlotTableHardware;
  public final hasOutriggers:Bool;
  public final baseWidth:Float;
  public final baseDepth:Float;
  public final baseOffsetX:Float;
  public final baseOffsetY:Float;
  public final postBottom:Float;
  final mounts:Array<TableTopMount> = [];
  final operations:Array<TableMachining> = [];
  final bracketScrew:SocketHeadCapScrew;
  final slotNut:TableSlotNut;
  final frame:FrameAssembly = FrameAssembly();
  final names:Array<String> = [];
  final boxes:Array<TableBox> = [];
  final groups:Map<String, MachineAssembly> = [];

  public function new(public final width:Float,
      public final depth:Float,
      public final height:Float,
      profileName:String = "HFS5-4040",
      ?options:TSlotTableOptions) {
    super();
    topThickness = options?.topThickness ?? 10;
    frontInset = options?.frontInset ?? 0;
    footHeight = options?.footHeight ?? 30;
    lowerRailHeight = options?.lowerRailHeight ?? 220;
    rearBrace = options?.rearBrace ?? false;
    final footprint = options?.footprint;
    profile = TSlotExtrusion.forProfile(profileName);
    final s = profile.size;
    final resolvedHardware = options?.hardware ?? TSlotTableHardware.forProfile(profile);
    resolvedHardware.validate(profile);
    hardware = resolvedHardware;
    bracketScrew = SocketHeadCapScrew.metric(hardware.boltSize, hardware.bracketScrewLength(profile));
    slotNut = TableSlotNut(hardware);
    for (v in [width, depth, height, topThickness, footHeight,
      lowerRailHeight]) {
      if (!Math.isFinite(v) || v <= 0) throw "Table dimensions must be finite and positive";
    }
    if (profile.height != s) throw "Table requires a square extrusion profile";
    if (!Math.isFinite(frontInset) || frontInset < 0 || width <= 4 * s + hardware.screwSpec().counterboreDiameter + 2
      || depth - frontInset <= 4 * s || lowerRailHeight - 1.5 * s <= footHeight || lowerRailHeight + 2.5 * s
      >= height - topThickness) {
      throw "Table needs room for legs, rails, brackets and feet";
    }
    hasOutriggers = footprint != null;
    baseWidth = footprint?.width ?? width;
    baseDepth = footprint?.depth ?? depth - frontInset;
    baseOffsetX = footprint == null || footprint.offsetX == null ? 0 : footprint.offsetX;
    baseOffsetY = footprint == null ? frontInset / 2 : footprint.offsetY ?? 0;
    for (v in [baseWidth, baseDepth,
      baseOffsetX, baseOffsetY]) {
      if (!Math.isFinite(v)) throw "Base footprint dimensions and offsets must be finite";
    }
    if (baseWidth <= 0 || baseDepth <= 0 || baseOffsetX - baseWidth / 2 > -width / 2 + 1e-8
      || baseOffsetX + baseWidth / 2 < width / 2 - 1e-8 || baseOffsetY - baseDepth / 2 > -depth / 2 + frontInset + 1e-8
      || baseOffsetY + baseDepth / 2 < depth / 2 - 1e-8) {
      throw "Base footprint must contain the upper frame";
    }
    postBottom = hasOutriggers ? footHeight + hardware.footEngagement + 2 + s : footHeight;
    if (hasOutriggers && lowerRailHeight - 1.5 * s
      <= postBottom + s) {
      throw "Lower rails need clearance above the base and post mounting angles";
    }
    final locknut = HexNut.metric(hardware.footThread);
    if (locknut.acrossFlats / Math.cos(Math.PI / 6) >= s
      || footHeight <= 8 + locknut.height + 2 || height - topThickness - footHeight <= hardware.footEngagement
      + 2) {
      throw "Foot needs exposed adjustment space, a locknut and sufficient post engagement";
    }
    final topScrewLength = hardware.topScrewLength(profile, topThickness);
    final recess = topThickness + profile.modeledSlotDepth() - TSlotTableHardware.TIP_CLEARANCE - topScrewLength;
    if (recess > topThickness - 2 || profile.size * 0.7
      <= hardware.screwSpec().counterboreDiameter) {
      throw "Top counterbore does not fit plate or profile";
    }
    final x = width / 2 - s / 2;
    final front = -depth / 2 + s / 2 + frontInset;
    final back = depth / 2 - s / 2;
    final top = height - topThickness;
    final upper = top - s / 2;
    for (ix in [-1, 1]) {
      for (iy in [-1, 1]) {
        final px = ix * x;
        final py = iy < 0 ? front : back;
        final id = 'leg-$ix-$iy';
        member(id, {x: px, y: py, z: postBottom}, {x: px, y: py, z: top}, !hasOutriggers);
        if (!hasOutriggers) {
          operations.push({
            member: id,
            operation: "drill and tap from bottom",
            diameter: hardware.footSpec().tapDrill,
            depth: hardware.footEngagement + 2,
            thread: hardware.footThread
          });
          addFoot(ix, iy, px, py, locknut);
        }
      }
    }
    if (hasOutriggers) buildBase(x, front, back, locknut);

    for (level in [{id: "upper", z: upper}, {id: "lower", z: lowerRailHeight}]) {
      for (iy in [-1, 1]) {
        final py = iy < 0 ? front : back;
        member('${level.id}-cross-$iy', {x: -x + s / 2, y: py, z: level.z}, {x: x - s / 2, y: py, z: level.z});
      }
      for (ix in [-1, 1]) {
        member('${level.id}-side-$ix', {x: ix * x, y: front + s / 2, z: level.z}, {
          x: ix * x,
          y: back - s / 2,
          z: level.z
        });
      }
      // Each angle's local X points from the leg toward the rail, local Z is up.
      for (ix in [-1, 1]) {
        for (iy in [-1, 1]) {
          for (axis in 0...2) {
            final px = ix * x;
            final py = iy < 0 ? front : back;
            final alongX = axis == 0 ? -ix : 0;
            final alongY = axis == 1 ? -iy : 0;
            final pose = AxisBuilder.orient(px + alongX * s / 2,
              py + alongY * s / 2,
              level.z - s / 2,
              [-alongY, alongX, 0.0],
              [0.0, 0.0, 1.0]);
            angle('${level.id}-bracket-$ix-$iy-$axis', pose);

          }
        }
      }

    }
    final topScrew = SocketHeadCapScrew.metric(hardware.boltSize, topScrewLength);
    for (iy in [-1, 1]) {
      for (ix in [-1, 1]) {
        final mx = ix * (width / 2 - 2 * s);
        final my = iy < 0 ? front : back;
        mounts.push({
          x: mx,
          y: my,
          clearance: topScrew.spec.clearanceMedium,
          counterbore: topScrew.spec.counterboreDiameter,
          depth: recess
        });
        fasten('top-mount-$ix-$iy', AssemblyFrames.translation(mx, my, height - recess), topScrew);
      }
    }
    addPart("top", TableTop(width, depth, topThickness, mounts), AssemblyFrames.translation(0, 0, top));
    box("top", width, depth, topThickness, 0, 0, top);
    if (rearBrace) {
      final low = lowerRailHeight + 1.5 * s;
      final high = upper - 1.5 * s;
      final dz = high - low;
      final length = Math.sqrt(4 * x * x + dz * dz);
      final w = s * 0.7;
      final t = hardware.bracketThickness;
      if (dz <= 2 * s) throw "Rear brace needs more height between the rail levels";
      final pose = AxisBuilder.orient(-x, back + s / 2, low, [2 * x / length, 0.0, dz / length], [0.0, 1.0, 0.0]);
      addPart("rear-brace", TableRearBrace(length, w, t, hardware.screwSpec().clearanceMedium), pose);
      localBox("rear-brace", {width: w, depth: length + w, height: t}, pose, {x: 0, y: length / 2, z: 0});
      for (end in [0, 1]) {
        final bearing = AssemblyFrames.compose(pose, AssemblyFrames.translation(0, end * length, t));
        fasten('rear-brace-$end', bearing, null, [0.0, 0.0, 1.0]);
      }
    }
    finishGroups();
  }

  /** Resolve a manufacturing member name to its stable assembly occurrence path. */
  public function partPath(id:String):String return groupPath(id) + "/" + partName(id);

  function partName(id:String):String {
    for (prefix in [
      "upper-bracket-",
      "lower-bracket-",
      "post-base-",
      "top-mount-",
      "foot-plate-",
      "foot-locknut-",
      "foot-",
      "leg-"
    ]) {
      if (id.startsWith(prefix)) {
        final corner = Patterns.compile("^(-?1)-(-?1)(.*)$").find(id.removePrefix(prefix));
        if (corner != null) {
          return prefix + (corner.group(1)
            == "-1" ? "left" : "right") + "-" + (corner.group(2) == "-1" ? "front" : "rear") + corner.group(3);
        }
      }
    }
    for (prefix in ["base-side-",
      "upper-side-", "lower-side-", "base-joint-"]) {
      if (id.startsWith(prefix)) {
        if (id.endsWith("--1")) return id.removeSuffix("--1") + "-left";
        if (id.endsWith("-1")) return id.removeSuffix("-1") + "-right";
      }
    }
    for (prefix in ["upper-cross-", "lower-cross-"]) {
      if (id.startsWith(prefix)) {
        return prefix
          + (id.removePrefix(prefix) == "-1" ? "front" : "rear");
      }
    }
    return id;
  }

  function groupPath(id:String):String return [for (segment in logicalGroupPath(id)
    .split("/")) partName(segment)].join("/");

  function logicalGroupPath(id:String):String {
    if (id.startsWith("foot-")) {
      final corner = Patterns.compile("^foot-(?:plate-|locknut-)?(-?1)-(-?1)(?:-.*)?$").find(id);
      if (corner != null) {
        return "feet/" + (corner.group(1)
          == "-1" ? "left" : "right") + "-" + (corner.group(2) == "-1" ? "front" : "rear");
      }
    }
    if (id == "top" || id.startsWith("top-mount-")) return "worktop";
    if (id.startsWith("rear-brace")) return "bracing";
    final group = if (id.startsWith("base-")
      || id.startsWith("post-base-")) "base" else if (id.startsWith("lower-")) "lower-frame" else "upper-frame";
    final connection =
      Patterns.compile("^(.*(?:bracket-.*|joint-.*|post-base-.*?))-(?:leg|rail)-(?:screw|nut)$").find(id);
    if (connection != null) return group + "/connections/" + connection.group(1);
    if (id.contains("bracket-") || id.contains("joint-") || id.startsWith("post-base-")) {
      return group
        + "/connections/" + id;
    }
    return group;
  }

  function addPart(id:String, component:MachineComponent, ?pose:AssemblyFrame):Void {
    final path = groupPath(id);
    var group = groups.get(path);
    if (group == null) {
      group = MachineAssembly();
      groups.set(path, group);
    }
    group.addComponent(partName(id), component, pose);
  }

  function finishGroups():Void {
    var paths = [for (path in groups.keys()) path];
    for (path in paths) {
      var parent = path;
      while (true) {
        final split = parent.splitOnceLast("/");
        if (split == null) break;
        parent = split.before;
        if (!groups.exists(parent)) groups.set(parent, MachineAssembly());
      }
    }
    paths = [for (path in groups.keys()) path];
    paths.sort((a, b) -> a.split("/").length == b.split("/").length ? std.Comparison.compare(a,
      b) : b.split("/").length - a.split("/").length);
    for (path in paths) {
      final group = groups.get(path);
      if (group == null) continue;
      final split = path.splitOnceLast("/");
      if (split == null) {
        include(path, group);
      }
      else {
        final parentGroup = groups.get(split.before);
        parentGroup?.include(split.after, group);
      }
    }
  }

  function addFoot(ix:Int, iy:Int, x:Float, y:Float, locknut:HexNut):Void {
    addPart('foot-$ix-$iy',
      LevelingFoot.of(Foot(profile.size,
      8,
      materia.machine.standard.FastenerThreads.metric(hardware.footSpec().diameter, hardware.footSpec().pitch),
      7,
      footHeight + hardware.footEngagement,
      footHeight,
      ThreadRoot,
      NoCollar)),
      AssemblyFrames.translation(x, y, 0));
    box('foot-$ix-$iy', profile.size, profile.size, footHeight + hardware.footEngagement, x, y, 0);
    addPart('foot-locknut-$ix-$iy', locknut, AssemblyFrames.translation(x, y, footHeight - locknut.height));
    box('foot-locknut-$ix-$iy',
      locknut.acrossFlats / Math.cos(Math.PI / 6),
      locknut.acrossFlats / Math.cos(Math.PI / 6),
      locknut.height,
      x,
      y,
      footHeight - locknut.height);
  }

  /** Low frame with independent foot locations; cross members directly support every post row. */
  function buildBase(postX:Float, front:Float, back:Float, locknut:HexNut):Void {
    final s = profile.size;
    final plateThickness = hardware.footEngagement + 2;
    final railBottom = footHeight + plateThickness;
    final railZ = railBottom + s / 2;
    final left = baseOffsetX - baseWidth / 2 + s / 2;
    final right = baseOffsetX + baseWidth / 2 - s / 2;
    final minY = baseOffsetY - baseDepth / 2;
    final maxY = baseOffsetY + baseDepth / 2;
    final rows = [{id: "support-front", y: front}, {id: "support-back", y: back}];
    // A short side-rail overhang needs no extra overlapping cross member.
    if (front - (minY + s / 2) >= 3 * s + 1) rows.push({id: "end-front", y: minY + s / 2});
    if (maxY - s / 2 - back >= 3 * s + 1) rows.push({id: "end-back", y: maxY - s / 2});
    for (ix in [-1, 1]) {
      final x = ix < 0 ? left : right;
      member('base-side-$ix', {x: x, y: minY, z: railZ}, {x: x, y: maxY, z: railZ});
    }
    for (row in rows) {
      member('base-cross-${row.id}', {x: left + s / 2, y: row.y, z: railZ}, {x: right - s / 2, y: row.y, z: railZ});
      for (ix in [-1, 1]) {
        // A normal corner angle rotated into the horizontal plane joins both rails' side slots.
        final dx = -ix;
        final dy = row.id == "end-front" || row.id == "support-front" ? 1 : -1;
        final pose = AxisBuilder.orient((ix < 0 ? left : right) + dx * s / 2,
          row.y + dy * s / 2,
          railZ,
          [0.0, 0.0, -1.0 * ix * dy],
          [0.0, -1.0 * dy, 0.0]);
        angle('base-joint-${row.id}-$ix', pose);
      }
    }
    // Post feet bear on the cross rails; inverted angles clamp each post to its rail.
    for (ix in [-1, 1]) {
      for (iy in [-1, 1]) {
        final dx = -ix;
        angle('post-base-$ix-$iy',
          AxisBuilder.orient(ix * postX + dx * s / 2,
          iy < 0 ? front : back,
          postBottom,
          [0.0, -1.0 * dx, 0.0],
          [0.0, 0.0, -1.0]));
      }
    }
    final length = hardware.topScrewLength(profile, plateThickness);
    final recess = plateThickness + profile.modeledSlotDepth() - TSlotTableHardware.TIP_CLEARANCE - length;
    final screw = SocketHeadCapScrew.metric(hardware.boltSize, length);
    for (ix in [-1, 1]) {
      for (iy in [-1, 1]) {
        final x = ix < 0 ? left : right;
        final y = iy < 0 ? minY + s : maxY - s;
        final id = 'foot-plate-$ix-$iy';
        addPart(id, TableFootPlate(s, hardware, recess), AssemblyFrames.translation(x, y, footHeight));
        box(id, s, 2 * s, plateThickness, x, y, footHeight);
        operations.push({
          member: id,
          operation: "drill and tap foot adapter through",
          diameter: hardware.footSpec().tapDrill,
          depth: plateThickness,
          thread: hardware.footThread
        });
        for (side in [-1, 1]) {
          fasten('$id-mount-$side',
            AxisBuilder.orient(x, y + side * s / 2, footHeight + recess, [0.0, -1.0, 0.0], [0.0, 0.0, -1.0]),
            screw,
            [0.0, 1.0, 0.0]);
        }
        addFoot(ix, iy, x, y, locknut);
      }
    }
  }

  function angle(id:String, pose:AssemblyFrame):Void {
    final s = profile.size;
    final t = hardware.bracketThickness;
    final w = s * 0.7;
    addPart(id, TableAngle(s, t, w, hardware.screwSpec().clearanceMedium), pose);
    localBox(id + "-horizontal", {width: s, depth: w, height: t}, pose, {x: s / 2, y: 0, z: -t});
    localBox(id + "-vertical", {width: t, depth: w, height: s}, pose, {x: t / 2, y: 0, z: -s});
    fasten(id + "-leg",
      AssemblyFrames.compose(pose, AxisBuilder.orient(t, 0, -s / 2, [0.0, 1.0, 0.0], [1.0, 0.0, 0.0])));
    fasten(id + "-rail",
      AssemblyFrames.compose(pose, AxisBuilder.orient(s / 2, 0, -t, [0.0, -1.0, 0.0], [0.0, 0.0, -1.0])));
  }

  public function topMounts():Array<TableTopMount> return [for (m in mounts) {
    x: m.x, y: m.y, clearance: m.clearance, counterbore: m.counterbore, depth: m.depth
  }];
  /** Available extension about the nominal pose, limited by the drilled bore and 1.5D engagement.
   * Changing an assembled foot extension also changes that corner's top height. */
  public function footAdjustment():{nominal:Float, minimum:Float, maximum:Float} {
    final locknut = HexNut.catalog().get(hardware.footThread);
    return {
      nominal: footHeight,
      minimum: Math.max(8 + locknut.height + 2, footHeight - 2),
      maximum: footHeight + hardware.footEngagement - 1.5 * hardware.footSpec().diameter
    };
  }

  public function machining():Array<TableMachining> return [for (m in operations) {
    member: m.member, operation: m.operation, diameter: m.diameter, depth: m.depth, thread: m.thread
  }];

  /** Driver approach is normal to each bearing face. Slot plates are loaded from open rail ends. */
  function fasten(id:String, bearing:AssemblyFrame, ?screw:SocketHeadCapScrew, ?nutAlong:Array<Float>):Void {
    if (screw == null) screw = bracketScrew;
    addPart(id + "-screw", screw, bearing);
    localBox(id + "-screw",
      {width: screw.spec.headDiameter, depth: screw.spec.headDiameter, height: screw.length + screw.spec.headHeight},
      bearing,
      {x: 0, y: 0, z: -screw.length});
    // Screw enters the extrusion's face at a depth `length-slotDepth+tipClearance` from the head bearing.
    var nutPose = AssemblyFrames.compose(bearing,
      AxisBuilder.orient(0,
      0,
      -screw.length + profile.modeledSlotDepth() - TSlotTableHardware.TIP_CLEARANCE - hardware.nutDepth(profile),
      [0.0, 1.0, 0.0],
      [0.0, 0.0, -1.0]));
    if (nutAlong != null) {
      final inward = AssemblyFrames.transformVector(bearing, 0, 0, -1);
      final across = [
        inward.y * nutAlong[2] - inward.z * nutAlong[1],
        inward.z * nutAlong[0] - inward.x * nutAlong[2],
        inward.x * nutAlong[1] - inward.y * nutAlong[0]
      ];
      nutPose = AxisBuilder.orient(nutPose.x, nutPose.y, nutPose.z, across, [inward.x, inward.y, inward.z]);
    }
    addPart(id + "-nut", slotNut, nutPose);
    localBox(id + "-nut",
      {width: hardware.nutLength, depth: hardware.nutWidth, height: hardware.nutThickness},
      nutPose,
      {x: 0, y: 0, z: 0});
  }

  function localBox(id:String, size:TableExtent, pose:AssemblyFrame, offset:TablePoint):Void boxes.push({
    id: id,
    frame: AssemblyFrames.compose(pose, AssemblyFrames.translation(offset.x, offset.y, offset.z)),
    width: size.width,
    depth: size.depth,
    height: size.height
  });

  public function cutList():Array<CutListLine> return frame.cutList();
  public function memberCuts():Array<{name:String, length:Float}> return [for (name in names) {
    name: name, length: frame.cutLength(name)
  }];

  /** Conservative individual envelopes; slot cavities and foot-pad corners are filled. */
  public function collisionPieces():Array<{id:String,
    frame:AssemblyFrame, vertices:Array<Float>}> return [for (b in boxes) {
      final vertices:Array<Float> = [];
      for (x in [-b.width / 2, b.width / 2]) {
        for (y in [-b.depth / 2, b.depth / 2]) {
          for (z in [0.0, b.height]) {
            vertices.push(x);
            vertices.push(y);
            vertices.push(z);
          }
        }
      }
      {
        id: collisionPath(b.id),
        frame: AssemblyFrames.compose(AssemblyFrames.translation(0, 0, 0), b.frame), vertices: vertices
      };
    }];

  function collisionPath(id:String):String {
    for (suffix in ["-horizontal", "-vertical"]) {
      if (id.endsWith(suffix)) return partPath(id.removeSuffix(suffix)) + suffix;
    }
    return partPath(id);
  }

  function member(id:String, start:TablePoint, end:TablePoint, foot:Bool = false):Void {
    final x0 = start.x;
    final y0 = start.y;
    final z0 = start.z;
    final x1 = end.x;
    final y1 = end.y;
    final z1 = end.z;
    frame.point(id + "-start", x0, y0, z0);
    frame.point(id + "-end", x1, y1, z1);
    frame.member(id, id + "-start", id + "-end", profile);
    names.push(id);
    final length = frame.length(id);
    final along = [(x1 - x0) / length, (y1 - y0) / length, (z1 - z0) / length];
    addPart(id,
      TableExtrusion(profile, length, foot ? hardware : null),
      AxisBuilder.orient(x0, y0, z0, z0 == z1 ? [0.0, 0.0, 1.0] : [0.0, 1.0, 0.0], along));
    final s = profile.size;
    box(id,
      Math.abs(x1 - x0) + (x0 == x1 ? s : 0),
      Math.abs(y1 - y0) + (y0 == y1 ? s : 0),
      Math.abs(z1 - z0) + (z0 == z1 ? s : 0),
      (x0 + x1) / 2,
      (y0 + y1) / 2,
      Math.min(z0, z1) - (z0 == z1 ? s / 2 : 0));
  }
  function box(id:String, w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Void boxes.push({
    id: id,
    frame: AssemblyFrames.translation(x, y, z),
    width: w,
    depth: d,
    height: h
  });
}
