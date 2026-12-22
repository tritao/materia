package framingkit;

import bimkit.core.Building;
import bimkit.core.Slab;
import framingkit.ResolvedFraming.ResolvedWallFraming;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.ConnectionPattern.Bore;

/** World X/Y at the wall datum. Both mating bores originate on this plane. */
struct BaseAnchor {
  public final id:String;
  public final run:ResolvedWallFraming;
  public final track:String;
  public final panel:Slab;
  public final target:String;
  public final x:Float;
  public final y:Float;
  public final upper:Float;
  public final lower:Float;

  public static inline final embed = 80.0;
  public static inline final drillDepth = 90.0;
  public static inline final bit = 12.0;
  public static inline final shaft = 10.0;

  public function concrete():Bool return run.wall.steelBase == "foundation";
  public function diameter():Float return concrete() ? shaft : ConnectionPattern.diameter;
  public function grip():Float return upper+lower;
  public function key():String return "base/"+run.wall.steelBase+"/"+upper+"/"+lower;
  public function description():String return concrete() ? "Foundation anchor 10 mm embed 80 mm"
    : "Floor rivet 4.8 mm grip "+Math.round(grip()*10000)/10000+" mm";

  public static function report(anchors:Array<BaseAnchor>,?floors:Array<ResolvedFraming.ResolvedFloorFraming>,?bearings:Array<FrameBearing>):String {
    final csv = new StringBuf();
    csv.add("fastener,storey,wall,track,panel,support,mode,x_mm,y_mm,z_mm,diameter_mm,hole_mm,drill_depth_mm,grip_mm\n");
    for (a in anchors) {
      final wall = a.run.wall;
      csv.add([for (s in [a.id,a.run.storey.id,wall.id,a.track,a.panel.id,a.target,wall.steelBase])
        SteelFraming.quote(s)].join(","));
      csv.add(","+[a.x,a.y,a.run.storey.elevation,a.diameter(),a.concrete() ? bit : ConnectionPattern.hole,
        a.concrete() ? drillDepth : a.lower,a.grip()].join(",")+"\n");
    }
    if (floors != null) for (floor in floors) for (a in floor.foundations) {
      final p = floor.panel;
      csv.add([for (s in [a.id,floor.storey.id,p.id,a.member,p.id,"concrete","floor-foundation"])
        SteelFraming.quote(s)].join(","));
      csv.add(","+[p.part.x+a.x,p.part.y+a.y,floor.storey.elevation-p.thickness,shaft,bit,drillDepth,a.grip()].join(",")+"\n");
    }
    if (floors != null && bearings != null) for (a in bearings) {
      final run = floors.find(f -> f.panel.id == a.spec.frame) ?? throw new Exception("Missing supported bay");
      csv.add([for (s in [a.id,run.storey.id,a.spec.frame,"rim/"+a.spec.rim,a.spec.target,a.member,a.spec.mode])
        SteelFraming.quote(s)].join(","));
      csv.add(","+[a.x,a.y,a.z,a.diameter(),a.bit(),a.beam() ? drillDepth : a.other,a.grip()].join(",")+"\n");
    }
    return csv.toString();
  }

  public static function present(building:Building):Bool
    return building.storeys.exists(l -> l.walls.exists(w -> w.steelBase != "none"));

