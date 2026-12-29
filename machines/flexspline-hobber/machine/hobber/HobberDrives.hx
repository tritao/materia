package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.motion.BallNut;
import materia.machine.motion.NutBlock;
import materia.machine.motion.SupportedScrewDrive;
import materia.machine.motion.SupportedScrewDrive.ScrewDriveAxis;
import std.thread.Once;

/** Where one hobber axis's supported screw drive sits (work frame, mm) and what carries its nut. */
typedef HobberDriveAxis = {
  /** The machine the axis is placed in. */
  var skeleton:HobberSkeleton;
  var id:String;
  var drive:SupportedScrewDrive;
  var axis:ScrewDriveAxis;
  /** Screw length. */
  var length:Float;
  /** From the screw start to the start of the nut part (its body begins there, the flange follows). */
  var nutStation:Float;
  /** The direction the nut part's local +Y points in: away from the carriage face the nut block stands on. */
  var nutUp:Array<Float>;
  /** Height of the screw axis above the face the nut block stands on. */
  var blockHeight:Float;
}

/** A hole in a part that carries or is carried by a drive: world position of its mouth, unit direction into the part. */
typedef HobberDriveHole = {
  var position:Array<Float>;
  var direction:Array<Float>;
  var diameter:Float;
  var depth:Float;
}

/**
 * The X, Y and Z screw drives of the hobber as `SupportedScrewDrive` placements: HZMotion M60D-BK12-C mount, BF12 floating
 * support and a Leadshine 400 W servo on each, Z braked. Screw supports stand on pads (X and Z) or brackets (Y) that exist
 * only under the two supports, so the nut block travels between them with room to spare; their seats carry the tapped
 * holes and dowels from `SupportedScrewDrive.seatHoles`, aligned to the nut and reamed at assembly.
 */
class HobberDrives {
  /** Width of the ground bar pads under the X and Z supports, mm. */
  public static inline final PAD_WIDTH = 80.0;

  /** X guard threads use the edge lands of 100 mm stock on the existing 100 mm insert. */
  public static inline final X_PAD_WIDTH = 100.0;

  /** Nut-part start from the nut body's centre station. */
  static function partStart(centre:Float):Float return centre - BallNut().bodyLength / 2;

  /** The three axes of each skeleton, each built once and shared: no caller changes them. */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final axes = materia.machine.cache.Memo<HobberDriveAxis>("hobber-drive-axes", 12);

  /** X: screw along -x from the motor end at the back of the bed, supports on pads 15 mm above the bed insert. */
  public static function x(skeleton:HobberSkeleton):HobberDriveAxis return axes.get(skeleton.key() + "/X", () -> {
    final l = skeleton.xNominal();
    final axis:HobberDriveAxis = {
      skeleton: skeleton,
      id: "X",
      drive: SupportedScrewDrive.m60dBk12(true),
      axis: skeleton.xDriveAxis(),
      length: l.screwLength,
      nutStation: l.nutStation,
      nutUp: [0.0, 0, 1],
      blockHeight: skeleton.xNutBlockHeight
    };
    pin(axis);
    return axis;
  });

  /** Y is the library module's screw in the unchanged hobber work frame. */
  public static function y(skeleton:HobberSkeleton):HobberDriveAxis return axes.get(skeleton.key() + "/Y", () -> {
    final s = skeleton.moduleSpec(), pose = skeleton.modulePose(), local = s.axis();
    final p = F.transformPoint(pose, local.start[0], local.start[1], local.start[2]);
    final d = F.transformVector(pose, local.direction[0], local.direction[1], local.direction[2]);
    final n = F.transformVector(pose, local.normal[0], local.normal[1], local.normal[2]);
    final up = F.transformVector(F.compose(pose, s.nutPose()), 0, 1, 0);
    return {
      skeleton: skeleton,
      id: "Y",
      drive: s.drive,
      axis: {start: [p.x, p.y, p.z], direction: [d.x, d.y, d.z], normal: [n.x, n.y, n.z]},
      length: s.screwLength,
      nutStation: s.nutStation,
      nutUp: [up.x, up.y, up.z],
      blockHeight: s.carrierHeight()
    };
  });
  public static function jointId(id:String):String return id == "Y" ? HobberSkeleton.Y_JOINT : id;
  public static function member(id:String, role:String):String {
    if (id == "Y") {
      return "Ymodule/" + switch (role) {
        case "mount": "motorMount";
        case "floating": "floatingBearing";
        case "ring": "floatingRing";
        case _: role;
      };
    }
    return id + switch (role) {
      case "mount": "fixed";
      case "nutCarrier": "nutBlock";
      case "motorShaft": "motor-shaft";
      case "ring": "floatingRing";
      case _: role;
    };
  }
  public static function railMember(id:String, side:String):String return id == "Y"
    ? "Ymodule/rail" + side : "rail" + id + side;

