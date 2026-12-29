package materia.bim.core;

/** A derived component in a wall's trimmed local coordinate system, in millimetres. */
struct WallComponent {
  public final id:String;
  public final label:String;
  public final along:Float;
  public final base:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;
  public final section:Null<WallSection> = null;
  /** Centre offset from the wall baseline along its left normal. */
  public final offset:Float = 0;
}

/** A lipped channel extruded along either local wall axis. */
struct WallSection {
  public final thickness:Float;
  public final lip:Float;
  public final horizontal:Bool;
  public final flipped:Bool;

  /** Lipped-channel outline about its section centre, in flange and web coordinates. */
  public function outline(flange:Float, web:Float):Array<Array<Float>> {
    final t = thickness;
    final sign = flipped ? -1 : 1;
    if (lip == 0) {
      return [
        [0.0, 0.0], [flange, 0.0], [flange, t], [t, t], [t, web - t], [flange, web - t], [flange, web], [
          0.0,
          web
        ]
      ].map(point -> [
        sign * (point[0] - flange / 2),
        point[1] - web / 2
      ]);
    }
    return [
      [0.0, 0.0], [flange, 0.0], [flange, lip], [flange - t, lip],
      [flange - t, t], [t, t], [t, web - t], [flange - t, web - t],
      [flange - t, web - lip], [flange, web - lip], [flange, web], [0.0, web]
    ].map(point -> [
      sign * (point[0] - flange / 2),
      point[1] - web / 2
    ]);
  }

}

/** Resolves derived wall components from the candidate building snapshot. */
interface WallContribution {
  public function resolve(wall:Wall, storey:Storey):Array<WallComponent>;
}