  public static function resolve(result:ResolvedFraming):Void {
    for (level in result.building.storeys) for (wall in level.walls) if (wall.steelBase != "none") {
      final system = SteelFraming.preset(wall);
      final foundation = wall.steelBase == "foundation";
      if (!foundation && wall.steelBase != "floor") throw new Exception('Unknown steel base on #${wall.id}');
      if (foundation && result.building.storeys.exists(s -> s.elevation < level.elevation))
        throw new Exception('Foundation anchors require the lowest storey on #${wall.id}');
      final run = result.walls.find(r -> r.wall.id == wall.id) ?? throw new Exception("Missing base track");
      final tracks = run.schedule.filter(e -> e.member.role == "bottom-track");
      if (tracks.length == 0) throw new Exception('No bottom track on #${wall.id}');
      for (entry in tracks) {
        final m = entry.member;
        final slots = Math.max(2,Math.ceil(m.length/600));
        final span = m.length/slots;
        for (i in 0...(slots).toInt()) {
          final id = wall.id+"/base/"+m.component.id+"/"+(i+1);
          var found = false;
          for (k in 0...Math.ceil(span/5)) {
            final offset = Math.ceil(k/2)*5*(k%2 == 0 ? 1 : -1);
            final station = (i+0.5)*span+offset;
            if (Math.abs(offset)>span/2-35) continue;
            final along = m.component.along+station;
            if (run.schedule.exists(e -> e.member.role == "stud" && e.member.component.base < system.flange
                && along > e.member.component.along-15 && along < e.member.component.along+e.member.component.width+15)) continue;
            if (entry.operations.exists(op -> op.kind == ServiceHole && Math.abs(op.station-station)<(op.diameter ?? 0)/2+15)) continue;
            for (cross in [0,20,-20]) {
              final x = wall.vertical ? wall.x-cross : wall.left()+along;
              final y = wall.vertical ? wall.bottom()+along : wall.y+cross;
              if (result.anchors.exists(a -> a.run.storey.id == level.id && Math.abs(x-a.x)<35 && Math.abs(y-a.y)<35)) continue;
              final support = locate(result,run,id,m.component.id,x,y,system.thickness,foundation);
              if (support == null) continue;
              entry.operations.push(new MachiningOperation(ConnectionHole,station,
                diameter:foundation ? bit : ConnectionPattern.hole,bore:new Bore(id,cross,-m.component.height/2,0,1)));
              result.anchors.push(support);
              found = true;
              break;
            }
            if (found) break;
          }
          if (!found) throw new Exception('No clear ${wall.steelBase} support for $id. Check panel edges, depth, studs and openings.');
        }
      }
    }
  }

  static function locate(result:ResolvedFraming,run:ResolvedWallFraming,id:String,track:String,x:Float,y:Float,
      gauge:Float,foundation:Bool):Null<BaseAnchor> {
    for (panel in run.storey.slabs) {
      final p = panel.part;
      final u = panel.localX(x-p.x,y-p.y), v = panel.localY(x-p.x,y-p.y);
      final margin = foundation ? 60 : 10;
      if (u < margin || v < margin || u > panel.across()-margin || v > panel.span()-margin) continue;
      if (foundation) {
        if (panel.floorProfile == "" && panel.assembly == null && panel.thickness >= drillDepth+20)
          return new BaseAnchor(id,run,track,panel,"concrete",x,y,gauge,embed);
        continue;
      }
      final floor = result.floors.find(f -> f.panel.id == panel.id);
      if (floor == null) continue;
      for (entry in floor.schedule) {
        final m = entry.member, item = m.component;
        final joist = m.role == "joist", lattice = m.lattice;
        if (!joist && m.role != "rim-track" && !(lattice && m.role == "top-track")) continue;
        final station = joist ? v-item.base : u-item.along;
        final transverse = joist ? u-m.centerX() : v-(lattice ? item.offset : m.centerZ());
        if (Math.abs(transverse) > (lattice ? item.depth : joist ? item.width : item.height)/2-12) continue;
        final end = joist ? 60 : 15;
        if (station < end || station > m.length-end) continue;
        if (lattice && floor.schedule.exists(e -> e.member.panel == m.panel && e.member.role == "stud"
            && Math.abs(u-e.member.centerX())<65)) continue;
        if (m.role == "rim-track" && floor.schedule.exists(e -> e.member.role == "joist"
            && Math.abs(u-e.member.centerX())<35)) continue;
        final section = item.section ?? throw new Exception("Missing floor steel section");
        entry.operations.push(new MachiningOperation(ConnectionHole,station,diameter:ConnectionPattern.hole,
          bore:new Bore(id,transverse,(lattice ? item.height : item.depth)/2,0,1)));
        return new BaseAnchor(id,run,track,panel,item.id,x,y,gauge,section.thickness);
      }
    }
    return null;
  }
}
