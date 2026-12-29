package materia.framing;

import materia.bim.core.RoofSurface.RoofVertex;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import std.text.StringBuilder;

struct AuditFinding {
  public final severity:String;
  public final code:String;
  public final host:String;
  public final member:String;
  public final connection:String;
  public final detail:String;
}

private typedef Link = {to:String, via:String, inferred:Bool}

struct SupportStep {
  public final from:String;
  public final fastener:String;
  public final to:String;
}

private typedef Drill = {node:AuditNode, op:MachiningOperation, point:RoofVertex, axis:RoofVertex}

private class AuditNode {
  public final id:String;
  public final key:String;
  public final links:Array<Link> = [];
  public var attached = false;
  public var anchor = "";
  public var root:String = "";

  public function new(public final host:String, public final entry:MemberSchedule) {
    id = entry.member.component.id;
    key = host + "/" + id;
  }
}

private typedef FastenerCheckSpec = {
  final p:RoofVertex;
  final d:RoofVertex;
  final diameter:Float;
  final grip:Float;
  final ?root:String;
  final ?rivet:ConnectionPattern.Rivet;
  final ?edge:Int;
  final ?bearing:FrameBearing;
}

/** Snapshot connectivity, independent of capacity and of the native solid checks.
    Follow support downwards at interfaces. Within a panel links work both ways. */
class ConnectionAudit {
  public final findings:Array<AuditFinding> = [];
  public private(set) var errors:Int = 0;
  public private(set) var reviews:Int = 0;
  public private(set) var verifiedPins:Int = 0;
  final nodes:Map<String, AuditNode> = [];
  final order:Array<AuditNode> = [];
  final cuts:Map<String, Array<Drill>> = [];
  final seen:Map<String, Int> = [];
  final routes:Map<String, Link> = [];
  final placements:Map<String, (Float, Float, Float) -> RoofVertex> = [];
  final explicitAxes:Map<String, Array<RoofVertex>> = [];
  final expectedPoints:Map<String, RoofVertex> = [];
  final supports:Map<String, Array<RoofVertex>> = [];

