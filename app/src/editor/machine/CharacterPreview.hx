package app.editor.machine;

import animkit.scene.SkinnedModel;
import app.ui.EditorScene;
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import haxeon.animation.ClipPlayer;
import haxeon.animation.rig.HumanBone;
import haxeon.animation.rig.HumanPose;
import haxeon.animation.rig.HumanoidRig;
import humankit.HumanBodyProxy;
import humankit.HumanBodyView;
import humankit.HumanCharacter;
import humankit.HumanDescription;
import humankit.HumanDisplay;
import humankit.HumanGrip;
import humankit.HumanLimb;
import humankit.HumanWalker;
import humankit.action.HumanReachTask;
import humankit.sim.HumanActor;
import nativekit.scene.NodeId;
import nativekit.scene.Transform;
import nativekit.sim.SimSession;
import processkit.session.SessionParticipant;

/**
 * Runtime-only animated glTF character for previewing AnimKit and HumanKit in
 * the editor. It is not part of the document: it walks a circle around the
 * origin and is re-created when the editor replaces its scene. Humanoid rigs
 * become HumanKit characters and can hold a prop in the right hand; other
 * assets play as plain animated models.
 *
 * A humanoid also takes part in the application simulation as a person: its
 * body proxy joins every session as a kinematic actor, and while a session is
 * active the session feeds it on simulation time, one tick ahead of the
 * physics so the actor always has a keyframe to move towards. It stands still
 * while the simulation is paused and walks by the wall clock without one.
 * A humanoid can be drawn as its mesh, its collision capsules, or its skeleton.
 * It walks a route of floor points with HumanWalker, looping round the
 * default circle or idling at the end of a given route. Given a reach
 * target too, it stops at the end of an open route and reaches its right
 * hand for the target with a HumanReachTask, ramping the IK weight in and
 * out (optionally playing a clip such as "interact" while it holds) before
 * releasing.
 */
class CharacterPreview implements SessionParticipant {
  static inline final PATH_RADIUS:Float = 2.5;
  /** Walking speed in body heights per second, a relaxed human pace. */
  static inline final WALK_HEIGHTS_PER_SECOND:Float = 0.75;
  /** Where a held prop is gripped, as a fraction of its length from its origin. */
  static inline final GRIP_FRACTION:Float = 0.4;

  final path:String;
  final clipName:Null<String>;
  final asset:AnimationAsset;
  final rig:Null<HumanoidRig>;
  final prop:Null<AnimationAsset>;
  var human:Null<HumanCharacter> = null;
  var instance:Null<AnimationInstance> = null;
  var player:Null<ClipPlayer> = null;
  var model:Null<SkinnedModel> = null;
  var owner:Null<EditorScene> = null;
  var updatedNodes:Array<NodeId> = [];
  var moving:Bool = false;
  var walkSpeed:Float = 1.0;
  var angle:Float = 0.0;
  /** Floor points a humanoid walks, and whether it loops back to the start. */
  final route:Array<Array<Float>>;
  final loopRoute:Bool;
  var walker:Null<HumanWalker> = null;
  /** A right-hand reach target (model space) once the route arrives, and its clip. */
  final reachTarget:Null<Array<Float>>;
  final reachClip:Null<String>;
  var reachTask:Null<HumanReachTask> = null;
  var lastTime:Float = -1.0;
  /** The humanoid's rest pose and collision proxy, or null for other assets. */
  final restPose:Null<HumanPose>;
  final proxy:Null<HumanBodyProxy>;
  final display:HumanDisplay;
  var view:Null<HumanBodyView> = null;
  var session:Null<SimSession> = null;
  var actor:Null<HumanActor> = null;
  /** Simulation time of the keyframe the character was last fed. */
  var simulationTime:Float = 0.0;

