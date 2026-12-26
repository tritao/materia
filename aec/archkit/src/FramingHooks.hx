package archkit;

import archkit.BuildingInput.ViewportInput;
import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceReview.ServiceClash;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.OrientedBox;
import bimkit.core.Slab;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallFastening;
import drawingkit.Sheet.Viewport;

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
    supplied by higher-layer structural authoring packages. */
interface FramingExtension {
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
  function validateBuilding(building:Building):Result<Void, String>;
  function canJoinWalls(left:Wall, right:Wall):Result<Void, String>;
  function collectServiceClashes(building:Building, boxes:Array<OrientedBox>, clashes:Array<ServiceClash>):Void;
  function serviceFrameViewport(plan:Plan, view:ViewportInput):Null<Viewport>;
  function routeMepIntent(plan:Plan):Result<Array<ServiceRunSpec>, String>;
}

/** Process-wide hook point through which a framing-aware authoring layer registers structural checks. */
class FramingHooks {
  public static inline final STEEL_CONTRIBUTION = "lgs-90";
  public static inline final CUSTOM_STEEL_ASSEMBLY = "Custom";
  static final DEFAULT_LATTICE_PATTERNS = ["PRATT", "HOWE", "WARREN"];
  static inline final DEFAULT_FLOOR_BASE_MIN_DEPTH = 110.0;
  static inline final DEFAULT_FLOOR_ANCHOR_CLEARANCE = 25.0;
  static inline final DEFAULT_EAVE_BEARING_CLEARANCE = 25.0;

  // No `= null` initializer: Haxeon runs `__init__` before static field initializers, so an explicit
  // `= null` would clear an extension registered by a higher-layer `__init__` hook.
  @:processWide("optional structural framing extension registered during startup")
  static var provider:Null<FramingExtension>;

  public static function register(extension:FramingExtension):Void {
    provider = extension;
  }

  public static function current():Null<FramingExtension> return provider;

  public static function isLatticePattern(name:String):Bool {
    final ext = provider;
    return ext != null ? ext.isLatticePattern(name) : DEFAULT_LATTICE_PATTERNS.contains(name);
  }

  public static function floorProfile(name:String):Null<FloorProfileSpec> {
    final ext = provider;
    if (ext != null) return ext.floorProfile(name);
    return switch name {
      case "C90S41", "C90S41-0.838": new FloorProfileSpec(90, 41);
      case "C150S41": new FloorProfileSpec(150, 41);
      default: null;
    };
  }

  public static function floorBaseMinDepth():Float {
    final ext = provider;
    return ext != null ? ext.floorBaseMinDepth() : DEFAULT_FLOOR_BASE_MIN_DEPTH;
  }

  public static function floorAnchorClearance():Float {
    final ext = provider;
    return ext != null ? ext.floorAnchorClearance() : DEFAULT_FLOOR_ANCHOR_CLEARANCE;
  }

  public static function eaveBearingClearance():Float {
    final ext = provider;
    return ext != null ? ext.eaveBearingClearance() : DEFAULT_EAVE_BEARING_CLEARANCE;
  }
}
