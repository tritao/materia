package materia.bim.core;

struct Opening {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final along:Int;
  public final width:Int;
  public final height:Int;
  public final sill:Int;
  public final frameWidth:Int = 0;
  public final mullions:Int = 0;
  public final transoms:Int = 0;
  public final operation:String = "";
  public final openPercent:Int = 0;
  public final frameFinish:String = "aluminium";
  public final hinge:String = "start";
  public final openingMode:String = "turn";
  public final inside:Int = 1;
  public final handle:String = "none";
  public final frameDepth:Int = 0;
  public final framePosition:String = "centre";
  public final setback:Int = 0;
  public final lintelHeight:Int = 0;
  public final lintelBearing:Int = 0;
  public final sillThickness:Int = 0;
  public final sillProjection:Int = 0;
  public final trim:Null<DoorTrim> = null;
  public final steelReinforced:Bool = false;
  public final materials:Null<OpeningMaterials> = null;

  /** Absolute difference between two interior finished floors. */
  public final floorStep:Int = 0;
  public final shadeProjection:Int = 0;
  public final panelThickness:Int = 0;
  public final installationGap:Int = 0;
  public final bracketPitch:Int = 0;
  /** Installed in its wall panel before delivery. */
  public final workshop:Bool = false;

  /** Lined aperture used for steel, sheathing and insulation only. Keep the product dimensions nominal. */
  public function framingCut():Opening {
    final g = installationGap;
    if (g == 0) return this;
    return this.with(along: along - g, width: width + 2 * g, height: height + 2 * g, sill: sill - g, installationGap: 0,
      bracketPitch: 0);
  }

  public function shadeHeight():Int return shadeProjection > 0 ? 40 : 0;
  public function cutBase():Float return sill - cutBelow();

  public function withAlong(offset:Int):Opening return positioned(offset, sill, floorStep);
  public function onFloor(base:Int, step:Int):Opening return positioned(along, base, step);

  function positioned(offset:Int, base:Int, step:Int):Opening
    return Opening(id, label, kind, offset, width, height, base, frameWidth, mullions, transoms,
      operation, openPercent, frameFinish, hinge, openingMode, inside, handle, frameDepth, framePosition,
      setback, lintelHeight, lintelBearing, sillThickness, sillProjection, trim, steelReinforced, materials, step,
      shadeProjection, panelThickness, installationGap, bracketPitch, workshop);

  // The portion of the threshold above the slab cuts the wall. Only the
  // remainder reaches the structural slab below the storey datum.
  public function cutBelow():Float return kind == "door" ? Math.min(sill, trim?.pocket() ?? 0.0) : sillThickness;
  public function slabPocket():Float return Math.max(0, (trim?.pocket() ?? 0.0) - sill);

  public function thresholdRise():Int return trim?.rise() ?? 0;

  public function depthIn(wall:Float):Float return frameDepth == 0 ? Math.min(90, wall) : frameDepth;

  /** Custom setback is measured from the outside wall face to the outside of the frame. */
  public function exteriorReveal(wall:Float):Float return switch framePosition {
    case "exterior": 0.0;
    case "interior": wall - depthIn(wall);
    case "custom": setback;
    default: (wall - depthIn(wall)) / 2;
  }

  public function frameStart(wall:Float):Float {
    final outside = exteriorReveal(wall);
    return inside == 1 ? outside : wall - depthIn(wall) - outside;
  }
  public function frameCentre(wall:Float):Float return frameStart(wall) + (depthIn(wall) - wall) / 2;
  public function bearing():Int return lintelHeight == 0 ? 0 : lintelBearing;
  public function cutArea():Float
    return (width + 2.0 * installationGap) * (height + 2.0 * installationGap + cutBelow()) + (width + 2.0 * bearing())
      * lintelHeight;
  public function cutKey():String return '${cutBelow()}:$lintelHeight:${bearing()}:$installationGap';

