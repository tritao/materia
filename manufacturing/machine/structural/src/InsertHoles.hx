package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertHole;
import materia.machine.design.DesignInterfaces;
import materia.machine.design.ThreadedHolePolicy.ThreadedHoleChoice;
import materia.project.JsonText;

/** Recipe patterns regenerate the authoritative DesignInterfaces facet. */
class InsertHoles {
  public static function threadRecord(spec:materia.cad.threads.ThreadSpec):InsertThread {
    return {designation: spec.designation, majorDiameter: spec.majorDiameter, pitch: spec.pitch,
      starts: spec.starts, internal: spec.internal, toleranceClass: spec.toleranceClass, hand: switch spec.hand {
        case RightHand:
          Right;
        case LeftHand:
          Left;
      }, profile: switch spec.profile {
      case Metric:
        InsertThreadProfile.Metric;
      case Trapezoidal:
        InsertThreadProfile.Trapezoidal;
      case Acme:
        InsertThreadProfile.Acme;
      case Ball:
        InsertThreadProfile.Ball;
    }
    };
  }

  public static function threadSpec(record:InsertThread):materia.cad.threads.ThreadSpec {
    return materia.cad.threads.ThreadSpec(record.designation,
      record.majorDiameter, record.pitch, {starts: record.starts,
      hand: record.hand == Right
      ? materia.project.ThreadSpecData.ThreadHand.RightHand : materia.project.ThreadSpecData.ThreadHand.LeftHand,
      internal: record.internal,
      toleranceClass: record.toleranceClass,
      profile: switch record.profile {
        case Metric:
          materia.project.ThreadSpecData.ThreadProfile.Metric;
        case Trapezoidal:
          materia.project.ThreadSpecData.ThreadProfile.Trapezoidal;
        case Acme:
          materia.project.ThreadSpecData.ThreadProfile.Acme;
        case Ball:
          materia.project.ThreadSpecData.ThreadProfile.Ball;
        default:
          throw "Invalid insert thread profile";
      }
    });
  }

  public static function metricThread(thread:materia.cad.threads.ThreadSpec):ThreadedHoleChoice {
    final spec = materia.machine.standard.SocketHeadCapScrew.catalog().get(thread.designation);
    if (!thread.internal
      || thread.pitch != spec.pitch) {
      throw "Insert hole choice requires a catalogue internal coarse metric thread";
    }
    // ISO 273, medium series; use the shared catalogue machining dimensions.
    return {thread: thread, tapDrill: spec.tapDrill, clearanceDiameter: spec.clearanceMedium};
  }

  public static function tappedThrough(choice:ThreadedHoleChoice, depth:Float):String {
    final holes = records(through(choice.tapDrill, depth, choice.thread));
    final first = holes[0];
    holes[0] = {
      id: first.id,
      frame: first.frame,
      diameter: first.diameter,
      depth: first.depth,
      extent: first.extent,
      thread: first.thread,
      tapDrill: first.tapDrill,
      threadDepth: first.threadDepth,
      clearanceDiameter: choice.clearanceDiameter,
      counterbore: first.counterbore,
      relief: first.relief,
      limits: first.limits
    };
    return fromNeutral(holes);
  }

  /** Flat-bottom blind bore (flat-bottom drill or end mill), followed by tapping.
   * Cylindrical depth includes the tip gap and bottoming-tap runout; back wall is
   * checked against the actual insert thickness before a recipe is emitted. */
  public static function tappedBlind(choice:ThreadedHoleChoice,
      thickness:Float,
      material:materia.casting.InsertMaterial = C45Bright):String {
    final limits = materia.machine.design.ThreadedHolePolicy.resolve(choice.thread, material);
    final depth = thickness - limits.minBack;
    final usable = depth - choice.thread.pitch * materia.machine.design.ThreadedHolePolicy.TAP_RUNOUT_PITCHES;
    if (usable < limits.minEngagement
      + limits.minTipGap) {
      throw "Blind insert thread needs thicker stock: " + choice.thread.designation;
    }
    final holes = records(tappedThrough(choice, thickness));
    final first = holes[0];
    holes[0] = {
      id: first.id,
      frame: first.frame,
      diameter: first.diameter,
      depth: depth,
      extent: Blind,
      thread: first.thread,
      tapDrill: first.tapDrill,
      threadDepth: usable,
      clearanceDiameter: first.clearanceDiameter,
      counterbore: first.counterbore,
      relief: first.relief,
      limits: materia.machine.design.ThreadedHolePolicy.neutral(limits)
    };
    return fromNeutral(holes);
  }

