package framingkit;

import bimkit.core.Storey.FrameFixing;
import framingkit.ResolvedFraming.ResolvedFloorFraming;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.ConnectionPattern.Bore;

/** World coordinates at the outside face of the supported rim flange. */
struct FrameBearing {
  public final id:String;
  public final spec:FrameFixing;
  public final member:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final gauge:Float;
  public final other:Float;
  public final drop:Float;

  public function beam():Bool return spec.mode == "concreteBeam" || spec.mode == "dowelledBeam";
  public function hanger():Bool return spec.mode == "hanger";
  public function bit():Float return beam() || hanger() ? BaseAnchor.bit : ConnectionPattern.hole;
  public function diameter():Float return beam() || hanger() ? BaseAnchor.shaft : ConnectionPattern.diameter;
  public function grip():Float return gauge+other+drop;
  public function key():String return 'bearing/${spec.mode}/$gauge/$other/$drop';
  public function description():String return beam() ? "Beam anchor 10 mm embed 80 mm"
    : hanger() ? 'Suspension rod 10 mm drop $drop mm' : 'Bearing rivet 4.8 mm grip ${grip()} mm';

  public static function stations(width:Float):Int return Math.ceil(width/600).max(2);
  public static function fixingId(spec:FrameFixing,index:Int):String
    return spec.frame+"/bearing/"+spec.id+"/"+(index+1);

  public static function resolve(frame:ResolvedFraming):Void {
    for (level in frame.building.storeys) for (spec in level.frameFixings) {
      final run = frame.floors.find(f -> f.storey.id == level.id && f.panel.id == spec.frame)
        ?? throw new Exception('Unknown horizontal frame on #${spec.id}');
      if (run.panel.floorFoundation != 0 || run.panel.latticePattern != "" || !["start","end"].contains(spec.rim)
          || !["wall","concreteBeam","dowelledBeam","hanger"].contains(spec.mode)
          || (run.panel.ceiling != null) != (spec.mode == "hanger")
          || frame.bearings.exists(a -> a.spec.frame == spec.frame && a.spec.rim == spec.rim))
        throw new Exception('Invalid or duplicate rim fixing #${spec.id}');
      final edge = run.schedule.find(e -> e.member.component.id == "rim/"+spec.rim)
        ?? throw new Exception("Missing bearing rim");
      final count = stations(edge.member.length);
      final step = edge.member.length/count;
      for (i in 0...count) {
        final id = fixingId(spec,i);
        var found = false;
        for (k in 0...Math.ceil(step/5)) {
          final shift = Math.ceil(k/2)*5*(k%2 == 0 ? 1 : -1);
          if (Math.abs(shift) > step/2-20) continue;
          final u = (i+0.5)*step+shift;
          if (run.schedule.exists(e -> e.member.role == "joist" && Math.abs(e.member.centerX()-u)<36)
              || !clear(edge,u)) continue;
          final v = edge.member.centerZ(), p = run.panel;
          final x = p.part.x+p.planX(u,v), y = p.part.y+p.planY(u,v);
          final z = p.base(level.elevation)+(p.ceiling == null ? 0 : p.thickness);
          final gauge = edge.member.component.section?.thickness ?? throw new Exception("Missing rim gauge");
          final anchor = locate(frame,new FrameBearing(id,spec,"",x,y,z,gauge,0,0),run);
          if (anchor == null) continue;
          drill(edge,id,u,0,(anchor.hanger() ? 1 : -1)*p.thickness/2,anchor.bit());
          frame.bearings.push(anchor);
          found = true;
          break;
        }
        if (!found) throw new Exception('No clear contact for $id on #${spec.target}. Check alignment, level, material and flange clearances.');
      }
    }
  }

  static function clear(e:MemberSchedule,s:Float):Bool
    return s >= 20 && s <= e.member.length-20 && !e.operations.exists(o ->
      (o.bore != null || o.kind == ServiceHole) && Math.abs(o.station-s)<20+(o.diameter ?? 0)/2);

  static function drill(e:MemberSchedule,id:String,s:Float,y:Float,z:Float,d:Float):Void
    e.operations.push(new MachiningOperation(ConnectionHole,s,diameter:d,bore:new Bore(id,y,z,0,1)));

  static function locate(frame:ResolvedFraming,a:FrameBearing,run:ResolvedFloorFraming):Null<FrameBearing> {
    final x = a.x, y = a.y, z = a.z, target = a.spec.target;
    if (a.beam()) {
      final b = frame.building.beams.find(b -> b.spec.id == target);
      if (b == null || b.vertical != run.panel.turned || b.bottom+b.spec.depth != z
          || b.spec.depth < BaseAnchor.drillDepth+20 || x < b.left+60 || x > b.left+b.sizeX()-60
          || y < b.south+60 || y > b.south+b.sizeY()-60) return null;
      return a.with(member:"concrete",other:BaseAnchor.embed);
    }
    if (a.hanger()) {
      final top = frame.floors.find(f -> f.panel.id == target && f.panel.ceiling == null);
      if (top == null || top.panel.latticePattern != "" || top.panel.floorFoundation > 0) return null;
      final p = top.panel, gap = p.base(top.storey.elevation)-z;
      if (gap <= 0 || p.base(top.storey.elevation) != run.storey.elevation+run.storey.clearHeight) return null;
      if (run.storey.walls.exists(w -> x >= w.left()-12 && x <= w.right()+12 && y >= w.bottom()-12 && y <= w.top()+12)
          || frame.building.columns.exists(c -> c.crosses(run.storey) && x >= c.left()-12 && x <= c.left()+c.width+12
            && y >= c.south()-12 && y <= c.south()+c.depth+12)) return null;
      if (frame.building.beams.exists(b -> b.bottom < z+gap && b.bottom+b.spec.depth > z
        && x >= b.left-12 && x <= b.left+b.sizeX()+12 && y >= b.south-12 && y <= b.south+b.sizeY()+12)) return null;
      final u = p.localX(x-p.part.x,y-p.part.y), v = p.localY(x-p.part.x,y-p.part.y);
      for (e in top.schedule) if (e.member.role == "joist") {
        final m = e.member, s = v-m.component.base, offset = u-m.centerX();
        if (Math.abs(offset)>m.component.width/2-14 || s<70 || s>m.length-70 || !clear(e,s)) continue;
        drill(e,a.id,s,offset,-p.thickness/2,a.bit());
        return a.with(member:m.component.id,other:m.component.section?.thickness ?? 0,drop:gap);
      }
      return null;
    }
    final wall = frame.walls.find(r -> r.wall.id == target);
    if (wall == null || wall.wall.vertical != run.panel.turned || wall.wall.bearing == "no" || wall.wall.steelRoofHead
        || wall.storey.elevation+wall.storey.clearHeight != z) return null;
    final w = wall.wall, along = w.vertical ? y-w.bottom() : x-w.left();
    if (wall.schedule.exists(e -> e.member.role == "stud" && Math.abs(e.member.centerX()-along)<36)) return null;
    for (e in wall.schedule) if (e.member.role == "top-track") {
      final m = e.member, s = along-m.component.along;
      final across = (w.vertical ? w.x-x : y-w.y)-m.component.offset;
      if (!clear(e,s) || Math.abs(across)>m.component.depth/2-12 ||
          Math.abs(wall.storey.elevation+m.centerZ()+m.component.height/2-z)>0.001) continue;
      drill(e,a.id,s,across,m.component.height/2,a.bit());
      return a.with(member:m.component.id,other:m.component.section?.thickness ?? 0);
    }
    return null;
  }
}
