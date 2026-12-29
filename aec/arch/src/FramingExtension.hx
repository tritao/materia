package materia.arch;

import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.ServiceLayout.ServicePoint;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallFastening;
import materia.drawing.Sheet.Viewport;
import std.collections.ReadonlyArray;

/** Nominal web and flange dimensions of a steel floor or ceiling framing profile in millimetres. */
struct FloorProfileSpec {
  public final web:Float;
  public final flange:Float;
}

/** Derived MEP conduit or pipe run with resolved 3D vertices returned by `FramingExtension.routeMepIntent`. */
struct ServiceRunSpec {
  public final id:String;
  public final label:String;
  public final system:String;
  public final diameter:Int;
  public final points:Array<ServicePoint>;
}

/** Optional structural framing rules, validations, clash geometry, and workshop frame drawings
    passed explicitly by higher-layer structural authoring packages as a `BuildingExtension`. */
interface FramingExtension extends BuildingExtension {
  function isLatticePattern(name:String):Bool;
  function floorProfile(name:String):Null<FloorProfileSpec>;
  function floorBaseMinDepth():Float;
  function floorAnchorClearance():Float;
  function eaveBearingClearance():Float;
  function floorFramingProblem(panel:Slab):Null<String>;
  function wallFasteningProblem(rule:WallFastening):String;
  function openingInstallationProblem(wall:Wall, opening:Opening):Null<String>;
  function resolveSteelAssembly(id:String, label:String, name:String, core:Float):Result<Assembly, String>;
  function customSteelAssembly(id:String, label:String, core:Float, layers:Array<Layer>):Result<Assembly, String>;
  function validateSteelSystem(assembly:Assembly, profile:String, track:String, spacing:Int):Result<Void, String>;
  function validateWallSteel(wall:Wall, linked:Bool):Result<Void, String>;
  function validateWallOverrides(wall:Wall, storey:Storey):Result<Void, String>;
  function validateServiceFrames(building:Building):Result<Void, String>;
  function canJoinWalls(left:Wall, right:Wall):Result<Void, String>;
  function serviceFrameViewport(plan:Plan, view:ViewportInput):Null<Viewport>;
  function routeMepIntent(plan:Plan):Result<Array<ServiceRunSpec>, String>;
}

/** Pure stateless defaults used when `materia.arch` runs without an explicit `FramingExtension`. */
class FramingDefaults {
  public static inline final STEEL_CONTRIBUTION = "lgs-90";
  public static inline final CUSTOM_STEEL_ASSEMBLY = "Custom";
  static final LATTICE_PATTERNS:ReadonlyArray<String> = ["PRATT", "HOWE", "WARREN"];
  static inline final FLOOR_BASE_MIN_DEPTH = 110.0;
  static inline final FLOOR_ANCHOR_CLEARANCE = 25.0;
  static inline final EAVE_BEARING_CLEARANCE = 25.0;

  public static function isLatticePattern(name:String, ?framing:FramingExtension):Bool
    return framing?.isLatticePattern(name) ?? LATTICE_PATTERNS.contains(name);

  public static function floorProfile(name:String, ?framing:FramingExtension):Null<FloorProfileSpec> {
    if (framing != null) return framing.floorProfile(name);
    return switch name {
      case "C90S41", "C90S41-0.838": FloorProfileSpec(90, 41);
      case "C150S41": FloorProfileSpec(150, 41);
      default: null;
    };
  }

  public static function floorBaseMinDepth(?framing:FramingExtension):Float
    return framing?.floorBaseMinDepth() ?? FLOOR_BASE_MIN_DEPTH;

  public static function floorAnchorClearance(?framing:FramingExtension):Float
    return framing?.floorAnchorClearance() ?? FLOOR_ANCHOR_CLEARANCE;

  public static function eaveBearingClearance(?framing:FramingExtension):Float
    return framing?.eaveBearingClearance() ?? EAVE_BEARING_CLEARANCE;
}
