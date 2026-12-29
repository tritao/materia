package materia.machine.welding;

import materia.machine.welding.WeldSeam.SeamFrame;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.SceneArtifactWelding.SceneArtifactWeldPass;
import materia.process.SceneArtifactWelding.SceneArtifactWeldProcess;
import materia.process.WeldingArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactTorchPose;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;

/** The wire a recipe is made for: what the feeder in the CAD declares (its `WireFeed` capability). */
typedef RecipeWire = {
  var diameterMm:Float;
  /** Fraction of the melted wire that reaches the weld. */
  var depositionEfficiency:Float;
  /** The feeder's top wire speed, in metres per minute. */
  var maxSpeedMPerMin:Float;
}

/** A pass's settings and tip offset along the CAD face normals, in millimetres. */
typedef WeldingPassRecipe = {
  var name:String;
  var recipe:WeldingRecipe;
  var faceA:Float;
  var faceB:Float;
  var weaveAmplitude:Float;
  /** Cycles per millimetre of seam progress. */
  var weaveFrequency:Float;
  var edgeDwell:Float;
  var interpassDwell:Float;
}

/** Arc start/crater dwells, burnback time (seconds) and approach distance (mm) for `WeldingRecipe`. */
typedef WeldingRecipeTiming = {
  startDwell:Float,
  craterDwell:Float,
  burnback:Float,
  approach:Float
}

/**
 * How a weld is run, derived from the seam and the wire: the settings of a MIG fillet in solid steel wire that lay a leg
 * of the size the weldment asks for. Nothing in it is a seam's geometry; that comes from the CAD (`WeldSeam`). The
 * recipe is the generator's inverse of what the simulated welder does: it picks a wire speed for the leg, the voltage
 * that goes with it, and the travel speed at which that wire speed deposits the cross-section of an equal-leg fillet,
 * `area = leg² / 2`. It assumes the wire's deposition efficiency, which the CAD gives with the wire. The leg the weld then
 * reaches is measured, not derived: the player compares the bead the welder laid with the leg asked for, so a wrong
 * efficiency, a wire that is not the one assumed, or a torch that does not hold the speed shows as a leg that is off.
 *
 * - The wire speed grows with the leg (`1.5 · leg + 0.5` metres per minute, clamped), and must be one the feeder can
 *   feed: a leg that needs more is refused.
 * - The voltage follows the wire speed on a synergic line, `15 + 1.1 · wire speed` volts, rounded to half a volt.
 * - The travel speed is `wire speed · wire area · efficiency / area`.
 */
class WeldingRecipe {
  public static inline final MAX_LEG:Float = 12;
  /** Wire speed, metres per minute. */
  public final wireSpeed:Float;
  /** Voltage setpoint, volts. */
  public final voltage:Float;
  /** Travel speed along the seam, millimetres per second. */
  public final travelSpeed:Float;
  /** The leg this recipe is for, millimetres. */
  public final legSize:Float;
  /** Seconds the torch stays at the start with the arc up before travelling. */
  public final startDwell:Float;
  /** Seconds it stays at the end with the arc up, filling the crater. */
  public final craterDwell:Float;
  /** Seconds the arc burns back, the wire stopped, before it is switched off. */
  public final burnback:Float;
  /** Distance the torch comes in from, along the wire, millimetres. */
  public final approach:Float;

  public function new(wireSpeed:Float,
      voltage:Float,
      travelSpeed:Float,
      legSize:Float,
      timing:WeldingRecipeTiming) {
    final startDwell = timing.startDwell;
    final craterDwell = timing.craterDwell;
    final burnback = timing.burnback;
    final approach = timing.approach;
    if (!(wireSpeed > 0) || !(voltage > 0) || !(travelSpeed > 0)
      || !(legSize > 0) || !(startDwell >= 0) || !(craterDwell >= 0) || !(burnback >= 0.05) || !(approach
      > 0)) {
      throw "A welding recipe needs a positive wire speed, voltage, travel speed, leg and approach, dwells of zero or more, and a burnback of at least 0.05 s";
    }
    this.wireSpeed = wireSpeed;
    this.voltage = voltage;
    this.travelSpeed = travelSpeed;
    this.legSize = legSize;
    this.startDwell = startDwell;
    this.craterDwell = craterDwell;
    this.burnback = burnback;
    this.approach = approach;
  }

