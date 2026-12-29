package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.component.Blueprint.BlueprintPose;
import materia.project.authoring.ComponentAssembly.AssemblyPatternOptions;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

/** Which kind of `pattern` block an open `BlueprintPatternDraft` will author. */
enum PatternKindOption {
  Linear;
  Circular;
  Mirror;
}

/** One instance a pattern would add, posed in assembly coordinates (mm). */
typedef PatternGhost = {
  /** The occurrence ID the committed pattern gives this instance. */
  final id:String;
  /** Places the source's geometry. A mirrored basis is left-handed, which `transform` alone cannot carry. */
  final pose:BlueprintPose;
  final transform:Transform3;
}

/**
 * Interactive Linear / Circular / Mirror pattern of one selected occurrence. Every change only moves preview poses;
 * nothing is compiled or written until `confirm`, which adds one `pattern` block as a single undo step.
 */
class BlueprintPatternDraft implements std.Observable implements ViewportToolHandle {
  public static inline final ID:String = "materia.sim.blueprint-pattern";
  static final SCENE_KEY = ExtensionKey<BlueprintPatternDraft>("materia.sim.blueprint-pattern-draft",
    raw -> raw as? BlueprintPatternDraft);
  public static final KINDS:ReadonlyArray<PatternKindOption> = [Linear, Circular, Mirror];
  public static final AXES:ReadonlyArray<String> = ["X", "Y", "Z"];
  /** Instances one pattern may preview, so that a mistyped count cannot stall the viewport. */
  public static inline final MAX_INSTANCES:Int = 500;

  public final sourceId:String;
  public private(set) var kind:PatternKindOption = Linear;
  public private(set) var count:Int = 3;
  public private(set) var spacingMm:Float;
  /** Instances along the second direction; 1 leaves a single row. */
  public private(set) var count2:Int = 1;
  public private(set) var spacing2Mm:Float;
  public private(set) var circularCount:Int = 4;
  public private(set) var totalAngleDeg:Float = 360.0;
  /** Turn from one instance to the next; null spreads the instances over `totalAngleDeg`. */
  public private(set) var angleStepDeg:Null<Float> = null;
  public private(set) var rotateInstances:Bool = true;
  public private(set) var centerMm:Array<Float>;
  public private(set) var linearAxis:String = "X";
  public private(set) var circularAxis:String = "Z";
  public private(set) var mirrorAxis:String = "X";
  /** Distance of the mirror plane from the assembly origin along its normal. */
  public private(set) var planeOffsetMm:Float;
  public private(set) var message:String = "";
  /** Prompt of the copy gesture driving this draft; any other edit clears it. */
  public private(set) var cue:String = "";
  public private(set) var revision:Int = 0;

  function new(public final blueprint:BlueprintAssemblySession, final scene:SceneSurface,
      source:ResolvedOccurrence) {
    sourceId = source.id;
    // Start clear of the source, so that the first preview never lies on top of it.
    final size = sourceSize(blueprint, source.id);
    spacingMm = clearSpacing(size[0]);
    spacing2Mm = clearSpacing(size[1]);
    final pose = source.pose;
    centerMm = clearCenter(pose, spacingMm);
    planeOffsetMm = Math.abs(pose.ox) > 1.0 ? 0.0 : pose.ox + spacingMm;
  }

  /** The assembly origin, or a point beside a source that stands on the origin's Z axis. */
  static function clearCenter(pose:BlueprintPose, spacing:Float):Array<Float> {
    final reach = Math.sqrt(pose.ox * pose.ox + pose.oy * pose.oy);
    return reach > 1.0 ? [0.0, 0.0, 0.0] : [pose.ox - 2.0 * spacing, pose.oy, pose.oz];
  }

  /** The centre (mm) a new circular pattern of `source` turns about. */
  public static function defaultCenter(blueprint:BlueprintAssemblySession, source:ResolvedOccurrence):Array<Float>
    return clearCenter(source.pose, clearSpacing(sourceSize(blueprint, source.id)[0]));

  static function clearSpacing(size:Float):Float return Math.max(10.0, Math.ceil(size * 1.5));

