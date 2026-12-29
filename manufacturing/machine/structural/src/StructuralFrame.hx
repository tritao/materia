package materia.machine.structural;

import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumbers;
import materia.machine.component.ProcurementIntent;
import materia.machine.structural.FrameAssembly.CutListLine;
import materia.machine.structural.WeldedFrame.FrameSeat;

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
 * Its geometry is the members' union and its stock `cutList()`. Its joints are declared: `Weldment.seamsOfStructuralFrame`
 * finds each weld in the members' geometry, and `Weldment.requireStructuralJoints` / `requireBoltedJoints()` checks that
 * each joint's members touch, so a joint declared between members that do not meet is reported, not drawn.
 * `FrameAnalysis.joined` reads the joints.
 */
class StructuralFrame extends MachineComponent {
  public final members:Array<String>;
  public final seats:Array<FrameSeat>;
  public final joints:Array<FrameJoint>;

  public function new(name:String,
      public final frame:FrameAssembly,
      members:Array<String>,
      seats:Array<FrameSeat>,
      joints:Array<FrameJoint>,
      material:String = "steel",
      ?drawing:String) {
    if (members.length == 0) throw 'Frame "$name" needs members';
    for (joint in joints) {
      for (id in [joint.a, joint.b]) {
        if (!members.contains(id)) throw 'A joint of "$name" names "$id", which is not a member';
      }
    }
    final welded = [for (joint in joints) switch joint.joining {
      case Welded(_): true;
      case Bolted: false;
    }].contains(true);
    super(PartNumbers.bounded('${welded ? "WELDED" : "BOLTED"}-FRAME-${name.toUpperCase().split(" ").join("-")}'),
      '${welded ? "Welded" : "Bolted"} frame: $name', material, true);
    this.members = members.copy();
    this.seats = seats.copy();
    this.joints = joints.copy();
    if (drawing != null) declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make(welded ? "welding" : "assembly")));
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (seat in seats) addConnector(seat.name, Mount, seat.frame);
  }

  public function cutList():Array<CutListLine> return frame.cutList();

  /** Throws for a bolted joint whose members do not touch (within `contact` mm). */
  public function requireBoltedJoints(contact:Float = 0.05):Void {
    for (joint in joints) {
      if (joint.joining.match(Bolted)) {
        final a = frame.geometry(joint.a);
        final b = frame.geometry(joint.b);
        final gap = a.distance(b);
        a.close();
        b.close();
        if (gap > contact) throw 'Bolted joint ${joint.a}-${joint.b}: the members are $gap mm apart';
      }
    }
  }

  /** The box of member `name`, in the frame's coordinates: the part of the frame something is bolted to. */
  public function memberBounds(name:String):{min:Array<Float>, max:Array<Float>} {
    if (!members.contains(name)) throw 'The frame has no member "$name"';
    final part = frame.geometry(name);
    final bounds = part.shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
    part.close();
    return {min: [low.get_x(), low.get_y(), low.get_z()], max: [high.get_x(), high.get_y(), high.get_z()]};
  }

  override public function revisionFingerprint():Null<String> {
    final inputs = [drawingNumber ?? designation, materialSpec()];
    for (line in cutList()) {
      inputs.push(line.designation);
      inputs.push('${line.quantity}');
      inputs.push(ComponentNumberKey.encode(line.totalLength));
    }
    for (joint in joints) {
      inputs.push(joint.a + ":" + joint.b + ":" + switch joint.joining {
        case Welded(leg): "W" + ComponentNumberKey.encode(leg);
        case Bolted: "B";
      });
    }
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return frame.recordMembers(b, members, "Frame");
}
