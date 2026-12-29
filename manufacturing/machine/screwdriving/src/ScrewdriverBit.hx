package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Polygon;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.standard.ScrewDrive;

/** Authored rigid sealing land at the actual head plane; no air/seal physics is implied. */
typedef ScrewdriverVacuumNose = {
  boreRadius:Float,
  headRadius:Float,
  socketDepth:Float
};

/** Replaceable bit and vacuum sleeve. The drive states its fit; the preview is its envelope. */
class ScrewdriverBit extends MachineComponent {
  static inline final TIP_LENGTH:Float = 8;
  static inline final STEM_RADIUS:Float = 3;
  static inline final SLEEVE_BORE:Float = 3.5;
  static inline final SLEEVE_FLOOR:Float = 3;
  /** Authored manufacturing clearance across flats; nominal drive identity stays unchanged. */
  public final fitClearance:Float;
  public final noseBoreRadius:Null<Float>;
  public final noseHeadRadius:Null<Float>;
  public final noseSocketDepth:Null<Float>;
  public var sleeveEnd:Float {
    get return noseSocketDepth == null ? length - TIP_LENGTH : length - noseSocketDepth;
  }

  /**
   * Reference nose sized from the selected screw. The 0.25 mm sealing land is
   * a design input, not a calibrated vacuum rating. Existing constructor calls
   * retain their original envelope.
   */
  public static function forSocketScrew(screw:materia.machine.standard.SocketHeadCapScrew,
      length:Float = 45,
      ?sleeveRadius:Float,
      fitClearance:Float = 0):ScrewdriverBit {
    if (screw == null) throw "A screw-specific bit needs its actual screw";
    final head = screw.spec.headDiameter / 2;
    return ScrewdriverBit(screw.screwDrive(),
      length,
      sleeveRadius ?? Math.max(4, head + 1),
      fitClearance,
      {boreRadius: head - 0.25, headRadius: head, socketDepth: screw.spec.socketDepth});
  }

