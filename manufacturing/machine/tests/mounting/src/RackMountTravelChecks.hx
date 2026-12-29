import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.gantry.Gantry;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyFrames as F;

private typedef TravelPart = {
  id:String,
  shape:Part,
  box:PartBox,
  motion:Array<Array<Float>>,
  hinge:Null<String>,
  hingeRadius:Float,
  rotary:Null<String>
};

/** Continuous translational clearance certificate for the new mount against the
 * rest of the machine. Native distance is 1-Lipschitz under relative translation:
 * d(mid) - sum(norm(relative axis vector)*half interval) bounds an entire cell.
 * Unresolved cells fail; samples alone never certify a pass. Same-motion fixed
 * interfaces and the bounded pivot's internal fits are qualified separately. */
class RackMountTravelChecks {
  static function focused(id:String):Bool return id.startsWith("rackMount") || id.startsWith("pinion")
    || id.startsWith("switchY") || id.startsWith("switchTriggerY");
  static function norm(v:Array<Float>):Float return Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  static function boxDistance(a:PartBox, b:PartBox):Float {
    final x = Math.max(0, Math.max(a.minX - b.maxX, b.minX - a.maxX));
    final y = Math.max(0, Math.max(a.minY - b.maxY, b.minY - a.maxY));
    final z = Math.max(0, Math.max(a.minZ - b.maxZ, b.minZ - a.maxZ));
    return Math.sqrt(x * x + y * y + z * z);
  }
  static function swept(p:TravelPart, lo:Array<Float>, hi:Array<Float>, inflate:Float):PartBox {
    return sweptBox(p.box, p.motion, lo, hi, inflate);
  }
  static function sweptBox(box:PartBox,
      motion:Array<Array<Float>>, lo:Array<Float>, hi:Array<Float>, inflate:Float):PartBox {
    final low = [box.minX - inflate, box.minY - inflate, box.minZ - inflate];
    final high = [box.maxX + inflate, box.maxY + inflate, box.maxZ + inflate];
    for (k in 0...motion.length) {
      for (d in 0...3) {
        low[d] += Math.min(motion[k][d] * lo[k], motion[k][d] * hi[k]);
        high[d] += Math.max(motion[k][d] * lo[k], motion[k][d] * hi[k]);
      }
    }
    return PartBox(low[0], low[1], low[2], high[0], high[1], high[2]);
  }
  public static function run(machine:Gantry, bed:Float, ?onlyAxis:String):Void {
    final definition = machine.definition();
    final parents:Map<String, KinematicJoint> = [];
    for (j in definition.joints) {
      if (j.role == AssemblyJointRole.Tree) parents.set(j.child, j);
    }
    final axes = ["x", "y", "z"];
    final lo = [for (a in machine.axes) a.lower - machine.axisOvertravel(a.id)];
    final hi = [for (a in machine.axes) a.upper + machine.axisOvertravel(a.id)];
    final directions = [for (id in axes) machine.axisDirection(id).copy()];
    final state = materia.cad.modeling.AssemblyState(definition);
    for (j in definition.joints) {
      if (j.role == AssemblyJointRole.Tree
        && j.type == AssemblyJointType.Prismatic && !axes.contains(j.id)) {
        final lower = j.limits.lower;
        final upper = j.limits.upper;
        if (lower == null || upper == null) throw "Unbounded accessory slide: " + j.id;
        if (j.defaultValue != 0) throw "Accessory sweep needs a zero-coordinate geometry datum: " + j.id;
        final room = j.limits.overtravel ?? 0;
        axes.push(j.id);
        lo.push(lower - room);
        hi.push(upper + room);
        final parent = state.worldConnector(j.parent, j.parentConnector);
        final v = F.transformVector(parent,
          j.axis.x,
          j.axis.y,
          j.axis.z);
        final scale = Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
        directions.push([v.x / scale, v.y / scale, v.z / scale]);
      }
    }
    final parts:Array<TravelPart> = [];
    final failures:Array<std.json.JsonValue> = [];
    var proofs = 0;
    var nativeCalls = 0;
    var skippedFits = 0;
    final qualifiedFits:Array<std.json.JsonValue> = [];
    final pinionSweeps:Array<std.json.JsonValue> = [];
    function ancestors(id:String):Array<KinematicJoint> {
      final rows:Array<KinematicJoint> = [];
      final seen:Map<String, Bool> = [];
      while (parents.exists(id)) {
        if (seen.exists(id)) throw "Joint cycle";
        seen.set(id, true);
        final j = parents.get(id);
        if (j == null) throw "Missing parent joint";
        rows.push(j);
        id = j.parent;
      }
      return rows;
    }
    PosedParts.scope(cache -> {
      defer {
        for (p in parts) p.shape.close();
      }
      for (m in machine.components()) {
        var ancestry = ancestors(m.id), motion = [for (_ in axes) [0.0, 0, 0]], hinge:Null<String> = null;
        for (j in ancestry) {
          if (j.type == AssemblyJointType.Prismatic) {
            final k = axes.indexOf(j.id);
            if (k < 0) throw "Unmodelled translating joint " + j.id;
            motion[k] = directions[k];
          }
          if (j.type == Revolute) {
            if (hinge != null) throw "Nested pivot needs an explicit sweep";
            hinge = j.child;
          }
        }
        var posed:Null<Part> = null,
          pivotEnclosed = false,
          rotary = [for (j in ancestry) if (j.type == Continuous) j];
        // A chain's Envelope contains every routed position, including overtravel.
        // It is deliberately conservative and does not rely on interpolation of CAD.
        for (binding in machine.cableChainBindings) {
          if (binding.member == m.id) {
            posed = cache.posed(binding.chain, machine.zeroPose(m.id), Envelope);
          }
        }
        if (posed == null) {
          if (rotary.length > 0) {
            // All translational gantry rotary members are coaxial with their local Z.
            // Verify that fact from joint frames before using the enclosing cylinder.
            var own = cache.box(m.component, F.identity()), radius = 0.0;
            for (x in [own.minX, own.maxX]) {
              for (y in [own.minY, own.maxY]) {
                radius = Math.max(radius,
                  Math.sqrt(x * x + y * y));
              }
            }
            if ((m.component is materia.machine.motion.transmission.HelicalPinion)) {
              final pinion = cast(m.component, materia.machine.motion.transmission.HelicalPinion);
              // The diagonal of a gear's square bounding box is not its tip
              // radius. Prove containment of the actual lofted teeth instead.
              final gearRadius = pinion.pitchDiameter() / 2 + pinion.n("normalModule") + 0.05;
              final faceWidth = pinion.n("faceWidth");
              final local = materia.machine.component.PartRecordings.evaluate(b -> b.cylinder(gearRadius, faceWidth));
              final outside = cache.local(m.component).subtract(local);
              final escapedVolume = outside.volume();
              outside.close();
              local.close();
              if (!Math.isFinite(escapedVolume)
                || escapedVolume > 1e-6) {
                throw "Pinion rotation envelope does not contain its native teeth: " + m.id;
              }
              if (hinge != null) {
                final joint = parents.get(hinge);
                if (joint == null || joint.defaultValue != 0 || joint.limits.lower == null
                  || joint.limits.upper == null) {
                  throw "Pinion pivot needs bounded zero-datum angular limits";
                }
                final pivot = state.worldConnector(joint.parent,
                  joint.parentConnector),
                  inverse = F.inverse(machine.zeroPose(m.id)),
                  h = F.transformPoint(inverse,
                    pivot.x,
                    pivot.y,
                    pivot.z),
                  worldAxis = F.transformVector(pivot,
                    joint.axis.x,
                    joint.axis.y,
                    joint.axis.z),
                  axis = F.transformVector(inverse,
                    worldAxis.x,
                    worldAxis.y,
                    worldAxis.z);
                if (Math.abs(axis.x) + Math.abs(axis.y) + Math.abs(Math.abs(axis.z) - 1)
                  > 1e-6) {
                  throw "Pinion passive pivot must be parallel to its shaft";
                }
                final low:Float = joint.limits.lower ?? throw Exception("Missing lower"),
                  high:Float = joint.limits.upper ?? throw Exception("Missing upper");
                if (low > 0 || high < 0 || high - low > Math.PI) throw "Unsupported pinion pivot sweep";
                final mid = (low + high) / 2 * (axis.z < 0 ? -1 : 1),
                  reach = Math.sqrt(h.x * h.x + h.y * h.y),
                  extra = 2 * reach * Math.sin((high - low) / 4) + 0.001,
                  cx = h.x - Math.cos(mid) * h.x + Math.sin(mid) * h.y,
                  cy = h.y - Math.sin(mid) * h.x - Math.cos(mid) * h.y;
                // Every centre on the pivot arc lies within this chord-radius
                // disk about its midpoint. The rotor disk is invariant about Z;
                // their Minkowski sum encloses the complete passive stroke.
                final envelope =
                  materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(gearRadius
                  + extra, -0.001, faceWidth + 0.001, cx, cy), machine.zeroPose(m.id)));
                for (angle in [low, 0.0, high]) {
                  state.setJoint(joint.id, angle);
                  state.forwardKinematics();
                  final moved = cache.posed(m.component, state.worldPose(m.id));
                  final escaped = moved.subtract(envelope), volume = escaped.volume();
                  escaped.close();
                  moved.close();
                  if (!Math.isFinite(volume)
                    || volume > 1e-6) {
                    envelope.close();
                    throw "Native pinion escapes its analytic pivot envelope";
                  }
                }
                state.setJoint(joint.id, 0);
                state.forwardKinematics();
                posed = envelope;
                pinionSweeps.push(materia.project.CanonicalJson.toJsonValue({
                  id: m.id,
                  lowRad: low,
                  highRad: high,
                  reachMm: reach,
                  centreLocalMm: [cx, cy, 0.0],
                  addedRadiusMm: extra,
                  rotorRadiusMm: gearRadius,
                  numericalPaddingMm: 0.001,
                  qualification: "whole-arc chord bound; native tooth containment and FK endpoint regressions"
                }));
                pivotEnclosed = true;
              } else {
                posed = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinder(gearRadius,
                  faceWidth), machine.zeroPose(m.id)));
              }
            } else if ((m.component is materia.machine.motion.SteppedShaft)) {
              // Preserve actual shoulders; a single max-radius cylinder would fill
              // the gearbox's smaller bore with an imaginary shaft collar.
              final shaft = cast(m.component, materia.machine.motion.SteppedShaft);
              posed = materia.machine.component.PartRecordings.evaluate(b -> {
                var segments:Array<materia.cad.parametric.Feature> = [], z0 = 0.0;
                for (section in shaft.sections) {
                  segments.push(b.cylinderZ(section.diameter / 2, z0, z0 + section.length));
                  z0 += section.length;
                }
                b.placeFrame(b.unionAll(segments), machine.zeroPose(m.id));
              });
            } else {
              posed = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(radius, own.minZ,
                own.maxZ), machine.zeroPose(m.id)));
            }
            // Refuse a silently off-axis envelope if the joint's shaft is elsewhere.
            final shaft = machine.zeroPose(rotary[0].child),
              relative = F.compose(F.inverse(shaft),
                machine.zeroPose(m.id));
            final z = F.transformVector(relative, 0, 0, 1);
            if (Math.abs(relative.x) + Math.abs(relative.y) > 1e-6
              || Math.abs(z.x) + Math.abs(z.y) > 1e-6) {
              posed?.close();
              throw "Noncoaxial rotary member needs a sweep: " + m.id;
            }
          } else {
            posed = cache.posed(m.component, machine.zeroPose(m.id));
          }
        }
        if (posed == null) throw 'Missing local shape for ${m.id}';
        var radius = 0.0;
        if (hinge != null && !pivotEnclosed) {
          final relative = F.compose(F.inverse(machine.zeroPose(hinge)), machine.zeroPose(m.id));
          final bounds = PosedParts.carried(cache.box(m.component, F.identity()), relative);
          for (x in [bounds.minX, bounds.maxX]) {
            for (y in [bounds.minY, bounds.maxY]) {
              radius = Math.max(radius,
                Math.sqrt(x * x + y * y));
            }
          }
        }
        parts.push({
          id: m.id,
          shape: posed,
          box: PosedParts.boxOf(posed),
          motion: motion,
          hinge: hinge,
          hingeRadius: radius,
          rotary: rotary.length == 0 ? null : rotary[0].id
        });
      }
      println('Mount continuous sweep prepared ' + parts.length + ' parts, bed ' + bed);
      _ = std.io.Stdio.stdout().flush();
      final maximumAngle = materia.machine.structural.RadialPinionAssembly.upperAngle();
      final sweptBoxes = [for (p in parts) swept(p, lo, hi, 0)];
      for (i in 0...parts.length) {
        for (j in i + 1...parts.length) {
          final a = parts[i], b = parts[j];
          if (!focused(a.id) && !focused(b.id)) continue;
          final relative = [for (k in 0...axes.length) [for (d in 0...3) a.motion[k][d] - b.motion[k][d]]];
          final weights = [for (v in relative) norm(v)];
          final only = onlyAxis;
          if (only != null && weights[axes.indexOf(only)] == 0) continue;
          var weightSum = 0.0;
          for (w in weights) weightSum += w;
          if (weightSum == 0 && a.hinge == b.hinge && a.rotary == b.rotary) {
            skippedFits++;
            continue;
          }
          // Tooth engagement is intentional; the independent periodic mesh check
          // verifies the real teeth. It cannot be tested with an outer cylinder.
          if ((a.id == "pinionX" && b.id == "rackX") || (b.id == "pinionX" && a.id == "rackX") || (a.id == "pinionYLeft"
            && b.id == "rackYLeft") || (b.id == "pinionYLeft" && a.id == "rackYLeft") || (a.id == "pinionYRight"
            && b.id == "rackYRight") || (b.id == "pinionYRight" && a.id == "rackYRight")) {
            continue;
          }
          final inflation = a.hinge == b.hinge ? 0 : (a.hingeRadius + b.hingeRadius) * maximumAngle;
          final boxGap = boxDistance(sweptBoxes[i], sweptBoxes[j]);
          if (boxGap >= 1.5 + inflation) {
            proofs++;
            continue;
          }
          final fit = RackMountInterfaces.boundedMotionFit(machine, a.id, b.id);
          if (fit != null) {
            qualifiedFits.push(materia.project.CanonicalJson.toJsonValue({a: a.id, b: b.id, qualification: fit}));
            continue;
          }
          final tolerance = RackMountInterfaces.sameFitAssembly(machine, a.id, b.id) ? 0.15 : 1.5;
          final required = tolerance + inflation;
          // Remove common translation before bounding the pair. This remains an
          // enclosure of every relative pose, including simultaneous axis motion.
          if (boxGap >= required || boxDistance(sweptBox(a.box, relative, lo, hi, 0), b.box) >= required) {
            proofs++;
            continue;
          }
          var cells = [{low: lo.copy(),
            high: hi.copy()}],
            tested = 0,
            failed = false,
            minDistance = Math.POSITIVE_INFINITY;
          while (cells.length > 0 && !failed) {
            if (++tested > 20000) {
              failures.push(materia.project.CanonicalJson.toJsonValue({
                a: a.id,
                b: b.id,
                reason: "interval limit; clearance not certified"
              }));
              failed = true;
              break;
            }
            final cell = cells.pop();
            if (cell == null) throw "Missing interval cell";
            if (boxDistance(sweptBox(a.box, relative, cell.low, cell.high, 0), b.box) >= required) continue;
            var mid = [for (k in 0...axes.length)(cell.low[k] + cell.high[k]) / 2],
              delta = [0.0, 0, 0],
              radius = 0.0,
              split = -1,
              largest = 0.0;
            for (k in 0...axes.length) {
              final span = weights[k] * (cell.high[k] - cell.low[k]) / 2;
              radius += span;
              if (span > largest) {
                largest = span;
                split = k;
              }
              for (d in 0...3) delta[d] += relative[k][d] * mid[k];
            }
            final moved = a.shape.translated(materia.cad.modeling.Vector(delta[0], delta[1], delta[2]));
            final distance = moved.distance(b.shape);
            moved.close();
            nativeCalls++;
            if (nativeCalls % 1000 == 0) {
              println('Mount sweep progress ' + bed
                + ': ' + nativeCalls + ' distances, ' + proofs + ' certified pairs; checking ' + a.id + ' / ' + b.id);
              _ = std.io.Stdio.stdout().flush();
            }
            minDistance = Math.min(minDistance, distance);
            if (!Math.isFinite(distance) || distance < 0) throw "Native distance failed";
            if (distance - radius >= required) continue;
            if (distance < required || largest < 0.01) {
              failures.push(materia.project.CanonicalJson.toJsonValue({
                a: a.id,
                b: b.id,
                poseMm: mid,
                distanceMm: distance,
                requiredMm: required,
                passiveAllowanceMm: inflation,
                reason: distance < required ? "clearance below tolerance envelope" : "unresolved interval"
              }));
              failed = true;
              break;
            }
            final left = {low: cell.low.copy(), high: cell.high.copy()},
              right = {
                low: cell.low.copy(),
                high: cell.high.copy()
              };
            left.high[split] = mid[split];
            right.low[split] = mid[split];
            cells.push(left);
            cells.push(right);
          }
          if (!failed) proofs++;
        }
      }
    });
    final output = {
      bedMm: bed,
      toleranceMm: 1.5,
      rangeMm: {axes: axes, low: lo, high: hi},
      certifiedPairs: proofs,
      nativeDistances: nativeCalls,
      fixedInterfacePairsExcluded: skippedFits,
      qualifiedFits: qualifiedFits,
      passivePinionEnvelopes: pinionSweeps,
      failures: failures,
      status: failures.length
        == 0 ? "continuous sweep passes; declared fits and mesh have separate qualifications" : "FAIL"
    };
    std.fs.Files.writeText('build/router-mount-implementation/travel-' + bed.toInt() + '.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(output), "  ")).unwrap();
    println('Mount continuous sweep '
      + bed + ': ' + proofs + ' certified pairs, ' + nativeCalls + ' distances, ' + failures.length + ' failures');
    _ = std.io.Stdio.stdout().flush();
    if (failures.length > 0) throw "Mount travel clearance failed; see report";
  }
  public static function main():Void {
    final bed = std.process.Environment.arguments().length > 0
      ? Float.parse((std.process.Environment.arguments()[0]).trim()).unwrapOr(Float.NaN) : 2600.0;
    if (bed != 2600 && bed != 3150) throw "Choose a supported bed";
    final machine = SheetRouter(SheetRouterSpec(bed));
    machine.check().throwIfErrors();
    run(machine, bed);
  }
}