  public function new(frame:ResolvedFraming) {
    for (run in frame.walls) {
      final w = run.wall;
      index(w.id, run.schedule, (x, y, z) -> ({
        x: w.vertical ? w.x - y : w.left() + x, y: w.vertical ? w.bottom() + x : w.y + y,
        z: run.storey.elevation + z
      }));
    }
    for (floor in frame.floors) {
      final p = floor.panel;
      index(p.id, floor.schedule, (x, y, z) -> ({
        x: p.part.x + p.planX(x, y), y: p.part.y + p.planY(x, y), z: p.base(floor.storey.elevation) + z
      }));
      for (a in floor.foundations) count(a.id);
    }
    for (unit in frame.cassettes) {
      index(unit.id, unit.schedule, (x, y, z) -> unit.point(x, y, z - unit.roof.spec.thickness));
      if (unit.schedule.count(e -> e.member.role == "transverse-strap") < 2)
        issue("review", "STRAP_COVERAGE", unit.id, "", "", "No clear position for both transverse straps.");
      if (!unit.supported())
        issue("review", "NO_BEARING", unit.id, "", "", "Missing LGS support at an eave.");
      for (seat in unit.bearings) {
        if (seat.tieStations.length < seat.stations.length) {
          issue("review", "TIE_COVERAGE", unit.id, "", seat.wall.id,
            seat.tieStations.length + " uplift ties for " + seat.stations.length + " seats. Review skipped bays.");
        }
      }
    }
    for (roofFrame in frame.generalRoofs) indexGeneralRoof(roofFrame);
    for (run in frame.walls) {
      for (pin in run.rivets) count(pin.id);
    }
    for (floor in frame.floors) {
      for (pin in floor.rivets) count(pin.id);
    }
    for (a in frame.anchors) count(a.id);
    for (u in frame.cassettes) {
      for (r in u.rivets) count(r.id);
    }
    for (roofFrame in frame.generalRoofs) {
      for (conn in roofFrame.connections) count(conn.id);
    }
    final returns:Array<{host:String, pins:Array<ConnectionPattern.Rivet>}> = [];
    final checkedShims:Map<String, Bool> = [];
    final joints:Map<String, ConnectionPattern.Rivet> = [];
    WallConnections.visit(frame.walls, (branch, host, prefix, layout) -> {
      if (layout.length == 0)
        issue("review", "WALL_JOINT", branch.wall.id, "", host.wall.id, "No clear fixing row between the wall studs.");
      if (layout.length > 0 && layout[0].jointOffset != 0) returns.push({host: branch.wall.id, pins: layout});
      for (expected in layout) {
        joints.set(expected.id, expected);
        if (!seen.exists(expected.id) && !cuts.exists(expected.id)) {
          issue("error", "MISSING_FASTENER", branch.wall.id, expected.first, expected.id,
            "Wall fixing and holes are absent.");
        }
      }
    });
    for (run in frame.walls) {
      for (expected in OpeningReinforcement.plan(run)) {
        joints.set(expected.id, expected);
        if (!seen.exists(expected.id) && !cuts.exists(expected.id)) {
          issue("error", "MISSING_FASTENER", run.wall.id, expected.first, expected.id,
            "Opening fixing and holes are absent.");
        }
      }
      final seam = run.wall.panelBreak;
      if (seam == null) continue;
      final layout = PanelConnections.plan(run);
      if (layout.length == 0)
        issue("review", "PANEL_JOINT", run.wall.id, "", seam.id, "No clear fixing row between the two panel end webs.");
      for (expected in layout) {
        joints.set(expected.id, expected);
        if (!seen.exists(expected.id) && !cuts.exists(expected.id)) {
          issue("error", "MISSING_FASTENER", run.wall.id, expected.first, expected.id,
            "Panel fixing and holes are absent.");
        }
      }
    }
    final blocks:Map<String, WallBlocking.BlockFixing> = [];
    for (pin in joints) {
      if (!cuts.exists(pin.id)) {
        final owner = pin.id.split("/")[0];
        final world = placements.get(owner);
        if (world != null) expectedPoints.set(pin.id, world(pin.x, pin.y, pin.z));
      }
    }
    for (run in frame.walls) {
      for (fix in run.blockFixings) {
        blocks.set(fix.pin.id, fix);
        if (!seen.exists(fix.pin.id) && !cuts.exists(fix.pin.id)) {
          issue("error", "BLOCK_FIXING", run.wall.id, fix.pin.first, fix.pin.id,
            "Missing blocking connection and both bores.");
        }
      }
    }
    for (run in frame.walls) {
      for (pin in run.rivets) {
        final w = run.wall;
        final block = blocks.get(pin.id);
        final rule = w.fastening ?? materia.bim.core.WallFastening.defaults;
        if (pin.code != rule.rivet || (pin.recessed && pin.dy != (rule.flangeSide == "positive" ? 1 : -1))) {
          issue("error", "HOLE_MISMATCH", w.id, "", pin.id, "Check rivet type and installation side.");
          continue;
        }
        if (block != null) {
          final expected = block.pin;
          if (pin.first != expected.first || pin.second != expected.second || pin.dx != expected.dx
            || pin.dy != expected.dy || pin.dz != expected.dz || pin.front != expected.front
            || pin.back != expected.back
            || pin.x != expected.x || pin.y != expected.y || pin.z != expected.z) {
            issue("error", "BLOCK_MISMATCH", w.id, pin.first, pin.id, "Check blocking clip placement, grip and axis.");
            continue;
          }
        } else if (pin.dx != 0 || pin.secondHost != "" || joints.exists(pin.id) || pin.id.contains("/fastener/panel/"))
          {
          final joint = joints.get(pin.id);
          if (joint == null || pin.first != joint.first || pin.second != joint.second || pin.dx != joint.dx
            || pin.secondHost != joint.secondHost || pin.jointOffset != joint.jointOffset
            || pin.dy != 0 || pin.dz != joint.dz || pin.front != joint.front || pin.back != joint.back
            || Math.abs(pin.x - joint.x) + Math.abs(pin.y - joint.y) + Math.abs(pin.z - joint.z) > 0.001) {
            issue("error", if (pin.id.contains("/fastener/opening/")) "OPENING_MISMATCH" else if (pin.secondHost == "")
              "PANEL_MISMATCH" else "WALL_MISMATCH", w.id, "", pin.id,
              "Check end studs, web contact, fixing position and axis.");
            continue;
          }
        }
        final before = verifiedPins;
        check(w.id, pin.id, block != null ? [for (id in block.targets) w.id + "/" + id] : [
          w.id + "/" + pin.first,
          (pin.secondHost == "" ? w.id : pin.secondHost) + "/" + pin.second
        ], {
          p: {
            x: w.vertical ? w.x - pin.y : w.left() + pin.x,
            y: w.vertical ? w.bottom() + pin.x : w.y + pin.y,
            z: run.storey.elevation + pin.z
          },
          d: {x: w.vertical ? -pin.dy : pin.dx, y: w.vertical ? pin.dx : pin.dy, z: pin.dz},
          diameter: pin.spec().hole,
          grip: pin.grip(),
          rivet: pin,
          edge: rule.edgeDistance
        });
        if (pin.jointOffset != 0 && verifiedPins > before) checkedShims.set(pin.id, true);
      }
    }
    for (row in returns) {
      if (!row.pins.exists(p -> !checkedShims.exists(p.id))) {
        final first = row.pins[0];
        issue("info", "JUNCTION_SPACER", row.host, first.first, first.secondHost,
          '${row.pins.length} verified ${first.junctionShim} mm spacers with ${first.grip()} mm rivet grip.');
      }
    }
    for (floor in frame.floors) {
      for (pin in floor.rivets) {
        final p = floor.panel;
        check(p.id, pin.id, [p.id + "/" + pin.first, (pin.secondHost == "" ? p.id : pin.secondHost) + "/" + pin.second],
          {
            p: {
              x: p.part.x + p.planX(pin.x, pin.y),
              y: p.part.y + p.planY(pin.x, pin.y),
              z: p.base(floor.storey.elevation) + pin.z
            },
            d: {x: p.turned ? pin.dy : pin.dx, y: p.turned ? -pin.dx : pin.dy, z: pin.dz},
            diameter: ConnectionPattern.hole,
            grip: pin.grip(),
            rivet: pin
          });
      }
    }
    for (a in frame.anchors) {
      final host = a.run.wall.id;
      final targets = [host + "/" + a.track];
      if (!a.concrete()) targets.push(a.supportId + "/" + a.target);
      check(host, a.id, targets, {
        p: {x: a.x, y: a.y, z: a.run.storey.elevation},
        d: {x: 0.0, y: 0.0, z: 1.0},
        diameter: a.concrete() ? BaseAnchor.bit : ConnectionPattern.hole,
        grip: a.concrete() ? a.upper : a.grip(),
        root: a.concrete() ? a.supportId : ""
      });
    }
    for (u in frame.cassettes) {
      for (r in u.rivets) {
        final origin = u.point(r.x, r.y, r.z - u.roof.spec.thickness);
        final axis = {
          x: u.y.x * r.dy + u.normal.x * r.dz,
          y: u.y.y * r.dy + u.normal.y * r.dz,
          z: u.y.z * r.dy + u.normal.z * r.dz
        };
        final targets:Array<String> = [];
        final cursor = std.text.TextCursor(r.id);
        final local = if (cursor.skipText(u.id + "/fastener/")) r.id.slice(cursor.index()) else {
          final bytes = r.id.utf8Bytes();
          final off = u.id.byteLength() + 10;
          off < bytes.length ? r.id.slice(bytes.textIndex(off)) : "";
        };
        if (r.first != "") {
          targets.push(u.id + "/" + r.first);
          targets.push(u.id + "/" + r.second);
        } else if (local.startsWith("seam/")) {
          for (face in frame.cassettes) {
            if (face.roof.spec.id == u.roof.spec.id) {
              for (role in ["ridge-track", "ridge-closure"]) targets.push(face.id + "/" + role);
            }
          }
        } else if (local.startsWith("return/")) {
          targets.push(u.id + "/ridge-track");
          targets.push(u.id + "/lattice/end/top-track");
        } else {
          final part = local.splitOnceLast("/")?.before ?? local;
          targets.push(u.id + "/" + part);
          final clip = nodes.get(targets[0]);
          final wall = clip?.entry?.member?.bayEnd ?? "";
          if (local.endsWith("/upper")) {
            final seat = u.bearings.find(b -> b.wall.id == wall);
            targets.push(u.id + "/" + (seat?.panel() ?? "missing") + "/bottom-track");
          } else {
            final holes = cuts.get(r.id) ?? [];
            final mate = holes.find(h -> h.node.host == wall && h.node.entry.member.role == "top-track");
            targets.push(mate?.node?.key ?? wall + "/top-track");
          }
        }
        check(u.id, r.id, targets, {
          p: origin,
          d: axis,
          diameter: ConnectionPattern.hole,
          grip: r.grip(),
          rivet: r
        });
      }
    }
    for (unit in frame.cassettes) {
      if (unit.cuts.length > 0) {
        final chords = unit.schedule.filter(e -> e.member.role == "bottom-track");
        for (entry in unit.schedule) {
          if (entry.member.role == "opening-header") {
            final h = entry.member.component;
            for (e in chords) {
              final c = e.member.component;
              if (Math.abs(c.offset - h.offset) >= h.depth / 2 || c.along >= h.along + h.width
                || c.along + c.width <= h.along) {
                continue;
              }
              final id = unit.id + "/fastener/" + h.id + "/" + e.member.panel;
              if (!seen.exists(id) && !cuts.exists(id)) {
                issue("error", "HEADER_CONNECTION", unit.id, h.id, id,
                  "Opening header fixing and both bores are absent.");
              }
            }
          }
        }
      }
    }
    for (roofFrame in frame.generalRoofs) {
      for (conn in roofFrame.connections) {
        final host = roofFrame.id;
        check(host, conn.id, [host + "/" + conn.firstMember, host + "/" + conn.secondMember], {
          p: conn.point.toVertex(),
          d: conn.axis.toVertex(),
          diameter: conn.diameter,
          grip: conn.grip
        });
      }
    }
    for (a in frame.bearings) count(a.id);
    final supported = checkConcrete(frame);
    final seated:Map<String, Bool> = [];
    for (level in frame.building.storeys) {
      for (spec in level.frameFixings) {
        final run = frame.floors.find(f -> f.panel.id == spec.frame);
        if (run == null) continue;
        final edge = "rim/" + spec.rim;
        final count = frame.bearingCounts.get(spec.id) ?? 0;
        if (count == 0) throw Exception("Missing resolved rim row");
        final before = errors;
        for (i in 0...count) {
          final id = FrameBearing.fixingId(spec, i);
          final a = frame.bearings.find(b -> b.id == id);
          if (a == null) {
            issue("error", "MISSING_BEARING", spec.frame, edge, id, "Required rim fixing is absent.");
            continue;
          }
          final targets = [spec.frame + "/" + edge];
          if (!a.beam()) targets.push(spec.target + "/" + a.member);
          check(spec.frame, id, targets, {
            p: {x: a.x, y: a.y, z: a.z},
            d: {x: 0.0, y: 0.0, z: 1.0},
            diameter: a.bit(),
            grip: a.beam() ? a.gauge : a.grip(),
            bearing: a
          });
        }
        final key = spec.frame + "/" + edge;
        if (errors != before) {
          seated.set(key, false);
        }
        else {
          if (!seated.exists(key)) seated.set(key, true);
          if (spec.mode == "dowelledBeam" && supported.contains(spec.target)) {
            final rim = nodes.get(spec.frame + "/" + edge) ?? throw Exception("Missing concrete bearing rim");
            rim.root = spec.target;
            rim.anchor = FrameBearing.fixingId(spec, 0);
          } else if (spec.mode == "concreteBeam" || spec.mode == "dowelledBeam") {
            issue("review", "BEAM_SUPPORT",
              spec.frame, edge, spec.id,
              "Check concrete beam #" + spec.target + " and its connections to columns and foundations.");
          }
        }
      }
    }
    for (floor in frame.floors) {
      final p = floor.panel;
      for (a in floor.foundations) {
        check(p.id, a.id, [p.id + "/" + a.member], {
          p: {x: p.part.x + a.x, y: p.part.y + a.y, z: p.base(floor.storey.elevation)},
          d: {x: 0.0, y: 0.0, z: 1.0},
          diameter: BaseAnchor.bit,
          grip: a.gauge,
          root: p.id + "/concrete"
        });
      }
      if (!(seated.get(p.id + "/rim/start") == true && seated.get(p.id + "/rim/end") == true)
        && !floor.schedule.exists(e -> nodes.get(p.id + "/" + e.member.component.id)?.root == p.id + "/concrete")) {
        if (p.ceiling != null) {
          issue("review", "CEILING_SUPPORT", p.id, "", "",
            "Verify bearing or suspension of both ceiling rims.");
        }
        else {
          issue("review", "FLOOR_SUPPORT", p.id, "", "", "Verify bearing connections at both floor rims.");
        }
      }
    }
    final orphan = [for (id in cuts.keys()) if (!seen.exists(id)) id];
    orphan.sort((a, b) -> std.Comparison.compare(a, b));
    for (id in orphan) {
      final first = cuts.get(id)[0].node;
      issue("error", "MISSING_FASTENER", first.host, first.id, id, "Hole pattern has no installed fastener.");
    }
    for (node in order) {
      final m = node.entry.member;
      if (m.role == "bottom-track" && !m.lattice && !node.links.exists(l -> !l.inferred) && node.root == "") {
        issue("review", "UNANCHORED_TRACK", node.host, node.id, "",
          "No valid anchor to a steel floor or foundation slab.");
      }
      final line = m.strap;
      if (line != null) {
        for (stud in line.targets) {
          final id = node.host + "/fastener/" + node.id + "/" + stud;
          if (!seen.exists(id) && !cuts.exists(id))
            issue("error", "STRAP_CONNECTION", node.host, node.id, id, "Strap fixing and both bores are absent.");
        }
      }
      if (m.braceRise != 0) {
        for (end in ["start", "end"]) {
          final id = node.host + "/fastener/" + node.id + "/" + end;
          if (!seen.exists(id) && !cuts.exists(id))
            issue("review", "BRACE_END", node.host, node.id, id, "No recorded flange fixing at this brace end.");
        }
      }
      if (m.role == "uplift-tie" || m.role == "eave-seat") {
        for (end in ["upper", m.role == "uplift-tie" ? "wall" : "foot"]) {
          final id = node.host + "/fastener/" + node.id + "/" + end;
          if (!seen.exists(id) && !cuts.exists(id))
            issue("error", "MISSING_FASTENER", node.host, node.id, id, "Attachment and holes are absent.");
        }
      }
    }
    reportGroups();
    trace(false);
    trace(true);
    for (node in order) {
      final path = routes.get(node.key);
      if (path == null) {
        final isolated = !node.attached && node.links.length == 0;
        issue("review", isolated ? "ISOLATED_MEMBER" : "NO_FOUNDATION_PATH", node.host, node.id, "",
          isolated ? "No scheduled attachment. Check bearing or unmodeled fixings."
          : "No recorded route to a foundation anchor.");
      } else if (path.inferred) {
        issue("review", "INFERRED_PATH", node.host, node.id, path.via,
          "Route depends on paired dimples without modeled hardware. Next member is " + path.to);
      } else {
        issue("info", "ANCHORED_PATH", node.host, node.id, path.via,
          "Hardware route to foundation via " + (frame.bearings.length == 0 ? path.to : route(node.key).join(" -> ")));
      }
    }
  }

