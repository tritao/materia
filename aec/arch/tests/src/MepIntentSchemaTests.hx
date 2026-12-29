import materia.arch.BoardSchedule;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import std.test.Expect;

final baseShell = 'Building "MEP Intent Schema Test" #1 {
  exterior = #e0
  assembly "Wall" #e0 {
    layer "Core" #e1 { thickness = 150mm }
  }
  circuit "Lighting" #c01 { code = "01" type = "lighting" group = "A" }
  circuit "Sockets" #c02 { code = "02" type = "sockets" group = "B" }
  defaults mepCircuit { system = "electrical" diameter = 20mm corridor = "skirting" maxPoints = 8 }
  defaults mepPipe { diameter = 20mm corridor = "chase" }
  mepCircuit "Lighting" #mc_01 {
    circuit = "01"
    source = #db
    targets = [#l1]
    corridor = "loft"
    loftDrop = -230mm
    girderClearance = 30mm
  }
  mepCircuit "Sockets" #mc_02 {
    circuit = "02"
    source = #db
    targets = [#s1, #s2]
    skirtingHeight = 190mm
  }
  mepCircuit "Telecom" #mc_t1 {
    system = "telecom"
    source = #ati
    targets = [#t1]
    diameter = 25mm
    corridor = "loft"
    topology = "star"
  }
  mepPipe "Cold" #mp_cold { system = "cold" from = #p_in to = #p_out }
  mepPipe "Waste" #mp_waste {
    system = "waste"
    from = #w_in
    to = #w_out
    diameter = 50mm
    corridor = "underSlab"
    minSlope = 2
    underSlabDepth = 250mm
  }
  level "Ground" #10 {
    elevation = 0mm
    height = 3000mm
    mepPipe "Hot" #mp_hot { system = "hot" from = #h_in to = #h_out }
    space "Room" #a1 {
      use = "living"
      width = 5000mm
      depth = 4000mm
      serviceBox "DB" #sb_db {
        face = "south"
        along = 900mm
        z = 1230mm
        width = 360mm
        depth = 100mm
        height = 640mm
        spaces = 24
      }
      serviceBox "ATI" #sb_ati {
        face = "south"
        along = 1500mm
        z = 1250mm
        width = 450mm
        depth = 130mm
        height = 600mm
      }
      servicePoint "DB" #db { device = "board" face = "south" along = 1080mm offset = -40mm height = 1550mm }
      servicePoint "ATI" #ati { device = "cabinet" face = "south" along = 1725mm offset = -40mm height = 1550mm }
      servicePoint "Light 1" #l1 { device = "light" x = 2500mm y = 2000mm drop = 0mm }
      servicePoint "Socket 1" #s1 { device = "socket" face = "east" along = 1000mm height = 450mm }
      servicePoint "Socket 2" #s2 { device = "socket" face = "east" along = 2800mm height = 450mm }
      servicePoint "Data 1" #t1 { device = "outlet" face = "north" along = 2500mm height = 450mm }
      servicePoint "Cold in" #p_in { face = "north" along = 500mm height = 550mm }
      servicePoint "Cold out" #p_out { face = "north" along = 1800mm height = 550mm }
      servicePoint "Hot in" #h_in { face = "north" along = 500mm height = 700mm }
      servicePoint "Hot out" #h_out { face = "north" along = 1800mm height = 700mm }
      servicePoint "Waste in" #w_in { x = 500mm y = 3500mm height = 450mm }
      servicePoint "Waste out" #w_out { x = 1800mm y = 3500mm height = -300mm }
    }
  }
}
';

@:test function mepIntentSchemaBindsBuildingAndLevelBlocksWithCircuitInheritance():Void {
  final plan = Plan.load(baseShell).unwrap();
  Expect.equal(plan.binding.value.mepCircuit.length, 3);
  Expect.equal(plan.binding.value.mepPipe.length, 2);
  Expect.equal(plan.binding.value.level[0].mepPipe.length, 1);

  final segs = ServiceLayout.resolve(plan).unwrap();
  // Pure materia.arch fallback resolves all 3 circuits (4 targets) + 3 pipes = 7 logical segments.
  Expect.equal(segs.length, 7);
  // Target devices inherit circuit codes ("01" and "02") from their declaring mepCircuit.
  final board = BoardSchedule.resolve(plan).unwrap() ?? throw Exception("Expected board schedule");
  Expect.equal(board.circuits.length, 2);
  Expect.equal(board.circuits[0].code, "01");
  Expect.equal(board.circuits[0].points, 1);
  Expect.equal(board.circuits[1].code, "02");
  Expect.equal(board.circuits[1].points, 2);

  // Authored points expose wall hosting metadata cleanly.
  final authored = ServiceLayout.authoredPoints(plan).unwrap();
  final s1 = authored.find(p -> p.point.id == "s1") ?? throw Exception("Missing s1");
  Expect.that(s1.wallId != null);
  Expect.equal(s1.spaceId ?? "", "a1");
}

@:test function mepIntentMergesWithManualServiceRunOverride():Void {
  final withManual = baseShell.replace('  mepPipe "Cold"',
    '  servicePoint "Manual A" #m_a { level = #10 x = 1000mm y = 1000mm z = 600mm }\n'
    + '  servicePoint "Manual B" #m_b { level = #10 x = 2000mm y = 1000mm z = 600mm }\n'
    + '  serviceRun "Manual extract" #sr_m { system = "extract" diameter = 100mm path = [#m_a, #m_b] }\n'
    + '  mepPipe "Cold"');
  final plan = Plan.load(withManual).unwrap();
  final segs = ServiceLayout.resolve(plan).unwrap();
  Expect.equal(segs.length, 8);
  Expect.that(segs.exists(s -> s.id == "sr_m" && s.system == "extract" && s.diameter == 100));
  Expect.that(segs.exists(s -> s.id == "mp_hot" && s.system == "hot"));
}

@:test function mepIntentRejectsInvalidLimitsConflictsAndUphillGravityPipes():Void {
  // Exceeding maxPoints must fail.
  final overMax = baseShell.replace('maxPoints = 8', 'maxPoints = 1');
  switch Plan.load(overMax) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("maxPoints"));
  }

  // Conflicting circuit code between servicePoint and mepCircuit must fail.
  final badCircuit = baseShell.replace('device = "socket" face = "east" along = 1000mm',
    'device = "socket" circuit = "01" face = "east" along = 1000mm');
  switch Plan.load(badCircuit) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("conflicts"));
  }

  // Uphill gravity waste pipe must fail.
  final uphill = baseShell.replace('height = -300mm', 'height = 600mm');
  switch Plan.load(uphill) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("descend"));
  }
}
