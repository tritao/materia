package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Opening;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Roof;
import materia.bim.core.RoofTrim;
import materia.bim.core.Stair;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution.WallComponent;
import materia.material.MaterialDef;
import materia.material.MaterialProperties;
import std.text.Format;

/** Material appearance hint shared across desktop and pure-data 3D renderers. */
enum BuildingAppearanceKind {
  None;
  WindowGlass;
  Aluminium;
  Painted;
  MachinedSteel;
}

/** Pure-data display descriptor for a selectable building element or derived sub-part. */
struct BuildingElementSpec {
  public final id:String;
  public final label:String;
  public final color:Int;
  public final visible:Bool;
  public final appearance:BuildingAppearanceKind;
}

/** Pure-data display descriptor for one opening sub-part (infill, trim, frame, casing, or threshold). */
struct BuildingOpeningPartSpec {
  public final id:String;
  public final label:String;
  public final color:Int;
  public final bucket:String;
  public final appearance:BuildingAppearanceKind;
  public final casingCount:Int;
}

/** Pure-data interior fixture/furniture visual style in millimetres. */
struct BuildingFurnitureStyle {
  public final color:Int;
  public final height:Float;
  public final opacity:Float;
  public final worktop:Bool;
}

/** Pure-data axis-aligned box center and extents in model millimetres (Z-up). */
struct BuildingBoxPlacement {
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final sx:Float;
  public final sy:Float;
  public final sz:Float;
}

/**
 * Single source of truth for architectural 3D scene naming, IDs, material tint resolution,
 * appearance presets, and wall-component world placement across desktop and browser renderers.
 */
class BuildingSceneStyle {
  public static inline final BUCKET_INFILL = "infill";
  public static inline final BUCKET_TRIM = "trim";
  public static inline final BUCKET_FRAME = "frame";
  public static inline final BUCKET_CASING = "casing";
  public static inline final BUCKET_THRESHOLD = "threshold";

  /** Strip the `hxon:` prefix and any `:derived:...` suffix to recover the authoring block ID. */
  public static function sourceId(sceneId:String):String {
    final id = sceneId.removePrefix("hxon:");
    return id.splitOnce(":derived:")?.before ?? id;
  }

  /** Format a `0xRRGGBB` integer color as a lowercase `#rrggbb` hex string. */
  public static function rgbToHex(rgb:Int):String {
    return "#" + Format.hex(rgb & 0xffffff, 6).toLowerCase();
  }

  public static function red(rgb:Int):Float return ((rgb >> 16) & 255) / 255.0;

  public static function green(rgb:Int):Float return ((rgb >> 8) & 255) / 255.0;

  public static function blue(rgb:Int):Float return (rgb & 255) / 255.0;

  /** Extract a `0xRRGGBB` tint from a `MaterialDef`, or `null` when unavailable. */
  public static function materialRgb(def:Null<MaterialDef>):Null<Int> {
    if (def == null) return null;
    final c = def.visual.baseColor;
    if (c.length < 3) return null;
    final r = (c[0].clamp(0.0, 1.0) * 255.0).round().toInt();
    final g = (c[1].clamp(0.0, 1.0) * 255.0).round().toInt();
    final b = (c[2].clamp(0.0, 1.0) * 255.0).round().toInt();
    return (r << 16) | (g << 8) | b;
  }

  /** Outermost finish tint of a layered assembly (`top = true` selects the last layer, else first). */
  public static function assemblyFinishRgb(assembly:Null<Assembly>, top:Bool, fallback:Int):Int {
    if (assembly == null || assembly.layers.length == 0) return fallback;
    final layer = assembly.layers[top ? assembly.layers.length - 1 : 0];
    final material = layer.definition;
    return material == null ? fallback : MaterialProperties.rgb(material);
  }

  /** Wall surface color for pure-data 3D rendering (exterior face layer or warm plaster fallback). */
  public static function wallColorRgb(wall:Wall, isExterior:Bool):Int {
    if (isExterior) {
      for (l in wall.assembly.layers) {
        if (l.face == "exterior") {
          final col = materialRgb(l.definition);
          if (col != null) return col;
        }
      }
      return 0xe8e3d9;
    }
    return 0xdedbd4;
  }

  /** Roof covering color for pure-data 3D rendering. */
  public static function roofColorRgb(roof:Roof):Int {
    final cover = roof.spec.cassetteCover ?? roof.spec.assembly;
    if (cover != null && cover.layers.length > 0) {
      final topLayer = cover.layers[cover.layers.length - 1];
      final col = materialRgb(topLayer.definition);
      if (col != null) return col;
    }
    return 0x525b63;
  }