  /** Both supports of an axis are located by dowels, reamed through the foot and the seat at assembly (`ScrewSupportUnit.footPinned`). */
  static function pin(axis:HobberDriveAxis):Void {
    axis.drive.fixed.footPinned = true;
    axis.drive.floating.footPinned = true;
  }

  @:processWide("the reference Z drive, its parts finished inside make and only read after")
  static final zDriveCache = Once<SupportedScrewDrive>();

  /** Z with its screw at `y` across the machine (not cached). */
  public static function zAt(skeleton:HobberSkeleton, y:Float):HobberDriveAxis {
    final drive = zDriveCache.get(() -> {
      final built = SupportedScrewDrive.m60dBk12Braked(true);
      built.fixed.footPinned = true;
      built.floating.footPinned = true;
      return built;
    });
    return {
      skeleton: skeleton,
      id: "Z",
      drive: drive,
      axis: {
        start: [skeleton.zScrewNativeX, y, skeleton.zShaftTop],
        direction: [0.0, 0, -1.0],
        normal: [-1.0, 0, 0]
      },
      length: skeleton.zShaftLength,
      nutStation: partStart(skeleton.zNutStation),
      nutUp: [-1.0, 0, 0],
      blockHeight: skeleton.zScrewNativeX - skeleton.heights().zBlockFaceY
    };
  }

  /** Z: screw straight down at x 176, y `zAxisY()` (derived: clear of the A axis housing) from the motor at the top, supports on ground bar pads against the column. */
  public static function z(skeleton:HobberSkeleton):HobberDriveAxis {
    return axes.get(skeleton.key() + "/Z", () -> zAt(skeleton, skeleton.zAxisY()));
  }

  public static function all(skeleton:HobberSkeleton):Array<HobberDriveAxis> return [
    x(skeleton),
    y(skeleton),
    z(skeleton)
  ];

  public static function poses(d:HobberDriveAxis):Map<String, AssemblyFrame> {
    if (d.id == "Y") {
      final at = d.drive.poses(d.axis, d.length, d.nutStation);
      at.set("nut", F.compose(d.skeleton.modulePose(), d.skeleton.moduleSpec().nutPose()));
      return at;
    }
    final at = d.drive.poses(d.axis, d.length, d.nutStation);
    final nut = at.get("nut");
    if (nut == null) throw "Hobber drive lost its nut pose";
    at.set("nut", AxisBuilder.orient(nut.x, nut.y, nut.z, d.nutUp,
      d.id == "X" ? [for (c in d.axis.direction) -c] : d.axis.direction));
    return at;
  }

  /** X and Z nut blocks; Y uses the module's integral nut carrier. */
  public static function nutBlock(d:HobberDriveAxis, nut:BallNut):NutBlock {
    if (d.id == "Y") throw "Y uses ScrewLinearModule nutCarrier";
    return NutBlock("HOBBER-" + d.id + "-NUT-BLOCK", nut, d.blockHeight, {pinned: true});
  }

  /** The nut block's world frame: the nut's pose composed with the nut's flange seat. */
  public static function nutBlockPose(d:HobberDriveAxis, nut:BallNut):AssemblyFrame {
    final face = nut.mountingFace();
    if (face == null) throw "Hobber nut has no mounting face";
    final nutPose = poses(d).get("nut");
    if (nutPose == null) throw "Hobber drive lost its nut pose";
    return F.compose(nutPose, face.pose);
  }

  /** The block's two carriage bolts: mouths on its base end, direction out of the block into the carriage. */
  public static function nutBlockHoles(d:HobberDriveAxis, nut:BallNut, block:NutBlock):Array<HobberDriveHole> {
    final pose = nutBlockPose(d, nut);
    final out = F.transformVector(pose, 0, -1, 0);
    return [for (x in block.baseHoleXs()) {
      final p = F.transformPoint(pose, x, -block.centreHeight, block.thickness / 2);
      {
        position: [p.x, p.y, p.z], direction: [out.x, out.y, out.z], diameter: 6.6, depth: 0.0
      };
    }];
  }

