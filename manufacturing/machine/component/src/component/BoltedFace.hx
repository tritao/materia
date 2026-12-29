package materia.machine.component;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A bolt axis in a face frame, mm. */
typedef BoltHole = {x:Float, y:Float}

/** The material a thread is cut in; it sets the least thread engagement in nominal diameters. */
enum ThreadMaterial {
  Steel;
  CastIron;
  Aluminium;
}

/** The counterbore a fastener head sinks into: the recess floor is the bearing seat. */
typedef BoltRecess = {diameter:Float, depth:Float}

/** Uniform drawn adjustment slots, centred on each listed hole; axis is in the face frame. */
typedef BoltSlot = {width:Float, halfTravel:Float, axis:String}

/** Options for a clamped bolted face (`BoltedFace.clamped` and `BoltedFace.clampedToSuit`). */
typedef BoltedClampedOptions = {
  ?size:String,
  ?recess:BoltRecess,
  ?drawn:Bool,
  ?washer:Bool,
  ?alternative:String
}

/** Serialized payload for reconstructing a clamped bolted face via `BoltedFace.clampedRecord`. */
typedef BoltedClampedRecord = {
  ?size:String,
  clearance:Float,
  grip:Float,
  ?recess:BoltRecess,
  ?holes:Array<BoltHole>,
  width:Float,
  height:Float,
  drawn:Bool,
  washer:Bool,
  ?alternative:String,
  rated:Bool
}

/** Options for a tapped bolted face (`BoltedFace.tapped`). */
typedef BoltedTappedOptions = {
  ?through:Bool,
  ?material:ThreadMaterial,
  ?rated:Bool
}

/** Options for a drilled-to-suit receiving face (`BoltedFace.drilledToSuit`). */
typedef BoltedDrilledOptions = {
  ?material:ThreadMaterial,
  ?size:String,
  ?through:Bool,
  ?thicknessAt:(Float, Float) -> Float
}

/** Options for a pinned locating face (`PinnedFace.new` and `PinnedFace.atPoints`). */
typedef PinnedFaceOptions = {
  ?through:Bool,
  ?drawn:Bool,
  ?fit:String
}

typedef BoltedFaceFootprint = {
  ?holes:Array<BoltHole>,
  width:Float,
  height:Float,
  ?thicknessAt:(Float, Float) -> Float
}

typedef BoltedFaceOptions = {
  ?drawn:Bool,
  ?washer:Bool,
  ?alternative:String,
  ?rated:Bool,
  ?lowHead:Bool,
  ?slot:BoltSlot
}

enum BoltedRole {
  /**
   * This side is clamped: the fastener passes through a clearance hole of `clearance` mm. `grip` is the material from the
   * bearing seat (the back face, or the recess floor) to the mating plane. `size` is the fastener the hole was made for
   * (a catalogue rail names its screw), or null when any fastener that fits is acceptable.
   */
  Clamped(size:Null<String>, clearance:Float, grip:Float, recess:Null<BoltRecess>);
  /**
   * This side holds the thread. `size` is the thread already cut (null: the host is drilled and tapped to suit the joint).
   * `depth` is the deepest thread the material takes (the thread already cut, or the most a seat can be tapped) and
   * `thickness` the material behind the mating plane; `through` means the thread leaves the far face (the screw tip may
   * stand flush with it) rather than ending blind.
   */
  Receiving(size:Null<String>, depth:Float, thickness:Float, through:Bool, material:ThreadMaterial);
  /**
   * This side is a plate with clearance holes of `clearance` mm, `thickness` thick, listing its holes: the fastener passes
   * through it and a nut with a washer clamps it on the far side (the screw is a bolt). `size` as for `Clamped`.
   */
  Through(size:Null<String>, clearance:Float, thickness:Float);
}

