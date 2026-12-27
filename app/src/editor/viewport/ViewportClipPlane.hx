package app.editor.viewport;

import nativekit.scene.SceneView;

/**
 * World-space half-space GPU clip plane (`nx * x + ny * y + nz * z + distance >= 0` is kept).
 * Shared by sketch `Slice` mode and general interactive viewport section planes.
 */
struct ViewportClipPlane {
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
  public final distance:Float;

  public function new(nx:Float, ny:Float, nz:Float, distance:Float) {
    this.nx = nx;
    this.ny = ny;
    this.nz = nz;
    this.distance = distance;
  }

  /** Apply this clip plane to a native `SceneView` render or pick pass. */
  public function apply(view:SceneView):Void {
    view.addClipPlane(nx, ny, nz, distance);
  }

  /** Construct a clip plane keeping the half-space in the direction of `(nx, ny, nz)` from `(ox, oy, oz)`. */
  public static function fromPointNormal(ox:Float, oy:Float, oz:Float, nx:Float, ny:Float, nz:Float,
      epsilon:Float = 1e-4):Null<ViewportClipPlane> {
    final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (!Math.isFinite(len) || len <= 1e-12) return null;
    final ux = nx / len, uy = ny / len, uz = nz / len;
    final distance = -(ux * ox + uy * oy + uz * oz) + epsilon;
    return new ViewportClipPlane(ux, uy, uz, distance);
  }

  /**
   * Construct a clip plane through `(ox, oy, oz)` with plane normal `(nx, ny, nz)` that cuts away the
   * camera's side (`eye`) and keeps geometry behind the plane (used by sketch `Slice`).
   */
  public static function keepingBehindCamera(ox:Float, oy:Float, oz:Float, nx:Float, ny:Float, nz:Float,
      eyeX:Float, eyeY:Float, eyeZ:Float, epsilon:Float = 1e-4):Null<ViewportClipPlane> {
    final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (!Math.isFinite(len) || len <= 1e-12) return null;
    final ux = nx / len, uy = ny / len, uz = nz / len;
    final facing = (eyeX - ox) * ux + (eyeY - oy) * uy + (eyeZ - oz) * uz >= 0.0 ? 1.0 : -1.0;
    final distance = facing * (ux * ox + uy * oy + uz * oz) + epsilon;
    return new ViewportClipPlane(-facing * ux, -facing * uy, -facing * uz, distance);
  }
}

/**
 * Interactive axis-aligned section plane state (0 = X, 1 = Y, 2 = Z) for inspecting part/assembly
 * interiors outside sketch editing.
 */
class SectionClipState {
  public private(set) var active:Bool = false;
  public private(set) var axis:Int = 2;
  public private(set) var offsetMetres:Float = 0.0;
  public private(set) var flipped:Bool = false;
  public private(set) var revision:Int = 0;

  public function new() {}

  public function enable(axis:Int = 2, offsetMetres:Float = 0.0, flipped:Bool = false):Void {
    final clampedAxis = axis < 0 ? 0 : (axis > 2 ? 2 : axis);
    final safeOffset = Math.isFinite(offsetMetres) ? offsetMetres : 0.0;
    if (active && this.axis == clampedAxis && Math.abs(this.offsetMetres - safeOffset) <= 1e-9
      && this.flipped == flipped) {
      return;
    }
    active = true;
    this.axis = clampedAxis;
    this.offsetMetres = safeOffset;
    this.flipped = flipped;
    revision++;
  }

  public function disable():Void {
    if (!active) return;
    active = false;
    revision++;
  }

  public function setOffset(offsetMetres:Float):Void {
    if (!Math.isFinite(offsetMetres)) return;
    if (Math.abs(this.offsetMetres - offsetMetres) <= 1e-9) return;
    this.offsetMetres = offsetMetres;
    if (active) revision++;
  }

  public function flip():Void {
    flipped = !flipped;
    if (active) revision++;
  }

  /** Build the world-space `ViewportClipPlane` centered around `(centerX, centerY, centerZ)` when active. */
  public function clipPlane(centerX:Float, centerY:Float, centerZ:Float):Null<ViewportClipPlane> {
    if (!active) return null;
    final ax = axis == 0 ? 1.0 : 0.0;
    final ay = axis == 1 ? 1.0 : 0.0;
    final az = axis == 2 ? 1.0 : 0.0;
    final ox = centerX + ax * offsetMetres;
    final oy = centerY + ay * offsetMetres;
    final oz = centerZ + az * offsetMetres;
    final sign = flipped ? 1.0 : -1.0;
    return ViewportClipPlane.fromPointNormal(ox, oy, oz, ax * sign, ay * sign, az * sign, 1e-4);
  }
}
