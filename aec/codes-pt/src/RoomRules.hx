package codes.pt;

import archkit.FloorMeasure.FloorSpan;
import archkit.Plan;
import bimkit.core.Opening;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import codes.pt.Rule.LegalText;
import codes.pt.Rule.RuleResult;

/** Least areas in m² for a home with this many bedrooms, RGEU art. 66 and 67. */
private struct HomeType {
  /** Largest bedroom first. */
  public final bedrooms:Array<Float>;
  public final living:Float;
  /** Shared out between the kitchen and the living room. */
  public final extra:Float;
  public final bathrooms:Float;
  public final gross:Float;
}

/** Room sizes, daylight, heights and wheelchair space in a new single-family house. */
class RoomRules {
  static final homes = [
    HomeType([], 10, 6, 3.5, 35),
    HomeType([10.5], 10, 4, 3.5, 52),
    HomeType([10.5, 9], 12, 6, 3.5, 72),
    HomeType([10.5, 9, 9], 12, 8, 4.5, 91),
    HomeType([10.5, 9, 9, 6.5], 12, 8, 4.5, 105),
    HomeType([10.5, 9, 9, 9, 6.5], 16, 8, 6, 122),
    HomeType([10.5, 9, 9, 9, 6.5, 6.5], 16, 10, 6, 134)
  ];
  static inline final kitchen = 6.0;
  static inline final turning = 1500.0;

  final plan:Plan;
  final result:Array<RuleResult> = [];

  function new(plan:Plan) this.plan = plan;

  public static function check(plan:Plan):Array<RuleResult> {
    final rules = RoomRules(plan);
    rules.areas();
    for (level in plan.levels) {
      for (room in level.spaces) rules.room(level, room);
    }
    rules.accessibleBath();
    for (level in plan.levels) {
      for (wall in level.walls) {
        for (o in wall.openings) {
          if (o.kind == "door") rules.door(o);
        }
      }
    }
    return rules.result;
  }

  function add(law:LegalText, article:String, rule:String, subject:String, found:String, required:String,
      ok:Bool, otherwise:Rule.RuleStatus = Fail):Void
    result.push(RuleResult(rule, subject, found, required, ok ? Pass : otherwise, law, article));

  static function m2(value:Float):String return RuleResult.number(value, 1) + " m²";
  static function mm(value:Float):String return RuleResult.number(value, 0) + " mm";

  function areas():Void {
    var gross = 0.0;
    var living = 0.0;
    var cooking = 0.0;
    var bathrooms = 0.0;
    var bathSpaces = 0;
    final bedrooms:Array<{label:String, area:Float}> = [];
    for (level in plan.levels) {
      for (room in level.spaces) {
        gross += room.areaM2();
        final area = plan.roomMeasure(level, room).areaM2;
        switch room.use {
          case "bedroom": bedrooms.push({label: room.label, area: area});
          case "living": living += area;
          case "kitchen": cooking += area;
          case "bath":
            bathrooms += area;
            bathSpaces++;
          default:
        }
      }
    }
    if (bedrooms.length >= homes.length) {
      add(LegalText.rgeu, "66", "Tipologia", "Habitação", 'T${bedrooms.length}', "até T6 nestas verificações", false,
        Review);
      return;
    }
    final home = homes[bedrooms.length];
    final name = 'T${bedrooms.length}';
    bedrooms.sort((a, b) -> std.Comparison.compare(b.area, a.area));
    for (i in 0...bedrooms.length) {
      add(LegalText.rgeu, "66", "Área do quarto", bedrooms[i].label, m2(bedrooms[i].area),
        'pelo menos ${m2(home.bedrooms[i])}', bedrooms[i].area >= home.bedrooms[i]);
    }
    // A kitchen in the living room must reach the sum of both and of the extra area.
    final least = home.living + kitchen + home.extra;
    if (cooking > 0 && cooking < kitchen)
      add(LegalText.rgeu, "66", "Área da cozinha", "Habitação", m2(cooking), 'pelo menos ${m2(kitchen)}', false);
    add(LegalText.rgeu, "66", "Área da sala, cozinha e suplemento", name, m2(living + cooking),
      'pelo menos ${m2(least)}', living + cooking >= least);
    add(LegalText.rgeu, "68", "Área das instalações sanitárias", name, m2(bathrooms),
      'pelo menos ${m2(home.bathrooms)}', bathrooms >= home.bathrooms);
    if (bedrooms.length >= 3) {
      add(LegalText.rgeu, "68", "Instalações sanitárias separadas", name,
        bathSpaces == 1 ? "1 espaço" : '$bathSpaces espaços', "pelo menos 2 espaços com acesso independente",
        bathSpaces >= 2);
    }
    // The rooms reach the wall grid only, so the true gross area is a little larger.
    add(LegalText.rgeu, "67", "Área bruta", name, m2(gross), 'pelo menos ${m2(home.gross)}', gross >= home.gross);
  }

