package materia.arch;

import std.text.Numbers;
import std.text.StringBuilder;

/** Plan view with centreline walls and hosted openings. */
class Preview {
  static function xml(s:String):String return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
  static function fill(use:String):String return switch use {
    case "living", "kitchen": "#c0e0d1";
    case "bedroom": "#f2dcc2";
    case "bath": "#c5ddec";
    case "hall", "stair": "#ebe8e1";
    default: "#e5e3ef";
  }

  public static function svg(plan:Plan):String {
    final extent = PlanDrawing.bounds(plan.levels, plan.building.columns);
    final left = extent.west;
    final right = extent.east;
    final top = extent.north;
    final bottom = extent.south;
    final scale = (500.0 / (right * 1.0 - left).max(1.0)).min(400.0 / (top * 1.0 - bottom).max(1.0));
    final columns = plan.levels.length.min(2);
    final width = columns * 560 + 40;
    final height = ((plan.levels.length + 1) >> 1) * 530 + 164;
    final out = StringBuilder();
    out.append('<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$height" viewBox="0 0 $width $height" font-family="DejaVu Sans, sans-serif" fill="#183335">\n');
    out.append('<title>${xml(plan.label)} · Floor plans</title><rect width="100%" height="100%" fill="#fbfaf6"/>');
    out.append('<text x="50" y="38" font-size="12" letter-spacing="2" fill="#397361">MATERIA    /    ARCHKIT</text>');
    out.append('<text x="50" y="86" font-size="34" font-weight="bold">${xml(plan.label)}</text>');
    out.append('<text x="${width-50}" y="83" text-anchor="end" font-size="20">${Numbers.fixed(plan.areaM2(),1)} m²</text>');
    out.append('<path d="M50 106 H${width-50}" stroke="#bac8c3"/>');
    for (i in 0...plan.levels.length) {
      final level = plan.levels[i];
      final x0 = 50 + 560 * (i % 2);
      final y0 = 130 + 530 * (i >> 1);
      final dx = x0 + (500 - (right * 1.0 - left) * scale) / 2;
      final dy = y0 + 60 + (400 - (top * 1.0 - bottom) * scale) / 2;
      function x(v:Float):Float return dx + (v * 1.0 - left) * scale;
      function y(v:Float):Float return dy + (top * 1.0 - v) * scale;
      out.append('<g id="level-${level.id}"><text x="$x0" y="${y0+27}" font-size="21" font-weight="bold">${xml(level.label)}</text>');
      out.append('<text x="${x0+500}" y="${y0+26}" text-anchor="end" font-size="14">${Numbers.fixed(level.elevation/1000,2)} m  /  ${Numbers.fixed(level.areaM2(),1)} m²</text>');
      for (deck in level.decks) {
        for (p in deck.planParts()) {
          final a = p.path[0];
          final b = p.path[2];
          final tint = p.id.contains(":derived:guard-") ? "#53677a" : "#e4ecec";
          out.append('<rect x="${x(a.x)}" y="${y(b.y)}" width="${(b.x-a.x)*scale}" height="${(b.y-a.y)*scale}" fill="$tint"><title>${xml(p.label)}</title></rect>');
        }
      }
      for (s in level.spaces) {
        final anchor = s.labelPart;
        final w = anchor.width * scale;
        final h = anchor.depth * scale;
        final cx = x(anchor.x) + w / 2;
        final cy = y(anchor.north()) + h / 2;
        final font = (w / (s.label.codePointCount() * 0.68 + 1)).min(15.0).min(h / 3);
        out.append('<g id="space-${s.id}"><title>${xml(s.label)} · #${s.id}</title>');
        for (p in s.parts)
          out.append('<rect x="${x(p.x)}" y="${y(p.north())}" width="${p.width * scale}" height="${p.depth * scale}" fill="${fill(s.use)}"/>');
        for (item in s.furniture) {
          final b = item.bounds;
          out.append('<rect x="${x(b.x)}" y="${y(b.north())}" width="${b.width * scale}" height="${b.depth * scale}" fill="#e4dbcb" stroke="#887966"><title>${xml(item.label)}</title></rect>');
        }
        if (s.furniture.length == 0 && font >= 8) {
          out.append('<text x="$cx" y="${cy-3}" text-anchor="middle" font-weight="bold" font-size="$font">${xml(s.label)}</text>');
          out.append('<text x="$cx" y="${cy+font}" text-anchor="middle" font-size="${font*0.88}">${Numbers.fixed(s.areaM2(),1)} m²</text>');
        }
        out.append('</g>');
      }
      function drawOpening(o:materia.bim.core.Opening, weight:Float, depth:Float,
          symbol:PlanDrawing.OpeningSymbol):Void {
        final span = o.width * scale;
        out.append('<g id="opening-${o.id}" transform="translate(${o.along*scale} 0)"><title>${xml(o.label)} · ${o.width} mm</title>');
        out.append('<rect y="${-weight/2-0.3}" width="$span" height="${weight+0.6}" fill="#fbfaf6"/>');
        if (o.trim != null) {
          o.trim.plan(o, depth, (u, v, b, d, strip) -> {
            final fill = strip ? "#e4e6e9" : "#183335";
            out.append('<rect x="${u*scale}" y="${-(v+d)*scale}" width="${b*scale}" height="${d*scale}" fill="$fill"/>');
          });
        }
        final frameWeight = o.depthIn(depth) * scale;
        out.append('<g transform="translate(0 ${-o.frameCentre(depth)*scale})">');
        if (o.hinged()) {
          o.sashLine(o.depthIn(depth), (sx, sy, su, sv) -> {
            out.append('<path d="M${sx*scale} ${-sy*scale} L${su*scale} ${-sv*scale}" stroke="#34717e"/>');
          });
        } else if (o.sliding()) {
          for (ti in 0...2)
            out.append('<rect x="${o.trackStart(ti)*scale}" y="${(ti == 0 ? 0.1 : -0.4)*frameWeight}" width="${o.clearWidth()*scale/2}" height="${frameWeight*0.3}" stroke="#34717e" fill="none"/>');
        } else if (o.kind == "window") {
          out.append('<rect y="${-frameWeight/4}" width="$span" height="${frameWeight/2}" stroke="#34717e" fill="#c5e7ee"/>');
        }
        else {
          for (dir in o.swings(symbol.direction)) {
            final hinge = o.hingeOffset(dir) * scale;
            final radius = o.swingRadius() * scale;
            final sweep = dir * symbol.side > 0 ? 1 : 0;
            final tip = symbol.side * radius;
            out.append('<path d="M$hinge 0 H${hinge+dir*radius}" stroke="#ad6b35" stroke-width="2" stroke-dasharray="4 2"/>');
            out.append('<path d="M${hinge+dir*radius} 0 A$radius $radius 0 0 $sweep $hinge $tip V0" stroke="#ad6b35" fill="none"/>');
          }
        }
        for (u in o.uprights())
          out.append('<rect x="${u*scale}" y="${-frameWeight/2}" width="${o.frame()*scale}" height="$frameWeight" fill="#183335"/>');
        out.append('</g></g>');
      }
      for (floor in [true, false]) {
        for (room in level.polygons) {
          for (part in room.parts) {
            if (part.floor == floor) {
              final points = [for (p in part.path) x(p.x) + "," + y(p.y)].join(" ");
              final color = floor ? "#eaf0ee" : "#183335";
              out.append('<polygon points="$points" fill="$color"/>');
              if (floor) {
                out.append('<text x="${x(room.center.x)}" y="${y(room.center.y)}" text-anchor="middle">${xml(room.label)}</text>');
              } else {
                final angle = -Math.atan2(part.uy(), part.ux()) * 180 / Math.PI;
                out.append('<g id="wall-${part.id}" transform="translate(${x(part.start.x)} ${y(part.start.y)}) rotate($angle)">');
                for (o in part.openings) {
                  final side = plan.door(o.id)?.swing == "out" ? o.inside : -o.inside;
                  drawOpening(o, part.depth * scale, part.depth,
                    PlanDrawing.OpeningSymbol(0, 0, o.hinge == "end" ? -1 : 1, side));
                }
                out.append('</g>');
              }
            }
          }
        }
      }
      final walls = level.walls;
      if (walls.length == 0) {
        for (edge in level.boundaries) {
          final weight = edge.neighbor == null ? 4 : 1.5;
          out.append('<path d="M${x(edge.x1)} ${y(edge.y1)} L${x(edge.x2)} ${y(edge.y2)}" stroke="#183335" stroke-width="$weight" stroke-linecap="square"/>');
        }
      }
      for (w in walls) {
        final weight = w.assembly.thickness * scale;
        final rotation = w.vertical ? -90 : 0;
        out.append('<g id="wall-${w.id}" transform="translate(${x(w.x)} ${y(w.y)}) rotate($rotation)"><title>${xml(w.assembly.label)} · ${w.assembly.thickness} mm</title>');
        out.append('<path d="M${w.startTrim*scale} 0 H${(w.length-w.endTrim)*scale}" stroke="#183335" stroke-width="$weight"/>');
        for (o in w.openings) drawOpening(o, weight, w.assembly.thickness, PlanDrawing.symbol(w, o, plan));
        out.append('</g>');
      }
      for (tag in OpeningTag.layout(plan, level, x(0), y(0), scale, 10, true)) {
        if (tag.leader)
          out.append('<line x1="${tag.anchorX}" y1="${tag.anchorY}" x2="${tag.x}" y2="${tag.y}" stroke="#34717e"/>');
        out.append('<g id="tag-${tag.id}"><rect x="${tag.x-tag.width/2}" y="${tag.y-tag.height/2}" width="${tag.width}" height="${tag.height}" rx="3" fill="#fbfaf6" stroke="#34717e" stroke-width="0.8"/>');
        out.append('<text x="${tag.x}" y="${tag.y+3.5}" font-size="10" text-anchor="middle" fill="#28465b">${xml(tag.text)}</text></g>');
      }
      for (s in plan.building.stairs) {
        if (s.visible(level.id)) {
          out.append('<g id="stair-${s.spec.id}-${level.id}" stroke="#28465b"><title>${xml(s.spec.label)}</title>');
          StairDrawing.lines(s, level.id == s.spec.top, (x1, y1, x2, y2, heavy) -> {
            out.append('<line x1="${dx+(x1-left)*scale}" y1="${dy+(top-y1)*scale}" x2="${dx+(x2-left)*scale}" y2="${dy+(top-y2)*scale}" stroke-width="${heavy ? 1.6 : 0.8}"/>');
          });
          out.append('</g>');
        }
      }
      for (tag in OpeningTag.layout(plan, level, x(0), y(0), scale, 10, true)) {
        if (tag.leader)
          out.append('<line x1="${tag.anchorX}" y1="${tag.anchorY}" x2="${tag.x}" y2="${tag.y}" stroke="#34717e"/>');
        out.append('<g id="tag-${tag.id}"><rect x="${tag.x-tag.width/2}" y="${tag.y-tag.height/2}" width="${tag.width}" height="${tag.height}" rx="3" fill="#fbfaf6" stroke="#34717e" stroke-width="0.8"/>');
        out.append('<text x="${tag.x}" y="${tag.y+3.5}" font-size="10" text-anchor="middle" fill="#28465b">${xml(tag.text)}</text></g>');
      }
      for (b in plan.building.beams) {
        if (b.spec.level == level.id) {
          final bx = dx + (b.left - left) * scale;
          final by = dy + (top - b.south - b.sizeY()) * scale;
          out.append('<rect id="beam-${b.spec.id}" x="$bx" y="$by" width="${b.sizeX()*scale}" height="${b.sizeY()*scale}" fill="#55798b" fill-opacity="0.36"><title>${xml(b.spec.label)}</title></rect>');
        }
      }
      for (c in plan.building.columns) {
        if (c.crosses(level)) {
          final w = c.width * scale;
          final h = c.depth * scale;
          out.append('<rect id="column-${level.id}-${c.id}" x="${x(c.x)-w/2}" y="${y(c.y)-h/2}" width="$w" height="$h" fill="#ad6b35"><title>${xml(c.label)}</title></rect>');
        }
      }
      for (cut in NamedSection.list(plan)) {
        if (cut.alongX ? cut.offset < bottom || cut.offset > top : cut.offset < left || cut.offset > right) continue;
        final cx = cut.alongX ? x(right) + 10 : x(cut.offset);
        final cy = cut.alongX ? y(cut.offset) : y(bottom) + 10;
        final line = cut.alongX ? 'M${x(left)} $cy H$cx' : 'M$cx ${y(top)} V$cy';
        final tag = if (cut.name.codePointCount() > 12) {
          final cursor = std.text.TextCursor(cut.name);
          for (_ in 0...11) cursor.advance();
          cut.name.slice(cut.name.startIndex(), cursor.index()) + "…";
        } else {
          cut.name;
        }
        final w = 12 + tag.codePointCount() * 7;
        final tx = Math.min(x0 + 520 - w / 2, Math.max(x0 + w / 2, cx));
        out.append('<g id="section-${level.id}-${cut.id}"><title>${xml(cut.name)}</title>');
        out.append('<path d="$line" stroke="#286cb0" stroke-dasharray="7 5" fill="none"/>');
        out.append('<rect x="${tx-w/2}" y="${cy-9}" width="$w" height="18" rx="4" fill="#286cb0"/>');
        out.append('<text x="$tx" y="${cy+4}" text-anchor="middle" fill="white" font-size="11">${xml(tag)}</text></g>');
      }
      out.append('<text x="$x0" y="${y0+494}" font-size="14">${level.spaces.length} spaces    ·    ${Numbers.fixed(level.boundaryMetres(false),1)} m exposed    ·    ${Numbers.fixed(level.boundaryMetres(true),1)} m shared</text></g>');
    }
    out.append('<text x="50" y="${height-22}" font-size="12" fill="#456260">Plan view   /   North up   /   Areas before wall thickness</text></svg>\n');
    return out.toString();
  }
}