/**
 * One face of a part where it is bolted to another, and what it knows of that bolting. The face frame lies in the part's
 * frame with its origin on the mating plane and +Z pointing into this part's own material, so two faces that meet have
 * opposed Z axes. A clamped face lists its clearance holes; a receiving face lists the holes already tapped, or none and a
 * footprint (`width` by `height`, centred on the origin): the host takes whatever holes the joint needs there, and
 * the derivation reports them. `JointFasteners` pairs faces that meet in an assembly, validates them against each other
 * and derives the fasteners and the host's drilling from the pairing.
 */
class BoltedFace {
  /** The holes in the face frame; null on a receiving face drilled to suit. */
  public final holes:Null<Array<BoltHole>>;
  /** The footprint width of a face drilled to suit, mm; 0 where `holes` give the extent. */
  public final width:Float;
  /** The footprint height of a face drilled to suit, mm; 0 where `holes` give the extent. */
  public final height:Float;
  /** The material behind the plane at (x, y) of a face drilled to suit, where a bore or pocket makes it thinner than `thickness`. */
  public final thicknessAt:Null<(Float, Float) -> Float>;
  /**
   * Whether the part's own geometry already draws this face's holes (a catalogue rail with its counterbores, a datasheet
   * flange). A clamped face that does not (`drawn` false) has its clearance holes, and its counterbore where it declares a
   * recess, cut by the derivation; a receiving face drilled to suit is always cut.
   */
  public final drawn:Bool;
  /** Whether a clamped face wants a plain washer under the head (a soft or thin bearing surface); a nut always has one. */
  public final washer:Bool;
  /**
   * Names a set of faces of one part that are alternatives (a nut flange bolts on by either of its faces): the part is
   * fastened if one of them meets a receiving face, and only when none does is it unmatched.
   */
  public final alternative:Null<String>;
  /**
   * A tapped face whose thread depth is the maker's own, rated on its drawing (a catalogue actuator's flange): the least engagement is
   * one diameter, the steel rule, whatever the material, and the derivation reports a warning where the material's rule asks for more.
   */
  public final rated:Bool;
  /**
   * A clamped face whose counterbore is shallower than an ISO 4762 head (a maker's Ø15 x 5.75 spot face for an M8): the screw is the low-head cap screw (DIN 7984,
   * `SocketHeadCapScrew.lowHead`), which the derivation uses in place of the ISO 4762 one.
   */
  public final lowHead:Bool;
  public final slot:Null<BoltSlot>;

  function new(public final id:String, public final frame:AssemblyFrame, public final role:BoltedRole,
      footprint:BoltedFaceFootprint, ?options:BoltedFaceOptions) {
    final holes = footprint.holes;
    final width = footprint.width;
    final height = footprint.height;
    this.slot = options?.slot;
    this.lowHead = options?.lowHead ?? false;
    this.alternative = options?.alternative;
    this.rated = options?.rated ?? false;
    this.thicknessAt = footprint.thicknessAt;
    this.drawn = options?.drawn ?? true;
    this.washer = options?.washer ?? false;
    if (id == null || id.trim() == "") throw "A bolted face needs an id";
    this.holes = holes;
    this.width = width;
    this.height = height;
    switch role {
      case Clamped(_, clearance, grip, recess):
        if (holes == null && (!(width > 0) || !(height > 0)))
          throw 'Clamped face "$id" needs its holes, or a footprint to be drilled to suit';
        if (holes != null && holes.length == 0) throw 'Clamped face "$id" lists no holes';
        if (!(clearance > 0) || !(grip > 0)
          || !Math.isFinite(clearance + grip)) {
          throw 'Clamped face "$id" needs a positive clearance hole and grip';
        }
        if (recess != null
          && (!(recess.diameter > clearance) || !(recess.depth > 0))) {
          throw 'Clamped face "$id" has an invalid recess';
        }
      case Through(_, clearance, thickness):
        if (holes == null || holes.length == 0) throw 'Through face "$id" needs its holes';
        if (!(clearance > 0) || !(thickness > 0) || !Math.isFinite(clearance + thickness))
          throw 'Through face "$id" needs a positive clearance hole and thickness';
      case Receiving(size, depth, thickness, _, _):
        if (!(depth > 0) || !(thickness >= depth) || !Math.isFinite(depth + thickness))
          throw 'Receiving face "$id" needs a positive thread depth within its thickness';
        if (holes == null
          && (!(width > 0) || !(height > 0))) {
          throw 'Receiving face "$id" drilled to suit needs a footprint';
        }
        if (holes != null && holes.length == 0) throw 'Receiving face "$id" lists no holes';
        if (holes != null && size == null) throw 'Receiving face "$id" with tapped holes needs their thread size';
    }
    if (holes != null) {
      for (hole in holes) {
        if (!Math.isFinite(hole.x)
          || !Math.isFinite(hole.y)) {
          throw 'Face "$id" has a non-finite hole';
        }
      }
    }
  }

