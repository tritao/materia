package bimkit.geometry;

import bimkit.BimSchema;
import bimkit.core.Opening;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.Document;
import cadkit.parametric.Feature;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.ToolCollectionFeature;

/** Hosted joinery. The rectangular wall cutter is independent of the frame and infill. */
class OpeningDefinition {
  public static function create(document:Document, name:String, o:Opening, wall:Float):Definition {
    final depth = o.depthIn(wall);
    final start = o.frameStart(wall);
    final transaction = document.hasActiveTransaction() ? null : document.beginTransaction();
    final graph = new Document(null, false);
    try {
      final inputs:Array<DefinitionInput> = [];
      final bindings = new Map<String, String>();
      function input(key:String, value:Float):Void {
        graph.defineTypedParameter(key, value, QuantityKind.Length, "mm");
        bindings.set(key, key);
        inputs.push(new DefinitionInput(key, ParameterKind.Length, "mm", value));
      }
      function length(key:String, formula:String):String {
        graph.defineExpression(key, QuantityKind.Length, "mm", formula);
        return key;
      }
      input("width", o.width);
      input("height", o.height);
      input("depth", wall);
      graph.defineTypedParameter("frameDepth", depth, QuantityKind.Length, "mm");
      input("frameThickness", o.frame());
      graph.defineTypedParameter("panelDepth", o.panelDepth(depth), QuantityKind.Length, "mm");
      graph.defineTypedParameter("overlap", 1, QuantityKind.Length, "mm");
      length("panelOffset", "(frameDepth - panelDepth) / 2");
      // Host depth always drives the cutter. The frame and its infill move as one assembly.
      final gap = o.installationGap;
      final cutter = graph.add(BlockFeature.corner(o.width + 2 * gap, wall + 2, o.height + o.cutBelow() + 2 * gap));
      graph.defineTypedParameter("installationGap", gap, QuantityKind.Length, "mm");
      graph.defineExpression("cutWidth", QuantityKind.Length, "mm", "width + 2 * installationGap").bind(cutter.x);
      graph.defineTypedParameter("sillThickness", o.cutBelow(), QuantityKind.Length, "mm");
      graph.defineExpression("cutHeight", QuantityKind.Length, "mm",
        "height + sillThickness + 2 * installationGap").bind(cutter.z);
      graph.defineExpression("cutDepth", QuantityKind.Length, "mm", "depth + 2 * overlap").bind(cutter.y);
      var opening:Feature = graph.add(PlaceFeature.offset(cutter, -gap, -1, -o.cutBelow() - gap));

      final parts:Array<Feature> = [];
      final labels:Array<String> = [];
      // Leaves or glass follow the frame and hardware for separate scene materials.
      final panels:Array<Feature> = [];
      final panelLabels:Array<String> = [];
      var track = "";
      function part(label:String, x:String, z:String, width:String, height:String, panel:Bool = false):Void {
        final dx = graph.parameter(width);
        final dy = graph.parameter(panel ? "panelDepth" : track == "" ? "frameDepth" : "sashDepth");
        final offset = panel ? track + "panelOffset" : track == "" ? "" : track + "offset";
        final dz = graph.parameter(height);
        final block = graph.add(BlockFeature.corner(dx.value, dy.value, dz.value));
        dx.bind(block.x);
        dy.bind(block.y);
        dz.bind(block.z);
        final placed = graph.add(PlaceFeature.offset(block, x == "" ? 0.0 : graph.parameter(x).value,
          offset != "" ? graph.parameter(offset).value : 0.0, z == "" ? 0.0 : graph.parameter(z).value));
        if (x != "") graph.parameter(x).bind(placed.x);
        if (z != "") graph.parameter(z).bind(placed.z);
        if (offset != "") graph.parameter(offset).bind(placed.y);
        if (panel) {
          panels.push(placed);
          panelLabels.push(label);
        } else {
          parts.push(placed);
          labels.push(label);
        }
      }

      function detail(label:String, x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):Void {
        final box = graph.add(BlockFeature.corner(dx, dy, dz));
        parts.push(graph.add(PlaceFeature.offset(box, x, y, z)));
        labels.push(label);
      }
      final door = o.kind == "door";
      final frame = "frameThickness";
      length("insideWidth", "width - 2 * frameThickness");
      length("headZ", "height - frameThickness");
      final raised = o.thresholdRise() > 0;
      if (raised) graph.defineTypedParameter("rise", o.thresholdRise(), QuantityKind.Length, "mm");
      final foot = raised ? "rise" : "";
      final jamb = raised ? length("jambHeight", "height - rise") : "height";
      final leafHeight = raised ? length("leafHeight", "headZ - rise") : "headZ";
      part("left", "", foot, frame, jamb);
      part("right", length("rightX", "width - frameThickness"), foot, frame, jamb);
      part("head", frame, "headZ", "insideWidth", frame);
      if (o.sliding() || o.operation == "double") {
        length("halfWidth", "insideWidth / 2");
        length("middle", "width / 2");
      }
      if (o.sliding()) {
        length("movingX", 'frameThickness + halfWidth * ${o.openPercent} / 100');
        length("sashDepth", "frameDepth / 3");
        for (i in 0...2) {
          length('t${i}offset', 'frameDepth * ${1 + 4*i} / 12');
          length('t${i}panelOffset', 'frameDepth * ${1 + 2*i} / 4 - panelDepth / 2');
        }
      }
      if (door) {
        if (o.operation == "double" || o.sliding()) {
          track = o.sliding() ? "t0" : "";
          part("leaf1", o.sliding() ? "movingX" : frame, foot, "halfWidth", leafHeight, true);
          track = o.sliding() ? "t1" : "";
          part("leaf2", "middle", foot, "halfWidth", leafHeight, true);
        } else part("leaf", frame, foot, "insideWidth", leafHeight, true);
        if (o.handleStyle() != "none") handles(o, depth, detail);
      } else if (o.hinged()) {
        part("sill", frame, "", "insideWidth", frame);
        sash(graph, o, depth, parts, labels, panels, panelLabels);
      } else {
        part("sill", frame, "", "insideWidth", frame);
        final cols = o.mullions + 1, rows = o.transoms + 1;
        final bar = o.sliding() ? length("sashBar", "frameThickness / 2") : frame;
        length("insideHeight", "height - 2 * frameThickness");
        final span = o.sliding() ? "halfWidth" : "width";
        final rise = o.sliding() ? "insideHeight" : "height";
        length("paneWidth", '($span - ${cols+1} * $bar) / $cols');
        length("paneHeight", '($rise - ${rows+1} * $bar) / $rows');
        length("gridHeight", '$rise - 2 * $bar');
        final base = o.sliding() ? length("baseZ", "frameThickness + sashBar") : frame;
        for (row in 1...rows) {
          length('barZ$row', '$base + $row * paneHeight + ${row-1} * $bar');
          length('paneZ$row', 'barZ$row + $bar');
        }
        if (o.sliding()) {
          length("railWidth", "halfWidth - 2 * sashBar");
          length("topZ", "headZ - sashBar");
        }
        for (i in 0...(o.sliding() ? 2 : 1)) {
          var trackStart = frame;
          if (o.sliding()) {
            track = 't$i';
            final origin = i == 0 ? "movingX" : "middle";
            trackStart = length('start$i', '$origin + sashBar');
            part('left$i', origin, frame, bar, "insideHeight");
            part('right$i', length('end$i', '$origin + halfWidth - sashBar'), frame, bar, "insideHeight");
            part('bottom$i', trackStart, frame, "railWidth", bar);
            part('top$i', trackStart, "topZ", "railWidth", bar);
          }
          for (col in 0...cols) {
            var x = trackStart;
            if (col > 0) {
              final bx = length('barX${i}c$col', '$trackStart + $col * paneWidth + ${col-1} * $bar');
              part('mullion$i-$col', bx, base, bar, "gridHeight");
              x = length('paneX${i}c$col', '$bx + $bar');
            }
            for (row in 0...rows) {
              if (row > 0) part('transom$i-$col-$row', x, 'barZ$row', "paneWidth", bar);
              part('glass$i-$col-$row', x, row == 0 ? base : 'paneZ$row', "paneWidth", "paneHeight", true);
            }
          }
        }
      }
      if (o.shadeProjection > 0)
        detail("shade", 0, (o.inside == 1 ? -o.shadeProjection : wall) - start, o.height, o.width, o.shadeProjection,
          o.shadeHeight());
      final trim = o.trim;
      if (trim != null) {
        var index = 0;
        for (box in trim.casing(o, wall)) {
          detail('casing$index', box.x, box.y - start, box.z, box.width, box.depth, box.height);
          index++;
        }
        if (trim.threshold != "none") {
          final strip = trim.strip(o, wall);
          detail("threshold", strip.x, strip.y - start, strip.z, strip.width, strip.depth, strip.height);
        }
      }
      if (o.sillThickness > 0) {
        final lip = o.inside == 1 ? o.sillProjection : 0;
        detail("sillBoard", 0, -start - lip, -o.sillThickness, o.width, wall + o.sillProjection, o.sillThickness);
      }
      if (o.lintelHeight > 0) {
        final bearing = o.bearing();
        final span = o.width + 2.0 * bearing;
        final tool = graph.add(BlockFeature.corner(span, wall + 2, o.lintelHeight));
        final seat = graph.add(PlaceFeature.offset(tool, -bearing, -1, o.height));
        opening = graph.add(new BooleanFeature(opening, seat, Fuse));
        detail("lintel", -bearing, -start, o.height, span, wall, o.lintelHeight);
      }
      for (pane in panels) parts.push(pane);
      for (label in panelLabels) labels.push(label);
      final assembly = graph.add(new ToolCollectionFeature(parts, labels));
      final body = graph.add(PlaceFeature.offset(assembly, 0, start, 0));
      final outputs = new Map<String, Int>();
      outputs.set("body", body.id.toInt());
      outputs.set("opening", opening.id.toInt());
      final definition = document.createSubgraphDefinition(name, graph, inputs, [
        new DefinitionOutput("body", DefinitionOutput.Geometry),
        new DefinitionOutput("opening", DefinitionOutput.Tool)
      ], bindings, outputs);
      definition.setProperty(TypedProperty.token("bim.class", door ? BimSchema.DoorType : "window-type",
        BimSchema.DefinitionClass));
      definition.setProperty(TypedProperty.token("bim.element-class", door ? BimSchema.Door : BimSchema.Window,
        BimSchema.ElementClass));
      graph.close();
      if (transaction != null) transaction.commit();
      return definition;
    } catch (error:Exception) {
      graph.close();
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  // The layout key includes the dimensions and pose of every rigidly placed detail.
  static function sash(graph:Document, o:Opening, depth:Float, parts:Array<Feature>, labels:Array<String>,
      panels:Array<Feature>, panelLabels:Array<String>):Void {
    final w = o.sashWidth(), h = o.sashHeight(), d = o.sashDepth(depth);
    final tilt = o.tilting(), angle = o.angle();
    final sign = o.hinge == "start" || tilt ? 1 : -1;
    final c = Math.cos(angle), s = Math.sin(angle) * o.inside;
    final originX = o.hingeOffset(sign) + sign * 2;
    final originY = o.inside > 0 ? depth : 0.0;
    final axis = tilt ? Vector.X() : new Vector(c, sign * s, 0);
    final normal = tilt ? new Vector(0, s, c) : Vector.Z();
    function member(label:String, x:Float, z:Float, width:Float, height:Float, glass:Bool = false):Void {
      final thickness = glass ? o.panelDepth(depth) : d;
      final u = sign == 1 ? x : x - w;
      final v = (o.inside > 0 ? -d : 0.0) + (d - thickness) / 2;
      final p = new Vector(originX + (tilt ? u : u * c - v * sign * s),
        originY + (tilt ? v * c + z * s : u * sign * s + v * c),
        o.frame() + 2 + (tilt ? z * c - v * s : z));
      final box = graph.add(BlockFeature.corner(width, thickness, height));
      final placed = graph.add(new PlaceFeature(box, new Plane(p, axis, normal)));
      (glass ? panels : parts).push(placed);
      (glass ? panelLabels : labels).push(label);
    }
    final b = o.frame() / 2;
    final cols = o.mullions + 1, rows = o.transoms + 1;
    final dx = (w - b) / cols, dz = (h - b) / rows;
    for (col in 0...(cols + 1)) member('stile$col', col * dx, 0, b, h);
    for (col in 0...cols) {
      final x = b + col * dx;
      for (row in 0...(rows + 1)) member('rail$col-$row', x, row * dz, dx - b, b);
      for (row in 0...rows) member('glass$col-$row', x, b + row * dz, dx - b, dz - b, true);
    }
  }

  static function handles(o:Opening, depth:Float,
      box:(String, Float, Float, Float, Float, Float, Float) -> Void):Void {
    final leaf = o.clearWidth() / o.paneCount();
    final height = o.height - o.frame() - o.thresholdRise();
    final scale = Math.min(1, Math.min(leaf / 220, height / 420));
    final center = o.thresholdRise() + Math.min(1050, height / 2);
    final pull = o.handleStyle() == "pull";
    final thickness = o.panelDepth(depth);
    for (i in 0...(o.sliding() ? 1 : o.paneCount())) {
      final left = o.sliding() || (o.operation == "double" ? i == 1 : o.hinge == "end");
      final edge = o.sliding() ? o.trackStart(0) : o.frame() + i * leaf;
      final x = edge + (left ? 65 * scale : leaf - 65 * scale);
      final y = depth * (o.sliding() ? 0.25 : 0.5);
      for (side in [-1, 1]) {
        final face = y + side * thickness / 2;
        final reach = o.sliding() && side == 1 ? Math.min(55 * scale, (depth / 2 - thickness) * 0.8) : 55 * scale;
        final grip = Math.min(reach / 2, 20 * scale);
        final r = 10 * scale;
        final key = 'handle$i-$side';
        for (j in 0...(pull ? 2 : 1)) {
          final z = center + (pull ? (j == 0 ? -96 : 96) * scale : 0.0);
          box('$key-mount$j', x - r, side == 1 ? face : face - reach + grip, z - r, 2 * r, reach - grip, 2 * r);
        }
        final length = (pull ? 20 : 125) * scale;
        box(key, left ? x - r : x + r - length, side == 1 ? face + reach - grip : face - reach,
          center - (pull ? 106 * scale : r), length, grip, pull ? 212 * scale : 2 * r);
      }
    }
  }
}
