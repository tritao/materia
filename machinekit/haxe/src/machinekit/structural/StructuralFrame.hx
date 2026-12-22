package machinekit.structural;

import cadkit.modeling.Part;
import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.PartNumbers;
import machinekit.component.ProcurementIntent;
import machinekit.component.Solids;
import machinekit.structural.FrameAssembly.CutListLine;
import machinekit.structural.WeldedFrame.FrameSeat;
import machinekit.welding.Weldment;
import machinekit.welding.Weldment.WeldmentSeams;

/** How two members of a frame are joined. */
enum FrameJoining {
  /** A fillet weld, its leg in millimetres. */
  Welded(legSize:Float);
  /** Bolted through a bracket (an extrusion frame's corner bracket or T-nut plate), taken as rigid. */
  Bolted;
}

/** Two members joined. */
typedef FrameJoint = {
  var a:String;
  var b:String;
  var joining:FrameJoining;
}

/**
 * A structural frame: members of a `FrameAssembly` joined into one rigid part, welded (a weldment) or bolted (an
 * extrusion frame), in the frame's own coordinates, carrying the seats its design gives the parts that mount on it. A
 * frame is one body, so it is one member of a machine, not a tree of tubes pretending to hold each other up.
 *
 * Its geometry is the members' union and its stock `cutList()`. Its joints are declared: `seams()` finds each weld in
 * the members' geometry (`Weldment`), and `requireJoints()` also checks that each bolted joint's members touch, so a
 * joint declared between members that do not meet is reported, not drawn. `FrameAnalysis.joined` reads the joints.
 */
class StructuralFrame extends MachineComponent {
  public final frame:FrameAssembly;
  public final members:Array<String>;
  public final seats:Array<FrameSeat>;
  public final joints:Array<FrameJoint>;

  public function new(name:String,
      frame:FrameAssembly,
      members:Array<String>,
      seats:Array<FrameSeat>,
      joints:Array<FrameJoint>,
      material:String = "steel",
      ?drawing:String) {
    if (members.length == 0) throw 'Frame "$name" needs members';
    for (joint in joints) for (id in [joint.a, joint.b])
      if (members.indexOf(id) < 0) throw 'A joint of "$name" names "$id", which is not a member';
    var welded = [for (joint in joints) switch joint.joining {
      case Welded(_): true;
      case Bolted: false;
    }].indexOf(true) >= 0;
    super(PartNumbers.bounded('${welded ? "WELDED" : "BOLTED"}-FRAME-${name.toUpperCase().split(" ").join("-")}'),
      '${welded ? "Welded" : "Bolted"} frame: $name', material, true);
    this.frame = frame;
    this.members = members.copy();
    this.seats = seats.copy();
    this.joints = joints.copy();
    if (drawing != null) declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make(welded ? "welding" : "assembly")));
    addFacet(new EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (seat in seats) addConnector(seat.name, Mount, seat.frame);
  }

  public function cutList():Array<CutListLine> return frame.cutList();

  /** The welded joints as a `Weldment` of the frame's members, its first member the reference. */
  public function weldment():Weldment {
    var result = new Weldment(members[0], members);
    for (joint in joints) switch joint.joining {
      case Welded(legSize): result.join(joint.a, joint.b, legSize);
      case Bolted:
    }
    return result;
  }

  /** The seams of every welded joint, found in the members' geometry, in the frame's coordinates. */
  public function seams():WeldmentSeams {
    var parts = new Map<String, Part>();
    try {
      for (name in members) parts.set(name, frame.geometry(name));
      var found = weldment().find(parts);
      for (part in parts) part.close();
      return found;
    } catch (error:Exception) {
      for (part in parts) part.close();
      throw error;
    }
  }

  /** Throws for a weld whose seam is not there or a bolted joint whose members do not touch (within `contact` mm). */
  public function requireJoints(contact:Float = 0.05):Void {
    seams().require();
    for (joint in joints) switch joint.joining {
      case Welded(_):
      case Bolted:
        var a = frame.geometry(joint.a), b = frame.geometry(joint.b);
        var gap = a.distance(b);
        a.close();
        b.close();
        if (gap > contact) throw 'Bolted joint ${joint.a}-${joint.b}: the members are $gap mm apart';
    }
  }

  /** The box of member `name`, in the frame's coordinates: the part of the frame something is bolted to. */
  public function memberBounds(name:String):{min:Array<Float>, max:Array<Float>} {
    if (members.indexOf(name) < 0) throw 'The frame has no member "$name"';
    var part = frame.geometry(name);
    var bounds = part.shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
    part.close();
    return {min: [low.get_x(), low.get_y(), low.get_z()], max: [high.get_x(), high.get_y(), high.get_z()]};
  }

  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber == null ? designation : drawingNumber, materialSpec()];
    for (line in cutList()) {
      inputs.push(line.designation);
      inputs.push('${line.quantity}');
      inputs.push(ComponentNumberKey.encode(line.totalLength));
    }
    for (joint in joints) inputs.push(joint.a + ":" + joint.b + ":" + switch joint.joining {
      case Welded(leg): "W" + ComponentNumberKey.encode(leg);
      case Bolted: "B";
    });
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    var owned:Array<Part> = [];
    return Solids.building(owned, tracked -> {
      var parts:Array<Part> = [];
      for (name in members) {
        var part = frame.geometry(name);
        tracked.push(part);
        parts.push(part);
      }
      var result = Solids.union(parts);
      tracked.push(result);
      return result;
    });
  }
}
