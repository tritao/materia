package materia.process;

import materia.project.SceneArtifact.SceneArtifactTorchPose;

/**
 * The welder a `torch` robot tool runs on. `wireSpeedChannel` (metres per minute) and `voltageChannel` (volts)
 * are its analogue setpoints. The weld circuit closes through the occurrences in `groundedWork` (the work
 * clamp's member and what is welded to it); the arc strikes only against them. `maxCurrentA` is the supply's
 * rating, `efficiency` the fraction of the mains power it delivers to the arc, `wireDiameterMm` the wire's
 * diameter and `stickoutMm` the wire's extension past the contact tip. `maxWireSpeedMPerMin` is the feeder's top
 * wire speed and `depositionEfficiency` the fraction of the melted wire that reaches the weld; the weld steps' recipes
 * were made for this wire, and the simulated weld deposits with the same figure.
 */
@:wire typedef SceneArtifactTorch = {
  @:id(1) var wireSpeedChannel:String;
  @:id(2) var voltageChannel:String;
  @:id(3) var groundedWork:Array<String>;
  @:id(4) var maxCurrentA:Float;
  @:id(5) var efficiency:Float;
  @:id(6) var wireDiameterMm:Float;
  @:id(7) var stickoutMm:Float;
  @:id(8) var maxWireSpeedMPerMin:Float;
  @:id(9) var depositionEfficiency:Float;
}

/**
 * A weld to run and how. What is welded is a result of the CAD, never authored: `path` is the seams as the CAD
 * found them, run one after the other as one weld (a straight seam is a path of one segment, the four sides of a
 * tube a path of four), and the rest is what the generator derived from them, so a player needs no CAD to weld
 * them. Lengths are metres, whatever the scene's unit.
 * - `path` is the segments in order, each starting where the one before ends. The torch strikes the arc at the
 *   start of the first, keeps it up along the whole path and ends it at the end of the last. Where one segment's
 *   torch angles differ from the next one's, as at the corner of a tube, the torch turns from one to the other
 *   as it passes the joint. All passes share this CAD path and together deposit the requested leg.
 * - `frame` is the occurrence the path is relative to, the workpiece's reference member: every pose and normal in the
 *   path is in that occurrence's own frame (metres, with its normals turned with it). A player finds the occurrence where it
 *   stands when the step starts and places the path by it, so the weld follows a workpiece that is not where it was
 *   designed. Without a `frame` the path is in the assembly as designed (the form welds took before it existed).
 * - `metal` is the occurrence that carries the weld metal: the part the bead is shown on as the welder lays it.
 * - `legSize` is the leg the weldment asks for.
 * - `passes` give ordered processes, face offsets, weaving and cooling over that path. The generator derives
 *   their deposited areas from the target leg; the measured final leg is checked against that target.
 *
 */
@:wire typedef SceneArtifactWeld = {
  @:id(1) @:optional var frame:String;
  /** Select the CAD-mounted laser profiler for measured alignment and live tracking. */
  @:id(2) @:optional var trackingSensor:String;
  @:id(3) var metal:String;
  @:id(4) var path:Array<SceneArtifactWeldSegment>;
  @:id(5) var legSize:Float;
  @:id(6) var passes:Array<SceneArtifactWeldPass>;
}

/** Ordered passes over the CAD path. Offsets are metres along its two outward face normals. */
@:wire typedef SceneArtifactWeldPass = {
  @:id(1) var name:String;
  @:id(2) var offset:Array<Float>;
  @:id(3) var process:SceneArtifactWeldProcess;
  @:id(4) @:optional var weave:SceneArtifactWeldWeave;
  @:id(5) var interpassDwell:Float;
}

/** Frequency is spatial, so timing changes never change the authored weave. */
@:wire typedef SceneArtifactWeldWeave = {
  @:id(1) var pattern:String;
  @:id(2) var amplitude:Float;
  @:id(3) var cyclesPerMetre:Float;
  @:id(4) var edgeDwell:Float;
}

/** Physical CAD identity is separate from a seam's display name. */
@:wire typedef SceneArtifactWeldFace = {
  @:id(1) var member:String;
  @:id(2) var face:String;
}

/**
 * One primitive of a weld path, the piece of a seam the CAD found. `kind` says what shape it is: only a `line` so far,
 * straight from `start` to `stop` with the torch holding its orientation; an `arc` for a curved seam would add its
 * centre and sweep, and be another kind.
 * - `seam` is its name as the CAD found it (`member:face|member:face`, the two faces the weld metal fills against,
 *   each in the geometry of the occurrence `member`).
 * - `faces` carry the two CAD member/face identities; consumers never parse `seam`.
 * - `joint` is how the members meet; only a `fillet` is deposited so far.
 * - `start` and `stop` are the poses of the wire tip at the two ends: +Z along the wire out of the torch, +X along
 *   the direction of travel as far as it is square to the wire. They carry the work and travel angles.
 * - `normals` are the two faces' outward unit normals, which say where the weld metal sits (the fillet
 *   fills the corner they leave open).
 */
@:wire typedef SceneArtifactWeldSegment = {
  @:id(1) var kind:String;
  @:id(2) var seam:String;
  @:id(3) var faces:Array<SceneArtifactWeldFace>;
  @:id(4) var joint:String;
  @:id(5) var start:SceneArtifactTorchPose;
  @:id(6) var stop:SceneArtifactTorchPose;
  @:id(7) var normals:Array<Array<Float>>;
}

/**
 * How a seam is welded: the wire speed (metres per minute) and voltage (volts) of the arc, the travel
 * speed along the seam (metres per second), and the sequence around it. The torch approaches from `approach`
 * metres out along the wire, strikes the arc at the start and holds until it is established, dwells
 * `startDwell` seconds, travels the seam, dwells `craterDwell` seconds at its end to fill the crater, stops the
 * wire, lets the arc burn back for `burnback` seconds, and retracts.
 */
@:wire typedef SceneArtifactWeldProcess = {
  @:id(1) var wireSpeed:Float;
  @:id(2) var voltage:Float;
  @:id(3) var travelSpeed:Float;
  @:id(4) var approach:Float;
  @:id(5) var startDwell:Float;
  @:id(6) var craterDwell:Float;
  @:id(7) var burnback:Float;
}