  // A beam needs both complete ends. Keep both branches in the report and one
  // deterministic next hop in the route map used by the steel graph.
  function checkConcrete(frame:ResolvedFraming):Array<String> {
    final expected = ConcreteJoint.layout(frame.building);
    if (expected.length > 0) {
      for (c in frame.building.columns)
        supports.set(c.id, [for (z in [c.bottom, c.bottom + c.height]) {x: 1.0 * c.x, y: 1.0 * c.y, z: 1.0 * z}]);
      for (b in frame.building.beams) {
        supports.set(b.spec.id, [for (t in [0.0, 1.0]) {
          x: b.left + (b.vertical ? b.spec.width / 2 : t * b.span),
          y: b.south + (b.vertical ? t * b.span : b.spec.width / 2),
          z: b.bottom + b.spec.depth / 2
        }]);
      }
      for (pin in expected) expectedPoints.set(pin.id, {x: pin.x, y: pin.y, z: pin.z});
    }
    final invalid:Array<String> = [];
    for (p in frame.dowels) {
      if (!expected.exists(e -> e.id == p.id)) {
        issue("error", "UNEXPECTED_DOWEL", p.host, p.target, p.id, "Dowel has no scheduled concrete interface.");
        invalid.push(p.host);
      }
    }
    for (e in expected) {
      final installed = frame.dowels.filter(p -> p.id == e.id);
      if (installed.length != 1 || !installed[0].matches(e)) {
        issue("error", "DOWEL_PATTERN", e.host, e.target, e.id, "Missing, duplicate or displaced concrete dowel.");
        invalid.push(e.host);
      } else {
        verifiedPins++;
      }
    }
    final result:Array<String> = [];
    for (p in expected) {
      if (p.axis == "z" && !invalid.contains(p.host) && !routes.exists(p.host)) {
        routes.set(p.host, {to: p.target, via: p.id, inferred: false});
        issue("info", "PAD_ANCHORAGE", p.host, p.target, p.id, "Verified column dowels to " + p.target);
      }
    }
    for (b in frame.building.beams) {
      final id = b.spec.id;
      if (invalid.contains(id) || !routes.exists(b.spec.start) || !routes.exists(b.spec.end)) continue;
      final ends = expected.filter(p -> p.host == id);
      if (ends.length == 0) continue;
      for (key in [b.spec.start, b.spec.end]) {
        final pin = ends.find(p -> p.target == key) ?? throw Exception("Missing beam end");
        issue("info", "BEAM_END", id, key, pin.id, "Verified beam end via " + key + " -> " + route(key).join(" -> "));
      }
      routes.set(id, {to: ends[0].target, via: ends[0].id, inferred: false});
      result.push(id);
    }
    return result;
  }

