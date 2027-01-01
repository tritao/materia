package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallNetwork.WallJunction;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Value;

private typedef Change = {field:Field, value:Value}

/** Edit physical baselines in ascending order, regardless of authored stroke direction. */
class WallEdit {
  static function low(w:Wall):Int return w.vertical ? w.y : w.x;
  static function high(w:Wall):Int return low(w) + w.length;
  static function line(w:Wall):Int return w.vertical ? w.x : w.y;

  static function endpoint(plan:Plan, w:Wall, finish:Bool, horizontal:Bool):Result<Field, String> {
    final block = plan.binding.document.byId(w.id);
    if (block == null || !w.independent()) return Err("Move the room boundary in room mode");
    final input = plan.binding.value.level;
    for (level in input) {
      for (p in level.partition) {
        if (p.header.id == w.id) {
          final reversed = w.vertical ? p.startY.amount > p.endY.amount : p.startX.amount > p.endX.amount;
          final key = (finish != reversed ? "end" : "start") + (horizontal ? "X" : "Y");
          final field = block.field(key);
          if (field != null) return Ok(field);
        }
      }
    }
    return Err("Missing wall endpoint");
  }

  static function offset(plan:Plan, changes:Array<Change>, id:String, amount:Float,
      kind:String = "opening"):Result<Void, String> {
    final field = plan.binding.document.byId(id)?.field("along");
    if (field == null || amount < 0 || amount > 2147483647) return Err('Edit would remove $kind #$id');
    changes.push({field: field, value: Number(amount, "length")});
    return Ok();
  }

  /** Offset a wall perpendicular to its baseline, preserving incident junctions. */
  public static function move(plan:Plan, id:String, target:Int):Result<Plan, String>
    return PlanTransaction.move(plan, WallAxis(id, null, target));

  /** Trim or extend the west/south (false) or east/north (true) endpoint. */
  public static function resize(plan:Plan, id:String, finish:Bool, target:Int):Result<Plan, String>
    return PlanTransaction.move(plan, WallAxis(id, finish, target));