  /**
   * Loads the character, and optionally a prop for its right hand.
   * A null route walks the default circle round the origin. reachTarget, if
   * given, needs an open (non-looping) route: the character reaches its
   * right hand for it once the walk arrives.
   */
  public function new(path:String,
      ?clipName:String,
      ?propPath:String,
      display:HumanDisplay = Mesh,
      ?route:Array<Array<Float>>,
      ?reachTarget:Array<Float>,
      ?reachClip:String) {
    this.path = path;
    this.display = display;
    loopRoute = route == null;
    this.route = route ?? [for (index in 0...48) {
      var turn = index * Math.PI * 2.0 / 48;
      [PATH_RADIUS * Math.cos(turn), PATH_RADIUS * Math.sin(turn)];
    }];
    if (this.route.length < 2) throw "A character route needs at least two points";
    if (reachTarget != null
      && loopRoute) {
      throw "A character reach needs an open route (--character-route or --character-facility-route)";
    }
    this.reachTarget = reachTarget;
    this.reachClip = reachClip;
    this.clipName = clipName;
    asset = AnimationAsset.load(path);
    for (warning in asset.warnings) println('materia: $path: $warning');
    var detected:Null<HumanoidRig> = null;
    try {
      detected = HumanoidRig.detect(asset);
    } catch (_:Exception) {
      println('materia: $path is not a humanoid rig; previewing it as a plain model');
    }
    rig = detected;
    var measuredPose:Null<HumanPose> = null, measuredProxy:Null<HumanBodyProxy> = null;
    if (detected != null) {
      var rest = new AnimationInstance(asset);
      var bounds = rest.bounds();
      walkSpeed = WALK_HEIGHTS_PER_SECOND * Math.max(bounds[5] - bounds[2], 0.1);
      measuredPose = new HumanPose(detected, rest.readJointMatrices());
      rest.dispose();
      measuredProxy = HumanBodyProxy.standard(measuredPose,
        HumanDescription.measure(measuredPose, bounds[5] - bounds[2]));
    }
    restPose = measuredPose;
    proxy = measuredProxy;
    prop = propPath == null ? null : AnimationAsset.load(propPath);
    if (prop != null
      && rig == null) {
      println('materia: --character-hold needs a humanoid character; ignoring $propPath');
    }
    if (reachTarget != null
      && rig == null) {
      println("materia: --character-reach needs a humanoid character; ignoring it");
    }
  }

  /** A humanoid's body joins a new, stopped session where the character stands. */
  public function join(joined:SimSession):Void {
    session = joined;
    simulationTime = 0.0;
    var body = proxy, rest = restPose;
    var character = human;
    if (body == null || rest == null) {
      actor = null;
      return;
    }
    actor = new HumanActor(joined, body, character?.pose ?? rest, rootMatrix());
  }

  public function leave():Void {
    session = null;
    actor = null;
    lastTime = -1.0;
  }

  /** The session rewound to its start: walk again from there. */
  public function beforeReset():Void {}

  public function reset():Void {
    angle = 0.0;
    simulationTime = 0.0;
    var walking = walker;
    walking?.restart(0.0, 0.0, 0.0);
    startWalk();
  }

  /**
   * Runs before each tick of the session: moves the character on by that tick
   * and gives its actor the keyframe for the tick about to complete.
   */
  public function feed():Void {
    var active = session, character = human;
    if (active == null || character == null) return;
    var step = active.fixedTimestep();
    simulationTime = active.simulationTime() + step;
    animate(step);
    var body = actor;
    body?.pushPose(simulationTime, character.pose, rootMatrix());
  }

  /** Shows the character where the session has put it, once per frame. */
  public function present():Void {
    var scene = owner;
    if (scene != null) publish(scene);
  }

  /**
   * Keeps the preview attached to the editor's scene, and walks it by the
   * wall clock while no session is active. A session drives it through feed()
   * and present() instead, so it stands still while the simulation is paused.
   */
  public function advance(scene:EditorScene):Void {
    if (owner != scene) attach(scene);
    if (session != null) return;
    var now = std.time.Clock.unixTime();
    var elapsed = lastTime < 0.0 ? 0.0 : Math.min(now - lastTime, 0.1);
    lastTime = now;
    animate(elapsed);
    publish(scene);
  }

  /** Moves the animation on by `elapsed` seconds; nothing is written to the scene. */
  function animate(elapsed:Float):Void {
    var character = human;
    var walking = walker;
    if (character != null) {
      if (walking != null) {
        var task = reachTask;
        if (task != null) task.advance(elapsed);
        else walking.advance(elapsed);
      } else {
        character.advance(elapsed);
      }
      character.publish();
    } else {
      var presented = model;
      var activePlayer = player;
      if (presented == null || activePlayer == null) return;
      activePlayer.advance(elapsed);
      presented.update();
    }
    if (moving) angle += elapsed * walkSpeed / PATH_RADIUS;
  }

  /** Writes the current animation into the scene. */
  function publish(scene:EditorScene):Void {
    var root:NodeId;
    var character = human;
    var walking = walker;
    if (character != null) {
      if (walking != null) {
        var transaction = scene.runtimeContentScene().beginTransaction();
        defer transaction.dispose();
        transaction.setTransform(character.root, matrixTransform(walking.rootTransform()));
        transaction.commit();
      }
      root = character.root;
    } else {
      var presented = model;
      if (presented == null) return;
      root = presented.root;
    }
    if (moving) {
      var transaction = scene.runtimeContentScene().beginTransaction();
      defer transaction.dispose();
      transaction.setTransform(root, pathTransform());
      transaction.commit();
    }
    var drawn = view;
    if (drawn != null && character != null) drawn.update(character.pose);
    scene.publishRuntimeNodes(updatedNodes);
  }

