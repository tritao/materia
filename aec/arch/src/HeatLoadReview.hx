package materia.arch;

import materia.bim.core.Opening;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import std.text.StringBuilder;

/** One hour of a hot sunny day. Sun is in W/m² on a vertical face. */
struct SummerHour {
  public final name:String;
  public final outside:Float;
  public final south:Float;
  public final east:Float;
  public final west:Float;
  public final north:Float;

  public function sun(face:String):Float return switch face {
    case "south": south;
    case "east": east;
    case "west": west;
    default: north;
  }
}

/** The weather that heating and cooling must cope with. */
struct DesignClimate {
  public final winter:Float;
  public final yearMean:Float;
  public final summer:Array<SummerHour>;
}

/** Heat lost by one room on the design night, and gained in each summer hour. All in watts. */
class RoomLoad {
  public var walls = 0.0;
  public var openings = 0.0;
  public var roof = 0.0;
  public var ground = 0.0;
  public var bridges = 0.0;
  public var air = 0.0;
  public final gains:Array<Float>;

  public function new(public final room:Space, hours:Int) {
    gains = [for (_ in 0...hours) 0.0];
  }

  public function loss():Float return walls + openings + roof + ground + bridges + air;

  /** Warming up a house that stood empty takes more than keeping it warm. */
  public function heating():Float return loss() + HeatLoadReview.WARM_UP * room.areaM2();
}

/** Advisory room loads for choosing heaters and air conditioners, in the manner of EN 12831 with simplified
    factors. Every room is heated and heat between rooms is left out. Cooling is sensible heat in single hours, with
    nothing stored in the building, so it errs high. It is not an energy certificate. */
class HeatLoadReview {
  public static inline final WARM = 20.0;
  public static inline final COOL = 25.0;
  /** W per m² of floor. */
  public static inline final WARM_UP = 20.0;
  static inline final LIGHTS = 4.0;
  /** Added to the W/m²K of every outside face for its corners and edges. */
  static inline final BRIDGES = 0.05;
  /** Room volumes an hour that leak in, and the heat that a m³ carries in Wh/m³K. */
  static inline final LEAKS = 0.2;
  static inline final AIR = 0.34;
  static inline final SOIL = 2.0;
  static inline final SOLAR = 0.6;
  static inline final GLASS = 0.7;
  /** Sun that still enters under a shade when it stands high in the south. */
  static inline final SHADED = 0.5;

  final climate:DesignClimate;
  public final rooms:Array<RoomLoad> = [];

  function new(climate:DesignClimate) this.climate = climate;

  /** Fresh air in m³/h from the inlets. Other rooms take air that has passed through these. */
  static function fresh(use:String):Float return switch use {
    case "living": 60;
    case "bedroom": 30;
    default: 0;
  }

  /** People and appliances. */
  static function occupied(use:String):Float return switch use {
    case "living": 600;
    case "bedroom": 200;
    default: 0;
  }

  static function glazed(opening:Opening):Bool return opening.kind == "window" || opening.operation == "sliding";

  /** W/m²K of the whole opening, frame included, until a supplier declares it. */
  static function transmittance(opening:Opening):Float
    return opening.operation == "sliding" ? 1.8 : 1.5;

  public static function read(plan:Plan, climate:DesignClimate):Result<HeatLoadReview, String> {
    final review = HeatLoadReview(climate);
    if (plan.building.storeys.length != 1) return Err("The heat load review covers one storey");
    final roofs = try RoofMoistureReview.sections(plan);
    final level = plan.building.storeys[0];
    for (space in level.spaces) {
      final ceiling = plan.building.roomCeilings.get(space.id)?.find(part -> part.assembly != null)?.assembly;
      final roof = ceiling == null ? null : roofs.find(section -> section.ceiling.id == ceiling.id);
      if (roof == null) return Err('Room #${space.id} has no ceiling under a roof');
      try review.add(plan, level, space, roof.transmittance());
    }
    return Ok(review);
  }