  /** Display descriptor for one roof trim sub-part (dormer, chimney, skylight, fascia, soffit, parapet). */
  public static function roofTrimSpec(roof:Roof, part:RoofTrim):BuildingElementSpec {
    final material = part.layer.definition;
    final glass = part.id.endsWith(":derived:glass");
    final fallback = if (glass) 0x8acde2
      else if (part.id.endsWith(":derived:roof")) assemblyFinishRgb(roof.spec.assembly, true, 0x526b80)
      else if (part.id.endsWith(":derived:flashing")) 0x92a2ad
      else if (roof.spec.penetrations.exists(p -> p.kind == "chimney"
      && (part.id == p.id || part.id == p.id + ":derived:cap")))(part.id.endsWith(":derived:cap") ? 0xbeb9af
      : 0xb47458)
      else if (roof.spec.dormers.exists(d -> d.id == part.id)) 0xd5c8b3
      else if (part.label == "Parapet") 0xd4c9b8
      else if (part.label == "Fascia") 0x855539
      else if (part.label == "Soffit") 0xe9dfca
      else 0x536675;
    final tint = material == null ? fallback : MaterialProperties.rgb(material);
    return BuildingElementSpec(part.id, roof.spec.label + " / " + part.label, tint, true,
      glass ? WindowGlass : None);
  }

  /** Display descriptor for one stair geometry group (`""`, `":derived:glass"`, `":derived:timber"`, `":derived:rail"`). */
  public static function stairGroupSpec(stair:Stair, group:String):BuildingElementSpec {
    final finish = stair.spec.railing.railMaterial;
    final label = if (group == "") "stair" else if (group == ":derived:glass") "glass panels"
      else if (group == ":derived:timber") "timber balusters" else finish + " railing";
    final color = if (group == "") 0xbb8651 else if (group == ":derived:glass") 0x9bcfd9 else if (group
      == ":derived:timber" || finish == "timber") 0x905738 else if (finish == "steel") 0x455664 else 0xbec9d1;
    final appearance = if (group == ":derived:rail" && finish == "steel") MachinedSteel
      else if (group == ":derived:rail" && finish == "aluminium") Aluminium
      else None;
    return BuildingElementSpec(stair.spec.id + group, stair.spec.label + " / " + label, color, true, appearance);
  }

  /** Display descriptors for every visual sub-part of a door or window opening. */
  public static function openingPartSpecs(levelLabel:String, opening:Opening,
      wallDepth:Float):Array<BuildingOpeningPartSpec> {
    final out:Array<BuildingOpeningPartSpec> = [];
    final label = levelLabel + " / " + opening.label + " " + opening.kind;
    if (opening.kind == "window") {
      out.push(BuildingOpeningPartSpec(opening.id, label, OpeningFields.tint(opening.materials?.panel, 0x93c6dc),
        BUCKET_INFILL, WindowGlass, 0));
    } else {
      out.push(BuildingOpeningPartSpec(opening.id, label, OpeningFields.tint(opening.materials?.panel, 0xb06c39),
        BUCKET_INFILL, None, 0));
    }
    if (opening.lintelHeight > 0 || opening.sillThickness > 0) {
      final trimLabel = if (opening.lintelHeight == 0) "sill" else if (opening.sillThickness == 0) "lintel"
        else "sill and lintel";
      out.push(BuildingOpeningPartSpec(opening.id + ":derived:trim", label + " / " + trimLabel,
        OpeningFields.tint(opening.materials?.trim, 0xaaa79f), BUCKET_TRIM, None, 0));
    }
    final joinery = opening.trim;
    final casingCount = joinery == null ? 0 : joinery.casing(opening, wallDepth).length;
    function pushFinished(part:String, bucket:String, finish:String, material:Null<MaterialDef>):Void {
      final tint = OpeningFields.finish(material, finish);
      final appearance = if (material == null && finish != "timber")(finish == "aluminium" ? Aluminium : Painted)
        else None;
      out.push(BuildingOpeningPartSpec(opening.id + ":derived:" + part, label + " / " + part, tint, bucket,
        appearance, casingCount));
    }
    pushFinished("frame", BUCKET_FRAME, opening.frameFinish, opening.materials?.frame);
    if (joinery != null && casingCount > 0) {
      pushFinished("casing", BUCKET_CASING, joinery.finish, opening.materials?.casing);
    }
    if (joinery != null && joinery.threshold != "none") {
      pushFinished("threshold", BUCKET_THRESHOLD, joinery.thresholdFinish, opening.materials?.threshold);
    }
    return out;
  }

