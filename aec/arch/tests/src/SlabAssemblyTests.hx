import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.core.Orthographic;
import std.test.Expect;

@:test function layeredSlab():Void {
  final original = Plan.load(Embed.text("../../examples/layered-roof.hxon")).unwrap();
  final id = original.levels[0].slabs[0].id;
  final p = AssemblyEdit.assign(original, id, "e2").unwrap();
  Expect.equal(AssemblyEdit.current(p, id), "e2");
  Expect.equal(AssemblyEdit.users(p, "e2"), 2);
  final edited = AssemblyEdit.edit(p, "e4", "Wool", 180).unwrap();
  Expect.equal(edited.levels[0].slabs[0].thickness, 240);
  final faces = Orthographic(edited.building, Cut(false, 5000)).faces.filter(f -> f.id == id);
  Expect.equal(faces.length, 3);
  Expect.equal(faces[1].layer?.material ?? "", "Wool");
  Expect.that(faces[0].contains(2500, -230) && faces[1].contains(2500, -100) && faces[2].contains(2500, -5));
  final reassigned = AssemblyEdit.assign(edited, id, "e0").unwrap();
  Expect.equal(reassigned.levels[0].slabs[0].thickness, 200);
  Expect.equal(AssemblyEdit.users(reassigned, "e2"), 1);
}

@:test function slabConstraints():Void {
  final source = Embed.text("../../examples/layered-roof.hxon");
  Expect.that(Plan.load(source.replace("slab = 200mm", 'slabAssembly = "missing"')).isErr());
  Expect.that(Plan.load(source.replace("slab = 200mm", 'slab = 200mm slabAssembly = "e2"')).isErr());
  final p = Plan.load(source.replace("slab = 200mm", "slab = 100mm + 100mm")).unwrap();
  Expect.that(AssemblyEdit.assign(p, p.levels[0].slabs[0].id, "e2").isErr());
}

@:test function sharedStoreySlabs():Void {
  final p =
    Plan.load('Building "House" #1 {
    assembly "Floor" #e0 {
      layer "Deck" #e1 { thickness = 180mm }
      layer "Finish" #e2 { thickness = 20mm }
    }
    level "Ground" #10 {
      elevation = 0m height = 3m slabAssembly = "e0"
      space "A" #a1 { use = "work" width = 4m depth = 5m }
      space "B" #a2 { use = "work" x = 4m width = 4m depth = 5m }
    }
  }')
    .unwrap();
  final upper = Authoring.storey(p, "10", true).unwrap();
  Expect.equal(AssemblyEdit.users(upper, "e0"), 2);
  Expect.equal(upper.levels[1].slabs.length, 2);
  Expect.equal(upper.levels[0].clearHeight, 2800);
  final next = AssemblyEdit.edit(upper, "e1", "Deck", 220).unwrap();
  Expect.equal(next.levels[0].clearHeight, 2760);
  Expect.equal(next.levels[1].elevation, 3000);
  Expect.equal(next.levels[1].slabs[1].thickness, 240);
  Expect.that(AssemblyEdit.edit(next, "e1", "Deck", 2990).isErr());
}