  internal static function shift(plan:Plan, id:String, finish:Null<Bool>, target:Int):Result<Plan, String> {
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == id && w.independent()) {
          final origin = if (finish == null) line(w) else if (finish) high(w) else low(w);
          if (target == origin) return Ok(plan);
          final horizontal = finish == null ? w.vertical : !w.vertical;
          final network = level.wallNetwork();
          final nodes = network.along(id);
          final queue:Array<WallJunction> = finish == null ? nodes.copy() : [nodes[finish ? nodes.length - 1 : 0]];
          final affected = Map<String, Wall>();
          var cursor = 0;
          while (cursor < queue.length) {
            final node = queue[cursor++];
            for (c in node.contacts) {
              final other = c.wall;
              final parallel = other.vertical == horizontal;
              if (!parallel && c.through()) {
                if (target < low(other) || target > high(other)) return Err('Would disconnect wall #${other.id}');
                continue;
              }
              if (affected.exists(other.id)) continue;
              if (!other.independent()) return Err("A connected wall belongs to a room");
              affected.set(other.id, other);
              if (parallel) {
                for (next in network.along(other.id)) {
                  if (!queue.contains(next)) queue.push(next);
                }
              }
            }
          }
          final changes:Array<Change> = [];
          for (other in affected) {
            final translate = other.vertical == horizontal;
            final atLow = low(other) == origin;
            if (!translate && (atLow ? target >= high(other) : target <= low(other)))
              return Err('Cannot reverse wall #${other.id}');
            for (end in [false, true]) {
              if (translate || end != atLow) {
                final field = try endpoint(plan, other, end, horizontal);
                // A driven point may follow another field. Verify every point after evaluation.
                switch field.expression {
                  case Decimal(_, _), Negative(Decimal(_, _)): changes.push({
                    field: field,
                    value: Number(target, "length")
                  });
                  default:
                }
              }
            }
            if (!translate && atLow) {
              for (o in other.openings) {
                if (!OpeningConstraints.held(plan, o.id)) {
                  try offset(plan, changes, o.id,
                    o.along * 1.0 + origin - target);
                }
              }
              final panel = other.panelBreak;
              if (panel != null) try offset(plan, changes, panel.id, panel.along * 1.0 + origin - target);
              for (stud in other.backingStuds) try offset(plan, changes, stud.id, stud.along * 1.0 + origin - target);
              for (change in other.studOverrides) {
                final along = change.along;
                if (along != null) try offset(plan, changes, change.id, along * 1.0 + origin - target, "stud override");
              }
            }
          }
          final next = try RoomEdit.propose(plan, level.id,
            try plan.prepareWallEdit(try plan.binding.edit(changes), level.id));
          final updated = next.levels.find(l -> l.id == level.id);
          if (updated == null) return Err("Missing storey");
          final after = updated.wallNetwork();
          for (before in affected) {
            final wall = updated.walls.find(item -> item.id == before.id);
            final translate = before.vertical == horizontal;
            if (wall == null || wall.vertical != before.vertical || line(wall) != (translate ? target : line(before))
              || low(wall) != (!translate && low(before) == origin ? target : low(before))
              || high(wall) != (!translate && high(before) == origin ? target : high(before))) {
              return Err('Formula constrains wall #${before.id}');
            }
            for (neighbor in network.neighbors(before.id)) {
              if (!after.neighbors(before.id).contains(neighbor))
                return Err('Would disconnect wall #$neighbor');
            }
          }
          return Ok(next);
        }
      }
    }
    return Err("Select an independent wall");
  }

  // A seam edit changes segmentation only. Formulas must not drag any other
  // endpoints with it, or move an opening as its hosting wall changes.
  static function verifySeam(level:Storey, candidate:Plan, retained:String, other:String,
      seam:Int, splitting:Bool):Result<Plan, String> {
    final updated = candidate.levels.find(l -> l.id == level.id);
    if (updated == null) return Err("Missing storey");
    final segments = splitting ? updated : level;
    final single = splitting ? level : updated;
    final run = single.walls.find(w -> w.id == retained);
    final first = segments.walls.find(w -> w.id == retained);
    final last = segments.walls.find(w -> w.id == other);
    if (run == null || first == null || last == null || first.vertical != run.vertical || last.vertical != run.vertical
      || line(first) != line(run) || line(last) != line(run) || low(first) != low(run) || high(first) != seam
      || low(last) != seam || high(last) != high(run)) {
      return Err("Wall endpoints are constrained");
    }
    for (before in level.walls) {
      if (before.id != retained && before.id != other) {
        final after = updated.walls.find(w -> w.id == before.id);
        if (after == null || before.x != after.x || before.y != after.y || before.vertical != after.vertical
          || before.length != after.length) {
          return Err('Seam would move wall #${before.id}');
        }
      }
      for (cut in before.openings) {
        final at = low(before) + cut.along;
        final host = updated.walls.find(w -> w.openings.exists(o -> o.id == cut.id));
        if (host == null || !host.openings.exists(o -> o.id == cut.id && low(host) + o.along == at
          && o.width == cut.width && o.height == cut.height && o.sill == cut.sill)) {
          return Err('Seam would change opening #${cut.id}');
        }
      }
    }
    return Ok(candidate);
  }

  /** Retain the low segment ID and transfer high-side openings to the new host. */
  public static function split(plan:Plan, id:String, at:Int):Result<Plan, String> {
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == id && w.independent()) {
          if (at <= low(w) || at >= high(w)) return Err("Split inside the wall");
          if (w.studOverrides.length > 0) return Err("Remove generated stud overrides before splitting the wall");
          final distance = at - low(w);
          final changes:Array<Change> = [{field: try endpoint(plan, w, true, !w.vertical),
            value: Number(at, "length")}];
          for (o in w.openings) {
            if (o.along < distance && o.along + o.width > distance) return Err('Split crosses opening #${o.id}');
            if (o.along >= distance) try offset(plan, changes, o.id, o.along - distance);
          }
          final panel = w.panelBreak;
          if (panel != null) {
            if (panel.along == distance) return Err('Wall split would discard panel break #${panel.id}');
            if (panel.along > distance) try offset(plan, changes, panel.id, panel.along - distance);
          }
          for (stud in w.backingStuds) {
            if (stud.along >= distance)
              try offset(plan, changes, stud.id, stud.along - distance);
          }
          final edited = try plan.binding.edit(changes);
          final key = Authoring.allocator(plan)();
          var text = Authoring.wallText(key, w.label + " (split)", w.vertical ? w.x : at, w.vertical ? at : w.y,
            w.endX(), w.endY(), w.assembly.id);
          // Both segments inherit the same steel specification, including authored expressions.
          final source = edited.document.byId(w.id) ?? throw Exception("Missing split source");
          final bytes = std.bytes.Bytes.ofString(edited.document.source);
          for (name in ["steelBase", "studSpacing", "steelPreset", "steelTrack", "steelExterior",
            "steelRoofHead"].concat(Authoring.fasteningFields.copy()).concat(Authoring.bracingFields.copy())) {
            final field = source.field(name);
            if (field != null) text += "\n  " + name + " = " + bytes.getString(field.start, field.end - field.start);
          }
          final parent = edited.document.byId(level.id);
          if (parent == null) return Err("Missing storey");
          final expanded = try edited.restructure([Insert(parent, text + "\n}")]);
          final host = expanded.document.byId(key);
          if (host == null) return Err("Missing split wall");
          final transfers:Array<StructureEdit> = [];
          for (o in w.openings) {
            if (o.along >= distance) {
              final child = expanded.document.byId(o.id);
              if (child == null) return Err("Missing opening");
              transfers.push(Move(child, host));
            }
          }
          if (panel != null && panel.along > distance) {
            final child = expanded.document.byId(panel.id);
            if (child == null) return Err("Missing panel break");
            transfers.push(Move(child, host));
          }
          for (stud in w.backingStuds) {
            if (stud.along >= distance) {
              final child = expanded.document.byId(stud.id);
              if (child == null) return Err("Missing backing stud");
              transfers.push(Move(child, host));
            }
          }
          final next = try Plan.resolve(try expanded.restructure(transfers), plan.idHighWater, plan.framing,
            plan.extensions);
          return verifySeam(level, next, id, key, at, true);
        }
      }
    }
    return Err("Select an independent wall");
  }

  /** A point click can only choose one matching axis at a junction. */
  public static function seams(level:Storey):Array<{x:Int, y:Int, first:String, second:String}> {
    final result:Array<{x:Int, y:Int, first:String, second:String}> = [];
    for (node in level.wallNetwork().junctions) {
      final candidates = node.contacts.filter(c -> c.wall.independent() && !c.through());
      final pairs = [];
      for (vertical in [false, true]) {
        final ends = candidates.filter(c -> c.wall.vertical == vertical);
        if (ends.length == 2 && ends[0].wall.assembly.id == ends[1].wall.assembly.id)
          pairs.push({x: node.x, y: node.y, first: ends[0].wall.id, second: ends[1].wall.id});
      }
      if (pairs.length == 1) result.push(pairs[0]);
    }
    return result;
  }

  public static function join(plan:Plan, first:String, second:String,
      ?framing:FramingExtension):Result<Plan, String> {
    for (level in plan.levels) {
      final a = level.walls.find(w -> w.id == first && w.independent());
      final b = level.walls.find(w -> w.id == second && w.independent());
      if (a == null || b == null) continue;
      final left = low(a) < low(b) ? a : b;
      final right = low(a) < low(b) ? b : a;
      if (left.vertical != right.vertical || line(left) != line(right) || high(left) != low(right))
        return Err("Join two collinear walls that share an endpoint");
      if (left.assembly.id != right.assembly.id) return Err("Wall assemblies must match");
      final ext = framing ?? plan.framing;
      if (ext != null) try ext.canJoinWalls(left, right);
      final straps = left.bracing ?? materia.bim.core.WallBracing.defaults;
      if (!straps.same(right.bracing ?? materia.bim.core.WallBracing.defaults))
        return Err("Match the two wall bracing settings before joining");
      final aRules = left.fastening ?? materia.bim.core.WallFastening.defaults;
      final bRules = right.fastening ?? materia.bim.core.WallFastening.defaults;
      if (!aRules.same(bRules))
        return Err("Match the two wall fastening settings before joining");
      if (left.studOverrides.length + right.studOverrides.length > 0)
        return Err("Remove generated stud overrides before joining the walls");
      final changes:Array<Change> = [{
        field: try endpoint(plan, left, true, !left.vertical),
        value: Number(high(right), "length")
      }];
      for (o in right.openings) try offset(plan, changes, o.id, o.along * 1.0 + left.length);
      final panel = right.panelBreak;
      if (panel != null) try offset(plan, changes, panel.id, panel.along * 1.0 + left.length);
      for (stud in right.backingStuds) try offset(plan, changes, stud.id, stud.along * 1.0 + left.length);
      final edited = try plan.binding.edit(changes);
      final removed = edited.document.byId(right.id);
      if (removed == null) return Err("Missing wall");
      for (field in removed.fields) {
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Boolean(_), Nil:
          default: return Err('Join would discard a formula on #${right.id}');
        }
      }
      final parent = edited.document.byId(left.id);
      if (parent == null) return Err("Missing wall");
      final transfers:Array<StructureEdit> = [Delete(removed)];
      for (child in removed.children) transfers.push(Move(child, parent));
      final next = try Plan.resolve(try edited.restructure(transfers), plan.idHighWater, ext, plan.extensions);
      return verifySeam(level, next, left.id, right.id, low(right), false);
    }
    return Err("Select two independent walls on the same storey");
  }
}