  static function sourceSize(blueprint:BlueprintAssemblySession, id:String):Array<Float> {
    final compiled = blueprint.compiled(id);
    if (compiled == null) return [50.0, 50.0];
    final bounds = compiled.part.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return [high.get_x() - low.get_x(), high.get_y() - low.get_y()];
  }

  /** The open draft of `blueprint` on `scene`, or null once its document or source occurrence is gone. */
  public static function active(scene:SceneSurface, blueprint:BlueprintAssemblySession):Null<BlueprintPatternDraft> {
    final draft = scene.extensions.get(SCENE_KEY);
    if (draft == null || draft.blueprint != blueprint || blueprint.closed || draft.source() == null) return null;
    return draft;
  }

  /** The selected occurrence a new pattern would copy, or why there is none. */
  public static function patternSource(scene:SceneSurface,
      blueprint:BlueprintAssemblySession):Result<ResolvedOccurrence, String> {
    return occurrenceSource(blueprint, BlueprintScene.targetId(blueprint, scene.selectedId));
  }

  /** The occurrence `id` as the source of a new pattern, or why it cannot be one. */
  public static function occurrenceSource(blueprint:BlueprintAssemblySession,
      id:Null<String>):Result<ResolvedOccurrence, String> {
    final occurrence = id == null ? null : blueprint.evaluated()?.occurrence(id);
    if (occurrence == null) return Err("Select a component to pattern");
    if (occurrence.isPatternInstance) return Err("Pattern the original component, not one of its copies");
    return Ok(occurrence);
  }

  /**
   * Open a draft on `occurrenceId`, or on the selected occurrence, putting away whichever other tool was out. A draft
   * that `owner` opened to show its own work belongs to that tool, which stays out.
   */
  public static function begin(scene:SceneSurface, blueprint:BlueprintAssemblySession,
      ?occurrenceId:String, ?owner:ViewportToolHandle):Result<BlueprintPatternDraft, String> {
    if (blueprint.closed) return Err("The assembly is closed");
    final source = try (occurrenceId == null ? patternSource(scene, blueprint)
      : occurrenceSource(blueprint, occurrenceId));
    final draft = BlueprintPatternDraft(blueprint, scene, source);
    blueprint.bindViewportTools(scene).activate(owner ?? draft);
    scene.extensions.set(SCENE_KEY, draft);
    return Ok(draft);
  }

  /** Discard the open draft without touching the assembly. */
  public static function cancel(scene:SceneSurface):Bool return scene.extensions.remove(SCENE_KEY);

  /** Write the pattern as one undo step and close the draft; a refused edit keeps it open and says why. */
  public static function confirm(scene:SceneSurface, blueprint:BlueprintAssemblySession):Result<String, String> {
    final draft = active(scene, blueprint);
    if (draft == null) return Err("No pattern to confirm");
    return switch draft.commit() {
      case Ok(id):
        _ = cancel(scene);
        Ok(id);
      case Err(reason): Err(reason);
    };
  }

  public function id():String return ID;

  public function isActive():Bool return active(scene, blueprint) == this;

  /** A pattern that is refused stays open and says why. */
  public function deactivate(commit:Bool):Void {
    if (commit) _ = confirm(scene, blueprint);
    else _ = cancel(scene);
  }

  public function statusSummary():Null<String> return message == "" && cue != "" ? cue : summary();

  function source():Null<ResolvedOccurrence> return blueprint.evaluated()?.occurrence(sourceId);

  function changed():Bool {
    message = "";
    cue = "";
    revision++;
    return true;
  }

  function refuse(reason:String):Bool {
    message = reason;
    revision++;
    return false;
  }

  public function setCue(text:String):Void cue = text;

  public static function kindLabel(kind:PatternKindOption):String return switch kind {
    case Linear: "Linear";
    case Circular: "Circular";
    case Mirror: "Mirror";
  };

  /** The `kind` token the `pattern` block stores. */
  public static function kindValue(kind:PatternKindOption):String return kindLabel(kind).toLowerCase();

  static function axisVector(axis:String):Array<Float> return switch axis {
    case "Y": [0.0, 1.0, 0.0];
    case "Z": [0.0, 0.0, 1.0];
    default: [1.0, 0.0, 0.0];
  };

  public function setKind(next:PatternKindOption):Void {
    kind = next;
    _ = changed();
  }

