import cadkit.modeling.AssemblyState;
import machinekit.assembly.PosedParts;
import machinekit.structural.fem.AssemblyFemExport.FemPartRecord;
import materia.assembly.AssemblyFrames as F;
class SheetRouterAtcMass {
  public static function main():Void {
    var saved = SheetRouterAtc.savedState(std.fs.Files
      .readText("manufacturing/machinekit/examples/sheet-router/atc/tool-table.json").unwrap());
    for (bed in [2600.0, 3150.0]) {
      var machine = new SheetRouter(new SheetRouterSpec(bed)), tools = SheetRouterAtc.savedTools(saved);
      var fixture = new SheetRouterAtcAssembly(machine, tools), state = new AssemblyState(fixture.definition);
      state.setJoint("x", 800);
      state.setJoint("y", bed / 2);
      state.setJoint("z", 200);
      state.setJoint("rackCoverLift", 600);
      var atc = new SheetRouterAtc(machine, tools, 1, json -> {});
      fixture.place(state, atc);
      var rows:Array<FemPartRecord> = [], parents = machine.mateParents();
      for (member in machine.components()) {
        var id = member.id;
        if (id != "rackSupport" && id != "setterPad" && id != "setter"
          && id != "chainYFixedBracket" && id != "toolRack" && id != "rackCover" && !id.startsWith("fork")
          && !id.startsWith("rackCoverLift") && !id.startsWith("atc")) continue;
        var component = member.component,
          pose = state.worldPose(id),
          mass = component.massProperties(),
          c = mass.centreOfMass;
        var cache = new PosedParts();
        var part = cache.posed(component, pose);
        defer {
          part.close();
          cache.close();
        }
        var physical = part.massProperties(),
          inertia = mass.inertia
            == null ? physical.inertiaAtDensity(mass.mass / physical.volume) : mass.inertia.rotated(pose.qx,
            pose.qy,
            pose.qz,
            pose.qw);
        rows.push({
          id: id,
          parentId: parents.get(id),
          materialId: component.materialId,
          representation: "mass-only",
          poseMm: pose,
          massKg: mass.mass,
          massSource: "CAD/declared",
          centreOfMassMm: F.transformPoint(pose, c.x, c.y, c.z),
          volumeMm3: physical.volume,
          centroidalInertiaKgMm2World: inertia,
          inertiaSource: "CAD distribution scaled to component mass",
          boundsMm: PosedParts.boxOf(part),
          stepFile: null,
          stepSha256: null
        });
      }
      std.fs.Files.writeText('build/sheet-router-work/sr7/mass-y${bed.toInt()}.json',
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({workY: bed, parts: rows, guideAllowanceKg: 3}),
        "  ") + "\n").unwrap();
      fixture.close();
      println('SR7 mass Y=$bed: ' + rows.length + ' parts');
    }
  }
}