  /** Checks shared by unused specifications and placed openings. */
  public function frameProblem():Null<String> {
    if ((switch frameFinish {
      case "aluminium" | "white" | "black" | "timber": false;
      default: true;
    })) {
      return "Unknown frame finish";
    }
    if ((switch framePosition {
      case "centre" | "exterior" | "interior" | "custom": false;
      default: true;
    })) {
      return "Unknown frame position";
    }
    if (shadeProjection < 0 || panelThickness < 0) return "Shade projection and panel thickness must be nonnegative";
    if (shadeProjection > 0 && trim != null && trim.exterior != "none") return "Shade conflicts with exterior casing";
    if (panelThickness > 0 && frameDepth > 0
      && panelThickness > panelLimit(frameDepth)) {
      return "Panel exceeds frame or sash depth";
    }
    if (frameDepth < 0 || setback < 0) return "Frame depth and setback must be nonnegative";
    if (mullions < 0 || mullions > 6 || transoms < 0 || transoms > 6
      || (kind == "door" && (mullions != 0 || transoms != 0))) {
      return "Only windows support mullions and transoms (0 to 6)";
    }
    if (frameWidth < 0 || width <= widthBars() * frame() || height <= heightBars() * frame())
      return "Invalid frame width or no clear opening left";
    return null;
  }

  public function specificationProblem():Null<String> {
    if (operation != "" && !sliding()
      && (kind == "door" ? operation != "single" && operation != "double" : operation != "fixed" && !hinged())) {
      return 'Unknown $kind operation';
    }
    if ((switch handle {
      case "auto" | "lever" | "pull" | "none": false;
      default: true;
    })) {
      return "Invalid handle";
    }
    if (hinged() && (sashWidth() <= (mullions + 2) * frame() / 2 || sashHeight() <= (transoms + 2) * frame() / 2))
      return "Window sash has no clear glazing";
    if (trim != null) {
      if (kind != "door") return "Only doors support casing and thresholds";
      final error = trim.problem(this);
      if (error != null) return error;
    }
    if (lintelHeight < 0 || lintelBearing < 0 || sillThickness < 0 || sillProjection < 0
      || (kind == "door" && (sillThickness != 0 || sillProjection != 0))) {
      return "Invalid sill or lintel dimensions";
    }
    return frameProblem();
  }

  public function detailProblem(wall:Float):Null<String> {
    final problem = specificationProblem();
    if (problem != null) return problem;
    if (panelThickness > panelLimit(depthIn(wall))) return "Panel exceeds frame or sash depth";
    if (depthIn(wall) > wall || exteriorReveal(wall) + depthIn(wall) > wall)
      return "Frame depth and setback must fit the wall";
    return null;
  }

  public function hinged():Bool return operation == "casement" || operation == "tilt-and-turn";
  public function tilting():Bool return operation == "tilt-and-turn" && openingMode == "tilt";
  public function angle():Float return openPercent * (tilting() ? 12 : 90) * Math.PI / 18000;
  public function paneCount():Int {
    if (kind == "door") return sliding() || operation == "double" ? 2 : 1;
    return (mullions + 1) * (transoms + 1) * (sliding() ? 2 : 1);
  }

  public function handleStyle():String return if (handle == "auto")(if (sliding()) "pull" else "lever") else handle;
  public function sashWidth():Float return clearWidth() - 4;
  public function sashHeight():Float return height - 2 * frame() - 4;
  public function sashDepth(depth:Float):Float
    return Math.min(depth, Math.min(42, Math.sqrt(4 * Math.min(sashWidth(), sashHeight()))));

  /** Sash lines in the local frame, relative to its centre plane. */
  public function sashLine(depth:Float, line:(Float, Float, Float, Float) -> Void):Void {
    final sign = hinge == "start" ? 1 : -1;
    final start = hingeOffset(sign) + sign * 2;
    final y = inside * depth / 2;
    final run = sashWidth() * sign;
    final a = angle();
    if (tilting()) {
      line(start, y, start + run, y);
      final top = y + inside * sashHeight() * Math.sin(a);
      line(start, top, start + run, top);
      line(start + run / 2, y, start + run / 2, top);
    } else {
      line(start, y, start + run * Math.cos(a), y + inside * sashWidth() * Math.sin(a));
    }
  }

  public function sliding():Bool return operation == "sliding";
  public function swingRadius():Float return clearWidth() / (operation == "double" ? 2 : 1);
  public function swings(direction:Int):Array<Int> {
    if (kind != "door" || sliding()) return [];
    return operation == "double" ? [1, -1] : [direction];
  }

  public function trackStart(index:Int):Float
    return frame() + clearWidth() * (index == 0 ? openPercent / 100 : 1.0) / 2;

  public function widthBars():Int return sliding() && kind == "window" ? 4 + mullions : 2 + mullions;
  public function heightBars():Int return if (kind == "door") 1 else (if (sliding()) 3 else 2) + transoms;

  public function frame():Float {
    if (frameWidth != 0) return frameWidth;
    return Math.min(kind == "door" ? 55 : 80,
      Math.min(width / (widthBars() + 2), height / (heightBars() + (kind == "door" ? 3 : 2))));
  }

