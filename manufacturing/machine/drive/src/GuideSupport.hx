package materia.machine.motion;

/** A wrench at the centre of a rectangular four-block support. Forces are N, moments N m.
 * Local X spans the rails, Z follows travel, and Y is normal to the mounting plane. */
struct GuideSupportWrench {
  public final fx:Float;
  public final fy:Float;
  public final fz:Float;
  public final mx:Float;
  public final my:Float;
  public final mz:Float;
}

/** Load transmitted to one block, in the support's local frame. Positions are metres. */
struct GuideBlockLoad {
  public final x:Float;
  public final z:Float;
  public final fx:Float;
  public final fy:Float;
  public final fz:Float;
  public final magnitude:Float;
}

/** Reference load sharing for four equal-stiffness blocks on a rigid carriage.
 * The drive carries force along travel at its measured line of action; the blocks
 * carry transverse force and the remaining moments. Preload, flexible
 * castings and unequal block stiffness are not included; the capacity check needs an
 * explicit safety factor. This calculation is not a bearing-life estimate. */
class GuideSupport {

  public function new(public final railSpacing:Float, public final blockSpacing:Float, public final driveX:Float,
      public final driveY:Float) {
    if (!Math.isFinite(railSpacing) || !(railSpacing > 0) || !Math.isFinite(blockSpacing)
      || !(blockSpacing > 0)) {
      throw "Guide support needs finite positive rail and block spacing in metres";
    }
    if (!Math.isFinite(driveX) || !Math.isFinite(driveY)) throw "Guide drive line must be finite";
  }

  public function loads(wrench:GuideSupportWrench):Array<GuideBlockLoad> {
    for (value in [wrench.fx, wrench.fy, wrench.fz,
      wrench.mx, wrench.my, wrench.mz]) {
      if (!Math.isFinite(value)) throw "Guide support wrench must be finite";
    }
    final across2 = railSpacing * railSpacing;
    final along2 = blockSpacing * blockSpacing;
    final mx = wrench.mx - driveY * wrench.fz;
    final my = wrench.my + driveX * wrench.fz;
    final result:Array<GuideBlockLoad> = [];
    for (sx in [-1, 1]) {
      for (sz in [-1, 1]) {
        final x = sx * railSpacing / 2;
        final z = sz * blockSpacing / 2;
        final fx = wrench.fx / 4 + my * z / along2;
        final fy = wrench.fy / 4 + wrench.mz * x / across2 - mx * z / along2;
        final fz = 0.0;
        result.push(GuideBlockLoad(x:, z:, fx:, fy:, fz:,
          magnitude: Math.sqrt(fx * fx + fy * fy + fz * fz)));
      }
    }
    return result;
  }

  /** Largest block utilization against an explicitly supplied static rating. */
  public function utilization(wrench:GuideSupportWrench, staticCapacity:Float, safetyFactor:Float):Float {
    if (!Math.isFinite(staticCapacity) || !(staticCapacity > 0) || !Math.isFinite(safetyFactor)
      || safetyFactor < 1) {
      throw "Guide capacity must be positive and its safety factor at least one";
    }
    var worst = 0.0;
    for (load in loads(wrench)) worst = Math.max(worst, load.magnitude * safetyFactor / staticCapacity);
    return worst;
  }

  public function requireCapacity(wrench:GuideSupportWrench, staticCapacity:Float, safetyFactor:Float):Float {
    final used = utilization(wrench, staticCapacity, safetyFactor);
    if (used > 1) throw 'Guide block static capacity exceeded: ${used * 100}% utilization';
    return used;
  }
}
