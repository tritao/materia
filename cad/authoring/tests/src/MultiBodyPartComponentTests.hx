import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.authoring.PurePartComponent;
import materia.component.BlueprintHash;
import materia.component.ComponentRegistry;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly;
import std.test.Expect;

final ENCLOSURE =
  '
part "Enclosure" #enc {
  length_unit = "mm"
  material = "steel-304"
  param "Height" #h { value = 30mm export = true }
  body "lid" #meta_lid { material = "aluminum-6061" }
  body "jig" #meta_jig { export = false }
  block "Blank" #blank { x = 80mm y = 50mm z = #h.value }
  split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "lid" secondary_body = "base" }
  hole "Lid bore" #lb { diameter = 5mm x = 25mm body = "lid" }
  hole "Base bore" #bb { diameter = 6mm x = -25mm face_position = "min" body = "base" }
  cylinder "Jig" #jg { radius = 4mm to = 90mm body = "jig" }
  port "lid_bore" #p1 { anchor = "axis" feature = #lb selector = "cylinder" }
  port "base_bore" #p2 { anchor = "axis" feature = #bb selector = "cylinder" }
  port "seat" #p3 { z = 20mm }
  port "top" #p4 { z = 30mm body = "lid" }
}
';

function registry():ComponentRegistry {
  final reg = ComponentRegistry(CadPartFormatProvider());
  reg.register(PurePartComponent.describe("parts/enclosure", ENCLOSURE).unwrap()).unwrap();
  return reg;
}

@:test function bodyReferencesResolveToComponentsOfTheirOwn():Void {
  final reg = registry();
  final lid = PurePartComponent.resolveReference(reg, "parts/enclosure#lid").unwrap();
  final base = PurePartComponent.resolveReference(reg, "parts/enclosure.part.hxon#base", "1.0.0").unwrap();
  Expect.equal(lid.id, "parts/enclosure#lid");
  Expect.equal(lid.inputs.length, 1);

  final lidBp = lid.build(Map()).unwrap();
  final baseBp = base.build(Map()).unwrap();
  Expect.that(lidBp.hxonSource()?.bodyName == "lid");
  Expect.equal(lidBp.componentId, "parts/enclosure#lid");
  Expect.equal([for (p in lidBp.ports) p.name].join(","), "lid_bore,seat,top");
  Expect.equal([for (p in baseBp.ports) p.name].join(","), "base_bore,seat");
  Expect.that(lidBp.facet("materialkit.material")?.fields?.get("value").match(Text("aluminum-6061")) == true);
  Expect.that(baseBp.facet("materialkit.material") == null);
  Expect.that(lidBp.hash() != baseBp.hash());

  // The whole part is untouched, and a reference without a body is the plain lookup.
  final whole = PurePartComponent.resolveReference(reg, "parts/enclosure").unwrap().build(Map()).unwrap();
  Expect.equal(whole.ports.length, 4);
  Expect.that(whole.hxonSource()?.bodyName == null);
  Expect.that(!BlueprintHash.canonical(whole).contains(",body="));

  Expect.that(PurePartComponent.resolveReference(reg, "parts/missing#lid").isErr());
  Expect.that(PurePartComponent.resolveReference(reg, "parts/enclosure#").isErr());
  for (body in ["cover", "jig"]) {
    final built = PurePartComponent.resolveReference(reg, 'parts/enclosure#$body').unwrap().build(Map());
    Expect.that(built.match(Err(_)));
    if (built is Err(reason)) Expect.that(reason.contains(body));
  }
}

@:test function assemblyUsesBodiesOfOnePart():Void {
  final reg = registry();
  final source =
    '
assembly "Case" {
  use "base" { component = "parts/enclosure.part.hxon#base" version = "1.0.0" }
  use "lid" { component = "parts/enclosure.part.hxon#lid" version = "1.0.0" }
  component "Base" #b1 { of = "base" grounded = true }
  component "Lid" #l1 { of = "lid" }
  mate #m1 { from = "b1.seat" to = "l1.seat" }
}
';
  final assembly = ComponentAssembly.open(source, reg).unwrap();
  Expect.equal([for (d in assembly.diagnostics) d.message].join("; "), "");
  Expect.equal(assembly.resolved.length, 2);
  // Each half has its own bounds and material, so their masses are those of the halves.
  final mass = AssemblyMassEvaluator.evaluate(assembly, reg);
  Expect.equal(mass.bodies.length, 2);
  Expect.equal([for (b in mass.bodies) b.materialId].join(","), "stainless-304,aluminium");

  // The same reference works through a sub-assembly's children.
  _ = ComponentAssembly.registerSubAssembly(reg, "asm/case", "1.0.0", source).unwrap();
  final outer =
    ComponentAssembly.open('
assembly "Rack" {
  use "case" { component = "asm/case" }
  component "One" #c1 { of = "case" }
}
',
    reg).unwrap();
  Expect.equal(AssemblyMassEvaluator.evaluate(outer, reg).bodies.length, 2);

  final bad =
    ComponentAssembly.open('
assembly "Bad" {
  use "x" { component = "parts/none.part.hxon#lid" }
  component "X" #x1 { of = "x" }
}
',
    reg).unwrap();
  Expect.equal(bad.unresolved.length, 1);
}