  /** The axis of the current kind: row direction, rotation axis or mirror-plane normal. */
  public function axis():String return switch kind {
    case Linear: linearAxis;
    case Circular: circularAxis;
    case Mirror: mirrorAxis;
  };

  public function setAxis(value:String):Bool {
    if (!AXES.contains(value)) return refuse('Unknown axis "$value"');
    switch kind {
      case Linear: linearAxis = value;
      case Circular: circularAxis = value;
      case Mirror: mirrorAxis = value;
    }
    return changed();
  }

  /** The second row direction of a grid: the next axis round from the first. */
  public function secondAxis():String return switch linearAxis {
    case "X": "Y";
    case "Y": "Z";
    default: "X";
  };

  public function activeCount():Int return switch kind {
    case Linear: count;
    case Circular: circularCount;
    case Mirror: 2;
  };

  public function setCount(value:Int):Bool {
    if (kind == Mirror) return false;
    if (value < 2) return refuse("A pattern needs at least 2 instances");
    if (value * (kind == Linear ? count2 : 1) > MAX_INSTANCES) return refuse('At most $MAX_INSTANCES instances');
    if (kind == Linear) count = value;
    else circularCount = value;
    return changed();
  }

  public function setSecondCount(value:Int):Bool {
    if (value < 1) return refuse("A grid needs at least 1 row");
    if (value * count > MAX_INSTANCES) return refuse('At most $MAX_INSTANCES instances');
    count2 = value;
    return changed();
  }

  public function setSpacing(mm:Float):Bool {
    if (!Math.isFinite(mm) || Math.abs(mm) < 1e-6) return refuse("Spacing cannot be zero");
    spacingMm = mm;
    return changed();
  }

  public function setSecondSpacing(mm:Float):Bool {
    if (!Math.isFinite(mm) || Math.abs(mm) < 1e-6) return refuse("Row spacing cannot be zero");
    spacing2Mm = mm;
    return changed();
  }

  public function setTotalAngle(degrees:Float):Bool {
    if (!Math.isFinite(degrees) || Math.abs(degrees) < 1e-6 || Math.abs(degrees) > 360.0 + 1e-6) {
      return refuse("The pattern angle must be up to 360° and not zero");
    }
    totalAngleDeg = degrees;
    angleStepDeg = null;
    return changed();
  }

  /** Turn each instance by `degrees` from the one before, instead of spreading them over a total angle. */
  public function setAngleStep(degrees:Float):Bool {
    if (!Math.isFinite(degrees) || Math.abs(degrees) < 1e-6 || Math.abs(degrees) > 360.0 + 1e-6) {
      return refuse("The angle between instances must be up to 360° and not zero");
    }
    angleStepDeg = degrees;
    return changed();
  }

  public function setRotateInstances(value:Bool):Void {
    rotateInstances = value;
    _ = changed();
  }

  public function setCenter(x:Float, y:Float, z:Float):Bool {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return refuse("The centre must be finite");
    centerMm = [x, y, z];
    return changed();
  }

  public function setPlaneOffset(mm:Float):Bool {
    if (!Math.isFinite(mm)) return refuse("The mirror plane must be finite");
    planeOffsetMm = mm;
    return changed();
  }

  /** Parse a typed number and hand it to `apply`; text that is no number is refused and changes nothing. */
  public function setNumber(text:String, apply:(Float) -> Bool):Bool return switch Float.parse(text.trim()) {
    case Ok(value) if (Math.isFinite(value)): apply(value);
    default: refuse("Enter a number");
  };

  /** Parse a typed `x, y, z` centre in mm. */
  public function setCenterText(text:String):Bool {
    final values:Array<Float> = [];
    for (item in text.split(",")) {
      switch Float.parse(item.trim()) {
        case Ok(value) if (Math.isFinite(value)): values.push(value);
        default: return refuse("Enter the centre as x, y, z");
      }
    }
    return values.length == 3 ? setCenter(values[0], values[1], values[2]) : refuse("Enter the centre as x, y, z");
  }

  public function centerText():String return centerMm.map(value -> '${value.roundTo(2)}').join(", ");

