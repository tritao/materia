package materia.toolpath.motion;

import materia.motion.kinematics.RuledKinematics;
import materia.motion.kinematics.WireSetKinematics;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSet;

/** The four tower axes and the installed wire's physical line/spring model.
    Travel is in logical tower metres, ordered left X/Y then right U/V. */
class WireBinding {
  public final axisIds:Array<String>;
  public private(set) var lower:Null<Array<Float>> = null;
  public private(set) var upper:Null<Array<Float>> = null;
  public private(set) var process:Null<WireProcessSettings> = null;

  public function setProcess(value:WireProcessSettings):Void {
    if (value == null) throw "Wire process envelope is required";
    process = value;
  }

  public function new(public final kinematics:RuledKinematics, ?axisIds:Array<String>) {
    if (kinematics == null || kinematics.jointCount() != 4)
      throw "Wire binding needs installed four-axis wire geometry";
    this.axisIds = axisIds?.copy() ?? ["x", "y", "u", "v"];
    if (this.axisIds.length != 4) throw "Wire binding needs four axes";
    final used = Map<String, Bool>();
    for (id in this.axisIds) {
      if (id == null || id == "" || used.exists(id)) throw "Wire binding needs four distinct named axes";
      used.set(id, true);
    }
  }

  public function setTravel(lower:Array<Float>, upper:Array<Float>):Void {
    if (lower == null || upper == null || lower.length != 4 || upper.length != 4)
      throw "Wire travel needs four lower and upper bounds";
    for (i in 0...4) {
      if (!Math.isFinite(lower[i]) || !Math.isFinite(upper[i]) || lower[i] >= upper[i])
        throw 'Wire axis ${axisIds[i]} needs finite ordered travel';
    }
    this.lower = lower.copy();
    this.upper = upper.copy();
  }

  /** Derive job offsets from installed geometry; origins cancel from vectors. */
  public function installedSet(frame:WireFrame):WireSet {
    final q = [0.0, 0, 0, 0];
    final base = kinematics.stationPoints(q);
    var points:Array<Array<Float>>;
    final bundle = kinematics as? WireSetKinematics;
    if (bundle != null) {
      if (bundle.base != bundle.wires[0])
        throw "Job wire order requires the commanded base first in the installed set";
      points = bundle.allStationPoints(q);
    } else {
      points = [base];
    }
    final offsets = [Vec3(0, 0, 0)];
    var foundBase = false;
    for (wire in points) {
      final delta = Vec3(wire[0] - base[0], wire[1] - base[1], wire[2] - base[2]);
      for (i in 0...3) {
        if (Math.abs((wire[i + 3] - base[i + 3]) - [delta.x, delta.y, delta.z][i]) > 1e-9)
          throw "Installed wire offsets differ between material faces";
      }
      if (Math.sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z) <= 1e-12 && !foundBase) {
        foundBase = true;
        continue;
      }
      offsets.push(Vec3(dot(delta, frame.u), dot(delta, frame.v), dot(delta, frame.direction)));
    }
    if (!foundBase) throw "Installed wire set has no commanded base";
    return WireSet(offsets);
  }

  public function validateSet(setup:Setup):Int {
    final frame = setup.wireFrame;
    if (frame == null) throw "Wire binding needs a setup wire frame";
    final actual = installedSet(frame);
    final declared = setup.wireSet ?? WireSet.single();
    if (actual.count != declared.count) throw "Setup wire count differs from the installed wire set";
    final available = actual.offsets;
    final requested = declared.offsets;
    // Order also identifies thermal/broken-wire reports. A set comparison
    // would silently attach another wire's state to a generated slab.
    for (i in 0...available.length) {
      if (requested[i].distanceTo(available[i]) > 1e-9)
        throw "Setup wire order or offsets differ from the installed wire set";
    }
    return actual.count;
  }

  /** Rapid speed is measured at the physical towers, independent of which
      material stations describe the same line. Straight spans are exact;
      arcs use a conservative bound on their affine derivative. */
  public function rapidFeed(geometry:PathGeometry, frame:WireFrame, towerSpeed:Float):Float {
    final map = kinematics.affineMap();
    if (map == null || map.coordinates != RuledStations || map.jointCount() != 4)
      throw "Wire rapid speed needs an affine tower map";
    final pair = RuledGeometry.sides(geometry);
    final length = RuledGeometry.length(geometry);
    final linear = [0.0, 0, 0, 0];
    final curved = [0.0, 0.0];
    final sides = [pair.a, pair.b];
    for (side in 0...2) {
      switch sides[side] {
        case Line(a, b):
          final world = frame.vector(Vec3((b.x - a.x) / length, (b.y - a.y) / length, 0));
          final values = side == 0 ? [world.x, world.y, world.z, 0.0, 0, 0] : [0.0, 0, 0, world.x, world.y, world.z];
          final rates = map.mapCoordinates(values);
          for (joint in 0...4) linear[joint] += rates[joint];
        case Arc(_, radius, _, sweep):
          // Largest singular value of each guide's local XY-to-tower XY
          // matrix bounds the entire rotating tangent, without sampling it.
          final u = frame.u;
          final v = frame.v;
          final base = side * 3;
          final x = [
            for (joint in 0...4)
              map.columns[base][joint] * u.x + map.columns[base + 1][joint] * u.y + map.columns[base + 2][joint] * u.z
          ];
          final y = [
            for (joint in 0...4)
              map.columns[base][joint] * v.x + map.columns[base + 1][joint] * v.y + map.columns[base + 2][joint] * v.z
          ];
          for (tower in 0...2) {
            final j = tower * 2;
            final a = x[j] * x[j] + x[j + 1] * x[j + 1];
            final b = y[j] * y[j] + y[j + 1] * y[j + 1];
            final c = x[j] * y[j] + x[j + 1] * y[j + 1];
            curved[tower] += radius * Math.abs(sweep) / length
              * Math.sqrt((a + b + Math.sqrt((a - b) * (a - b) + 4 * c * c)) / 2);
          }
        case _:
          throw "Wire rapid needs paired planar lines or arcs";
      }
    }
    var rate = 0.0;
    for (tower in 0...2) {
      final j = tower * 2;
      rate = Math.max(rate, Math.sqrt(linear[j] * linear[j] + linear[j + 1] * linear[j + 1]) + curved[tower]);
    }
    if (!(rate > 0) || !Math.isFinite(rate) || !Math.isFinite(towerSpeed) || towerSpeed <= 0)
      throw "Wire rapid needs finite nonzero tower motion and speed";
    return towerSpeed / rate;
  }

  static function dot(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;
}
