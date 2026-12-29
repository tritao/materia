import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.component.PartRecordings;
import materia.machine.gantry.Gantry;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.standard.SocketSetScrew;
import materia.machine.structural.RectTubeMember;
import materia.assembly.AssemblyFrames as F;

/** A machine member a service tool's envelope cuts into, with the axis parked for that access. */
typedef ToolClash = {
  tool:String,
  other:String,
  axis:String,
  parkMm:Float,
  intersectionMm3:Float
};

/** Occupied service-tool volumes with the carriage parked at the far endpoint.
 * Hex keys are short hardened L keys, not an impossible long straight shaft
 * driven through the fixed rail. Both handle directions are tried explicitly. */
class RackMountServiceChecks {
  static function recordKey(b:DocumentBuilder, radius:Float, driveTop:Float, maximum:Float, sign:Float,
      bend:Float):Feature {
    final elbow = maximum - radius;
    if (bend < radius
      || elbow - bend < driveTop + 0.01) {
      throw "Short key bend enters the drive head; choose a longer leg";
    }
    final stem = b.cylinderZ(radius, driveTop, elbow);
    final arm = b.placeFrame(b.cylinder(radius, 80),
      materia.machine.assembly.AxisBuilder.orient(0, 0, elbow, [1.0, 0, 0], [0.0, sign, 0]));
    // Contains the complete curved bend, including its inner diagonal. No
    // unmodelled material is allowed between two perpendicular cylinders.
    // For bend centreline radius B >= tool radius R, the swept quarter
    // circle has z_min=elbow-B, not elbow-B-R: the cross-section is normal
    // to its changing tangent. Debit the full X/Y envelope conservatively.
    final lowY = -radius;
    final highY = bend + radius;
    final lowZ = elbow - bend;
    final corner = b.translate(b.block(2 * radius, highY - lowY, maximum - lowZ), 0, sign * (lowY + highY) / 2, lowZ);
    return b.unionAll([stem, arm, corner]);
  }
  /** Purpose-sized thin open spanner envelope; opening follows the same
   * nominal hex profile as the part. Confirm a purchased tool fits these bounds,
   * or cut the stated plate tool before commissioning. */
  static function recordSpanner(b:DocumentBuilder, af:Float, thickness:Float, z:Float):Feature {
    final outer = af / 2 + 4.2;
    final handle = b.translate(b.block(10.4, 90, thickness), 0, -45, z);
    final stock = b.unionAll([b.cylinderZ(outer, z, z + thickness), handle]);
    final mouth = b.translate(b.block(af + 0.4, outer + 2, thickness + 2), 0, (outer + 2) / 2, z - 1);
    final hex = b.extrude(b.polygon(materia.cad.modeling.Polygon.regular(6, af + 0.4), Plane.XY().offset(z - 1)),
      thickness + 2);
    return b.cutAll(stock, [hex, mouth]);
  }
  public static function run(machine:Gantry, bed:Float):Void {
    final state = AssemblyState(machine.definition());
    var rows:Array<ToolClash> = [];
    final selected:Array<std.json.JsonValue> = [];
    final spanners:Array<std.json.JsonValue> = [];
    var tools = 0;
    var tested = 0;
    final members = machine.components();
    final chainBoxes:Map<String, PartBox> = [];
    final chainPoses:Array<std.json.JsonValue> = [];
    PosedParts.scope(cache -> {
      function tool(id:String,
          build:(DocumentBuilder) -> Feature,
          pose:materia.assembly.AssemblyRecord.AssemblyFrame,
          axis:String,
          ?movingMember:String):Array<ToolClash> {
        final direction = machine.axisDirection(axis), reference = machine.zeroPose(axis == "x" ? "xCarriage" : "beam");
        final q = (pose.x
          - reference.x) * direction[0] + (pose.y - reference.y) * direction[1] + (pose.z - reference.z)
          * direction[2];
        final limits = [for (a in machine.axes) if (a.id == axis) a][0];
        final park = if (movingMember != null)(limits.lower + limits.upper) / 2
          else if (q < (limits.lower + limits.upper) / 2) limits.upper else limits.lower;
        for (a in machine.axes) state.setJoint(a.id, a.id == axis ? park : 0);
        state.forwardKinematics();
        final atTool = movingMember == null ? pose : state.worldPose(movingMember);
        final occupied = PartRecordings.evaluate(b -> b.placeFrame(build(b), atTool)),
          box = PosedParts.boxOf(occupied),
          clashes:Array<ToolClash> = [];
        tools++;
        {
          defer occupied.close();
          for (m in members) {
            final at = state.worldPose(m.id);
            var chainBinding:Null<materia.machine.motion.CableChain> = null,
              chainPosition = 0.0,
              chainBox:Null<PartBox> = null;
            for (binding in machine.cableChainBindings) {
              if (binding.member == m.id) {
                final position = state.joint(binding.axis) + binding.positionOffset, key = m.id + ":" + position;
                if (!chainBoxes.exists(key)) {
                  final routed = binding.chain.geometryAt(position);
                  chainBoxes.set(key, PosedParts.boxOf(routed));
                  routed.close();
                  chainPoses.push(materia.project.CanonicalJson.toJsonValue({
                    member: m.id,
                    axis: binding.axis,
                    positionMm: position
                  }));
                }
                chainBinding = binding.chain;
                chainPosition = position;
                chainBox = chainBoxes.get(key);
              }
            }
            final bounds = if (chainBinding != null && chainBox != null) PosedParts.carried(chainBox, at)
              else cache.box(m.component, at);
            if (PosedParts.apart(box, bounds)) continue;
            final activeChain = chainBinding;
            final part = activeChain == null ? cache.posed(m.component, at)
              : PartRecordings.evaluate(b -> b.placeFrame(activeChain.recordAt(b, chainPosition, Preview), at)),
              common = occupied.intersect(part),
              volume = common.volume();
            common.close();
            part.close();
            tested++;
            if (volume > 0.001) {
              clashes.push({
                tool: id,
                other: m.id,
                axis: axis,
                parkMm: park,
                intersectionMm3: volume
              });
            }
          }
        }
        return clashes;
      }
      for (m in members) {
        if ((m.component is RectTubeMember)) {
          final tube = cast(m.component, RectTubeMember);
          for (h in tube.drilling) {
            if (h.id.endsWith("-cassette-entry")) {
              rows = rows.concat(tool(h.id,
                b -> b.cylinderZ(11.82, -100, 0.2),
                F.compose(machine.zeroPose(m.id), h.frame),
                h.id.startsWith("rackMountX") ? "x" : "y"));
            }
          }
        }
      }
      for (m in members) {
        if (!m.id.startsWith("rackMount") && !m.id.startsWith("pinion")) continue;
        var af:Float, driveTop:Float, maximum:Float;
        if ((m.component is SocketHeadCapScrew)) {
          final screw = cast(m.component, SocketHeadCapScrew);
          if (screw.diameter == 3) continue; // cassette cover is serviced on the bench
          af = screw.spec.socketSize;
          driveTop = screw.spec.headHeight;
          maximum = driveTop - screw.spec.socketDepth + (m.id.contains("WebBolt") ? 12 : 16);
        } else if ((m.component is SocketSetScrew)) {
          final screw = cast(m.component, SocketSetScrew);
          af = screw.socketSize;
          driveTop = 0;
          maximum = -screw.socketDepth + (af <= 2 ? 10 : 12);
        } else {
          continue;
        }
        final axis = m.id.startsWith("rackMountX") || m.id.startsWith("pinionX") ? "x" : "y";
        final moving = m.id.startsWith("pinion") ? m.id : null;
        final radius = af / Math.sqrt(3) + 0.1,
          bend = Math.max(af, radius + 1);
        final positive = tool(m.id + "-key-positive", b -> recordKey(b, radius, driveTop, maximum, 1, bend),
          machine.zeroPose(m.id), axis, moving);
        if (positive.length == 0) {
          selected.push(materia.project.CanonicalJson.toJsonValue({
            id: m.id,
            handleDirection: 1,
            afMm: af,
            maximumProjectionMm: maximum,
            maximumBendCentrelineRadiusMm: bend
          }));
          continue;
        }
        final negative = tool(m.id + "-key-negative", b -> recordKey(b, radius, driveTop, maximum, -1, bend),
          machine.zeroPose(m.id), axis, moving);
        if (negative.length == 0) {
          selected.push(materia.project.CanonicalJson.toJsonValue({
            id: m.id,
            handleDirection: -1,
            afMm: af,
            maximumProjectionMm: maximum,
            maximumBendCentrelineRadiusMm: bend
          }));
        }
        else {
          rows = rows.concat(positive);
          rows = rows.concat(negative);
        }
      }
      for (m in members) {
        if (m.id.endsWith("SpringAdjuster") || m.id.endsWith("SpringAdjusterNut")) {
          final adjuster = m.id.endsWith("SpringAdjuster");
          final af = adjuster
            ? materia.machine.motion.transmission.PinionPreloadHardware.PinionPreloadAdjuster.WRENCH_AF
            : cast(m.component,
            HexNut).spec.acrossFlats;
          final height = adjuster
            ? materia.machine.motion.transmission.PinionPreloadHardware.PinionPreloadAdjuster.HEAD_HEIGHT
            : cast(m.component,
            HexNut).spec.height;
          final thickness = adjuster ? 3.0 : 5.0,
            z = (height - thickness) / 2,
            axis = m.id.startsWith("pinionX") ? "x" : "y";
          var all:Array<ToolClash> = [], passed = false;
          for (turn in 0...4) {
            final angle = turn * Math.PI / 2, c = Math.cos(angle), v = Math.sin(angle);
            final turnFrame = F.fromRotationMatrix(0, 0, 0, [c, -v, 0, v, c, 0, 0, 0, 1]);
            final clashes = tool(m.id + "-spanner-" + turn,
              b -> b.placeFrame(recordSpanner(b, af, thickness, z), turnFrame),
              machine.zeroPose(m.id), axis, m.id);
            if (clashes.length == 0) {
              spanners.push(materia.project.CanonicalJson.toJsonValue({
                id: m.id,
                quarterTurn: turn,
                afMm: af,
                thicknessMm: thickness,
                outerHeadRadiusMm: af / 2 + 4.2,
                handleLengthMm: 90
              }));
              passed = true;
              break;
            }
            all = all.concat(clashes);
          }
          if (!passed) rows = rows.concat(all);
        }
      }
    });
    std.fs.Files.writeText('build/router-mount-implementation/service-' + bed.toInt() + '.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        bedMm: bed,
        toolTrials: tools,
        nativePairs: tested,
        selectedKeys: selected,
        selectedSpanners: spanners,
        routedChainPoses: chainPoses,
        failures: rows,
        status: rows.length
          == 0 ? "PASS" : "FAIL",
        envelopes: {
          cassetteApproachRadiusMm: 11.82,
          cassetteApproachLengthMm: 100,
          hexKeyHandleLengthMm: 80,
          hexKeyRadialAllowanceMm: 0.1
        },
        assumptions: [
          "Hardened L keys with at most the stated centreline bend radius and stated outside projection; verify actual tool dimensions",
          "One side window per section, magnetic/guide-rod transfer at neutral height, no underside wrench access",
          "Cassette cover screws are serviced after removal; preload adjuster/locknut use the recorded thin spanner envelopes",
          "Cable chains use geometryAt at the actual parked joint coordinate plus binding offset, not the static zero-position display mesh"
        ]
      }),
      "  ")).unwrap();
    println('Rack mount service ' + bed + ': ' + tools + ' tool trials, ' + rows.length + ' clashes');
    _ = std.io.Stdio.stdout().flush();
    if (rows.length > 0) throw "Mount service access fails; see report";
  }
}