  public function new(public final drive:ScrewDrive,
      public final length:Float = 45,
      public final sleeveRadius:Float = 6,
      fitClearance:Float = 0,
      ?vacuumNose:ScrewdriverVacuumNose) {
    if (!Math.isFinite(fitClearance) || fitClearance < 0) throw "Bit fit clearance must be finite and non-negative";
    if (drive == null || !Math.isFinite(length) || length <= TIP_LENGTH + SLEEVE_FLOOR || !Math.isFinite(sleeveRadius)
      || sleeveRadius <= SLEEVE_BORE) {
      throw "Screwdriver bit needs a drive and positive finite dimensions";
    }
    if (vacuumNose != null) {
      for (value in [vacuumNose.boreRadius, vacuumNose.headRadius, vacuumNose.socketDepth]) {
        if (!Math.isFinite(value) || value <= 0) throw "Vacuum nose needs finite positive head, bore and depth";
      }
      if (vacuumNose.boreRadius >= Math.min(vacuumNose.headRadius, sleeveRadius)
        || vacuumNose.socketDepth >= TIP_LENGTH) {
        throw "Vacuum nose needs a sealing land and exposed bit tip";
      }
      switch drive {
        case HexSocket(size):
          if (vacuumNose.boreRadius <= (size - fitClearance) / Math.sqrt(3)) throw "Vacuum nose blocks its hex bit";
        case _:
          throw "Screw-specific vacuum nose needs a hex socket bit";
      }
    }
    final readable = "CUSTOM-SCREWDRIVER-BIT-" + '$drive' + "-L" + materia.machine.component.Dimension.format(length)
      + "-R" + materia.machine.component.Dimension.format(sleeveRadius)
      + (fitClearance == 0 ? "" : "-C" + materia.machine.component.Dimension.format(fitClearance))
      + (vacuumNose == null
      ? "" : '-NOSE${vacuumNose.boreRadius}-HEAD${vacuumNose.headRadius}-DEPTH${vacuumNose.socketDepth}');
    super(materia.machine.component.PartNumbers.bounded(readable),
      "Replaceable screwdriver bit and vacuum sleeve",
      "steel",
      true);
    this.fitClearance = fitClearance;
    noseBoreRadius = vacuumNose?.boreRadius;
    noseHeadRadius = vacuumNose?.headRadius;
    noseSocketDepth = vacuumNose?.socketDepth;
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    final data = driveData();
    if (data.size == "") throw "Screwdriver bit needs a drive size";
    switch drive {
      case HexSocket(size), HexHead(size), Slot(size):
        if (!Math.isFinite(size) || size <= 0) throw "Screwdriver bit needs a positive drive size";
      case Cross(size):
        if (size < 0) throw "Screwdriver bit needs a non-negative cross size";
      case Hexalobular(size):
        if (size == "") throw "Screwdriver bit needs a hexalobular size";
    }
    switch drive {
      case HexSocket(size):
        if (fitClearance >= size) throw "Bit fit clearance must leave a positive hex profile";
      case _:
        if (fitClearance != 0) throw "Bit fit clearance requires an authored hex-socket profile";
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("tcp", Mount, AssemblyFrames.translation(0, 0, length));
    addPort({name: "vacuum", kind: Vacuum, role: Consumer, iface: ScrewdrivingInterfaces.vacuum(), required: true});
    var pieces = [
      materia.machine.component.CollisionHullFacet.cylinder(STEM_RADIUS, 0, length - TIP_LENGTH),
      materia.machine.component.CollisionHullFacet.cylinder(sleeveRadius, 0, SLEEVE_FLOOR)
    ];
    final sleeve = PartRecordings.evaluate(recordSleeve);
    final tip = PartRecordings.evaluate(recordTip);
    {
      defer {
        sleeve.close();
        tip.close();
      }
      pieces = pieces.concat(materia.machine.component.CollisionHullFacet.fromExtrusion(sleeve,
        SLEEVE_FLOOR,
        length - TIP_LENGTH).hulls);
      pieces = pieces.concat(materia.machine.component.CollisionHullFacet.fromExtrusion(tip,
        length - TIP_LENGTH, length).hulls);
    }
    if (noseBoreRadius != null) {
      final nose = PartRecordings.evaluate(recordNose);
      defer nose.close();
      pieces = pieces.concat(materia.machine.component.CollisionHullFacet.fromExtrusion(nose,
        length - TIP_LENGTH,
        sleeveEnd).hulls);
    }
    addFacet(materia.machine.component.CollisionHullFacet(pieces));
  }
  public function matches(other:ScrewDrive):Bool return switch drive {
    case HexSocket(a):
      switch other {
        case HexSocket(b):
          a == b;
        default:
          false;
      }
    case Hexalobular(a):
      switch other {
        case Hexalobular(b):
          a == b;
        default:
          false;
      }
    case Cross(a):
      switch other {
        case Cross(b):
          a == b;
        default:
          false;
      }
    case HexHead(a):
      switch other {
        case HexHead(b):
          a == b;
        default:
          false;
      }
    case Slot(a):
      switch other {
        case Slot(b):
          a == b;
        default:
          false;
      }
  };

  public function driveData():materia.process
    .screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriverBit return switch drive {
      case HexSocket(size):
        {kind: "hex-socket", size: '$size'};
      case Hexalobular(size):
        {kind: "hexalobular", size: size};
      case Cross(size):
        {kind: "cross", size: '$size'};
      case HexHead(size):
        {kind: "hex-head", size: '$size'};
      case Slot(size):
        {kind: "slot", size: '$size'};
    };
  function driveNumber(exact:Bool):String return switch drive {
    case HexSocket(size): "HX"
      + (exact
      ? materia.machine.component.ComponentNumberKey.encode(size) : materia.machine.component.Dimension.format(size));
    case Hexalobular(size): "TX" + size.toUpperCase();
    case Cross(size): "PH" + size;
    case HexHead(size): "HH"
      + (exact
      ? materia.machine.component.ComponentNumberKey.encode(size) : materia.machine.component.Dimension.format(size));
    case Slot(size): "SL"
      + (exact
      ? materia.machine.component.ComponentNumberKey.encode(size) : materia.machine.component.Dimension.format(size));
  };
  override function get_bom():materia.machine.component.BomItem {
    final item = super.get_bom();
    final nose = noseBoreRadius == null || noseHeadRadius == null || noseSocketDepth == null ? ""
      : '-N${materia.machine.component.Dimension.format(noseBoreRadius)}x${materia.machine.component.Dimension.format(noseHeadRadius)}x${materia.machine.component.Dimension.format(noseSocketDepth)}';
    final partNumber = materia.machine.component.PartNumbers
      .bounded('BIT-${driveNumber(false)}-L${materia.machine.component.Dimension.format(length)}-R${materia.machine.component.Dimension.format(sleeveRadius)}'
      + (fitClearance == 0 ? "" : '-C${materia.machine.component.Dimension.format(fitClearance)}') + nose);
    return {
      partNumber: partNumber,
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }
  override public function revisionFingerprint():Null<String> {
    final fields = [
      "screwdriver-bit",
      materialSpec(),
      driveNumber(true),
      materia.machine.component.ComponentNumberKey.encode(length),
      materia.machine.component.ComponentNumberKey.encode(sleeveRadius),
      materia.machine.component.ComponentNumberKey.encode(fitClearance)
    ];
    if (noseBoreRadius != null && noseHeadRadius != null && noseSocketDepth != null) {
      fields.push(materia.machine.component.ComponentNumberKey.encode(noseBoreRadius));
      fields.push(materia.machine.component.ComponentNumberKey.encode(noseHeadRadius));
      fields.push(materia.machine.component.ComponentNumberKey.encode(noseSocketDepth));
    }
    return materia.machine.component.BomRevision.fingerprint(fields.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // Hex socket bits retain their actual across-flats tip. Symbolic drives use
    // an envelope until their manufacturing profiles are specified.
    final parts:Array<Feature> = [
      b.label(b.cylinderZ(STEM_RADIUS, 0, length - TIP_LENGTH), "Shank"),
      b.label(recordTip(b), "Bit"),
      b.label(recordSleeve(b), "Vacuum sleeve")
    ];
    if (noseBoreRadius != null) parts.push(b.label(recordNose(b), "Vacuum nose"));
    return b.label(b.unionAll(parts), "Bit and sleeve");
  }
  function recordTip(b:DocumentBuilder):Feature return switch drive {
    case HexSocket(size):
      if (fitClearance >= size) throw "Bit fit clearance must leave a positive hex profile";
      b.extrude(b.polygon(Polygon.regular(6, size - fitClearance),
        Plane(Vector(0, 0, length - TIP_LENGTH), Vector.X(), Vector.Z())), TIP_LENGTH);
    case _:
      b.cylinderZ(STEM_RADIUS, length - TIP_LENGTH, length);
  };
  function recordSleeve(b:DocumentBuilder):Feature return b.cutAll(b.cylinderZ(sleeveRadius, 0, length - TIP_LENGTH),
    [b.cylinderZ(SLEEVE_BORE, SLEEVE_FLOOR, length - TIP_LENGTH + 0.1)], ["Sleeve bore"]);
  function recordNose(b:DocumentBuilder):Feature {
    final bore = noseBoreRadius;
    if (bore == null) throw "Vacuum nose geometry needs a bore radius";
    return b.cutAll(b.cylinderZ(sleeveRadius, length - TIP_LENGTH, sleeveEnd),
      [b.cylinderZ(bore, length - TIP_LENGTH - 0.1, sleeveEnd + 0.1)], ["Nose bore"]);
  }
}
