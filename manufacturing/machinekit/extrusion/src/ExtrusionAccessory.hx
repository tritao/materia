package machinekit.extrusion;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.extrusion.ExtrusionCatalog.ExtrusionSeries;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

typedef ExtrusionAccessoryNominal = {
  var designation:String;
  var description:String;
  var mount:materia.assembly.AssemblyRecord.AssemblyFrame;
  var crossMount:materia.assembly.AssemblyRecord.AssemblyFrame;
  var screwSeat:materia.assembly.AssemblyRecord.AssemblyFrame;
  var crossScrewSeat:materia.assembly.AssemblyRecord.AssemblyFrame;
  var wall:Float;
  var minimum:Float;
  var maximum:Float;
  var penetration:Float;
}

/** Generic constructors produce functional approximations. Their nut/bracket mount is the identity:
 * +Y points away from the profile face, +Z follows its length, origin at the screw centre.
 * Caps cover the start end at z=0. Threads are tap-drill holes, not helical geometry.
 */
class ExtrusionAccessory extends MachineComponent {
  public final series:ExtrusionSeries;
  final nominal:Null<ExtrusionAccessoryNominal>;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final nutRecipe = machinekit.cache.Once<ComponentType>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final bracketRecipe = machinekit.cache.Once<ComponentType>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final capRecipe = machinekit.cache.Once<ComponentType>();

  function new(public final kind:String,
      seriesId:String,
      public final thread:String,
      public final units:Int,
      public final profile:String,
      ?nominal:ExtrusionAccessoryNominal) {
    final series = ExtrusionCatalog.series(seriesId);
    if (kind == "nut" && !series.threads.contains(thread))
      throw 'Thread "$thread" does not fit series "$seriesId"';
    if (kind == "bracket" && units != 1 && units != 2) throw "Extrusion brackets span one or two grid units";
    final partNumber = switch kind {
      case "nut": 'EXTRUSION-NUT-$seriesId-$thread';
      case "bracket": 'EXTRUSION-BRACKET-$seriesId-$units';
      default: 'EXTRUSION-CAP-$profile';
    };
    super(nominal?.designation ?? partNumber,
      nominal?.description ?? 'Extrusion $kind ($seriesId)',
      if (kind == "nut") "steel" else if (kind == "cap") "plastic" else "aluminium 6061");
    this.nominal = nominal;
    this.series = series;
    addConnector("mount", Mount,
      if (nominal != null) nominal.mount else if (kind == "cap") AssemblyFrames.axial(0, 0,
      0) else AssemblyFrames.identity());
    if (kind == "bracket") {
      addConnector("cross-mount", Mount,
        nominal?.crossMount ?? AssemblyFrames.fromRotationMatrix(0, series.grid * 0.55,
        -series.grid * 0.55 - thickness(), [-1, 0, 0, 0, 0, 1, 0, 1, 0]));
      final middle = series.grid * 0.55;
      for (i in 0...units) {
        final x = (i - (units - 1) / 2) * series.grid;
        addConnector('screw-$i', Mount,
          nominal?.screwSeat ?? AssemblyFrames.translation(x, thickness(), 0));
        addConnector('cross-screw-$i', Mount,
          nominal?.crossScrewSeat ?? AssemblyFrames.alongY(x, middle, -middle - thickness(), 0, 0, 1));
      }
    }
  }

  public static function nut(series:String = "I5", thread:String = "M4"):ExtrusionAccessory
    return ExtrusionAccessory("nut", series, thread, 1, "");

  public static function bracket(series:String = "I5", units:Int = 1):ExtrusionAccessory
    return ExtrusionAccessory("bracket", series, ExtrusionCatalog.series(series).bracketThread, units, "");

  public static function cap(profile:String = "I5-1x1"):ExtrusionAccessory {
    final section = ExtrusionProfile(profile);
    return ExtrusionAccessory("cap", section.spec.series, "", 1, profile);
  }

  public function thickness():Float return nominal?.wall ?? Math.max(2, series.grid * 0.12);

  public function longitudinalLimits():{minimum:Float, maximum:Float} return nominal != null ? {
    minimum: nominal.minimum,
    maximum: nominal.maximum
  } : {
    minimum: kind == "nut" ? -series.undercut / 2 : -series.grid * 0.55 - thickness() - series.lip * 0.7,
    maximum: kind == "nut" ? series.undercut / 2 : series.grid * 0.45
  };

  public function endPenetration():Float return nominal?.penetration ?? 4;

  /** Compatible screw; caller chooses length to suit the real joint stack. */
  public function screw(length:Float):SocketHeadCapScrew {
    if (kind == "cap") throw "End caps have no mounting screw";
    return SocketHeadCapScrew.metric(thread, length);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    return switch kind {
      case "nut": recordNut(b);
      case "cap": recordCap(b);
      default: recordBracket(b);
    }
  }