  /** What `addPattern` receives for the current kind. */
  public function options():AssemblyPatternOptions return switch kind {
    case Linear if (count2 > 1): {
      count: count,
      spacingMm: spacingMm,
      axis: axisVector(linearAxis),
      count2: count2,
      spacing2Mm: spacing2Mm,
      axis2: axisVector(secondAxis())
    };
    case Linear: {count: count, spacingMm: spacingMm, axis: axisVector(linearAxis)};
    case Circular if (angleStepDeg != null): {
      count: circularCount,
      centerMm: centerMm.copy(),
      axis: axisVector(circularAxis),
      angleStepDeg: angleStepDeg,
      rotateInstances: rotateInstances
    };
    case Circular: {
      count: circularCount,
      centerMm: centerMm.copy(),
      axis: axisVector(circularAxis),
      totalAngleDeg: totalAngleDeg,
      rotateInstances: rotateInstances
    };
    case Mirror: {
      planeOriginMm: axisVector(mirrorAxis).map(value -> value * planeOffsetMm),
      planeNormal: axisVector(mirrorAxis)
    };
  };

  /** Every instance the pattern would add, posed as the assembly evaluator will pose it. */
  public function ghosts():Array<PatternGhost> {
    final occurrence = source();
    if (occurrence == null) return [];
    final base = occurrence.pose;
    final result:Array<PatternGhost> = [];
    function add(suffix:String, pose:BlueprintPose):Void
      result.push({id: '$sourceId#$suffix', pose: pose, transform: pose.toTransform3()});
    switch kind {
      case Linear:
        final first = axisVector(linearAxis);
        final second = axisVector(secondAxis());
        for (j in 0...count2) {
          for (i in 0...count) {
            if (i == 0 && j == 0) continue;
            final a = spacingMm * i;
            final b = spacing2Mm * j;
            add('${j * count + i}', BlueprintPose.translate(first[0] * a + second[0] * b, first[1] * a + second[1] * b,
              first[2] * a + second[2] * b).compose(base));
          }
        }
      case Circular:
        final about = axisVector(circularAxis);
        // A full turn closes on the source; an arc ends on its last instance.
        final full = Math.abs(Math.abs(totalAngleDeg) - 360.0) < 1e-6;
        final gaps = full ? circularCount : circularCount - 1;
        final step = angleStepDeg ?? totalAngleDeg / gaps;
        for (i in 1...circularCount) {
          final turn = BlueprintPose.rotationAroundAxisDeg(centerMm[0], centerMm[1], centerMm[2], about[0], about[1],
            about[2], step * i);
          final at = turn.transformPoint(base.ox, base.oy, base.oz);
          add('$i', rotateInstances ? turn.compose(base) : BlueprintPose(at.x, at.y, at.z, base.xx, base.xy, base.xz,
            base.yx, base.yy, base.yz, base.zx, base.zy, base.zz));
        }
      case Mirror:
        final normal = axisVector(mirrorAxis);
        function reflect(x:Float, y:Float, z:Float, offset:Float):{x:Float, y:Float, z:Float} {
          final twice = 2.0 * (x * normal[0] + y * normal[1] + z * normal[2] - offset);
          return {x: x - twice * normal[0], y: y - twice * normal[1], z: z - twice * normal[2]};
        }
        final at = reflect(base.ox, base.oy, base.oz, planeOffsetMm);
        final x = reflect(base.xx, base.xy, base.xz, 0.0);
        final y = reflect(base.yx, base.yy, base.yz, 0.0);
        final z = reflect(base.zx, base.zy, base.zz, 0.0);
        add("mirror", BlueprintPose(at.x, at.y, at.z, x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z));
    }
    return result;
  }

  public function summary():String {
    if (message != "") return message;
    return switch kind {
      case Linear if (count2 > 1): '$count × $count2 along $linearAxis and ${secondAxis()}';
      case Linear: '$count along $linearAxis';
      case Circular if (angleStepDeg != null):
        '$circularCount every ${angleStepDeg.roundTo(2)}° about $circularAxis';
      case Circular: '$circularCount over ${totalAngleDeg.roundTo(2)}° about $circularAxis';
      case Mirror: 'Mirror across $mirrorAxis = ${planeOffsetMm.roundTo(2)} mm';
    };
  }

  function commit():Result<String, String> {
    final result = blueprint.addPattern(kindValue(kind), sourceId, options());
    if (result is Err(reason)) _ = refuse(reason);
    return result;
  }
}
