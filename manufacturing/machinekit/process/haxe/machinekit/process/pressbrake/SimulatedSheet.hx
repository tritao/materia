package machinekit.process.pressbrake;

import NativeKitSim;
import cadkit.modeling.Location;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetState;
import cadkit.sheetmetal.process.AirBending;
import cadkit.sheetmetal.process.ProcessTooling;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.ManufacturedSheetMotion;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.pressbrake.planning.PressStationGeometry;
import machinekit.pressbrake.planning.SheetBodyGeometry;
import materialkit.MaterialDef.MaterialMechanical;
import materialkit.sheetmetal.SheetDiagnosis;
import nativekit.sim.MotionType;
import nativekit.sim.SimFixedJoint;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Physical developed stock: free rigid bodies outside the press, measured-depth motion inside it. */
class SimulatedSheet implements std.Disposable {
  public final root:SimObject;
  public final mass:Float;
  final session:SimSession;
  final sheet:Sheet;
  final density:Float;
  final mechanical:MaterialMechanical;
  final maximumError:Float;
  final bodies:Array<SheetBody> = [];
  final joints:Array<SimFixedJoint> = [];
  final reference:Transform3;
  final initial:SheetState;
  var actual:SheetState;
  var stroke:Null<SheetStroke> = null;
  var disposed:Bool = false;

  /** Prepare stock at first tool contact using the canonical CAD-to-physics placement. */
  public static function atContact(session:SimSession,
      sheet:Sheet,
      initial:SheetState,
      bend:Int,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation,
      pressFrame:Transform3,
      density:Float,
      maximumError:Float = 0.05,
      ?actualMechanical:MaterialMechanical):SimulatedSheet {
    final pose = PressSheetPose.manufactured(sheet, initial, bend, tooling, station, orientation);
    return new SimulatedSheet(session,
      sheet,
      initial,
      pressFrame.compose(transform(pose.placement)),
      density,
      maximumError,
      actualMechanical);
  }

  /** Density is explicit kg/m³. The optional actual lot changes recovery, never the authored blank. */
  public function new(session:SimSession,
      sheet:Sheet,
      initial:SheetState,
      placement:Transform3,
      density:Float,
      maximumError:Float = 0.05,
      ?actualMechanical:MaterialMechanical) {
    if (!Math.isFinite(density) || density <= 0) {
      throw new SheetDiagnosis("press.stock-density",
        "Physical stock needs positive density in kg/m³");
    }
    this.session = session;
    this.sheet = sheet.copy();
    this.density = density;
    this.maximumError = maximumError;
    final selected = actualMechanical ?? sheet.material.mechanical;
    if (selected == null) {
      throw new SheetDiagnosis("sheet.no-mechanical-data",
        "Physical stock needs strength and elastic modulus");
    }
    if (!Math.isFinite(selected.uts) || !Math.isFinite(selected.yield) || !Math.isFinite(selected.youngs)
      || selected.yield <= 0 || selected.uts < selected.yield || selected.youngs <= selected.yield) {
      throw new SheetDiagnosis("sheet.invalid-mechanical-data",
        "Actual stock needs positive yield, tensile strength above yield and modulus above yield");
    }
    mechanical = {uts: selected.uts, yield: selected.yield, youngs: selected.youngs};
    this.initial = initial.copy();
    actual = initial.copy();
    final evaluation = this.sheet.evaluate(actual);
    var total = 0.0;
    // Flat strips are exact whole regions; curved strips retain the same error budget.
    final geometry = SheetBodyGeometry.atState(this.sheet, actual, maximumError);
    final placements = [for (part in geometry) placement.compose(transform(part.frame(evaluation)))];
    session.stop();
    editSessionTopology(session, () -> {
      for (i in 0...geometry.length) {
        final part = geometry[i], object = createSheetBody(session, density, part, placements[i]);
        bodies.push(new SheetBody(part, object));
      }
    });
    for (part in geometry) total += part.properties.mass(density * 1e-9);
    root = bodies[0].object;
    reference = session.objectPose(root);
    mass = total;
    connect();
  }