  function add(plan:Plan, level:Storey, space:Space, roof:Float):Result<Void, String> {
    final load = RoomLoad(space, climate.summer.length);
    final area = space.areaM2();
    final cold = WARM - climate.winter;
    final gain = (watts:(hour:SummerHour) -> Float) -> {
      for (i in 0...climate.summer.length) load.gains[i] += watts(climate.summer[i]);
    };
    var faces = area;
    for (wall in level.walls) {
      if (wall.owner == space.id && wall.neighbor == "") {
        var solid = wall.length / 1000 * level.clearHeight / 1000;
        faces += solid;
        for (opening in wall.openings) {
          final size = opening.width / 1000 * opening.height / 1000;
          final u = transmittance(opening);
          solid -= size;
          load.openings += u * size * cold;
          final shade = opening.shadeProjection > 0 && wall.face == "south" ? SHADED : 1;
          final glass = glazed(opening) ? SOLAR * GLASS * shade * size : 0.0;
          gain(hour -> u * size * (hour.outside - COOL) + glass * hour.sun(wall.face));
        }
        final u = 1 / try HeatResistance.wall(wall.assembly);
        load.walls += u * solid * cold;
        gain(hour -> u * solid * (hour.outside - COOL));
      }
    }
    load.roof = roof * area * cold;
    load.bridges = BRIDGES * faces * cold;
    load.ground = try groundLoss(plan, level, space, area);
    final volume = area * (level.clearHeight / 1000);
    load.air = AIR * (LEAKS * volume + fresh(space.use)) * cold;
    gain(hour -> {
      final warm = hour.outside - COOL;
      (roof * area + BRIDGES * faces + AIR * (LEAKS * volume + fresh(space.use))) * warm + LIGHTS * area
        + occupied(space.use);
    });
    rooms.push(load);
    return Ok();
  }

  /** The slab loses heat to soil that stays near the mean of the year, as in ISO 13370. */
  function groundLoss(plan:Plan, level:Storey, space:Space, area:Float):Result<Float, String> {
    final floor = plan.building.floorFinishes.get(space.id)?.find(part -> part.assembly != null)?.assembly;
    if (floor == null) return Err('Room #${space.id} has no floor build-up');
    var edge = 0.0;
    for (wall in level.walls) {
      if (wall.neighbor == "") edge += wall.length / 1000;
    }
    final width = level.areaM2() / (0.5 * edge);
    final thick = 0.3 + SOIL * (0.17 + try HeatResistance.layers(floor.layers) + HeatResistance.OUTSIDE);
    final u = thick < width ? 2 * SOIL / (Math.PI * width + thick) * Math.log(Math.PI * width / thick + 1)
      : SOIL / (0.457 * width + thick);
    return Ok(u * area * (WARM - climate.yearMean));
  }

  static function show(watts:Float):String return '${Math.round(watts)}';

  public function csv():String {
    final out = StringBuilder();
    out.append("room,use,floor_m2,walls_w,openings_w,roof_w,ground_w,bridges_w,air_w,loss_w,heating_w");
    for (hour in climate.summer) out.append(',cooling_${hour.name}_w');
    out.append("\n");
    function row(name:String, use:String, of:(value:(load:RoomLoad) -> Float) -> Float):Void {
      out.append('$name,$use,${of(load -> load.room.areaM2()).roundTo(1)}');
      for (value in [
        (load:RoomLoad) -> load.walls,
        load -> load.openings,
        load -> load.roof,
        load -> load.ground,
        load -> load.bridges,
        load -> load.air,
        load -> load.loss(),
        load -> load.heating()
      ]) {
        out.append("," + show(of(value)));
      }
      for (i in 0...climate.summer.length) out.append("," + show(of(load -> load.gains[i])));
      out.append("\n");
    }
    for (load in rooms) row(load.room.label, load.room.use, value -> value(load));
    row("House", "", value -> {
      var sum = 0.0;
      for (load in rooms) sum += value(load);
      sum;
    });
    return out.toString();
  }
}