  /** Left edges of both jambs and any intermediate uprights in plan. */
  public function uprights():Array<Float>
    return (sliding()
      || hinged()) ? [0.0, width - frame()] : [for (i in 0...(mullions + 2))(width - frame()) * i / (mullions + 1)];

  function panelLimit(depth:Float):Float return if (sliding()) depth / 3 else if (hinged()) sashDepth(depth) else depth;
  public function panelDepth(depth:Float):Float
    return panelThickness > 0 ? panelThickness : Math.min(panelLimit(depth), kind == "door" ? 40 : 8);

  public function layoutKey(wall:Float):String {
    final depth = depthIn(wall);
    final detail = '$wall:$depth:${frameStart(wall)}:${cutKey()}:$inside:$sillProjection';
    final base =
      '$detail:$operation:${sliding() || hinged() ? openPercent : 0}:$mullions:$transoms:${panelDepth(depth)}';
    if (shadeProjection > 0)
      return '$base:shade:$shadeProjection:$width:$height:${frame()}:$hinge:${handleStyle()}:${trim?.key() ?? ""}:${tilting()}';
    if (trim != null) return '$base:$width:$height:${frame()}:$hinge:${handleStyle()}:${trim.key()}';
    if (hinged()) return '$base:$width:$height:${frame()}:$depth:$inside:$hinge:${tilting()}';
    if (kind == "door"
      && handleStyle() != "none") {
      return '$base:$width:$height:${frame()}:$depth:$hinge:${handleStyle()}';
    }
    return lintelHeight > 0 || sillThickness > 0 ? '$base:$width:$height' : base;
  }

  public function hingeOffset(direction:Int):Float return direction == 1 ? frame() : width - frame();

  public function clearWidth():Float return width - 2 * frame();

  public function fits(wall:Wall, clearance:Int):Bool
    return width > 0 && height > 0 && along >= 0 && sill >= 0 && along - bearing() >= wall.startTrim
      && sill >= sillThickness
      && along <= wall.length - width && along <= wall.length - wall.endTrim - width - bearing()
      && sill <= clearance - height - Math.max(lintelHeight, shadeHeight());

  public function intersectsJunction(w:Wall, nodes:Array<WallNetwork.WallJunction>):Bool {
    for (node in nodes) {
      final position = w.vertical ? node.y - w.y : node.x - w.x;
      if (position <= 0 || position >= w.length) continue;
      for (c in node.contacts) {
        if (c.wall.vertical != w.vertical) {
          final finish = c.wall.faceDepth(w.vertical);
          final start = c.wall.faceDepth(!w.vertical);
          if (along - bearing() < position + finish && along + width + bearing() > position - start)
            return true;
        }
      }
    }
    return false;
  }

  function casingAt(side:Int):Float {
    if (trim == null || (side == inside ? trim.interior : trim.exterior) == "none") return 0.0;
    return trim.overhang(this);
  }

  public function overlaps(other:Opening):Bool {
    if (along < other.along + other.width && other.along < along + width
      && sill - cutBelow() < other.sill + other.height + other.shadeHeight()
      && other.sill - other.cutBelow() < sill + height + shadeHeight()) {
      return true;
    }
    // Face boards can cover a neighbouring opening, but can pass over a lintel.
    if (trim?.cased() == true || other.trim?.cased() == true) {
      for (side in [-1, 1]) {
        final a = casingAt(side);
        final b = other.casingAt(side);
        if (along - a < other.along + other.width + b && other.along - b < along + width + a
          && sill - cutBelow() < other.sill + other.height + b
          && other.sill - other.cutBelow() < sill + height + a) {
          return true;
        }
      }
    }
    // Test the rough opening and the wider lintel separately to allow adjacent jambs.
    for (a in 0...(lintelHeight > 0 ? 2 : 1)) {
      for (b in 0...(other.lintelHeight > 0 ? 2 : 1)) {
        final x = a == 0 ? 0 : bearing();
        final y = b == 0 ? 0 : other.bearing();
        final low = a == 0 ? sill - cutBelow() : sill + height;
        final high = sill + height + (a == 0 ? 0 : lintelHeight);
        final bottom = b == 0 ? other.sill - other.cutBelow() : other.sill + other.height;
        final top = other.sill + other.height + (b == 0 ? 0 : other.lintelHeight);
        if (along - x < other.along + other.width + y && other.along - y < along + width + x
          && low < top && bottom < high) {
          return true;
        }
      }
    }
    return false;
  }
}
