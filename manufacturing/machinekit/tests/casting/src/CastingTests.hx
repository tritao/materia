import machinekit.component.ComponentParameter;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.structural.MineralCasting;
import machinekit.structural.MineralFoundation;
import machinekit.structural.CastInsert;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingPatterns;
import machinekit.structural.FoundationIntegrity;
import machinekit.structural.MineralFoundation.CastInsertPlacement;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;
import materialkit.MaterialLibrary;

/** Exercises persistence, physical partitioning and layout validation through public APIs. */
class CastingTests {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function near(a:Float, b:Float, tolerance:Float, label:String):Void check(Math.abs(a - b) <= tolerance,
    '$label: $a vs $b');

  static function rejects(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }

  public static function main():Void run();

  public static function run():Void {
    final input = P.resolve(InputProbe.parameters(), ComponentValues().setNumber("length", 25));
    final probe = InputProbe(input);
    input.setNumber("length", 999);
    near(probe.parameterNumber("length"), 25, 0, "constructor owns its inputs");
    final snapshot = probe.values();
    snapshot.setNumber("length", 888);
    near(probe.parameterNumber("length"), 25, 0, "values are snapshots");
    probe.setMaterial("aluminium 6061");
    check(probe.values().token("material") == "aluminium 6061", "current material is serialized");
    check(probe.parameterCount("count") == 2 && probe.parameterToken("label") == "reference", "typed inputs");
    rejects(() -> P.resolve(InputProbe.parameters(), ComponentValues().setNumber("typo", 1)),
      "unknown constructor input");
    rejects(() -> P.resolve(InputProbe.parameters(), ComponentValues().setNumber("length", Math.NaN)),
      "nonfinite input");
    rejects(() -> P.resolve(InputProbe.parameters(),
      ComponentValues().setToken("length", "x")), "wrong input type");
    rejects(() -> P.resolve([P.length("x", 1), P.length("x", 2)]), "duplicate schema input");
    final type = InputProbe.recipeType();
    check(type.key(type.resolve(ComponentValues().setNumber("length",
      25).setToken("material", "aluminium 6061"))) == type.key(probe.values()),
      "constructor and recipe use the same resolver");
    rejects(() -> type.resolve(ComponentValues().setNumber("typo", 1)), "unknown recipe input");

    final core = CastingPatterns.box("core",
      materia.casting.CastingFeature.CastingFeatureKind.Lightening,
      [],
      120,
      100,
      60, {
        z: 20
      });
    final v = ComponentValues().setNumber("width", 200).setNumber("depth", 180).setNumber("height",
      100).setToken("features",
      CastingPatterns.encode([core]));
    final casting = MineralCasting(v);
    final shape = casting.geometry();
    near(shape.volume(), 200 * 180 * 100 - 120 * 100 * 60, 1e-5, "core removes only its own volume");
    near(casting.castingByWeight().kg, shape.volume() * 1e-9 * 2400, 1e-9, "casting mass uses shared density");
    shape.close();
    final registry = machinekit.milling.MillingComponents.registry();
    final parts:Array<MachineComponent> = [
      casting,
      CastInsert(ComponentValues().setToken("role", "generic-mount")),
      CastInsert(ComponentValues().setToken("role", "threaded-anchor").setToken("body",
        materia.casting.InsertSpec.InsertBodyCodec
        .encode(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Cylinder(12,
        40))))),
      machinekit.milling.MillSupportTray(ComponentValues().setNumber("width",
        1200).setNumber("depth", 900).setNumber("millX",
        -80).setNumber("millY",
        30))
    ];
    for (part in parts) {
      final recipe = part.componentType();
      if (recipe == null) throw "Missing casting recipe";
      final rebuilt = registry.byId(recipe.id).create(part.values());
      check(recipe.key(part.values()) == recipe.key(rebuilt.values()), "recipe roundtrip");
      near(part.massProperties().mass, rebuilt.massProperties().mass, 1e-9, "roundtrip mass");
      final solid = rebuilt.geometry();
      check(solid.valid() && solid.solidCount() == 1, "registered casting/insert/tray is one valid solid");
      solid.close();
    }
    rejects(() -> MineralCasting(ComponentValues().setToken("material", "steel")), "casting material lock");
    rejects(() -> CastInsert(ComponentValues().setToken("role", "generic-mount").setNumber("positionTolerance",
      0)),
      "insert tolerance positive");
    rejects(() -> CastInsert(ComponentValues().setToken("role", "generic-mount").setNumber("width", 40)),
      "obsolete insert dimensions are rejected instead of overriding the typed body");
    rejects(() -> MineralCasting(ComponentValues().setNumber("cornerChamfer", 400)), "oversized chamfer");
    rejects(() -> CastingPatterns.decode('[{"id":"missing-dimensions"}]'), "malformed feature");
    rejects(() -> CastingPatterns.encode([core, core]), "duplicate feature ids");
    rejects(() -> CastingPatterns.grid({
      width: 100,
      depth: 100,
      height: 100,
      wall: 60,
      sole: 20,
      roof: 20,
      rib: 25
    }), "impossible core dimensions");
    final cores = CastingPatterns.grid({
      width: 650,
      depth: 550,
      height: 120,
      wall: 30,
      sole: 20,
      roof: 20,
      rib: 25
    });
    check(cores.length == 4, "cross-ribbed layout has four cores");