  function room(level:Storey, room:Space):Void {
    final main = (switch room.use {
      case "living" | "bedroom" | "kitchen": true;
      default: false;
    });
    final floor = plan.roomMeasure(level, room);
    final height = clearHeight(level, room);
    final least = main ? 2400 : 2200;
    add(LegalText.rgeu, "65", "Pé-direito livre", room.label, mm(height), 'pelo menos ${mm(least)}', height >= least);
    final empty = ClearFloor(floor.parts, []);
    if (main) {
      shape(level, room, floor.areaM2, empty);
      daylight(level, room, floor.areaM2);
    }
    if (room.use == "hall") {
      add(LegalText.access, "3.3.2", "Largura do corredor", room.label, empty.holds(1100) ? "1100 mm livres"
        : "menos de 1100 mm", "pelo menos 1100 mm", empty.holds(1100), Review);
    }
    final furnished = furnished(level, room);
    function turn(rule:String, article:String, near:Null<FloorSpan>):Void {
      final fits = furnished.holds(turning, near, turning);
      add(LegalText.access, article, rule, room.label, fits ? "cabe" : "não encontrado", "círculo de 1500 mm livre",
        fits, Review);
    }
    for (f in room.furniture) {
      if (f.role == "sink") turn("Rotação de 360° na cozinha", "3.3.3", block(f));
    }
    for (wall in level.walls) {
      if (wall.owner == room.id && wall.neighbor == "") {
        for (o in wall.openings) {
          if (o.kind == "door" && !o.sliding()) turn("Rotação de 360° na entrada", "3.3.1", doorway(wall, o));
        }
      }
    }
  }

  function furnished(level:Storey, room:Space):ClearFloor
    return ClearFloor(plan.roomMeasure(level, room).parts, [for (f in room.furniture) block(f)]);

  /** One bathroom a wheelchair can turn in is enough for the home, so a small second one is allowed. */
  function accessibleBath():Void {
    final baths = [for (level in plan.levels) for (room in level.spaces) if (room.use == "bath")
      {room: room, fits: furnished(level, room).holds(turning)}];
    final good = baths.find(b -> b.fits);
    for (b in good == null ? baths : [good]) {
      add(LegalText.access, "3.3.4 e 2.9.19", "Rotação de 360° na instalação sanitária", b.room.label,
        b.fits ? "cabe" : "não encontrado", "círculo de 1500 mm livre", b.fits, Review);
    }
  }

  /** A basin with knee space may cover 200 mm of the circle and a raised toilet 100 mm, by 2.9.19. */
  static function block(item:{bounds:bimkit.core.FootprintPart, role:String}):FloorSpan {
    final inset = if (item.role == "basin") 200.0 else if (item.role == "wc") 100.0 else 0.0, b = item.bounds;
    return FloorSpan(b.x + inset, b.east() - inset, b.y + inset, b.north() - inset);
  }

  static function doorway(wall:Wall, o:Opening):FloorSpan {
    final start = o.along;
    final end = o.along + o.width;
    return wall.vertical ? FloorSpan(wall.left(), wall.right(), wall.y + start, wall.y + end)
      : FloorSpan(wall.x + start, wall.x + end, wall.bottom(), wall.top());
  }

  function clearHeight(level:Storey, room:Space):Float {
    final floors = plan.building.floorFinishes.get(room.id) ?? [];
    final ceilings = plan.building.roomCeilings.get(room.id) ?? [];
    var base = level.elevation * 1.0;
    var top = level.elevation + level.clearHeight * 1.0;
    for (p in floors) base = Math.max(base, p.bottom + p.height);
    for (p in ceilings) top = Math.min(top, p.bottom);
    return top - base;
  }

  function shape(level:Storey, room:Space, area:Float, floor:ClearFloor):Void {
    if (area < 15) {
      final circle = if (area < 9.5) 2100 else if (area < 12) 2400 else 2700;
      add(LegalText.rgeu, "69", "Forma do compartimento", room.label, floor.holds(circle) ? "cabe" : "não cabe",
        'círculo de ${mm(circle)}', floor.holds(circle));
      return;
    }
    final long = Math.max(room.width, room.depth);
    final short = Math.min(room.width, room.depth);
    // Windows in the two walls furthest apart light a longer room.
    final ends = room.width > room.depth ? ["west", "east"] : ["south", "north"];
    final lit = !ends.exists(face -> !windowOn(level, room, face));
    add(LegalText.rgeu, "69", "Forma do compartimento", room.label,
      'comprimento ${RuleResult.number(long / short, 1)} vezes a largura' + (lit ? ", com vãos nos dois topos" : ""),
      "até 2 vezes, salvo vãos nos dois topos", long <= 2 * short || lit, Review);
  }

  function daylight(level:Storey, room:Space, area:Float):Void {
    var glass = 0.0;
    for (wall in level.walls) {
      if (wall.owner == room.id && wall.neighbor == "") {
        for (o in wall.openings) {
          if (glazed(o)) glass += o.width * 1.0 * o.height / 1000000;
        }
      }
    }
    final least = Math.max(1.08, area / 10);
    add(LegalText.rgeu, "71", "Área de vãos para o exterior", room.label, RuleResult.number(glass, 2) + " m²",
      'pelo menos ${RuleResult.number(least, 2)} m²', glass >= least);
  }

  static function windowOn(level:Storey, room:Space, face:String):Bool {
    for (wall in level.walls) {
      if (wall.owner == room.id && wall.neighbor == "" && wall.face == face) {
        for (o in wall.openings) {
          if (glazed(o)) return true;
        }
      }
    }
    return false;
  }

  static function glazed(o:Opening):Bool return o.kind == "window" || o.sliding();

  function door(o:Opening):Void {
    // An open leaf stands in the frame, so its thickness narrows the way through.
    final clear = o.sliding() ? o.clearWidth() / 2 : o.swingRadius() - o.panelThickness;
    add(LegalText.access, "4.9.1", "Largura útil da porta", o.label, mm(clear), "pelo menos 770 mm", clear >= 770);
  }
}
