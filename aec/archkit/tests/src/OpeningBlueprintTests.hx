import archkit.DoorBlueprint;
import archkit.OpeningBlueprint;
import archkit.WindowBlueprint;
import bimkit.core.DoorTrim;
import bimkit.core.Opening;
import componentkit.Blueprint;
import componentkit.BlueprintHash;
import std.test.Expect;

@:test function openingBlueprintBridgesWindowsAndRoundtrips():Void {
  final descs = OpeningBlueprint.descriptors();
  Expect.equal(descs.length, 2);
  Expect.equal(descs[0].id, WindowBlueprint.ID);
  Expect.equal(descs[1].id, DoorBlueprint.ID);

  final win = new Opening("w1", "Living Window", "window", 800, 1500, 1300, 850, 60, 1, 1, "fixed",
    frameFinish: "timber", frameDepth: 90, framePosition: "custom", setback: 35, lintelHeight: 150,
    sillThickness: 40, sillProjection: 50);

  Expect.equal(OpeningBlueprint.componentId(win).unwrap(), WindowBlueprint.ID);
  final bp = OpeningBlueprint.fromOpening(win, 250.0, "south").unwrap();
  Expect.equal(bp.componentId, WindowBlueprint.ID);
  Expect.that(!bp.hasErrors());
  Expect.that(bp.facet("archkit.thermal") != null);
  Expect.that(bp.facet("archkit.ifc") != null);
  Expect.that(bp.facet("archkit.supply") != null);
  Expect.that(bp.facet("archkit.opening-schedule") != null);
  Expect.that(bp.facet("archkit.wall-fit") != null);

  // Deterministic BlueprintHash matches direct BlueprintHash.digest and changes on wall depth.
  final hash250 = OpeningBlueprint.hashFor(win, 250.0, "south").unwrap();
  final hash250Again = OpeningBlueprint.hashFor(win, 250.0, "south").unwrap();
  final hash350 = OpeningBlueprint.hashFor(win, 350.0, "south").unwrap();
  Expect.equal(hash250, BlueprintHash.digest(bp));
  Expect.equal(hash250, hash250Again);
  Expect.that(hash250 != hash350);

  // Roundtrip Opening -> Blueprint -> Opening -> Blueprint preserves all authored geometry & hash.
  final roundtripped = OpeningBlueprint.toOpening(bp, win.id, win.label, win.along).unwrap();
  Expect.equal(roundtripped.kind, "window");
  Expect.equal(roundtripped.width, win.width);
  Expect.equal(roundtripped.height, win.height);
  Expect.equal(roundtripped.sill, win.sill);
  Expect.equal(roundtripped.frameWidth, win.frameWidth);
  Expect.equal(roundtripped.frameDepth, win.frameDepth);
  Expect.equal(roundtripped.framePosition, win.framePosition);
  Expect.equal(roundtripped.setback, win.setback);
  Expect.equal(roundtripped.mullions, win.mullions);
  Expect.equal(roundtripped.transoms, win.transoms);
  Expect.equal(roundtripped.operation, win.operation);
  Expect.equal(roundtripped.frameFinish, win.frameFinish);
  Expect.equal(roundtripped.sillThickness, win.sillThickness);
  Expect.equal(roundtripped.sillProjection, win.sillProjection);
  Expect.equal(roundtripped.lintelHeight, win.lintelHeight);

  final bpRoundtripped = OpeningBlueprint.fromOpening(roundtripped, 250.0, "south").unwrap();
  Expect.equal(bpRoundtripped.hash(), bp.hash());
}

@:test function openingBlueprintBridgesDoorsAndRoundtrips():Void {
  final trim = new DoorTrim(threshold: "raised", thickness: 20);
  final door = new Opening("d1", "Front Door", "door", 500, 950, 2150, 0, 55, 0, 0, "single",
    frameFinish: "aluminium", hinge: "end", inside: -1, frameDepth: 90, framePosition: "exterior",
    trim: trim, panelThickness: 45);

  Expect.equal(OpeningBlueprint.componentId(door).unwrap(), DoorBlueprint.ID);
  final bp = OpeningBlueprint.fromOpening(door, 220.0, "north").unwrap();
  Expect.equal(bp.componentId, DoorBlueprint.ID);
  Expect.that(!bp.hasErrors());

  // Hash determinism and change detection.
  final hashA = OpeningBlueprint.hashFor(door, 220.0, "north").unwrap();
  final hashB = OpeningBlueprint.hashFor(door, 300.0, "north").unwrap();
  Expect.equal(hashA, bp.hash());
  Expect.that(hashA != hashB);

  // Roundtrip Opening -> Blueprint -> Opening -> Blueprint preserves exact properties and hash.
  final back = OpeningBlueprint.toOpening(bp, door.id, door.label, door.along).unwrap();
  Expect.equal(back.kind, "door");
  Expect.equal(back.width, door.width);
  Expect.equal(back.height, door.height);
  Expect.equal(back.frameWidth, door.frameWidth);
  Expect.equal(back.frameDepth, door.frameDepth);
  Expect.equal(back.framePosition, door.framePosition);
  Expect.equal(back.frameFinish, door.frameFinish);
  Expect.equal(back.operation, "single");
  Expect.equal(back.hinge, "end");
  Expect.equal(back.inside, -1);
  Expect.equal(back.panelThickness, 45);
  Expect.equal(back.thresholdRise(), 20);

  final bpBack = OpeningBlueprint.fromOpening(back, 220.0, "north").unwrap();
  Expect.equal(bpBack.hash(), bp.hash());
}

@:test function openingBlueprintRejectsUnknownKind():Void {
  final unknown = new Opening("x1", "Archway", "arch", 100, 1000, 2000, 0);
  Expect.that(OpeningBlueprint.componentId(unknown).isErr());
  Expect.that(OpeningBlueprint.inputsFor(unknown).isErr());
  Expect.that(OpeningBlueprint.fromOpening(unknown, 200.0).isErr());
  Expect.that(OpeningBlueprint.hashFor(unknown, 200.0).isErr());
}