  public static function through(diameter:Float, depth:Float, ?thread:materia.cad.threads.ThreadSpec):String {
    if (!Math.isFinite(diameter + depth)
      || diameter <= 0 || depth <= 0) {
      throw "Insert drilling dimensions must be finite and positive";
    }
    return materia.project.CanonicalJson.write({
      version: 5,
      holes: [{
        id: "fixing",
        frame: F.record(F.fromRotationMatrix(0, 0, depth, [1, 0, 0, 0, -1, 0, 0, 0, -1])),
        diameter: diameter,
        depth: depth,
        extent: "through",
        thread: thread == null ? null : threadRecord(thread),
        tapDrill: thread == null ? null : diameter,
        threadDepth: thread == null ? null : depth,
        relief: null,
        clearanceDiameter: thread
          == null
          ? diameter : materia.machine.standard.SocketHeadCapScrew.catalog().get(thread.designation).clearanceMedium,
        counterbore: null,
        limits: thread == null ? materia.machine.design.ThreadedHolePolicy.clearance(diameter)
          : materia.machine.design.ThreadedHolePolicy.neutral(materia.machine.design.ThreadedHolePolicy.resolve(thread,
          C45Bright))
      }]
    });
  }

  public static function fromNeutral(holes:Array<InsertHole>):String return materia.project.CanonicalJson.write({
    version: 5,
    holes: InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue(holes))
  });

  public static function records(text:String):Array<InsertHole> {
    final raw = JsonText.parse(text, "insert hole recipe").asObject();
    if (raw == null || raw.length != 2 || !raw.has("version") || !raw.has("holes"))
      throw "Unsupported insert hole recipe";
    final holes = raw.array("holes");
    if (raw.int("version") != 5 || holes == null) throw "Unsupported insert hole recipe";
    return InsertHoleCodec.snapshot(std.json.JsonValue.List(holes));
  }

  public static function facet(holes:Array<InsertHole>, width:Float, depth:Float, height:Float):DesignInterfaces {
    final rows:Array<HoleInterface> = [];
    for (h in holes) {
      var boreDiameter = h.relief?.diameter ?? h.diameter;
      if (h.counterbore != null) boreDiameter = Math.max(boreDiameter, h.counterbore.diameter);
      if (boreDiameter >= Math.min(width, depth)) throw "Insert hole consumes its seat: " + h.id;
      var thread:Null<BlindThreadInterface> = null;
      final limits = h.limits;
      if (h.thread != null) {
        final tap = h.tapDrill;
        if (tap == null) throw "Threaded insert requires its tap drill";
        thread = {
          spec: threadSpec(h.thread),
          tapDrill: tap,
          usableDepth: InsertHoleCodec.threadDepth(h),
          cylindricalDepth: h.depth,
          point: 0,
          stock: [width, depth, height][materia.casting.InsertHoleGeometry.axis(h)],
          minEngagement: InsertHoleCodec.threadLimits(h).minEngagement,
          minTipGap: InsertHoleCodec.threadLimits(h).minTipGap,
          minBack: limits.minBack
        };
      }
      rows.push({
        insertLimits: limits,
        relief: h.relief,
        insertClearanceDiameter: h.clearanceDiameter,
        id: h.id,
        frame: h.frame,
        radius: h.diameter / 2,
        depth: h.depth,
        minWall: limits.minWall,
        minClearance: limits.minClearance,
        through: h.extent == Through,
        thread: thread,
        counterbore: h.counterbore == null ? null : {
          radius: h.counterbore.diameter / 2,
          depth: h.counterbore.depth,
          bearingDepth: h.counterbore.depth
        },
        approach: null
      });
    }
    return DesignInterfaces(rows, [], []);
  }

  /**
   * `target` (a part `width` x `depth` x `height`, centred in X/Y on its base) cut by `holes` as one labelled step, or
   * `target` itself when there are none.
   */
  public static function recordDrilled(b:materia.cad.parametric.recording.DocumentBuilder,
      target:materia.cad.parametric.Feature,
      holes:Array<InsertHole>,
      width:Float, depth:Float, height:Float):materia.cad.parametric.Feature {
    if (holes.length == 0) return target;
    final drilled = facet(holes, width, depth, height).recordDrilling(b);
    return b.label(b.cutAll(target, drilled.tools, drilled.labels), "Holes");
  }

  public static function copy(facet:DesignInterfaces):Array<InsertHole> {
    return InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue([for (h in facet.holes) {
      id: h.id, limits: h.insertLimits, frame: h.frame, diameter: 2 * h.radius, depth: h.depth,
      extent: h.through == true ? Through : Blind, thread: h.thread == null ? null : threadRecord(h.thread.spec),
      tapDrill: h.thread?.tapDrill,
      threadDepth: h.thread?.usableDepth, relief: h.relief == null ? null : {
        diameter: h.relief.diameter,
        start: h.relief.start
      }, clearanceDiameter: h.insertClearanceDiameter, counterbore: h.counterbore == null ? null : {
        diameter: 2 * h.counterbore.radius,
        depth: h.counterbore.depth
      }
    }]));
  }
}
