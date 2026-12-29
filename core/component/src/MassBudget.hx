package materia.component;

import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Where a body's mass came from. */
enum MassSourceKind {
  /** Exact solid volume times material density. */
  ExactBRep;
  /** Bounding-box volume times material density. */
  AnalyticEstimate;
  /** A mass stated by the component, whatever its geometry. */
  ExplicitFacet;
}

/** Principal moments in ascending order, with their right-handed unit axes. */
struct PrincipalInertia {
  public final moments:Vec3;
  public final axes:Array<Vec3>;
}

/**
 * Symmetric inertia tensor in kg·m² about a stated centre of gravity. The off-diagonal entries are the tensor's own
 * elements (`ixy = -∫xy dm`), the convention of CadKit and MuJoCo.
 */
struct InertiaTensor6 {
  public final ixx:Float = 0.0;
  public final iyy:Float = 0.0;
  public final izz:Float = 0.0;
  public final ixy:Float = 0.0;
  public final ixz:Float = 0.0;
  public final iyz:Float = 0.0;

  /** A uniform solid box of `sizeMm` about its centre. */
  public static function solidBox(massKg:Float, sizeMm:Vec3):InertiaTensor6 {
    final k = massKg * MassBudget.M2_PER_MM2 / 12.0;
    final xx = sizeMm.x * sizeMm.x;
    final yy = sizeMm.y * sizeMm.y;
    final zz = sizeMm.z * sizeMm.z;
    return InertiaTensor6(k * (yy + zz), k * (xx + zz), k * (xx + yy));
  }

  public function add(o:InertiaTensor6):InertiaTensor6
    return InertiaTensor6(ixx + o.ixx, iyy + o.iyy, izz + o.izz, ixy + o.ixy, ixz + o.ixz, iyz + o.iyz);

  public function scaled(k:Float):InertiaTensor6
    return InertiaTensor6(ixx * k, iyy * k, izz * k, ixy * k, ixz * k, iyz * k);

  /** Parallel-axis (Steiner) shift from the centre of gravity to a point `offsetM` metres away. */
  public function shifted(massKg:Float, offsetM:Vec3):InertiaTensor6 {
    final x = offsetM.x;
    final y = offsetM.y;
    final z = offsetM.z;
    return InertiaTensor6(ixx + massKg * (y * y + z * z), iyy + massKg * (x * x + z * z),
      izz + massKg * (x * x + y * y), ixy - massKg * x * y, ixz - massKg * x * z, iyz - massKg * y * z);
  }

  /** The tensor of the same body turned by `rotation` (`R · I · Rᵀ`). */
  public function rotated(rotation:Quat):InertiaTensor6 {
    final r = rotation.normalized().toRowMajorMatrix();
    final m = toRowMajor();
    function entry(i:Int, j:Int):Float {
      var sum = 0.0;
      for (a in 0...3) {
        for (b in 0...3) sum += r[i * 3 + a] * m[a * 3 + b] * r[j * 3 + b];
      }
      return sum;
    }
    return InertiaTensor6(entry(0, 0), entry(1, 1), entry(2, 2), entry(0, 1), entry(0, 2), entry(1, 2));
  }

  /** The tensor of the body reflected through its local XY plane. */
  public function mirroredZ():InertiaTensor6 return InertiaTensor6(ixx, iyy, izz, ixy, -ixz, -iyz);

  public function toRowMajor():Array<Float> return [ixx, ixy, ixz, ixy, iyy, iyz, ixz, iyz, izz];

  /** Principal moments and axes, by cyclic Jacobi rotations. */
  public function principal():PrincipalInertia {
    final a = toRowMajor();
    final v = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
    for (_ in 0...MAX_JACOBI_SWEEPS) {
      final off = a[1] * a[1] + a[2] * a[2] + a[5] * a[5];
      final diagonal = a[0] * a[0] + a[4] * a[4] + a[8] * a[8];
      if (!(off > JACOBI_TOLERANCE * diagonal)) break;
      jacobiRotate(a, v, 0, 1);
      jacobiRotate(a, v, 0, 2);
      jacobiRotate(a, v, 1, 2);
    }
    final order = [0, 1, 2];
    order.sort((i, j) -> {
      final byMoment = std.Comparison.compare(a[i * 4], a[j * 4]);
      return byMoment != 0 ? byMoment : i - j;
    });
    final first = canonicalAxis(v, order[0]);
    final second = canonicalAxis(v, order[1]);
    return PrincipalInertia(Vec3(a[order[0] * 4], a[order[1] * 4], a[order[2] * 4]),
      [first, second, first.cross(second).normalized()]);
  }