  /** The tapped holes and dowels `SupportedScrewDrive.seatHoles` asks for under one support (`"fixed"` or `"floating"`). */
  public static function seatHoles(d:HobberDriveAxis, support:String):Array<HobberDriveHole> {
    return [for (h in d.drive.seatHoles(d.axis, d.length)) if (h.support == support) {
      var drill = h.diameter;
      if (h.kind == "tapped") {
        final thread = h.thread;
        if (thread == null) throw "Tapped seat hole requires thread";
        drill = materia.machine.standard.SocketHeadCapScrew.catalog().get(thread).tapDrill;
      }
      {
        position: [h.position.x, h.position.y, h.position.z], direction: [
          h.direction.x,
          h.direction.y,
          h.direction.z
        ], diameter: drill, depth: h.depth
      };
    }];
  }

  /** The same holes as `seatHoles`, with their kind and thread, for a drawing's hole table (world frame). */
  public static function seatRouteHoles(d:HobberDriveAxis,
      support:String):Array<materia.machine.component.ManufacturingRoute.RouteHole> {
    final counts = Map<String, Int>();
    final result = [];
    for (h in d.drive.seatHoles(d.axis, d.length)) {
      if (h.support == support) {
        var spec = null;
        if (h.kind == "tapped") {
          final thread = h.thread;
          if (thread == null) throw "Tapped seat hole requires thread";
          spec = materia.machine.standard.SocketHeadCapScrew.catalog().get(thread);
        }
        final n = (counts.get(h.kind) ?? 0) + 1;
        counts.set(h.kind, n);
        result.push({
          id: (h.kind == "dowel" ? "D" : "T") + n,
          kind: h.kind,
          thread: h.thread,
          diameter: spec == null ? h.diameter : spec.tapDrill,
          nominal: h.diameter,
          fit: h.kind == "dowel" ? "H7" : null,
          depth: h.depth,
          position: [h.position.x, h.position.y, h.position.z],
          direction: [h.direction.x, h.direction.y, h.direction.z]
        });
      }
    }
    return result;
  }

  /**
   * The relief the fixed pad needs under the motor mount: the part of the mount's drawn body that hangs below its base plane (the
   * motor flange plate hangs 5 mm below it), measured on the mount's geometry and placed by its pose, plus 0.5 mm all round, as
   * {x0, x1, y0, y1, z0, z1} in world mm.
   */
  public static function mountRelief(d:HobberDriveAxis):Array<Float> {
    final mount = d.drive.fixed;
    final pose = poses(d).get("mount");
    if (pose == null) throw "Hobber drive lost its mount pose";
    final resolvedPose = pose;
    return reliefs.get(mount.geometryKey() + "|" + materia.project.CanonicalJson.write(resolvedPose),
      () -> measureRelief(mount, resolvedPose));
  }

  /** Reliefs by the mount's geometry and pose: the saddle's pad and pieces ask for the same mount's relief, and each answer
   * cuts the supplier body. */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final reliefs = materia.machine.cache.Memo<Array<Float>>("hobber-mount-reliefs", 64, bounds -> bounds.copy());