    final insert = CastInsert(CastInsert.boxValues(40, 30, 20).setToken("role", "generic-mount").setToken("label",
      "test mount"));
    final placements:Array<CastInsertPlacement> = [{
      id: "seat",
      purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
      part: insert,
      openings: [CastingPatterns.face("body.z-max"), CastingPatterns.face("body.x-max")],
      pose: F.translation(80, 0, 90)
    }];
    var breakout = "";
    try MineralFoundation(v,
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GenericMount,
        part: insert,
        openings: [CastingPatterns.face("body.z-max")],
        pose: F.translation(80, 0, 90)
      }]) catch (error:Exception) breakout = '$error';
    check(breakout.contains("Undeclared casting breakout: insert-seat body.x-max"),
      "source insert recess openings are declared by the caller");
    final foundation = MineralFoundation(v, placements);
    final poses = foundation.solvedPoses();
    final body = foundation.body.geometry();
    final seatPose = poses.get("seat");
    if (seatPose == null) throw "Missing seat pose";
    final posed = PosedParts();
    final steel = posed.posed(insert, seatPose);
    posed.close();
    final common = body.intersect(steel);
    near(common.volume(), 0, 1e-5, "insert has a matching recess, no double-counted volume");
    near(body.volume(), 200 * 180 * 100 - 120 * 100 * 60 - 40 * 30 * 10, 1e-5, "only embedded steel displaces casting");
    common.close();
    steel.close();
    body.close();
    check(!FoundationIntegrity.check(foundation).hasErrors(), "nominal insert planes");
    final movedSeat = poses.get("seat");
    if (movedSeat == null) throw "Missing seat pose";
    poses.set("seat", AssemblyFrame(movedSeat.x, movedSeat.y, movedSeat.z + 0.02, movedSeat.qx, movedSeat.qy,
      movedSeat.qz, movedSeat.qw));
    check(FoundationIntegrity.check(foundation, poses).hasErrors(), "insert plane displacement is detected");
    check(FoundationIntegrity.checkMounts(foundation, [{name: "bad", parent: "casting"}]).hasErrors(),
      "precision mount requires steel");
    check(!FoundationIntegrity.checkMounts(foundation, [{name: "good", parent: "seat"}]).hasErrors(),
      "steel precision mount");
    final directTable = MachineAssembly();
    directTable.include("foundation", foundation);
    directTable.addComponent("table", machinekit.hobbing.TableHousing());
    directTable.addMate("direct table", "fixed", "foundation/casting", "top", "table", "mount");
    check(FoundationIntegrity.checkMounts(directTable, []).items.count(i -> i.subject == "direct table") == 1,
      "PrecisionMountFacet rejects TableHousing attached directly to casting body");
    rejects(() -> MineralFoundation(v, [placements[0], placements[0]]), "duplicate insert ids");
    rejects(() -> MineralFoundation(v, placements, "missing"), "unknown root insert");
    final restored = MachineAssembly.decode(foundation.encode(), registry);
    check(restored.billOfMaterials().lines().length == 2, "casting and steel are separate BOM items");
    for (member in restored.components()) {
      var original:MachineComponent = foundation.body;
      if (member.id != "casting") original = insert;
      near(member.component.massProperties().mass, original.massProperties().mass, 1e-9, "assembly roundtrip mass");
    }
    if (SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"], "CastingTests (hobber references)")) {
      final references:Array<MineralFoundation> = [
        hobber.MineralCastBed(hobber.HobberSkeleton.reference()),
        hobber.MineralCastColumn(hobber.HobberSkeleton.reference())
      ];
      for (reference in references) {
        check(!FoundationIntegrity.check(reference).hasErrors(), "hobber insert alignment");
        final decoded = MachineAssembly.decode(reference.encode(), registry);
        check(decoded.components().length == reference.components().length, "hobber reference layout roundtrip");
        final referenceBody = reference.body.geometry();
        check(referenceBody.volume() > 0 && referenceBody.valid() && referenceBody.solidCount() == 1,
          "hobber casting is one valid solid");
        referenceBody.close();
      }
    }
    final material = MaterialLibrary.require("mineral-cast").physical;
    check(material.propertiesAssumed == true && material.youngsModulusPa == 35e9,
      "bulk properties retain assumed provenance");
    final bored = CastInsert(CastInsert.boxValues(40, 40, 20).setToken("role", "generic-mount").setToken("holes",
      machinekit.structural.InsertHoles.through(18, 20)));
    final boredShape = bored.geometry();
    check(boredShape.valid() && boredShape.solidCount() == 1, "bored foot seat remains one solid");
    near(boredShape.volume(), 40 * 40 * 20 - Math.PI * 9 * 9 * 20, 1e-6, "foot bore removes steel volume");
    boredShape.close();
    rejects(() -> CastInsert(ComponentValues().setToken("role", "generic-mount").setToken("holes",
      machinekit.structural.InsertHoles.through(40, 20))),
      "reject insert bore consuming seat");
    println('CastingTests: $assertions assertions passed');
    if (std.process.Environment.arguments().contains("--recipes")) {
      RecipeContractTests.run();
      println("CastingTests: registered recipe contracts passed");
    }
  }
}

/** No geometry or engineering assumptions are imposed by stored parameter support. */
class InputProbe extends MachineComponent {
  static var recipe:Null<ComponentType>;

  public static function parameters():Array<ComponentParameter> return [
    P.length("length", 10),
    P.count("count", 2),
    P.text("label", "reference")
  ];

  public static function recipeType():ComponentType {
    if (recipe == null) recipe = ComponentType("test.input-probe", parameters(), v -> InputProbe(v));
    return recipe;
  }

  public function new(?input:ComponentValues) {
    final v = P.resolve(parameters(), input);
    super("INPUT-PROBE", "Input probe", v.get("material") == null ? "steel" : v.token("material"), false, v);
  }

  override public function componentType():Null<ComponentType> return recipeType();
}