  /** A verified route includes its final anchor. Never return an inferred prefix. */
  public function steps(key:String):Array<SupportStep> {
    final path:Array<SupportStep> = [];
    var current = key;
    var step = routes.get(current);
    while (step != null) {
      if (step.inferred) return [];
      path.push(SupportStep(current, step.via, step.to));
      current = step.to;
      step = routes.get(current);
    }
    return path;
  }

  public function route(key:String):Array<String> return [for (step in steps(key)) step.to];

  public function hasMember(key:String):Bool return nodes.exists(key);

  /** Use the same host transform as the bore audit, including turned floors and roof slopes. */
  public function memberAxis(key:String):Array<RoofVertex> {
    final explicit = explicitAxes.get(key);
    if (explicit != null) return explicit;
    final node = nodes.get(key);
    if (node == null) return supports.get(key) ?? [];
    final world = placements.get(node.host);
    if (world == null) return [];
    final m = node.entry.member;
    final c = m.component;
    final line = m.strap;
    final horizontal = c.section?.horizontal ?? (c.width > c.height);
    return [for (end in [false, true]) {
      final s = end ? m.length : 0.0;
      final sign = end ? 0.5 : -0.5;
      if (line != null) world(line.along(s), c.offset, line.height(s))
      else if (m.role == "opening-header") world(m.centerX(), c.offset + sign * m.length, m.centerZ())
      else if (m.role == "joist" || m.role == "rim-track")
        world(m.centerX() + (horizontal ? sign * c.width : 0.0), m.centerZ() + (horizontal ? 0.0 : sign * c.height),
        c.depth / 2)
      else if (m.braceRise != 0) world(m.centerX() + sign * m.braceRun(), c.offset, m.centerZ() + sign * m.braceRise)
      else if (m.trackSlope != 0) world(m.flangeX(s), c.offset, m.flangeZ(s))
      else world(m.centerX() + (horizontal ? sign * c.width : 0.0), c.offset,
        m.centerZ() + (horizontal ? 0.0 : sign * c.height));
    }];
  }