  /** The recipe for a fillet of `leg` millimetres in `wire`. */
  public static function fillet(leg:Float, wire:RecipeWire):WeldingRecipe {
    if (!(leg >= 2 && leg <= 8)) throw 'A single-pass fillet recipe covers legs of 2 to 8 mm, not $leg';
    if (wire == null || !(wire.diameterMm > 0)
      || !(wire.depositionEfficiency > 0 && wire.depositionEfficiency <= 1) || !(wire.maxSpeedMPerMin
      > 0)) {
      throw "A recipe needs the wire: its diameter, deposition efficiency and the feeder's top speed";
    }
    final speed = Math.min(16.0, Math.max(3.0, 1.5 * leg + 0.5));
    if (speed > wire.maxSpeedMPerMin)
      throw 'A ${leg} mm fillet needs ${speed} m/min of wire, past the feeder\'s top speed of ${wire.maxSpeedMPerMin} m/min';
    final voltage = Math.fround((15.0 + 1.1 * speed) * 2) / 2;
    final wireArea = Math.PI * wire.diameterMm * wire.diameterMm / 4.0;
    final feed = speed * 1000.0 / 60.0;
    final area = leg * leg / 2.0;
    return WeldingRecipe(speed,
      voltage,
      feed * wireArea * wire.depositionEfficiency / area,
      leg,
      {startDwell: 0.15, craterDwell: 0.15, burnback: 0.1, approach: 40});
  }

  /** Equal-leg fillet area is conserved across root, fill and cap; offsets target the previous bead's surface. */
  public static function passes(leg:Float, wire:RecipeWire, interpassDwell:Float = 0):Array<WeldingPassRecipe> {
    if (!(leg >= 2 && leg <= MAX_LEG)) throw 'A fillet recipe covers legs of 2 to $MAX_LEG mm, not $leg';
    if (!(interpassDwell >= 0 && interpassDwell <= 10)) throw "Interpass dwell must be between 0 and 10 seconds";
    final fractions = leg <= 8 ? [1.0] : [0.25, 0.375, 0.375];
    final result:Array<WeldingPassRecipe> = [];
    var deposited = 0.0;
    for (index in 0...fractions.length) {
      final passLeg = leg * Math.sqrt(fractions[index]);
      final recipe = fillet(passLeg, wire);
      final basePass = singlePass(recipe);
      final previousLeg = leg * Math.sqrt(deposited);
      // A fillet's exposed face joins the two leg endpoints. Shift toward alternate faces on fill and cap.
      final name = fractions.length == 1 ? "single" : ["root", "fill", "cap"][index];
      final faceA = if (index > 0) previousLeg * (if (index == 1) 0.65 else 0.35) else basePass.faceA;
      final faceB = index > 0 ? previousLeg - faceA : basePass.faceB;
      final dwell = index > 0 ? interpassDwell : basePass.interpassDwell;
      result.push({
        name: name,
        recipe: basePass.recipe,
        faceA: faceA,
        faceB: faceB,
        weaveAmplitude: basePass.weaveAmplitude,
        weaveFrequency: basePass.weaveFrequency,
        edgeDwell: basePass.edgeDwell,
        interpassDwell: dwell
      });
      deposited += fractions[index];
    }
    return result;
  }

  static function singlePass(recipe:WeldingRecipe):WeldingPassRecipe {
    final leg = recipe.legSize;
    final woven = leg > 6;
    return {
      name: "single",
      recipe: recipe,
      faceA: woven ? leg * 0.25 : 0.0,
      faceB: woven ? leg * 0.25 : 0.0,
      weaveAmplitude: woven ? leg * 0.2 : 0.0,
      weaveFrequency: woven ? 0.1 : 0.0,
      edgeDwell: woven ? 0.05 : 0.0,
      interpassDwell: 0.0
    };
  }

  static function savedPass(pass:WeldingPassRecipe):SceneArtifactWeldPass {
    final recipe = pass.recipe;
    final process:SceneArtifactWeldProcess = {
      wireSpeed: recipe.wireSpeed,
      voltage: recipe.voltage,
      travelSpeed: recipe.travelSpeed * 0.001,
      approach: recipe.approach * 0.001,
      startDwell: recipe.startDwell,
      craterDwell: recipe.craterDwell,
      burnback: recipe.burnback
    };
    return pass.weaveAmplitude > 0 ? {
      name: pass.name,
      offset: [pass.faceA * 0.001, pass.faceB * 0.001],
      interpassDwell: pass.interpassDwell,
      process: process,
      weave: {
        pattern: "sine",
        amplitude: pass.weaveAmplitude * 0.001,
        cyclesPerMetre: pass.weaveFrequency * 1000,
        edgeDwell: pass.edgeDwell
      }
    } : {
      name: pass.name,
      offset: [pass.faceA * 0.001, pass.faceB * 0.001],
      interpassDwell: pass.interpassDwell,
      process: process
    };
  }