  /** Current sealable wall bodies; springback may replace every child handle. */
  public function wallBodies():Array<SimObject> {
    ensureLive();
    return [for (body in bodies) if (body.geometry.bend == 0) body.object];
  }

  /** Resolve current physical patches afresh; child handles may have changed on release or reset. */
  public function physicalParts():Array<SimulatedSheetPart> {
    ensureLive();
    return [for (body in bodies) {geometry: body.geometry, object: body.object}];
  }

  public function state():SheetState return actual.copy();

  public function wallObject(id:Int):SimObject {
    for (body in bodies) {
      if (body.geometry.wall == id) return body.object;
    }
    throw new SheetDiagnosis("sheet.missing-wall", "Physical sheet has no wall body", ["wall:" + id]);
  }

  /** Measured world placement of the authored wall origin, in metres. */
  public function wallFrame(id:Int):Transform3 {
    ensureLive();
    for (body in bodies) {
      if (body.geometry.wall == id) {
        final center = body.geometry.properties.centerOfMass;
        return observed(body.object).compose(Transform3.fromTranslation(-center.x * 0.001, -center.y * 0.001,
          -center.z * 0.001));
      }
    }
    throw new SheetDiagnosis("sheet.missing-wall", "Physical sheet has no wall frame", ["wall:" + id]);
  }

  /** The caller owns the clock and reads ram depth; this transfers motion ownership to the press carrier. */
  public function beginStroke(bend:Int,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation,
      pressFrame:Transform3,
      carrier:PressCarrier):Void {
    ensureLive();
    if (carrier == null || carrier.session != session)
      throw new SheetDiagnosis("press.carrier-session", "The press carrier must belong to the stock's session");
    if (stroke != null) throw new SheetDiagnosis("press.sheet-stroke", "Sheet already has an active stroke");
    if (actual.angle(bend) != 0) {
      throw new SheetDiagnosis("press.sheet-rebend",
        "A new stroke requires an unbent active strip",
        ["bend:" + bend]);
    }
    final motion = new ManufacturedSheetMotion(sheet, actual, bend, tooling, station, orientation);
    final first = motion.atDepth(motion.contactDepth);
    session.stop();
    rebuildChildren(actual, bend, false, Math.abs(motion.limitAngle));
    stroke = new SheetStroke(motion, pressFrame, carrier);
    drive(first);
  }

  /** Sample measured ram depth before the next shared physics tick; no elapsed-time trajectory is used. */
  public function driveAtDepth(depth:Float):Void {
    ensureLive();
    final active = stroke;
    if (active == null) throw new SheetDiagnosis("press.sheet-stroke", "Sheet has no active stroke");
    drive(active.motion.atDepth(depth));
  }

  function drive(pose:PressSheetPose):Void {
    final active = stroke;
    if (active == null) throw new SheetDiagnosis("press.sheet-stroke", "Sheet has no active stroke");
    final desired:Array<Transform3> = [];
    for (body in bodies)
      desired.push(active.pressFrame.compose(transform(pose.placement.compose(body.geometry.frame(pose.evaluation)))));
    final rootPose = desired[0];
    active.carrier.hold(root, active.carrier.pose().inverse().compose(rootPose));
    for (i in 1...bodies.length) {
      session.holdObjectFromObject(bodies[i].object,
        root,
        rootPose.inverse().compose(desired[i]));
    }
    actual.set(active.motion.bend, pose.evaluation.bend(active.motion.bend).angle);
  }

  /** Signed angle from native wall normals and the measured wall-A bend axis. */
  public function measuredAngle(id:Int):Float {
    ensureLive();
    final bend = sheet.bend(id);
    final a = observed(wallObject(bend.wallA)), b = observed(wallObject(bend.wallB));
    final normalA = a.rotation().rotate(new Vec3(0, 0, 1)), normalB = b.rotation().rotate(new Vec3(0, 0, 1));
    final edge = Sheet.edgeFrame(bend.edgeA.span).plane.yDirection;
    final axis = a.rotation().rotate(new Vec3(edge.x, edge.y, edge.z));
    return Math.atan2(-axis.dot(normalA.cross(normalB)), normalA.dot(normalB));
  }