  function recordNut(b:DocumentBuilder):Feature {
    final halfWidth = series.undercut * 0.375;
    final halfLength = series.undercut / 2;
    final neck = (series.opening - 0.6) / 2;
    final body = b.unionAll([
      b.label(b.boxBetween(-halfWidth, halfWidth, -series.depth * 0.6, -series.lip - 0.5, -halfLength, halfLength),
        "Wings"),
      b.label(b.boxBetween(-neck, neck, -series.lip - 0.6, -0.3, -halfLength, halfLength), "Neck")
    ]);
    final drill = SocketHeadCapScrew.catalog().get(thread).tapDrill / 2;
    return b.label(b.cutAll(b.label(body, "Nut"),
      [b.cylinderAlong(Vector(), Vector.Y(), drill, -series.depth - 1, 1)], ["Tap drill"]), "Drilled nut");
  }

  function recordCap(b:DocumentBuilder):Feature {
    final section = ExtrusionProfile(profile);
    final halfWidth = section.width / 2;
    final halfHeight = section.height / 2;
    final parts:Array<Feature> = [
      b.label(b.boxBetween(-halfWidth, halfWidth, -halfHeight, halfHeight, -2, 0), "Cover")
    ];
    // Bore pegs also work with closed-face profiles. Radial clearance is 0.2 mm.
    for (x in 0...section.spec.columns) {
      for (y in 0...section.spec.rows) {
        parts.push(b.label(b.cylinderZ(series.bore / 2 - 0.2, -0.1, 4, (x + 0.5) * series.grid - halfWidth,
          (y + 0.5) * series.grid - halfHeight), 'Peg ${parts.length}'));
      }
    }
    return b.label(b.unionAll(parts), "Cap");
  }

  function recordBracket(b:DocumentBuilder):Feature {
    final t = thickness();
    final halfSpan = (units * series.grid - 2) / 2;
    final leg = series.grid;
    final middle = leg * 0.55;
    final parts:Array<Feature> = [
      b.label(b.boxBetween(-halfSpan, halfSpan, 0, t, -middle, leg - middle), "Leg"),
      b.label(b.boxBetween(-halfSpan, halfSpan, 0, leg, -middle - t, -middle + 0.1), "Cross leg")
    ];
    // Keys run in the slots, leaving space for the nut's neck at each screw centre.
    final keyHalf = (series.opening - 0.4) / 2;
    final keyDepth = series.lip * 0.7;
    final relief = series.undercut / 2 + 0.3;
    final radius = SocketHeadCapScrew.catalog().get(thread).clearanceMedium / 2;
    final holes:Array<Feature> = [];
    for (i in 0...units) {
      final x = (i - (units - 1) / 2) * series.grid;
      for (span in [[-middle + 1, -relief], [relief, leg - middle - 1]])
        parts.push(b.label(b.boxBetween(x - keyHalf, x + keyHalf, -keyDepth, 0.1, span[0], span[1]), "Key"));
      for (span in [[1.0, middle - relief], [middle + relief, leg - 1]]) {
        parts.push(b.label(b.boxBetween(x - keyHalf, x + keyHalf, span[0], span[1], -middle - t - keyDepth,
          -middle - t + 0.1), "Cross key"));
      }
      holes.push(b.label(b.cylinderAlong(Vector(x, 0, 0), Vector.Y(), radius, -series.lip - 1, t + 1),
        'Screw ${i + 1}'));
      holes.push(b.label(b.cylinderZ(radius, -middle - t - 1, -middle + 1, x, middle), 'Cross screw ${i + 1}'));
    }
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Bracket"), holes), "Screw holes");
  }

  public static function nutType():ComponentType {
    return nutRecipe.get(() -> ComponentType("machinekit.extrusion.slot-nut", [
      ComponentRecipeSupport.choice("series", ExtrusionCatalog.seriesIds(), "I5"),
      ComponentRecipeSupport.choice("thread", ["M3", "M4", "M5", "M6", "M8"], "M4")
    ], v -> nut(v.token("series"), v.token("thread")), true));
  }

  public static function bracketType():ComponentType {
    return bracketRecipe.get(() -> ComponentType("machinekit.extrusion.angle-bracket", [
      ComponentRecipeSupport.choice("series", ExtrusionCatalog.seriesIds(), "I5"),
      ComponentRecipeSupport.choice("width", ["1", "2"], "1")
    ], v -> bracket(v.token("series"), Int.parse(v.token("width").trim()).unwrapOr(0)), true));
  }

  public static function capType():ComponentType {
    return capRecipe.get(() -> ComponentType("machinekit.extrusion.end-cap", [
      ComponentRecipeSupport.catalog("profile", ExtrusionCatalog.catalog(), "I5-1x1")
    ], v -> cap(v.token("profile")), true));
  }

  override public function componentType():Null<ComponentType> return switch kind {
    case "nut": nutType();
    case "bracket": bracketType();
    default: capType();
  };

  override public function values():ComponentValues {
    final values = ComponentValues().setToken("material", materialSpec());
    return switch kind {
      case "nut": values.setToken("series", series.id).setToken("thread", thread);
      case "bracket": values.setToken("series", series.id).setToken("width", '$units');
      default: values.setToken("profile", profile);
    };
  }
}
