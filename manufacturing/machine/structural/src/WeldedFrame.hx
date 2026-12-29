package materia.machine.structural;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ProcurementIntent;
import materia.machine.structural.FrameAssembly.CutListLine;

/** A place the frame's design gives a part that mounts on it: a connector frame in the frame's coordinates, its +Z out of the frame. */
typedef FrameSeat = {
  var name:String;
  var frame:AssemblyFrame;
}

/** Two members welded together, with the fillet leg in millimetres. */
typedef FrameWeld = {
  var a:String;
  var b:String;
  var legSize:Float;
}

typedef WeldedFrameSpec = {
  members:Array<String>,
  seats:Array<FrameSeat>,
  welds:Array<FrameWeld>
}

typedef WeldedFrameRevision = {
  inputs:Array<Float>,
  generatorVersion:Int
}

/**
 * A welded structural frame: members of a `FrameAssembly` cut and welded into one rigid part, in the frame's own
 * coordinates, carrying the seats its design gives the parts that mount on it. A weldment is one body, so it is one
 * member of a machine, not a tree of tubes pretending to hold each other up.
 *
 * Its geometry is the members' union and its stock `cutList()`. Its welds are declared, and
 * `Weldment.seamsOfWeldedFrame` finds each one in the members' geometry, so a weld declared between members that do not
 * meet is reported, not drawn.
 */
class WeldedFrame extends MachineComponent {
  public final members:Array<String>;
  public final seats:Array<FrameSeat>;
  public final welds:Array<FrameWeld>;
  final revisionInputs:Array<Float>;
  final generatorVersion:Int;

  public function new(drawing:String,
      name:String,
      public final frame:FrameAssembly,
      spec:WeldedFrameSpec,
      revision:WeldedFrameRevision,
      material:String = "steel") {
    final revisionInputs = revision.inputs;
    final generatorVersion = revision.generatorVersion;
    final members = spec.members;
    final seats = spec.seats;
    final welds = spec.welds;
    if (revisionInputs == null || revisionInputs.length == 0 || generatorVersion < 1)
      throw "Welded frame needs its design inputs and generator version";
    if (members.length == 0) throw 'Welded frame "$name" needs members';
    for (weld in welds) {
      for (id in [weld.a,
        weld.b]) {
        if (!members.contains(id)) throw 'Weld of "$name" names "$id", which is not a member';
      }
    }
    super('WELDED-FRAME-${name.toUpperCase().split(" ").join("-")}', 'Welded frame: $name', material, true);
    this.members = members.copy();
    this.seats = seats.copy();
    this.welds = welds.copy();
    this.revisionInputs = revisionInputs.copy();
    this.generatorVersion = generatorVersion;
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("welding")));
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    for (seat in seats) addConnector(seat.name, Mount, seat.frame);
  }

  public function cutList():Array<CutListLine> return frame.cutList();

  /** The box of member `name`, in the frame's coordinates: the part of the frame something is bolted to. */
  public function memberBounds(name:String):{min:Array<Float>, max:Array<Float>} {
    if (!members.contains(name)) throw 'Welded frame has no member "$name"';
    final part = frame.geometry(name);
    final bounds = part.shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
    part.close();
    return {min: [low.get_x(), low.get_y(), low.get_z()], max: [high.get_x(), high.get_y(), high.get_z()]};
  }

  override public function revisionFingerprint():Null<String> {
    final inputs = [drawingNumber, materialSpec()];
    for (value in revisionInputs) inputs.push(ComponentNumberKey.encode(value));
    return BomRevision.fingerprint(inputs.join("|"), generatorVersion);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return frame.recordMembers(b, members, "Weldment");
}