  function attach(scene:EditorScene):Void {
    // A replaced editor scene disposed the previous nodes with it.
    releaseInstances();
    owner = scene;
    var sceneKit = scene.runtimeContentScene();
    var root:NodeId;
    if (rig != null) {
      var created = new HumanCharacter(sceneKit, asset, rig, null, "Character preview");
      if (prop != null) created.attach(prop, HumanBone.HandR, HumanGrip.handle(gripPoint(prop)), "Held prop");
      human = created;
      player = created.player;
      instance = created.instance;
      updatedNodes = created.changedNodes();
      root = created.root;
      var body = proxy;
      if (display != Mesh && body != null) {
        // The capsules or skeleton replace the skinned mesh; held props stay.
        var drawn = new HumanBodyView(sceneKit, created.root, body, created.pose);
        drawn.show(display);
        view = drawn;
        updatedNodes = updatedNodes.concat(drawn.nodes());
        var hide = sceneKit.beginTransaction();
        defer hide.dispose();
        for (node in created.model.primitiveNodes) hide.setVisibility(node, false);
        hide.commit();
      }
    } else {
      var created = new AnimationInstance(asset);
      instance = created;
      player = new ClipPlayer(created);
      var presented = new SkinnedModel(sceneKit, created, null, "Character preview");
      model = presented;
      updatedNodes = [presented.root].concat(presented.primitiveNodes);
      root = presented.root;
    }
    var character = human;
    if (character != null && (clipName == null || clipName.toLowerCase().contains("walk"))) {
      walker = new HumanWalker(character, clipName ?? "walk");
      startWalk();
    } else {
      startClip();
    }
    var transaction = sceneKit.beginTransaction();
    defer transaction.dispose();
    transaction.setTransform(root, matrixTransform(rootMatrix()));
    transaction.commit();
  }

  /** Starts (or restarts) the walk, wrapped in a HumanReachTask when a reach target was given. */
  function startWalk():Void {
    var created = walker;
    if (created == null) return;
    if (reachTarget != null) {
      reachTask = new HumanReachTask(created,
        route,
        walkSpeed,
        HumanLimb.ArmR,
        reachTarget,
        0.4,
        0.6,
        null,
        reachClip);
    }
    else {
      reachTask = null;
      created.follow(route, walkSpeed, loopRoute);
    }
  }

  /** Grips a prop part-way along its +X extent. */
  static function gripPoint(prop:AnimationAsset):Float {
    var rest = new AnimationInstance(prop);
    var bounds = rest.bounds();
    rest.dispose();
    return bounds[0] + (bounds[3] - bounds[0]) * GRIP_FRACTION;
  }

  function startClip():Void {
    var activePlayer = player;
    var activeInstance = instance;
    if (activePlayer == null || activeInstance == null) return;
    var name = clipName ?? "walk";
    if (!activePlayer.playNamed(name, 0.0) && asset.clipNames.length > 0) {
      if (clipName != null) println('materia: $path has no clip "$clipName"; playing "${asset.clipNames[0]}"');
      activePlayer.play(0, 0.0);
    }
    var current = activePlayer.currentClip();
    moving = current >= 0 && asset.clipNames[current].toLowerCase().contains("walk");
    var bounds = activeInstance.bounds();
    walkSpeed = WALK_HEIGHTS_PER_SECOND * Math.max(bounds[5] - bounds[2], 0.1);
  }

  /** Places the character on the circle, facing along it; AnimKit characters face +X. */
  function pathTransform():Transform {
    if (!moving) return Transform.identity().translated(0.0, -PATH_RADIUS, 0.0);
    var c = Math.cos(angle), s = Math.sin(angle);
    // Tangent of a counter-clockwise circle is (-sin, cos); +Z stays up.
    return Transform.identity().set(0, -s).set(1, c).set(4, -c).set(5, -s).translated(PATH_RADIUS * c,
      PATH_RADIUS * s,
      0.0);
  }

  /** The character root's placement as a column-major matrix. */
  function rootMatrix():Array<Float> {
    var walking = walker;
    if (walking != null) return walking.rootTransform();
    if (rig != null) {
      // A humanoid not yet walking stands at the route's start, facing along it.
      var heading = Math.atan2(route[1][1] - route[0][1], route[1][0] - route[0][0]);
      var c = Math.cos(heading), s = Math.sin(heading);
      return [c, s, 0.0, 0.0, -s, c, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, route[0][0], route[0][1], 0.0, 1.0];
    }
    var transform = pathTransform();
    return [for (index in 0...16) transform.element(index)];
  }

  static function matrixTransform(matrix:Array<Float>):Transform {
    var transform = Transform.identity();
    for (index in 0...16) transform.set(index, matrix[index]);
    return transform;
  }

  function releaseInstances():Void {
    var character = human;
    if (character != null) character.dispose();
    else instance?.dispose();
    human = null;
    instance = null;
    model = null;
    view = null;
    walker = null;
    reachTask = null;
  }

  public function dispose(?releases:Array<() -> Void>):Void {
    releaseInstances();
    prop?.dispose();
    asset.dispose();
  }
}