  public function borePoint(id:String):Null<RoofVertex> {
    final group = cuts.get(id);
    return group == null || group.length == 0 ? null : group[0].point;
  }

  /** A missing joint may still have a planned station. It grants no connectivity. */
  public function fixingPoint(id:String):Null<RoofVertex> return borePoint(id) ?? expectedPoints.get(id);

  public function drilledMember(id:String):Null<String> {
    final holes = cuts.get(id);
    return holes == null || holes.length == 0 ? null : holes[0].node.key;
  }

  function count(id:String):Void seen.set(id, (seen.get(id) ?? 0) + 1);

  function issue(level:String, code:String, host:String, part:String, id:String, text:String):Void {
    if (level == "error") errors++;
    if (level == "review") reviews++;
    findings.push(AuditFinding(level, code, host, part, id, text));
  }

  function indexGeneralRoof(roofFrame:GeneralRoofFraming):Void {
    final host = roofFrame.id;
    for (member in roofFrame.members) {
      final entry = member.toMemberSchedule();
      final node = AuditNode(host, entry);
      nodes.set(node.key, node);
      order.push(node);
      explicitAxes.set(node.key, [member.start.toVertex(), member.end.toVertex()]);
      for (op in member.operations) {
        if (op.kind != ConnectionHole) continue;
        final b = op.bore;
        if (b == null) {
          issue("error", "UNIDENTIFIED_HOLE", host, member.id, "", "Connection hole has no fastener ID.");
          continue;
        }
        final pt = member.pose.toWorld(MemberPose.Vec3(b.x, op.station + b.y, b.z));
        final tip = member.pose.toWorld(MemberPose.Vec3(b.x + b.dx, op.station + b.y + b.dy, b.z + b.dz));
        final axis:RoofVertex = {x: tip.x - pt.x, y: tip.y - pt.y, z: tip.z - pt.z};
        final group = cuts.get(b.id) ?? [];
        group.push({node: node, op: op, point: pt.toVertex(), axis: axis});
        cuts.set(b.id, group);
      }
    }
  }