  static function measureRelief(mount:materia.machine.component.MachineComponent,
      pose:AssemblyFrame):Array<Float> {
    final body = mount.geometry();
    final slab = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-200, 200, -10, 0, -100, 300));
    final hanging = body.combineKept(slab, materia.cad.modeling.Mode.Intersect);
    body.close();
    slab.close();
    final bounds = hanging.shape.bounds();
    final lo = bounds.get_min();
    final hi = bounds.get_max();
    hanging.close();
    final result = [1e9, 1e9, 1e9, -1e9, -1e9, -1e9];
    for (x in [lo.get_x(), hi.get_x()]) {
      for (y in [lo.get_y() - 0.5, 0.0]) {
        for (z in [lo.get_z(), hi.get_z()]) {
          final p = F.transformPoint(pose, x, y, z);
          final q = [p.x, p.y, p.z];
          for (i in 0...3) {
            result[i] = Math.min(result[i], q[i] - 0.5);
            result[i + 3] = Math.max(result[i + 3], q[i] + 0.5);
          }
        }
      }
    }
    return result;
  }

  /** Matched short ground bars: height is the bought support's foot plane
   * minus the cast insert plane, never a new typed axis height. */
  public static function barThickness(d:HobberDriveAxis):Float {
    final kind = d.id == "X" ? "bed" : "column";
    final row = d.skeleton.foundationPlacements(kind).filter(r -> r.id == "driveSeat")[0];
    final top = F.transformPoint(F.compose(d.skeleton.foundationDatum(kind), row.pose), 0, 0,
      row.part.boxDimensions(row.id).height);
    final p = seatHoles(d, "fixed")[0].position;
    final n = d.axis.normal;
    final thickness = (p[0] - top.x) * n[0] + (p[1] - top.y) * n[1] + (p[2] - top.z) * n[2];
    return thickness.roundTo(3);
  }
  /** Width of the ground bar under one support, across the screw: its tapped seat holes + 3 diameters, up to 5 mm. */
  public static function barWidth(d:HobberDriveAxis, support:String):Float {
    var ci = 0;
    for (i in 0...3) {
      if (Math.abs(d.axis.normal[i]) <= 0.5 && Math.abs(d.axis.direction[i]) <= 0.5) ci = i;
    }
    var lo = 1e9;
    var hi = -1e9;
    var diameter = 0.0;
    for (h in seatRouteHoles(d, support)) {
      if (h.kind == "tapped") {
        lo = Math.min(lo, h.position[ci]);
        hi = Math.max(hi, h.position[ci]);
        diameter = Math.max(diameter, h.nominal);
      }
    }
    return Math.ceil((hi - lo + 3 * diameter) / 5) * 5;
  }

  public static function barBounds(d:HobberDriveAxis, support:String):Array<Float> {
    var ai = 0;
    for (i in 0...3) {
      if (Math.abs(d.axis.direction[i]) > 0.5) ai = i;
    }
    final holes = seatRouteHoles(d, support).filter(h -> h.kind == "tapped");
    var alo = 1e9;
    var ahi = -1e9;
    var diameter = 0.0;
    for (h in holes) {
      alo = Math.min(alo, h.position[ai]);
      ahi = Math.max(ahi, h.position[ai]);
      diameter = Math.max(diameter, h.nominal);
    }
    var length = Math.ceil((ahi - alo + 3 * diameter) / 5) * 5;
    if (support == "floating") {
      final face = d.drive.floating.mountingFace();
      if (face == null) throw "Floating support needs a declared bearing face";
      // Cover the declared foot contact extent as well as the bolt-edge lands.
      length = Math.ceil(Math.max(length, Math.max(d.drive.floating.length, face.height)) / 5) * 5;
    }
    return padBounds(d, support, barWidth(d, support), barThickness(d), (length - (ahi - alo)) / 2);
  }
  public static function barMember(axis:String,
      support:String):String return axis + "drive" + (support == "fixed" ? "Fixed" : "Floating") + "Bar";
  public static function barDesign(axis:String,
      support:String):String return "GE-" + axis + "-" + support + "-drive-bar";

  public static function padBounds(d:HobberDriveAxis, support:String, width:Float, thickness:Float,
      margin:Float = 18):Array<Float> {
    final holes = seatHoles(d, support);
    final lo = [1e9, 1e9, 1e9];
    final hi = [-1e9, -1e9, -1e9];
    for (h in holes) {
      for (i in 0...3) {
        lo[i] = Math.min(lo[i], h.position[i]);
        hi[i] = Math.max(hi[i], h.position[i]);
      }
    }
    final n = d.axis.normal;
    final a = d.axis.direction;
    final result = [0.0, 0, 0, 0, 0, 0];
    for (i in 0...3) {
      if (Math.abs(n[i]) > 0.5) {
        // Normal axis: the seat plane is where the holes are; the pad lies on the far side of it from the screw.
        final plane = lo[i];
        result[i] = n[i] > 0 ? plane - thickness : plane;
        result[i + 3] = n[i] > 0 ? plane : plane + thickness;
      } else if (Math.abs(a[i]) > 0.5) {
        result[i] = lo[i] - margin;
        result[i + 3] = hi[i] + margin;
      } else {
        final centre = (lo[i] + hi[i]) / 2;
        result[i] = centre - width / 2;
        result[i + 3] = centre + width / 2;
      }
    }
    return result;
  }
}