  /**
   * A clamped face whose holes are not listed: the part is drilled to suit whatever it is bolted to. It lies over a footprint
   * (`width` by `height`, centred on the origin) and meets every receiving face with tapped holes inside it, a carriage
   * seat that takes several rail blocks; each pairing takes the receiving face's hole pattern (see `paired`). Its holes are
   * never drawn: the derivation cuts them, with the recess where there is one.
   */
  public static function clampedToSuit(id:String, frame:AssemblyFrame, width:Float, height:Float, clearance:Float,
      grip:Float, ?options:BoltedClampedOptions):BoltedFace return BoltedFace(id, frame,
    Clamped(options?.size, clearance, grip, options?.recess), {holes: null, width: width, height: height}, {
      drawn: false,
      washer: options?.washer ?? false
    });

  /** A clamped face drilled to suit, with the holes one receiving face gave it. */
  public function paired(holes:Array<BoltHole>):BoltedFace return BoltedFace(id, frame, role, {
    holes: holes,
    width: width,
    height: height,
    thicknessAt: thicknessAt
  }, {
    drawn: drawn,
    washer: washer,
    alternative: alternative,
    rated: rated,
    lowHead: lowHead,
    slot: slot
  });

  /** This face placed at `frame` (a datum of the part's recording): same holes, role and size, new position. */
  public function at(frame:AssemblyFrame):BoltedFace return BoltedFace(id, frame, role, {
    holes: holes,
    width: width,
    height: height,
    thicknessAt: thicknessAt
  }, {
    drawn: drawn,
    washer: washer,
    alternative: alternative,
    rated: rated,
    lowHead: lowHead,
    slot: slot
  });

  /** This face with its screw the low-head cap screw (see `lowHead`). */
  public function lowHeaded():BoltedFace return BoltedFace(id, frame, role, {
    holes: holes,
    width: width,
    height: height,
    thicknessAt: thicknessAt
  }, {
    drawn: drawn,
    washer: washer,
    alternative: alternative,
    rated: rated,
    lowHead: true,
    slot: slot
  });

  /** Drawn slots retain the edge requirement over their entire adjustment interval. */
  public function withSlots(slotWidth:Float, halfTravel:Float, axis:String):BoltedFace {
    if (!drawn || !(slotWidth > 0) || !(halfTravel > 0) || !Math.isFinite(slotWidth + halfTravel)
      || (axis != "x" && axis != "y")) {
      throw "Invalid drawn bolted-face slots";
    }
    return BoltedFace(id, frame, role, {
      holes: holes,
      width: width,
      height: height,
      thicknessAt: thicknessAt
    }, {
      drawn: drawn,
      washer: washer,
      alternative: alternative,
      rated: rated,
      lowHead: lowHead,
      slot: {width: slotWidth, halfTravel: halfTravel, axis: axis}
    });
  }