  function index(host:String, schedule:Array<MemberSchedule>, world:(Float, Float, Float) -> RoofVertex):Void {
    placements.set(host, world);
    for (entry in schedule) {
      final node = AuditNode(host, entry);
      nodes.set(node.key, node);
      order.push(node);
    }
    for (entry in schedule) {
      final m = entry.member;
      final item = m.component;
      final node = nodes.get(host + "/" + item.id) ?? throw Exception("Missing audit node");
      for (op in entry.operations) {
        if (op.kind == FlangeDimple && op.mate != "") {
          final other = nodes.get(host + "/" + op.mate);
          if (other == null || !other.entry.operations.exists(o -> o.kind == FlangeDimple && o.mate == item.id)) {
            issue("error", "UNPAIRED_DIMPLE", host, item.id, op.mate, "Matching dimple is absent.");
          } else if (op.bore == null
            && other.entry.operations.exists(o -> o.kind == FlangeDimple && o.mate == item.id && o.bore == null)) {
            node.links.push({to: other.key, via: "paired dimples", inferred: true});
            if (m.role == "stud" || m.role == "joist") {
              issue("review", "UNRESOLVED_FLANGE", host, item.id, op.mate,
                "No verified fixing at this pair of dimples.");
            }
          }
        }
        if (op.kind != ConnectionHole && !(op.kind == FlangeDimple && op.bore != null)) continue;
        final b = op.bore;
        if (b == null) {
          issue("error", "UNIDENTIFIED_HOLE", host, item.id, "", "Connection hole has no fastener ID.");
          continue;
        }
        final joist = m.role == "joist";
        final floor = joist || m.role == "rim-track";
        final h = item.width / 2 + b.z;
        final x = if (m.braceRise != 0) item.along + (m.braceRun() * op.station + m.braceRise * h) / m.length
          else if (joist) m.centerX() + b.y else item.along + op.station;
        final y = if (m.role == "opening-header") item.offset + op.station
          - m.length / 2 else if (m.role == "block-clip") op.station - m.length / 2 else if (joist) item.base
          + op.station else (if (floor) m.centerZ() else item.offset) + b.y;
        final z = if (m.braceRise != 0) item.base + (m.braceRise * op.station - m.braceRun() * h) / m.length
          else (if (floor) item.depth / 2 else m.centerZ()) + b.z;
        final stud = m.role == "stud";
        final rake = m.trackSlope != 0 && op.kind == FlangeDimple;
        final line = m.strap;
        final px = if (line != null) line.along(op.station) else if (stud || m.role == "block-clip"
          || m.role == "opening-header") m.centerX() + b.x else if (rake) m.flangeX(op.station) else x;
        final pz = if (line != null) line.height(op.station) else if (stud) item.base
          + op.station else if (rake) m.flangeZ(op.station) else z;
        final point = world(px, y, pz);
        final tip = world(px + b.dx, y + b.dy, pz + b.dz);
        final axis = {x: tip.x - point.x, y: tip.y - point.y, z: tip.z - point.z};
        final group = cuts.get(b.id) ?? [];
        group.push({node: node, op: op, point: point, axis: axis});
        cuts.set(b.id, group);
      }
    }
  }

