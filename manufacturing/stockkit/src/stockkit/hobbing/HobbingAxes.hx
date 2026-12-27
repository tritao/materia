package stockkit.hobbing;
import StockKitNative;

/** mm/radians. X is the work/hob centre distance, Y shift along the hob axis,
    Z the hob head height. A is signed tilt from -Y towards +Z. B and C are
    right-hand, unwrapped spindle and table angles. */
struct HobbingAxes {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final a:Float;
  public final b:Float;
  public final c:Float;
  public final offset:Null<HobbingPoseOffset>;
  public function new(x:Float, y:Float, z:Float, a:Float, b:Float, c:Float, ?offset:HobbingPoseOffset) {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z) || !Math.isFinite(a) || !Math.isFinite(b)
      || !Math.isFinite(c)) {
      throw "hobbing axes must be finite";
    }
    this.offset = offset;
    this.x = x;
    this.y = y;
    this.z = z;
    this.a = a;
    this.b = b;
    this.c = c;
  }
  /** Hob +X faces the work centre; hob +Z points along the tilted -Y axis.
      The final inverse C rotation expresses the cut in the workpiece frame. */
  public function poseValuesInto(values:Array<Float>):Void {
    var ca = Math.cos(a), sa = Math.sin(a), cb = Math.cos(b), sb = Math.sin(b), cc = Math.cos(c), sc = Math.sin(c);
    var r0 = -cb, r1 = -sa * sb, r2 = -ca * sb;
    var r3 = sb, r4 = -sa * cb, r5 = -ca * cb;
    var r6 = 0.0, r7 = -ca, r8 = sa; // columns
    values[0] = cc * r0 + sc * r1;
    values[1] = cc * r3 + sc * r4;
    values[2] = cc * r6 + sc * r7;
    values[3] = -sc * r0 + cc * r1;
    values[4] = -sc * r3 + cc * r4;
    values[5] = -sc * r6 + cc * r7;
    values[6] = r2;
    values[7] = r5;
    values[8] = r8;
    values[9] = cc * x - sc * y * ca;
    values[10] = -sc * x - cc * y * ca;
    values[11] = z + y * sa;
    var off = offset;
    if (off != null) {
      var tx = off.toolX, ty = off.toolY, tz = off.toolZ;
      var d0 = -off.workX + values[0] * tx + values[1] * ty + values[2] * tz;
      var d1 = -off.workY + values[3] * tx + values[4] * ty + values[5] * tz;
      var d2 = -off.workZ + values[6] * tx + values[7] * ty + values[8] * tz;
      if (!Math.isFinite(d0) || !Math.isFinite(d1) || !Math.isFinite(d2)) throw "non-finite hobbing pose error";
      values[9] += d0;
      values[10] += d1;
      values[11] += d2;
      if (off.workTiltX != 0 || off.workTiltY != 0) {
        // Inverse of Rx(tiltX)*Ry(tiltY), about the bearing centre.
        if (!Math.isFinite(off.workTiltX) || !Math.isFinite(off.workTiltY)
          || !Math.isFinite(off.workPivotZ)) {
          throw "non-finite table tilt";
        }
        var cx = Math.cos(off.workTiltX),
          sx = Math.sin(off.workTiltX),
          cy = Math.cos(off.workTiltY),
          sy = Math.sin(off.workTiltY);
        for (j in 0...4) {
          var i = j == 3 ? 9 : j,
            xx = values[i],
            yy = values[j == 3 ? 10 : 3 + j],
            zz = values[j == 3 ? 11 : 6 + j] - (j == 3 ? off.workPivotZ : 0);
          var ry = cx * yy + sx * zz, rz = -sx * yy + cx * zz;
          values[i] = cy * xx - sy * rz;
          values[j == 3 ? 10 : 3 + j] = ry;
          values[j == 3 ? 11 : 6 + j] = sy * xx + cy * rz + (j == 3 ? off.workPivotZ : 0);
        }
      }
    }
  }
  public function poseValues():Array<Float> {
    var values = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    poseValuesInto(values);
    return values;
  }
  /** Materialize only accepted samples; midpoint error checks stay in Haxe. */
  public static function nativePose(values:Array<Float>):sk_rake_pose {
    var p = new sk_rake_pose();
    p.set_struct_size(sk_rake_pose.byteSize());
    for (j in 0...9) p.set_rotation(j, values[j]);
    for (i in 0...3) p.set_translation(i, values[9 + i]);
    return p;
  }
  public function pose():sk_rake_pose return nativePose(poseValues());
}