  /**
   * This tensor made safe for a rigid-body solver: every principal moment at least `minMoment`, and no moment above
   * the sum of the other two. A tensor that already satisfies both is returned unchanged.
   */
  public function positiveDefinite(minMoment:Float):InertiaTensor6 {
    final p = principal();
    var low = Math.max(minMoment, p.moments.x);
    var mid = Math.max(minMoment, p.moments.y);
    final high = Math.max(minMoment, p.moments.z);
    final deficit = high * (1.0 + TRIANGLE_MARGIN) - low - mid;
    if (deficit > 0.0) {
      low += deficit * 0.5;
      mid += deficit * 0.5;
    }
    if (low == p.moments.x && mid == p.moments.y && high == p.moments.z) return this;
    return outer(p.axes[0], low).add(outer(p.axes[1], mid)).add(outer(p.axes[2], high));
  }

  static inline final MAX_JACOBI_SWEEPS = 32;
  static inline final JACOBI_TOLERANCE = 1e-30;
  static inline final TRIANGLE_MARGIN = 1e-6;

  static function outer(n:Vec3, k:Float):InertiaTensor6
    return InertiaTensor6(k * n.x * n.x, k * n.y * n.y, k * n.z * n.z, k * n.x * n.y, k * n.x * n.z, k * n.y * n.z);

  /** Column `index` of `v` as a unit axis whose largest component is positive, so equal bodies give equal axes. */
  static function canonicalAxis(v:Array<Float>, index:Int):Vec3 {
    final axis = Vec3(v[index], v[3 + index], v[6 + index]).normalized();
    var lead = axis.x;
    if (Math.abs(axis.y) > Math.abs(lead) + 1e-9) lead = axis.y;
    if (Math.abs(axis.z) > Math.abs(lead) + 1e-9) lead = axis.z;
    return lead < 0.0 ? axis.negate() : axis;
  }

  /** Zero element (p, q) of the symmetric matrix `a`, accumulating the rotation in `v`. */
  static function jacobiRotate(a:Array<Float>, v:Array<Float>, p:Int, q:Int):Void {
    final apq = a[p * 3 + q];
    if (apq == 0.0) return;
    final theta = (a[q * 4] - a[p * 4]) / (2.0 * apq);
    final t = (theta >= 0.0 ? 1.0 : -1.0) / (Math.abs(theta) + Math.sqrt(theta * theta + 1.0));
    final c = 1.0 / Math.sqrt(t * t + 1.0);
    final s = t * c;
    for (k in 0...3) {
      final kp = a[k * 3 + p];
      final kq = a[k * 3 + q];
      a[k * 3 + p] = c * kp - s * kq;
      a[k * 3 + q] = s * kp + c * kq;
    }
    for (k in 0...3) {
      final pk = a[p * 3 + k];
      final qk = a[q * 3 + k];
      a[p * 3 + k] = c * pk - s * qk;
      a[q * 3 + k] = s * pk + c * qk;
    }
    a[p * 3 + q] = 0.0;
    a[q * 3 + p] = 0.0;
    for (k in 0...3) {
      final kp = v[k * 3 + p];
      final kq = v[k * 3 + q];
      v[k * 3 + p] = c * kp - s * kq;
      v[k * 3 + q] = s * kp + c * kq;
    }
  }
}

/** One rigid body's mass, with its centre of gravity and inertia in the body's own frame. */
struct BodyMassProps {
  public final occurrenceId:String;
  public final name:String;
  public final materialId:String;
  public final densityKgM3:Float;
  public final volumeMm3:Float;
  public final massKg:Float;
  public final localCogMm:Vec3;
  public final localInertiaKgM2:InertiaTensor6;
  public final source:MassSourceKind;

  /**
   * Exact solid geometry at the density of water, not yet tied to an occurrence or a material. `inertiaMm5` is the
   * unit-density centroidal inertia a CAD kernel reports, in mm⁵.
   */
  public static function solid(volumeMm3:Float, cogMm:Vec3, inertiaMm5:InertiaTensor6):BodyMassProps {
    final density = 1000.0;
    return BodyMassProps("", "", "", density, volumeMm3, volumeMm3 * MassBudget.M3_PER_MM3 * density, cogMm,
      inertiaMm5.scaled(density * MassBudget.M3_PER_MM3 * MassBudget.M2_PER_MM2), ExactBRep);
  }

