package steelkit;

/** Gross area in mm² and centroidal second moments in mm⁴. X runs from the outer web face towards
    the lips. Y is parallel to the web. */
struct SectionProperties {
  public final area:Float;
  public final centroidX:Float;
  public final ix:Float;
  public final iy:Float;
}

/** Optional steel grade and manufacturer catalog metadata for `Channel`. */
typedef ChannelOrigin = {
  ?grade:SteelGrade,
  ?manufacturer:String,
  ?product:String
}

/** Symmetric sharp-corner channel, outside dimensions in mm. Zero lip denotes a U. */
class Channel {
  public final grade:SteelGrade;
  public final manufacturer:String;
  public final product:String;

  public function new(public final profile:String, public final web:Float, public final flange:Float,
      public final lip:Float, public final thickness:Float, ?origin:ChannelOrigin) {
    if (profile == "" || !Math.isFinite(web + flange + lip + thickness) || thickness <= 0 || flange <= 2 * thickness
      || web <= 2 * Math.max(lip, thickness) || (lip != 0 && lip <= thickness)) {
      throw Exception('Invalid channel dimensions for $profile');
    }
    this.grade = origin?.grade ?? SteelGrade.unspecified;
    this.manufacturer = origin?.manufacturer ?? "";
    this.product = origin?.product ?? "";
  }

  public function lipped():Bool return lip > 0;
  public function inside():Float return web - 2 * thickness;
  /** Nominal coil convention used by FreeCAD Materia, before bend deductions. */
  public function stockKg(lengthMm:Float):Float return mass((web + 2 * (flange + lip)) * thickness, lengthMm);
  public function grossKg(lengthMm:Float):Float return mass(properties().area, lengthMm);
  function mass(area:Float, lengthMm:Float):Float {
    if (!Math.isFinite(lengthMm) || lengthMm < 0) throw Exception("Invalid stock length");
    return area * lengthMm * grade.density / 1e9;
  }

  /** Gross section, before any holes. */
  public function properties():SectionProperties {
    final t = thickness;
    final span = flange - t;
    final tip = Math.max(0, lip - t);
    final aw = web * t;
    final af = span * t;
    final al = tip * t;
    final area = aw + 2 * (af + al);
    final xw = t / 2;
    final xf = t + span / 2;
    final xl = flange - t / 2;
    final x = (aw * xw + 2 * (af * xf + al * xl)) / area;
    function moment(a:Float, size:Float, d:Float):Float return a * (size * size / 12 + d * d);
    final ix = moment(aw, web, 0) + 2 * (moment(af, t, (web - t) / 2) + moment(al, tip, web / 2 - t - tip / 2));
    final iy = moment(aw, t, xw - x) + 2 * (moment(af, span, xf - x) + moment(al, t, xl - x));
    return SectionProperties(area, x, ix, iy);
  }
}