  /** Spring back the measured loaded angle, rebuild child reference frames once, then release the free part. */
  public function release():Float {
    ensureLive();
    final active = stroke;
    if (active == null) throw new SheetDiagnosis("press.sheet-stroke", "Sheet has no active stroke");
    final bend = sheet.bend(active.motion.bend);
    final zone = sheet.evaluate(sheet.flat()).bend(bend.id);
    final released = AirBending.releasedAngle(measuredAngle(bend.id),
      zone.allowance,
      zone.allowance / Math.abs(bend.angle) - bend.radius,
      sheet.thickness(),
      mechanical);
    final next = actual.copy().set(bend.id, released);
    session.stop();
    rebuildChildren(next);
    session.releaseObject(root);
    actual = next;
    stroke = null;
    return released;
  }

  /** After the native session reset, restore child creation frames and actual angles without replacing the root. */
  public function reset():Void {
    ensureLive();
    session.stop();
    disconnect();
    final restored = initial.copy();
    if (session.objectCarrier(root).rawValue != 0) session.releaseObject(root);
    rebuildChildren(restored);
    actual = restored;
    stroke = null;
  }

  public function dispose():Void {
    if (disposed) return;
    session.stop();
    // Retire the joints, held bodies and shapes as one topology edit. Rebuilding
    // the world after disconnecting bodies that are about to be removed is wasted work.
    editTopology(() -> {
      for (joint in joints) joint.dispose();
      joints.truncate(0);
      for (body in bodies) {
        if (body.present()
          && session.objectCarrier(body.object).rawValue != 0) {
          session.releaseObject(body.object);
        }
      }
      for (body in bodies) body.remove();
    });
    disposed = true;
  }

  /** Repartition bend patches without replacing the root or changing the geometric error budget. */
  function rebuildChildren(state:SheetState,
      activeBend:Int = 0,
      rigid:Bool = true,
      activeMaximumAngle:Float = Math.PI):Void {
    final evaluation = sheet.evaluate(state);
    final geometry = SheetBodyGeometry.atState(sheet, state, maximumError, activeBend, activeMaximumAngle);
    final rootFrame = transform(geometry[0].frame(evaluation));
    // Free stroke patches must be born beside the measured root, not fly from
    // its source-table frame when the carrier interpolates their first tick.
    // Rigid children keep creation frames because fixed joints derive their rest offsets there.
    final creationRoot = rigid ? reference : observed(root);
    // During clamp handoff the tool can still be sealed to any wall. Only
    // repartition bend strips until that seal has been released.
    final retained:Map<Int, SheetBody> = [];
    if (activeBend != 0) {
      for (body in bodies) {
        if (body.geometry.wall != 0) retained.set(body.geometry.wall, body);
      }
    }
    disconnect();
    editTopology(() -> {
      for (i in 1...bodies.length) {
        final body = bodies[i];
        if (retained.exists(body.geometry.wall)) continue;
        if (session.objectCarrier(body.object).rawValue != 0) session.releaseObject(body.object);
        body.remove();
      }
      bodies.truncate(1);
      for (i in 1...geometry.length) {
        final part = geometry[i], local = rootFrame.inverse().compose(transform(part.frame(evaluation)));
        var body = retained.get(part.wall);
        if (body == null) body = new SheetBody(part, createBody(part, creationRoot.compose(local)));
        bodies.push(body);
        if (rigid) joints.push(session.createFixedJoint(root, body.object));
      }
      if (!rigid) excludeBendInterfaces();
    });
  }