  /** The same body reflected through its local XY plane. */
  public function mirroredZ():BodyMassProps
    return BodyMassProps(occurrenceId, name, materialId, densityKgM3, volumeMm3, massKg,
      Vec3(localCogMm.x, localCogMm.y, -localCogMm.z), localInertiaKgM2.mirroredZ(), source);
}

/** A body and its pose in the assembly, in millimetres. */
struct PlacedBody {
  public final body:BodyMassProps;
  public final pose:Transform3;
}

/** Mass of every body made of one material. */
struct MaterialMassBreakdown {
  public final materialId:String;
  public final materialName:String;
  public final totalMassKg:Float;
  public final occurrenceCount:Int;
}

/** Mass, centre of gravity and inertia of a whole assembly. The inertia is about `worldCogMm`, on world axes. */
struct AssemblyMassSummary {
  public final totalMassKg:Float;
  public final totalVolumeMm3:Float;
  public final worldCogMm:Vec3;
  public final worldInertiaKgM2:InertiaTensor6;
  public final principalMomentsKgM2:Vec3;
  public final principalAxes:Array<Vec3>;
  public final bodies:Array<BodyMassProps>;
  /** Heaviest material first. */
  public final byMaterial:Array<MaterialMassBreakdown>;

  /** The assembly as one rigid body in its own frame, under its heaviest material. */
  public function asBody():BodyMassProps {
    final material = byMaterial.length > 0 ? byMaterial[0].materialId : "";
    final density = totalVolumeMm3 > 0.0 ? totalMassKg / (totalVolumeMm3 * MassBudget.M3_PER_MM3) : 0.0;
    final source = bodies.length > 0 ? bodies[0].source : AnalyticEstimate;
    return BodyMassProps("", "", material, density, totalVolumeMm3, totalMassKg, worldCogMm, worldInertiaKgM2, source);
  }
}

/** Combines rigid bodies into one mass budget. Pure data: no CAD kernel, host or Wasm-GC alike. */
class MassBudget {
  public static inline final M_PER_MM = 1e-3;
  public static inline final M2_PER_MM2 = 1e-6;
  public static inline final M3_PER_MM3 = 1e-9;

  /** `materialName` gives the display name of a material ID; without it the ID is shown. */
  public static function aggregate(entries:Array<PlacedBody>, ?materialName:(String) -> String):AssemblyMassSummary {
    var mass = 0.0;
    var volume = 0.0;
    var moment = Vec3.zero();
    for (entry in entries) {
      final body = entry.body;
      mass += body.massKg;
      volume += body.volumeMm3;
      moment = moment.add(entry.pose.transformPointVec(body.localCogMm).scale(body.massKg));
    }
    final cog = mass > 0.0 ? moment.scale(1.0 / mass) : Vec3.zero();

    var inertia = InertiaTensor6();
    for (entry in entries) {
      final body = entry.body;
      final offsetM = entry.pose.transformPointVec(body.localCogMm).sub(cog).scale(M_PER_MM);
      inertia = inertia.add(body.localInertiaKgM2.rotated(entry.pose.rotation()).shifted(body.massKg, offsetM));
    }
    final principal = inertia.principal();
    final bodies = [for (entry in entries) entry.body];
    return AssemblyMassSummary(mass, volume, cog, inertia, principal.moments, principal.axes, bodies,
      breakdown(bodies, materialName));
  }

  static function breakdown(bodies:Array<BodyMassProps>,
      materialName:Null<(String) -> String>):Array<MaterialMassBreakdown> {
    final byId = Map<String, MaterialMassBreakdown>();
    for (body in bodies) {
      final id = body.materialId;
      final held = byId.get(id);
      byId.set(id, held == null
        ? MaterialMassBreakdown(id, materialName == null ? id : materialName(id), body.massKg, 1)
        : MaterialMassBreakdown(id, held.materialName, held.totalMassKg + body.massKg, held.occurrenceCount + 1));
    }
    final out = [for (item in byId) item];
    out.sort((a, b) -> {
      final byMass = std.Comparison.compare(b.totalMassKg, a.totalMassKg);
      return byMass != 0 ? byMass : std.Comparison.compare(a.materialId, b.materialId);
    });
    return out;
  }
}
