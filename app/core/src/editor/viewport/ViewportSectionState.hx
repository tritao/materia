package app.core.editor.viewport;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.spatial.Vec3;

/** A kept half-space in world metres: a point stays when `nx*x + ny*y + nz*z + d >= 0`. */
typedef SectionClipEquation = {
  final nx:Float;
  final ny:Float;
  final nz:Float;
  final d:Float;
}

/**
 * A scene's live section plane and X-ray mode. Both only change how the scene is shown, and neither takes the pointer,
 * so switching them leaves whatever tool or drag is in progress alone.
 *
 * The plane starts at `originM` and slides `offsetMm` along `normal`. The side `normal` points to is cut away;
 * `flipped` cuts away the other side.
 */
class ViewportSectionState implements std.Observable {
  public static final KEY = ExtensionKey<ViewportSectionState>("app.viewport-section",
    raw -> raw as? ViewportSectionState);

  /** Points this far (metres) behind the plane stay, so a face the plane lies on is not cut away. */
  static inline final KEEP_TOLERANCE_M:Float = 1e-5;

  public private(set) var sectionActive:Bool = false;
  public private(set) var originM:Array<Float> = [0.0, 0.0, 0.0];
  public private(set) var normal:Array<Float> = [0.0, 0.0, 1.0];
  public private(set) var flipped:Bool = false;
  public private(set) var offsetMm:Float = 0.0;
  public private(set) var label:String = "A";
  /** `[minX, minY, minZ, maxX, maxY, maxZ]` in metres of what is sectioned, or empty when unknown. */
  public private(set) var boundsM:Array<Float> = [];
  public private(set) var xrayEnabled:Bool = false;
  /** Objects that stay solid in X-ray mode. */
  public private(set) var xrayExcludeIds:Array<String> = [];
  /** Counts every change to what is shown. */
  public var revision:Int = 0;

  public function new() {}

  /** The state of `scene`, made when first needed. */
  @:borrowed public static function of(scene:SceneSurface):ViewportSectionState
    return scene.extensions.getOrCreate(KEY, () -> ViewportSectionState());

  /** The state of `scene` if it has one; reading it makes none. */
  @:borrowed public static function existing(scene:SceneSurface):Null<ViewportSectionState>
    return scene.extensions.get(KEY);

  /** Anchors the plane at `originM` (metres) facing `normal`, at zero offset. False for a degenerate normal. */
  public function enableOnPlane(originM:Array<Float>, normal:Array<Float>, ?label:String,
      ?boundsM:Array<Float>):Bool {
    if (originM.length < 3 || normal.length < 3) return false;
    final direction = Vec3(normal[0], normal[1], normal[2]);
    final length = direction.length();
    if (!Math.isFinite(length) || length < 1e-9 || !Math.isFinite(originM[0] + originM[1] + originM[2])) return false;
    final unit = direction.scale(1.0 / length);
    this.originM = [originM[0], originM[1], originM[2]];
    this.normal = [unit.x, unit.y, unit.z];
    this.label = label ?? "A";
    this.boundsM = boundsM == null ? [] : boundsM.copy();
    offsetMm = 0.0;
    flipped = false;
    sectionActive = true;
    revision++;
    return true;
  }

  public function setOffsetMm(mm:Float):Bool {
    if (!sectionActive || !Math.isFinite(mm)) return false;
    if (mm == offsetMm) return true;
    offsetMm = mm;
    revision++;
    return true;
  }

  public function flip():Void {
    if (!sectionActive) return;
    flipped = !flipped;
    revision++;
  }

  public function disable():Void {
    if (!sectionActive) return;
    sectionActive = false;
    revision++;
  }

  /** Where the plane is now, in metres. */
  public function planePointM():Vec3
    return Vec3(originM[0], originM[1], originM[2])
      .add(Vec3(normal[0], normal[1], normal[2]).scale(offsetMm * 0.001));

  /** The unit normal pointing into the side that stays. */
  public function keptNormal():Vec3 {
    final n = Vec3(normal[0], normal[1], normal[2]);
    return flipped ? n : n.scale(-1.0);
  }

  public function clipPlaneEquation():Null<SectionClipEquation> {
    if (!sectionActive) return null;
    final kept = keptNormal();
    return {nx: kept.x, ny: kept.y, nz: kept.z, d: KEEP_TOLERANCE_M - kept.dot(planePointM())};
  }

  /** Returns whether X-ray is on afterwards. */
  public function toggleXray():Bool {
    xrayEnabled = !xrayEnabled;
    revision++;
    return xrayEnabled;
  }

  public function setXrayExclude(ids:Array<String>):Void {
    xrayExcludeIds = ids.copy();
    revision++;
  }
}