  /** Generate the shared CAD path once, then attach the area-conserving pass schedule. */
  public static function passStep(leg:Float,
      wire:RecipeWire,
      seams:Array<WeldSeam>,
      frame:String,
      metal:String,
      metresPerUnit:Float,
      interpassDwell:Float = 0):SceneArtifactMissionStep {
    final schedule = passes(leg, wire, interpassDwell);
    final step = schedule[0].recipe.step(seams, frame, metal, metresPerUnit);
    final weld = WeldingArtifact.weld(step);
    if (weld == null) throw "A recipe produced no weld";
    return {
      kind: step.kind,
      configuration: step.configuration,
      pose: step.pose,
      at: step.at,
      yaw: step.yaw,
      toolYaw: step.toolYaw,
      grasp: step.grasp,
      joints: step.joints,
      contactWork: step.contactWork,
      signal: step.signal,
      waitFor: step.waitFor,
      poses: step.poses,
      timeoutSeconds: step.timeoutSeconds,
      approachDistance: step.approachDistance,
      tool: step.tool,
      targetToolId: step.targetToolId,
      look: step.look,
      toolRotation: step.toolRotation,
      approachAxis: step.approachAxis,
      extensions: SceneArtifactExtensions.put(step.extensions, WeldingArtifact.weldExtension({
        frame: weld.frame,
        trackingSensor: weld.trackingSensor,
        metal: weld.metal,
        path: weld.path,
        legSize: leg * 0.001,
        passes: [for (pass in schedule) savedPass(pass)]
      }))
    };
  }

  /**
   * The mission step that welds `seams` as one weld, run in order, each starting where the one before ends (a straight
   * seam is one, a chain of the sides of a tube several; see `WeldSeams.chains`). The seams are in the millimetre frame of
   * the occurrence `frame`, the workpiece's reference member, and the step's path is relative to it, so a player finds
   * the workpiece where it stands. Lengths in the step are metres, whatever the scene's unit (`metresPerUnit`). The weld
   * metal is carried by the occurrence `metal`.
   */
  public function step(seams:Array<WeldSeam>,
      frame:String, metal:String, metresPerUnit:Float):SceneArtifactMissionStep {
    if (seams == null || seams.length == 0) throw "A weld needs a seam";
    function pose(seamFrame:SeamFrame):SceneArtifactTorchPose {
      final tip = seamFrame.toAssemblyFrame();
      return {
        position: [tip.x * metresPerUnit, tip.y * metresPerUnit, tip.z * metresPerUnit],
        rotation: [tip.qx, tip.qy, tip.qz, tip.qw]
      };
    }
    function direction(v:materia.cad.modeling.Vector):Array<Float> return [v.x, v.y, v.z];
    for (index in 1...seams.length) {
      if (seams[index].start.subtract(seams[index - 1].stop).length() > WeldSeams.TOUCH)
        throw 'Seam "${seams[index].name()}" does not start where "${seams[index - 1].name()}" ends: weld them as separate steps';
    }
    final millimetre = 0.001;
    final seam:SceneArtifactWeld = {frame: frame, metal: metal,
      path: [for (seam in seams) {kind: "line", seam: seam.name(), faces: [
        {member: seam.a.member, face: seam.a.face},
        {member: seam.b.member, face: seam.b.face}
      ], joint: switch seam.joint {
        case Fillet:
          "fillet";
        case Lap:
          "lap";
        case Butt:
          "butt";
        case Corner:
          "corner";
      }, start: pose(seam.frameAtParameter(0.0)), stop: pose(seam.frameAtParameter(1.0)), normals: [
        direction(seam.normalA),
        direction(seam.normalB)
      ]}], legSize: legSize * millimetre, passes: [savedPass(singlePass(this))]};
    return {kind: "weld", extensions: [WeldingArtifact.weldExtension(seam)]};
  }
}
