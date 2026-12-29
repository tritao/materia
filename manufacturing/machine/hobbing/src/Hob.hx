package materia.machine.hobbing;

import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentDisplayMesh;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.motion.PrecisionErrors;
import materia.assembly.AssemblyFrames;
import std.thread.Once;

/** Physical tool envelope, generated from the same rack/HobDesign as the rake cutter.
    The optional detailed B-rep uses its rake sections, with explicit assumed relief. */
class Hob extends MachineComponent {
  public final design:HobDesign;
  public final target:GearSpec;
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.length("outside", 32),
    P.length("bore", 16),
    P.length("height", 40),
    P.scalar("module", 0.3, 0.000001),
    P.count("teeth", 200),
    P.length("faceWidth", 8),
    P.scalar("pressureAngle", 20 * Math.PI / 180, 0.000001),
    P.scalar("profileShift", 0),
    P.length("cutterTipRadius", 0.114),
    P.length("tipFilletRadius", 0.015),
    P.count("starts", 1),
    P.count("gashes", 12),
    P.scalar("rake", 0),
    P.scalar("rootHeight", 0.3),
    P.flag("detailed", false),
    P.flag("renderTeeth", false),
    P.scalar("landFraction", 0.6, 0.05),
    P.scalar("reliefAngle", 3 * Math.PI / 180, 0),
    P.length("fluteExtraDepth", 0.5),
    P.length("edgeTolerance", 0.0005),
    P.length("surfaceTolerance", 0.01),
    P.length("faceKeyWidth", 0),
    P.length("faceKeyDepth", 2.2),
    P.length("keywayWidth", 0),
    P.length("keywayDepth", 2.3),
    P.length("radialRunout", 0.002),
    P.length("axialRunout", 0.002),
    P.length("profileError", 0.001)
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.hob", parameters(), v -> Hob(v))
      .numbered(v -> 'HOB-ASSUMED-M${Dimension.format(v.number("module"))}-D${Dimension.format(v.number("outside"))}-B${Dimension.format(v.number("bore"))}-${v.integer("starts")}S-${v.integer("gashes")}G')
      .procured(_ -> NotSupplied).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("module", "mm", null, null,
          v.number("module")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("outside", "mm", null, null,
          v.number("outside")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("bore", "mm", null, null, v.number("bore")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("starts", "1", null, null,
          v.integer("starts")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("gashes", "1", null, null,
          v.integer("gashes"))
      ]));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("HOB-" + Dimension.format(v.number("outside")) + "-" + v.integer("gashes") + "-" + v.integer("starts"),
      "Conjugate rack hob; optional detailed relieved teeth",
      "carbide",
      false,
      v);
    target = GearSpec(v.number("module"),
      v.integer("teeth"),
      v.number("faceWidth"),
      Involute(v.number("pressureAngle")),
      false,
      v.number("profileShift"), {
        cutterTipRadius: v.number("cutterTipRadius"),
        tipFilletRadius: v.number("tipFilletRadius")
      });
    design = HobDesign(ConjugateRack.of(target.profile()),
      v.integer("starts"),
      v.number("outside"),
      v.integer("gashes"),
      v.number("rake"),
      v.number("rootHeight"));
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v,
      [{name: "radialRunout", unit: "mm"}, {name: "axialRunout", unit: "mm"}, {name: "profileError", unit: "mm"}]));
    if (parameterNumber("bore")
      >= design.pitchDiameter - 2 * design.rootHeight) {
      throw "hob bore breaks into cutter roots";
    }
    if (parameterNumber("landFraction") >= 0.95 || parameterNumber("reliefAngle") >= Math.PI / 6
      || parameterNumber("edgeTolerance") <= 0 || parameterNumber("surfaceTolerance") <= 0
      || parameterNumber("surfaceTolerance") >= design.outsideDiameter / 4) {
      throw "invalid hob land geometry/tolerance";
    }
    if (parameterNumber("keywayWidth") > 0 && (parameterNumber("keywayWidth") >= parameterNumber("bore")
      || parameterNumber("keywayDepth") + parameterNumber("bore") / 2 >= design.pitchDiameter
      / 2 - design.rootHeight - parameterNumber("fluteExtraDepth"))) {
      throw "hob keyway breaks into cutter roots";
    }
    if (v.boolean("detailed") || v.boolean("renderTeeth")) {
      final core = design.pitchDiameter / 2 - design.rootHeight - parameterNumber("fluteExtraDepth");
      if (parameterNumber("bore") / 2 >= core) throw "hob flutes break into bore";
      if (core
        <= design.outsideDiameter / 2 * Math.abs(Math.sin(design.rake))) {
        throw "hob flute floor misses rake plane";
      }
      if (parameterNumber("height") / design.axialPitch > 512) throw "detailed hob exceeds 512 teeth per land";
    }
    if (v.boolean("renderTeeth")
      && !v.boolean("detailed")) {
      addFacet(ComponentDisplayMesh(() -> HobMesh.build(this)));
    }
    addConnector("centre", Axis, AssemblyFrames.axial(0, 0, parameterNumber("height") / 2));
  }
  /** Captures the supplied design and enough generating geometry for an exact recipe rebuild. */
  public static function fromDesign(design:HobDesign,
      target:GearSpec,
      length:Float = 40,
      bore:Float = 16,
      detailed:Bool = false,
      renderTeeth:Bool = false):Hob {
    if (target.internal) throw "hob tool part requires an external generating target";
    final v = ComponentValues().setBoolean("detailed", detailed).setBoolean("renderTeeth",
      renderTeeth).setNumber("outside",
      design.outsideDiameter).setNumber("height",
      length).setNumber("bore",
      bore).setNumber("module",
      target.module).setInteger("teeth",
      target.teeth).setNumber("faceWidth",
      target.faceWidth).setNumber("pressureAngle",
      target.form.pressureAngle()).setNumber("profileShift",
      target.profileShift).setNumber("cutterTipRadius",
      target.cutterTipRadius).setNumber("tipFilletRadius",
      target.tipFilletRadius).setInteger("starts",
      design.starts).setInteger("gashes",
      design.gashes).setNumber("rake",
      design.rake).setNumber("rootHeight",
      design.rootHeight);
    final result = Hob(v);
    // Reject a target that happens to share module/angle but has a different recovered rack.
    for (g in 0...design.gashes) {
      final a = design.rakeFaceRegion(g);
      final b = result.design.rakeFaceRegion(g);
      if (a.length != b.length) throw "hob design and target rack differ";
      for (i in 0...a.length) {
        if (Math.abs(a[i].x - b[i].x) + Math.abs(a[i].y - b[i].y) + Math.abs(a[i].z - b[i].z)
          > 1e-8) {
          throw "hob design and target rack differ";
        }
      }
    }
    return result;
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  /** The plain hob, its teeth filled to the outside diameter; the detailed solid is not recorded (`geometry`). */
  override public function record(b:DocumentBuilder,
      detail:ComponentDetail):Null<Feature> return values().boolean("detailed")
    ? null : recordEnvelope(b);

  function recordEnvelope(b:DocumentBuilder):Feature {
    final body = ComponentEnvelopes.recordAnnular(b, values());
    return parameterNumber("faceKeyWidth") == 0 ? body : b.label(b.cutAll(body, [recordFaceKey(b)], ["Face key"]),
      "Keyed body");
  }

  /** End-face key, outside the plain centring bore; one slot, as specified for
      the hob purchase. Width/depth are assumed pending the tool maker's sheet. */
  function recordFaceKey(b:DocumentBuilder):Feature {
    final half = parameterNumber("faceKeyWidth") / 2;
    return b.boxBetween(0, parameterNumber("outside") / 2, -half, half, -0.1, parameterNumber("faceKeyDepth"));
  }

  /** The recorded hob, or for a detailed one its toothed solid: thousands of unnamed faces from the generating cutter
      (`HobSolid`), which no recorded step describes. */
  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (isRecorded()) return super.geometry(detail);
    if (detail == Envelope) return PartRecordings.evaluate(recordEnvelope);
    final body = HobSolid.build(this);
    if (parameterNumber("faceKeyWidth") == 0) return body;
    defer body.close();
    // The detailed solid carries no names (HobSolid); its slot cut stays unnamed with it.
    final bare = GeometryNamingPolicy.applyToPart(PartRecordings.evaluate(recordFaceKey), DisplayOnly);
    defer bare.close();
    final keyed = body.subtractAll([bare]);
    return keyed;
  }
}
