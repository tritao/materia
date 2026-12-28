package machinekit.foam;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import machinekit.catalog.Catalog;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import machinekit.component.Procurement.ProcurementCodec;
import materia.assembly.AssemblyFrames;

typedef TensionSpringSpec = {
  var designation:String;
  /** Stiffness, N/mm, and the pull it starts to stretch at (initial tension), N. */
  var rate:Float;
  var preload:Float;
  /** Stretch it is rated for, mm. */
  var maxExtension:Float;
  var outerDiameter:Float;
  var wireDiameter:Float;
  /** Coiled body length and the length of each end loop, mm. */
  var bodyLength:Float;
  var loopLength:Float;
}

/**
 * An extension spring that keeps a hot wire taut: one loop hooks on the comb's holder (`anchor`), the wire ties to
 * the other (`hook`). The wire's length changes as the cutter tapers and as the wire heats, and the spring takes
 * that up; its pull at an extension is `tension(extension)`.
 */
class TensionSpring extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<TensionSpringSpec>>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final spec:TensionSpringSpec;

  public static function catalog():Catalog<TensionSpringSpec> {
    return table.get(() -> Catalog("tension spring", s -> s.designation, [
      {
        designation: "EXT-SPRING-12x80-0.35",
        rate: 0.35,
        preload: 20.0,
        maxExtension: 60.0,
        outerDiameter: 12.0,
        wireDiameter: 1.6,
        bodyLength: 80.0,
        loopLength: 10.0
      }
    ], _ -> ({
      source: "Assumed: sized to hold a 0.4 mm NiCr wire at 20 to 40 N over its stretch; not a vendor part",
      standard: null,
      standardEdition: null,
      dimensionKind: Unverified,
      conformance: GenericApproximation,
      verifiedFields: []
    })));
  }

  public function new(designation:String = "EXT-SPRING-12x80-0.35") {
    final row = catalog().get(designation);
    super(designation, 'Extension spring, ${row.rate} N/mm, ${row.preload} N initial tension', "spring steel");
    spec = row;
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("anchor", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("hook", Mount, AssemblyFrames.axial(0, 0, length()));
  }

  /** Free length, loop to loop, mm. */
  public function length():Float return spec.bodyLength + 2 * spec.loopLength;

  /** Pull at `extension` millimetres of stretch, N. */
  public function tension(extension:Float):Float {
    if (!Math.isFinite(extension) || extension < 0 || extension > spec.maxExtension)
      throw 'Spring ${spec.designation} is not rated for $extension mm of stretch';
    return spec.preload + spec.rate * extension;
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.foam.tension-spring", [
      ComponentRecipeSupport.catalog("designation", catalog(), "EXT-SPRING-12x80-0.35")
    ], v -> TensionSpring(v.token("designation")))
      .numbered(v -> v.token("designation"))
      .procured(_ -> Buy(null, null, null))
      .requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          ProcurementCodec.requirement("rate", "N/mm", null, null, row.rate),
          ProcurementCodec.requirement("preload", "N", null, null, row.preload),
          ProcurementCodec.requirement("maxExtension", "mm", row.maxExtension),
          ProcurementCodec.requirement("outerDiameter", "mm", null, null, row.outerDiameter)
        ];
      }));
  }

  override public function componentType():Null<ComponentType>
    return isExactly(TensionSpring) ? recipeType() : null;

  override public function values():ComponentValues
    return ComponentValues().setToken("designation", designation).setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    final r = spec.outerDiameter / 2;
    final loop = spec.loopLength;
    final wire = spec.wireDiameter;
    return PartRecordings.evaluate(b -> {
      if (detail == Envelope) return b.label(b.cylinderZ(r, 0, length()), "envelope");
      final body = b.label(b.cylinderZ(r, loop, loop + spec.bodyLength), "coil");
      // Each end loop is a turn of wire bent up into a plane through the axis, from the loop's tip to half a wire's
      // thickness into the coil (drawn as its envelope), where it leaves the last turn; its eye stays clear of the coil.
      // A ring is a cylinder across the plane whose seam (its local +X) is turned towards the coil, into the cap the coil
      // takes off, so the ring's outer side stays one face.
      final ring = (loop + wire / 2) / 2;
      function endLoop(centre:Float, towardCoil:Float, tag:String):Feature {
        function cylinder(radius:Float, width:Float, name:String):Feature
          return b.label(b.placeIn(b.cylinder(radius, width),
            Plane(Vector(0, width / 2, centre), Vector(0, 0, towardCoil), Vector(0, -1, 0))), name);
        return b.cutAll(cylinder(ring, wire, tag), [cylinder(ring - wire, 2 * wire, tag + "-eye")]);
      }
      return b.unionAll([body, endLoop(ring, 1, "anchor-loop"), endLoop(length() - ring, -1, "hook-loop")]);
    });
  }
}
