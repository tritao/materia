package codes.pt;

import archkit.HeatLoadReview.DesignClimate;
import archkit.HeatLoadReview.SummerHour;

class OesteClimate {
  /**
    Coast between Nazaré and Monte Real, from ten years of hourly ERA5 weather at Monte Real. The winter value is
    passed in all but 35 hours a year. Each summer value is the 98th percentile of its hour from June to September,
    in UTC. The energy rules only give seasonal means, which are too mild for sizing.
   **/
  public static function design():DesignClimate return new DesignClimate(winter: 2, yearMean: 15.6, summer: [
    new SummerHour("09h", 28.7, south: 296, east: 728, west: 155, north: 161),
    new SummerHour("13h", 33.5, south: 697, east: 270, west: 260, north: 255),
    new SummerHour("16h", 30.3, south: 448, east: 196, west: 669, north: 196)
  ]);
}