  /** Only internal interfaces of neighboring slices; the sheet's other contacts remain physical. */
  function excludeBendInterfaces():Void {
    final nativeBodies = [for (body in bodies) {
      final found = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), body.object.handle);
      if (found.status != 0) {
        throw new SheetDiagnosis("press.sheet-body",
          "Physical patch has no native body",
          [body.geometry.id]);
      }
      found.out_body;
    }];
    for (i in 0...bodies.length) {
      for (j in i + 1...bodies.length) {
        if (bodies[i].geometry.sharesBendInterface(bodies[j].geometry))
          session.excludeContactPair(nativeBodies[i], nativeBodies[j]);
      }
    }
  }

  function connect():Void {
    editTopology(() -> {
      for (i in 1...bodies.length) joints.push(session.createFixedJoint(root, bodies[i].object));
    });
  }

  function disconnect():Void {
    editTopology(() -> {
      for (joint in joints) joint.dispose();
      joints.truncate(0);
    });
  }

  function editTopology(edit:() -> Void):Void editSessionTopology(session, edit);

  static function editSessionTopology(session:SimSession, edit:() -> Void):Void {
    session.beginTopologyUpdate();
    try {
      edit();
    } catch (failure:Exception) {
      try {
        session.endTopologyUpdate();
      } catch (cleanup:Exception) {
        throw new SheetDiagnosis("press.sheet-topology",
          "Topology edit failed: " + '$failure' + "; closing the batch also failed: " + '$cleanup');
      }
      throw failure;
    }
    session.endTopologyUpdate();
  }

  function createBody(geometry:SheetBodyGeometry, placement:Transform3):SimObject
    return createSheetBody(session, density, geometry, placement);

  static function createSheetBody(session:SimSession,
      density:Float,
      geometry:SheetBodyGeometry,
      placement:Transform3):SimObject {
    final vertices = [for (piece in geometry.pieces()) [for (point in piece.vertices()) for (coordinate in [
      point.x,
      point.y,
      point.z
    ]) coordinate * 0.001]];
    final tensor = geometry.properties.inertia.scaled(density * 1e-15);
    final inertial = new SimInertialProperties([0, 0, 0],
      [tensor.xx, tensor.xy, tensor.xz, tensor.xy, tensor.yy, tensor.yz, tensor.xz, tensor.yz, tensor.zz]);
    return session.createObject(MotionType.Dynamic,
      SimShape.compoundConvex(vertices),
      placement,
      geometry.properties.mass(density * 1e-9),
      null,
      null,
      inertial);
  }

  function observed(object:SimObject):Transform3 return session.objectPose(object);

  function ensureLive():Void {
    if (disposed) throw new SheetDiagnosis("press.sheet-disposed", "Physical sheet has been disposed");
  }

  static function transform(location:Location):Transform3 {
    final p = location.plane, x = p.xDirection, y = p.yDirection, z = p.normal;
    return Transform3.from(new Vec3(p.origin.x * 0.001, p.origin.y * 0.001, p.origin.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}

private class SheetBody {
  public final geometry:SheetBodyGeometry;
  var current:Null<SimObject>;
  public var object:SimObject {
    get {
      final value = current;
      if (value == null) throw new SheetDiagnosis("press.sheet-body", "Physical patch has no live body", [geometry.id]);
      return value;
    }
  }

  public function new(geometry:SheetBodyGeometry, object:SimObject) {
    this.geometry = geometry;
    current = object;
  }

  public function present():Bool return current != null;

  public function remove():Void {
    final value = current;
    if (value != null) {
      value.dispose();
      current = null;
    }
  }
}

private class SheetStroke {
  public final motion:ManufacturedSheetMotion;
  public final pressFrame:Transform3;
  public final carrier:PressCarrier;

  public function new(motion:ManufacturedSheetMotion, pressFrame:Transform3, carrier:PressCarrier) {
    this.motion = motion;
    this.pressFrame = pressFrame;
    this.carrier = carrier;
  }
}

/** One current physical patch, with local millimetre geometry and its native carrier. */
typedef SimulatedSheetPart = {geometry:SheetBodyGeometry, object:SimObject};