  public static function clamped(id:String, frame:AssemblyFrame, holes:Array<BoltHole>, clearance:Float, grip:Float,
      ?options:BoltedClampedOptions):BoltedFace return BoltedFace(id, frame,
    Clamped(options?.size, clearance, grip, options?.recess), {holes: holes, width: 0, height: 0}, {
      drawn: options?.drawn ?? true,
      washer: options?.washer ?? false,
      alternative: options?.alternative
    });

  /** Reconstructs a clamped bolted face from a serialized attachment record (fixed holes or drilled-to-suit footprint). */
  public static function clampedRecord(id:String, frame:AssemblyFrame,
      record:BoltedClampedRecord):BoltedFace return BoltedFace(id, frame,
    Clamped(record.size, record.clearance, record.grip, record.recess), {
      holes: record.holes,
      width: record.width,
      height: record.height
    }, {
      drawn: record.drawn,
      washer: record.washer,
      alternative: record.alternative,
      rated: record.rated
    });

  /** A plate the bolt passes through, with a nut and washer on its far side (`BoltedRole.Through`). */
  public static function through(id:String, frame:AssemblyFrame, holes:Array<BoltHole>, clearance:Float,
      thickness:Float, ?size:String, drawn:Bool = true):BoltedFace return BoltedFace(id, frame,
    Through(size, clearance, thickness), {holes: holes, width: 0, height: 0}, {drawn: drawn});

  public static function tapped(id:String, frame:AssemblyFrame, holes:Array<BoltHole>, size:String, depth:Float,
      thickness:Float, ?options:BoltedTappedOptions):BoltedFace return BoltedFace(id, frame,
    Receiving(size, depth, thickness, options?.through ?? false, options?.material ?? Steel), {
      holes: holes,
      width: 0,
      height: 0
    }, {
      drawn: true,
      washer: false,
      rated: options?.rated ?? false
    });

  public static function drilledToSuit(id:String, frame:AssemblyFrame, width:Float, height:Float, depth:Float,
      thickness:Float, ?options:BoltedDrilledOptions):BoltedFace return BoltedFace(id, frame,
    Receiving(options?.size, depth, thickness, options?.through ?? false, options?.material ?? Steel), {
      holes: null,
      width: width,
      height: height,
      thicknessAt: options?.thicknessAt
    });

  public function isClamped():Bool return switch role {
    case Clamped(_, _, _, _): true;
    case _: false;
  };

  /**
   * A face frame at `origin` with +Z along `into` (into the part's material) and +X along `across`; Y follows as Z cross X.
   * `into` and `across` must be perpendicular.
   */
  public static function frameOf(origin:{x:Float, y:Float, z:Float}, into:{x:Float, y:Float, z:Float},
      across:{x:Float, y:Float, z:Float}):AssemblyFrame {
    final z = unit(into), x = unit(across);
    if (Math.abs(z.x * x.x + z.y * x.y + z.z * x.z) > 1e-9) throw "A bolted face's axes must be perpendicular";
    final y = {x: z.y * x.z - z.z * x.y, y: z.z * x.x - z.x * x.z, z: z.x * x.y - z.y * x.x};
    return AssemblyFrames.fromRotationMatrix(origin.x, origin.y, origin.z,
      [x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z]);
  }

  static function unit(v:{x:Float, y:Float, z:Float}):{x:Float, y:Float, z:Float} {
    final length = Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
    if (!(length > 1e-9)) throw "A bolted face's axis has zero length";
    return {x: v.x / length, y: v.y / length, z: v.z / length};
  }

  /** Nominal diameters of engagement a thread in `material` needs. */
  public static function engagementFactor(material:ThreadMaterial):Float return switch material {
    case Steel: 1.0;
    case CastIron: 1.5;
    case Aluminium: 2.0;
  };
}