  function check(host:String, id:String, targets:Array<String>, spec:FastenerCheckSpec):Void {
    final p = spec.p;
    final d = spec.d;
    final diameter = spec.diameter;
    final grip = spec.grip;
    final root = spec.root ?? "";
    final rivet = spec.rivet;
    final edge = spec.edge ?? 8;
    final bearing = spec.bearing;
    final holes = cuts.get(id) ?? [];
    if (seen.get(id) != 1) {
      issue("error", "DUPLICATE_FASTENER", host, "", id, "Fastener ID is repeated.");
      return;
    }
    if (holes.length != targets.length || targets.exists(key -> !holes.exists(h -> h.node.key == key))) {
      issue("error", "HOLE_PATTERN", host, "", id,
        "Expected holes on " + targets.join(", ") + ". Found " + holes.length + ".");
      return;
    }
    final offset = rivet?.jointOffset ?? 0.0;
    final shim = rivet?.junctionShim ?? 0.0;
    if (offset != 0 || shim != 0) {
      final owner = holes.find(h -> h.node.host == host);
      final peer = holes.find(h -> h.node.host != host);
      final front = owner == null ? 0.0 : owner.node.entry.member.component.section?.thickness ?? 0;
      final back = peer == null ? 0.0 : peer.node.entry.member.component.section?.thickness ?? 0;
      if (rivet == null || owner == null || peer == null || shim != WallFasteners.shimThickness
        || Math.abs(Math.abs(offset) - shim) > 0.001 || rivet.spacer != 0
        || Math.abs(rivet.front - (offset < 0 ? front : back + shim)) > 0.001
        || Math.abs(rivet.back - (offset < 0 ? back + shim : front)) > 0.001) {
        issue("error", "JUNCTION_FIT", host, "", id, "Check junction spacer stock, gap and grip on each side.");
        return;
      }
    }
    var thickness = (bearing?.drop ?? 0.0) + shim;
    final spacer = rivet?.spacer ?? 0;
    final flange = holes.exists(h -> h.op.kind == FlangeDimple);
    if (flange || spacer != 0 || rivet?.recessed == true) {
      final rail = holes.find(h -> h.node.entry.member.component.section?.lip == 0);
      final nestedDepth = rail?.node?.entry?.member?.component?.depth ?? 0;
      for (h in holes) {
        final m = h.node.entry.member;
        final b = h.op.bore;
        final gauge = m.component.section?.thickness ?? 0;
        final inner = m.role == "stud" || m.role == "joist";
        final floor = m.role == "joist" || m.role == "rim-track";
        final side = floor ? (rivet?.dz ?? 0) : (rivet?.dy ?? 0);
        final depth = nestedDepth > 0 ? nestedDepth : m.component.depth;
        final gap = nestedDepth > 0 ? (nestedDepth - m.component.depth) / 2 - gauge
          : FlangeConnections.spacer(h.node.entry, h.op.station, gauge, edge);
        final recess = if (inner) 0.0 else (if (floor == m.flipped) -side else side) * gauge / 2;
        if (rivet == null || !rivet.recessed || spacer < 0 || (nestedDepth == 0 && spacer == 0)
          || Math.abs(rivet.front - gauge) > 0.001
          || b == null || h.op.kind != FlangeDimple || h.op.mate == "" || !targets.contains(host + "/" + h.op.mate)
          || (!inner && b.seatRadius != rivet.spec().headRadius)
          || (h.op.flangeLift() != 0 && (m.role != "header" || m.flipped || m.trackSlope != 0
          || Math.abs(h.op.flangeLift()) > m.component.height / 2 - edge))
          || h.op.station < edge || h.op.station > m.length - edge
          || b.seat != recess || Math.abs((floor ? b.z : b.y) - side * (depth / 2 - gauge)) > 0.001
          || (inner && Math.abs(gap - spacer) > 0.001)) {
          issue("error", "FLANGE_MISMATCH", host, h.node.id, id, "Check flange seat, mating member and spacer.");
          return;
        }
      }
      thickness += spacer;
    }
    for (h in holes) {
      final m = h.node.entry.member;
      thickness += m.component.section?.thickness ?? 0;
      final dx = h.point.x - p.x;
      final dy = h.point.y - p.y;
      final dz = h.point.z - p.z;
      final along = dx * d.x + dy * d.y + dz * d.z;
      final dot = h.axis.x * d.x + h.axis.y * d.y + h.axis.z * d.z;
      final error = dx * dx + dy * dy + dz * dz - along * along;
      final blockPost = id.contains("/fastener/block/") && m.role == "stud";
      if ((bearing != null && Math.abs(along - (h.node.host == host ? 0 : bearing.drop)) > 0.001) || (blockPost
        && (dot < 0 || Math.abs(h.point.z - p.z) > 0.001 || Math.abs(Math.abs(h.op.bore?.x ?? 0)
        - (m.component.width - (m.component.section?.thickness ?? 0)) / 2) > 0.001)) || !Math.isFinite(error + dot)
        || error > 0.000001 || Math.abs(along) > grip || (!blockPost && (flange || id.contains("/fastener/opening/")
        || id.contains("/fastener/block/") || id.contains("/fastener/wall-strap/") || (rivet?.dx ?? 0) != 0)
        && (Math.abs(along - (h.node.host == host ? 0 : offset)) > 0.001 || dot < 0))
        || Math.abs(Math.abs(dot) - 1) > 0.000001 || h.op.station < 0 || h.op.station > m.length
        || Math.abs((h.op.diameter ?? 0) - diameter) > 0.000001) {
        issue("error", "HOLE_MISMATCH", h.node.host, h.node.id, id, "Check bore location, axis, station and diameter.");
        return;
      }
    }
    if (Math.abs(thickness - grip) > 0.001) {
      issue("error", "GRIP_MISMATCH", host, "", id, "Grip differs from the connected steel thickness.");
      return;
    }
    verifiedPins++;
    final first = holes[0].node;
    for (hole in holes) hole.node.attached = true;
    if (root != "" && first.root == "") {
      first.root = root;
      first.anchor = id;
    }
    for (a in holes) {
      for (b in holes) {
        if (a.node != b.node
          && (a.node.host == b.node.host || a.node.host == host || targets.length == 4
          || (rivet?.secondHost ?? "") != "")) {
          a.node.links.push({to: b.node.key, via: id, inferred: false});
        }
      }
    }
  }

