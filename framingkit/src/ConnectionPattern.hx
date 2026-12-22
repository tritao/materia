package framingkit;

import framingkit.FramingMachining.MemberSchedule;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.ResolvedFraming.ResolvedWallFraming;

/** Bore offsets from the member centre. Studs use X/Y and vertical stations. Tracks use Y/Z. */
struct Bore {
  public final id:String;
  public final y:Float;
  public final z:Float;
  public final dy:Float;
  public final dz:Float;

  public final seat:Float = 0;
  public final x:Float = 0;
  public final dx:Float = 0;
  public final seatRadius:Float = 4.5;

  public function key():String return [y,z,dy,dz,seat,x,dx,seatRadius].join("/");
}

/** The mating point (x,y,z) is in the host frame. Cassette Z starts at its underside.
    The axis points from the backing sheet into the first sheet. */
struct Rivet {
  public final id:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final dy:Float;
  public final dz:Float;
  public final front:Float;
  public final back:Float;
  public final first:String = "";
  public final second:String = "";
  public final spacer:Float = 0;
  public final dx:Float = 0;

  /** Only populated for a second member in a different host frame. */
  public final secondHost:String = "";
  public final code:String = "R48";

  public function spec():WallFasteners.RivetSpec return WallFasteners.spec(code);

  public function grip():Float return front+back;
  public function key():String return "rivet/" + code + "/" + front + "/" + back + "/" + spacer;
}

class ConnectionPattern {
  public static inline final diameter = 4.8;
  public static inline final hole = 5.1;
  public static inline final headRadius = 4.5;
  public static inline final headHeight = 1.5;

  static function member(unit:RoofCassette,id:String):MemberSchedule
    return unit.schedule.find(e -> e.member.component.id == id) ?? throw new Exception('Missing connection member $id');

  static function drill(entry:MemberSchedule,id:String,x:Float,y:Float,z:Float,dy:Float,dz:Float):Void {
    final m = entry.member;
    final station = x-m.component.along;
    if (station < 8 || station > m.length-8) throw new Exception('Insufficient end clearance for $id');
    final bore = new Bore(id,y-m.component.offset,z-m.centerZ(),dy,dz);
    entry.operations.push(new MachiningOperation(ConnectionHole,station,diameter:hole,bore:bore));
  }