  /** Display descriptor for a polygon room or exterior deck part. */
  public static function polygonPartSpec(level:Storey, part:PolygonPart):BuildingElementSpec {
    final deck = level.decks.find(d -> d.id == part.id || part.id.startsWith(d.id + ":derived:"));
    if (deck != null) {
      final glass = part.id.contains(":derived:guard-glass-");
      final frame = deck.framed() && part.id.contains(":derived:guard-");
      final color = if (glass) 0x9bcfd9 else if (frame) 0x455664 else assemblyFinishRgb(part.assembly, true,
        (if (part.id == deck.id) 0xb6b8b8 else 0xd4d0c8));
      return BuildingElementSpec(part.id, level.label + " / " + part.label, color, true,
        glass ? WindowGlass : None);
    }
    final ceiling = part.id.contains(":derived:ceiling-");
    final color = part.floor ? assemblyFinishRgb(part.assembly, !ceiling, ceiling ? 0xeeeae0 : 0x91a7ac) : 0xdacdb9;
    return BuildingElementSpec(part.id, level.label + " / " + part.label, color, true, None);
  }

  /** World-space center and box extents (in mm) of a wall-hosted component (framing, sheathing, cabinetry). */
  public static function wallComponentPlacement(levelElevation:Int, wall:Wall,
      item:WallComponent):BuildingBoxPlacement {
    final along = item.along + item.width * 0.5;
    return BuildingBoxPlacement(wall.vertical ? wall.x - item.offset : wall.left() + along,
      wall.vertical ? wall.bottom() + along : wall.y + item.offset,
      levelElevation + item.base + item.height * 0.5,
      wall.vertical ? item.depth : item.width,
      wall.vertical ? item.width : item.depth,
      item.height);
  }

  /** Sheathing/lining panel color from its source material definition or nominal material name. */
  public static function sheathingColorRgb(materialName:String, def:Null<MaterialDef>):Int {
    if (def != null) return MaterialProperties.rgb(def);
    return switch materialName {
      case "Rock wool": 0xcbb16d;
      case "Polyethylene": 0x8ab4c8;
      case "EPS": 0xd5dfe6;
      case "MGO": 0x9ca6a2;
      default: 0xe9e0cf;
    };
  }

  /** Opening frame color for pure-data 3D rendering. */
  public static function frameFinishColorRgb(finish:String):Int return switch finish {
    case "black": 0x2b3036;
    case "white": 0xf1f5f9;
    case "timber": 0x9a6b43;
    default: 0x64748b;
  };

  /** Subtle room floor finish color keyed by space use. */
  public static function roomFloorColorRgb(use:String):Int return switch use {
    case "living", "bedroom": 0xd6c5ad;
    case "kitchen": 0xd2d6d0;
    case "bath": 0xcad8dc;
    case "hall", "work", "office": 0xd5cec2;
    case "industrial": 0x9ca3af;
    default: 0xcbc6be;
  };

  /** Steel framing member color keyed by semantic host kind (`steel_wall`, `steel_floor`, `steel_roof`). */
  public static function steelMemberColorRgb(kind:String):Int return switch kind {
    case "steel_wall": 0x38bdf8;
    case "steel_floor": 0x2dd4bf;
    case "steel_roof": 0x818cf8;
    default: 0x60a5fa;
  };

  /** Pure-data interior furniture/fixture height, color, opacity, and kitchen worktop cap rule. */
  public static function furnitureStyle(role:String, label:String):BuildingFurnitureStyle {
    final lower = label.toLowerCase();
    return switch role {
      case "sink", "hob", "dishwasher", "corner": BuildingFurnitureStyle(0xd6cec2, 864.0, 1.0, true);
      case "storage":
        lower.contains("wardrobe")
          ? BuildingFurnitureStyle(0xb8a895, 2150.0, 1.0, false)
          : BuildingFurnitureStyle(0xd6cec2, 864.0, 1.0, true);
      case "pantry": BuildingFurnitureStyle(0xc8bfb2, 2100.0, 1.0, false);
      case "fridge": BuildingFurnitureStyle(0xcbd5e1, 1950.0, 1.0, false);
      case "shower": BuildingFurnitureStyle(0xa5f3fc, 1950.0, 0.45, false);
      case "wc": BuildingFurnitureStyle(0xf1f5f9, 420.0, 1.0, false);
      case "basin": BuildingFurnitureStyle(0xe2e8f0, 840.0, 1.0, false);
      case "washer": BuildingFurnitureStyle(0xe2e8f0, 850.0, 1.0, false);
      case "water-heater": BuildingFurnitureStyle(0xcbd5e1, 1550.0, 1.0, false);
      default:
        lower.contains("wardrobe")
          ? BuildingFurnitureStyle(0xb8a895, 2150.0, 1.0, false)
          : BuildingFurnitureStyle(0xc7bdb0, 900.0, 1.0, false);
    };
  }
}