/**
 * A shoulder or key that locates a bolted part against a thrust in both directions: a step of the part that carries it, `height` proud of the
 * plane the other part seats on, that the other part butts against on each side (a rib either side of a block's base, or a rebate the base sits in).
 * `face` names the `BoltedFace` of this part that the key belongs to (the joint it locates); `length` is the key's extent across the thrust and
 * `thickness` the step's root, the material that carries it in shear, mm. `JointSlip` counts the least of its bearing (`height` x `length`) and its
 * root shear (`thickness` x `length`) as the capacity of a shear load, as it counts a dowel; the friction is then not counted.
 */
typedef LocatingKey = {face:String, height:Float, length:Float, thickness:Float}

/** A dowel hole position in a face frame, mm. */
typedef PinHole = BoltHole;

/**
 * One face of a part where it is located by dowel pins: a pattern of holes of `diameter` (the pin's nominal diameter), reamed H7 for a
 * m6 pin, `depth` deep into this part (the material behind the plane when `through`), in a face frame like `BoltedFace`'s (origin on
 * the mating plane, +Z into the part). Two pinned faces that meet with the same holes and diameter are one dowelled joint:
 * `JointFasteners` derives the pin (ISO 8734, the shortest standard length that engages `ENGAGEMENT_DIAMETERS` diameters in each part), cuts
 * the reamed bore into each part whose geometry does not draw it, and adds the pins to the BOM. `atAssembly` marks a bore the maker
 * leaves to be reamed through the pair once aligned (a catalogue part, whose geometry is not ours to cut, or a joint aligned in the build).
 */
class PinnedFace {
  /** Whether the pin hole goes all the way through the part. */
  public final through:Bool;
  /** The part's own geometry already has these holes (or, a catalogue part, they are made at assembly and not modelled); the derivation cuts none. */
  public final drawn:Bool;
  /** Tolerance fit for the reamed pin bore (default `"H7"`). */
  public final fit:String;

  /** Diameters of engagement each part gives a dowel, at least. */
  public static inline final ENGAGEMENT_DIAMETERS:Float = 1.0;
  /** Air relief left at the bottom of a blind dowel hole, mm. */
  public static inline final RELIEF:Float = 1.0;

  public function new(public final id:String, public final frame:AssemblyFrame, public final holes:Array<PinHole>,
      public final diameter:Float, public final depth:Float, ?options:PinnedFaceOptions) {
    if (id == null || id.trim() == "") throw "A pinned face needs an id";
    if (holes == null || holes.length == 0) throw 'Pinned face "$id" lists no holes';
    if (!(diameter > 0) || !(depth > 0)
      || !Math.isFinite(diameter + depth)) {
      throw 'Pinned face "$id" needs a positive diameter and depth';
    }
    for (hole in holes) {
      if (!Math.isFinite(hole.x)
        || !Math.isFinite(hole.y)) {
        throw 'Pinned face "$id" has a non-finite hole';
      }
    }
    this.through = options?.through ?? false;
    this.drawn = options?.drawn ?? false;
    this.fit = options?.fit ?? "H7";
  }

  /** These pins placed at `frame` (a datum of the part's recording): same holes and fit, new position. */
  public function at(frame:AssemblyFrame):PinnedFace return PinnedFace(id, frame, holes, diameter, depth, {
    through: through,
    drawn: drawn,
    fit: fit
  });

  /** The holes given as points of the part's frame, which `frame` carries onto the face. */
  public static function atPoints(id:String, frame:AssemblyFrame, points:Array<{x:Float, y:Float, z:Float}>,
      diameter:Float, depth:Float, ?options:PinnedFaceOptions):PinnedFace {
    final inverse = AssemblyFrames.inverse(frame);
    return PinnedFace(id, frame, [for (p in points) {
      final at = AssemblyFrames.transformPoint(inverse, p.x, p.y, p.z);
      {
        x: at.x, y: at.y
      };
    }], diameter, depth, options);
  }

  /** The depth a pin can use in this part: the hole less the relief of a blind one. */
  public function usable():Float return through ? depth : depth - RELIEF;
}