  public static function apply(unit:RoofCassette,other:RoofCassette,walls:Array<ResolvedWallFraming>):Void {
    final joint = unit.joint, t = joint.gauge;
    final depth = unit.roof.spec.thickness;
    final c = unit.normal.z, s = unit.y.z;
    function attach(name:String,first:MemberSchedule,x:Float,y:Float,z:Float,dy:Float,dz:Float,back:Float):String {
      final id = unit.id + "/fastener/" + name;
      unit.rivets.push(new Rivet(id,x,y,z,dy,dz,t,back));
      drill(first,id,x,y,z,dy,dz);
      return id;
    }
    final track = member(unit,"ridge-track");
    final chord = member(unit,"lattice/end/top-track");
    final posts = [for (e in unit.schedule) if (e.member.panel == "lattice/end" && e.member.role == "stud")
      e.member.component.along];
    posts.sort((a,b) -> a < b ? -1 : a > b ? 1 : 0);
    for (i in 1...posts.length) {
      final gap = posts[i]-posts[i-1]-joint.leg;
      if (gap < 24) continue;
      final x = posts[i]-gap/2;
      final y = unit.width-joint.setback, z = depth-joint.leg/2;
      final id = attach("return/"+i,track,x,y,z,1,0,t);
      drill(chord,id,x,y,z,1,0);
    }
    // One owner for the shared seam. The opposite eave runs in reverse.
    if (unit.index == 1) {
      final count = Math.ceil(unit.length/600);
      final y = unit.width-joint.leg*s/2, z = depth-joint.leg*c/2;
      for (i in 0...count) {
        final x = (i+0.5)*unit.length/count;
        final id = unit.id + "/fastener/seam/" + (i+1);
        unit.rivets.push(new Rivet(id,x,y,z,-c,s,2*t,2*t));
        for (face in [unit,other]) {
          final station = face.index == 1 ? x : face.length-x;
          final line = face.width-joint.leg*s/2;
          drill(member(face,"ridge-closure"),id,station,line,z,-c,s);
          drill(member(face,"ridge-track"),id,station,line-t*c,z+t*s,-c,s);
        }
      }
    }
    for (seat in unit.bearings) {
      final wall = seat.wall;
      final run = walls.find(w -> w.wall.id == wall.id) ?? throw new Exception("Missing seat support");
      final points = seat.section.points;
      final upper = (Math.max(seat.row,points[7].y)+Math.min(seat.row+SteelPreset.DEFAULT.web,points[6].y))/2;
      final y = (points[0].y+points[1].y)/2, z = (points[0].z+points[1].z)/2;
      function footAt(x:Float):Null<{support:MemberSchedule,along:Float,x:Float}> {
        for (shift in [0,-10,10]) {
          final p = unit.point(x+shift,y,z-depth);
          final along = wall.vertical ? p.y-wall.bottom() : p.x-wall.left();
          final support = run.schedule.find(e -> e.member.role == "top-track"
            && along >= e.member.component.along+8 && along <= e.member.component.along+e.member.length-8);
          if (support == null) continue;
          final station = along-support.member.component.along;
          if (support.operations.exists(op -> op.kind == ServiceHole && Math.abs(op.station-station)<(op.diameter ?? 0)/2+6)) continue;
          if (run.schedule.exists(e -> e.member.role == "stud" && Math.abs(along-e.member.component.along
              -(e.member.flipped ? e.member.component.width : 0))<7)) continue;
          return {support:support,along:along,x:x+shift};
        }
        return null;
      }
      final system = SteelFraming.preset(wall);
      final half = EaveBearing.tieWidth/2;
      final side = -(unit.x.x+unit.x.y);
      final edge = seat.tie.points[1];
      final down = EaveBearing.drop-system.flange/2;
      final wallY = edge.y+down*s, wallZ = edge.z+down*c;
      final radius = EaveBearing.clipLength/2;
      final separation = radius+half+2;
      for (j in 0...seat.bays.length) {
        final bay = seat.bays[j];
        final entry = unit.schedule[bay.slot];
        final mid = (bay.lo+bay.hi)/2;
        var center = mid;
        final seatName = entry.member.component.id;
        // An authored obstruction at the bearing datum must still fail validation.
        var foot = footAt(mid) ?? throw new Exception('No clear top-track hole for $seatName');
        // Keep a centred seat when possible. Otherwise slide it just enough
        // to fit a tie, checking the actual foot hole before committing either.
        final reach = bay.hi-mid-half;
        final steps = Math.ceil(reach/5);
        var placed = false;
        for (pass in 0...2) {
          if (placed) break;
          for (k in 0...2*steps+1) {
            final x = mid+(k%2 == 0 ? 1 : -1)*Math.min(reach,Math.ceil(k/2)*5);
            final candidate = pass == 0 ? mid : x+(x < mid ? separation : -separation);
            if (candidate < bay.lo+radius || candidate > bay.hi-radius || Math.abs(candidate-x)<separation-0.000001) continue;
            final p = unit.point(x,wallY,wallZ-depth);
            final along = wall.vertical ? p.y-wall.bottom() : p.x-wall.left();
            final support = run.schedule.find(e -> e.member.role == "top-track"
              && along >= e.member.component.along+half && along <= e.member.component.along+e.member.length-half);
            if (support == null || run.schedule.exists(e -> e.member.role == "stud"
              && along >= e.member.component.along-7 && along <= e.member.component.along+e.member.component.width+7)) continue;
            if (support.operations.exists(op -> op.kind == FlangeDimple
              && Math.abs(along-support.member.component.along-op.station)<10)) continue;
            final holeAt = pass == 0 ? foot : footAt(candidate);
            if (holeAt == null) continue;
            center = candidate;
            foot = holeAt;
            placed = true;
            final name = "uplift-tie/"+wall.id+"/"+bay.index;
            final tie = seat.addTie(name,x,t);
            unit.schedule.push(tie);
            final upperId = attach(name+"/upper",tie,x,seat.row+20,0,0,-1,t);
            drill(member(unit,"lattice/start/bottom-track"),upperId,x,seat.row+20,0,0,-1);
            final lowerId = attach(name+"/wall",tie,x,wallY,wallZ,-c,s,system.thickness);
            drill(support,lowerId,along,side*system.web/2,support.member.elevation-system.flange/2,side,0);
            break;
          }
        }
        seat.stations[j] = center-radius;
        final shifted = entry.with(member:entry.member.with(component:entry.member.component.with(along:center-radius)));
        unit.schedule[bay.slot] = shifted;
        final id = attach(seatName+"/upper",shifted,center,upper,0,0,-1,t);
        drill(member(unit,"lattice/start/bottom-track"),id,center,upper,0,0,-1);
        final lower = attach(seatName+"/foot",shifted,foot.x,y,z,s,c,SteelFraming.preset(wall).thickness);
        drill(foot.support,lower,foot.along,0,foot.support.member.elevation,0,1);
      }
      if (seat.tieStations.length == 0) throw new Exception('No clear uplift tie location on wall #${wall.id}');
    }
  }
}