  // Detect separate assemblies within a host even when each has a support.
  // Local links are bidirectional. A shared floor does not join two wall panels.
  function reportGroups():Void {
    final visited:Map<String, Bool> = [];
    final groups:Map<String, String> = [];
    for (start in order) {
      if (visited.exists(start.key) || !start.links.exists(link -> nodes.get(link.to)?.host == start.host)) continue;
      final queue = [start];
      visited.set(start.key, true);
      var i = 0;
      while (i < queue.length) {
        final node = queue[i++];
        for (link in node.links) {
          final next = nodes.get(link.to);
          if (next == null || next.host != start.host || visited.exists(next.key)) continue;
          visited.set(next.key, true);
          queue.push(next);
        }
      }
      final first = groups.get(start.host);
      if (first == null) groups.set(start.host, start.id);
      else issue("review", "DISCONNECTED_GROUP", start.host, start.id, "",
        queue.length + " members have no internal connection to the group containing " + first + ".");
    }
  }

  // Reverse reachability preserves the next connection and terminates on cycles.
  function trace(infer:Bool):Void {
    final reverse:Map<String, Array<Link>> = [];
    final queue:Array<String> = [];
    for (node in order) {
      if (node.root != "") routes.set(node.key, {to: node.root, via: node.anchor, inferred: false});
      if (routes.exists(node.key)) queue.push(node.key);
      for (link in node.links) {
        if (infer || !link.inferred) {
          final list = reverse.get(link.to) ?? [];
          list.push({to: node.key, via: link.via, inferred: link.inferred});
          reverse.set(link.to, list);
        }
      }
    }
    var i = 0;
    while (i < queue.length) {
      final key = queue[i++];
      for (edge in reverse.get(key) ?? []) {
        if (!routes.exists(edge.to)) {
          routes.set(edge.to, {to: key, via: edge.via, inferred: infer});
          queue.push(edge.to);
        }
      }
    }
  }

  public function summary():String
    return order.length + " members, " + verifiedPins + " matched fasteners, " + errors + " errors, " + reviews
      + " checks for review";

  public function csv():String {
    final out = StringBuilder();
    out.append("severity,code,host,member,connection,detail\n");
    for (row in findings) {
      out.append([for (v in [
        row.severity,
        row.code,
        row.host,
        row.member,
        row.connection,
        row.detail
      ])
        SteelFraming.quote(v)].join(",") + "\n");
    }
    return out.toString();
  }
}
