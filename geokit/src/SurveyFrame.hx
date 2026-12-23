package geokit;

/** Survey coordinates of project (0,0,0), in mm. Local X turns counterclockwise from grid east. */
struct SurveyFrame {
  public final easting:Float;
  public final northing:Float;
  public final datum:Float;

  public final degrees:Float;

  public function x(e:Float, n:Float):Float {
    final a = degrees * Math.PI / 180;
    return (e - easting) * Math.cos(a) + (n - northing) * Math.sin(a);
  }

  public function y(e:Float, n:Float):Float {
    final a = degrees * Math.PI / 180;
    return (n - northing) * Math.cos(a) - (e - easting) * Math.sin(a);
  }

  public function east(x:Float, y:Float):Float {
    final a = degrees * Math.PI / 180;
    return easting + x * Math.cos(a) - y * Math.sin(a);
  }

  public function north(x:Float, y:Float):Float {
    final a = degrees * Math.PI / 180;
    return northing + x * Math.sin(a) + y * Math.cos(a);
  }

  public function z(elevation:Float):Float return elevation - datum;
}
