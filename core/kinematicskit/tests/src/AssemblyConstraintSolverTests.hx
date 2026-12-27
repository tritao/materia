import kinematicskit.AssemblyConstraintSolver;
import kinematicskit.AssemblyConstraintSolver.ConstraintBody;
import kinematicskit.AssemblyConstraintSolver.ConstraintMate;
import kinematicskit.AssemblyConstraintSolver.ConstraintMateKind;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class AssemblyConstraintSolverTests {
  static var assertions = 0;

  public static function main():Void {
    assertions = 0;
    testAllSevenGeometricMateKinds();
    testPlanarAndCoaxialValidOverlap();
    testImpliedRedundantMateWarning();
    testConflictingMatesError();
    testClosedFourBarLinkageLoop();
    testDualParallelRailsLoop();
    println('AssemblyConstraintSolver: $assertions assertions passed');
  }

  static function testAllSevenGeometricMateKinds():Void {
    final basePorts = [
      "origin" => Transform3.identity(),
      "top" => Transform3.fromTranslation(10.0, 20.0, 30.0)
    ];
    final partPorts = [
      "mount" => Transform3.identity(),
      "tip" => Transform3.fromTranslation(0.0, 0.0, 15.0)
    ];

    // 1. Coincident (6-DOF full frame match with align = face_to_face, roll = 90deg, offset)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {id: "part", initialPose: Transform3.fromTranslation(50.0, -30.0, 5.0), grounded: false, ports: partPorts}
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_coinc",
          fromBody: "base",
          fromPort: "top",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Coincident,
          align: "face_to_face",
          rollDeg: 90.0,
          offsetX: 2.0,
          offsetY: 3.0,
          offsetZ: 4.0
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "coincident converged");
      check(res.maxPositionError < 1e-3, "coincident position residual < 1e-3");
      check(res.maxAngularError < 1e-5, "coincident angular residual < 1e-5");
      check(res.freeDofs == 0, "coincident leaves 0 free DOFs");
      check(res.movableBodies.length == 0, "coincident has 0 movable bodies");
      final p = res.poses.get("part");
      check(p != null && near(p.x, 12.0, 1e-3) && near(p.y, 23.0, 1e-3) && near(p.z, 34.0, 1e-3),
        "coincident seated at offset (12, 23, 34)");
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        final xAxis = p.transformVector(1.0, 0.0, 0.0);
        check(near(zAxis.z, -1.0, 1e-4), "coincident face_to_face flips Z");
        check(near(xAxis.y, 1.0, 1e-4), "coincident roll 90deg rotates X to +Y");
      }
    }

    // 2. Coaxial (4-DOF: Z axes aligned + zero radial distance; leaves axial slide + spin = 2 DOFs)
    {
      final tilted = Quat.fromRollPitchYaw(0.4, -0.3, 0.2);
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {
          id: "part",
          initialPose: Transform3(40.0, -25.0, 80.0, tilted.x, tilted.y, tilted.z, tilted.w),
          grounded: false,
          ports: partPorts
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_coax",
          fromBody: "base",
          fromPort: "top",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Coaxial
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "coaxial converged");
      check(res.freeDofs == 2, 'coaxial leaves 2 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      check(p != null && near(p.x, 10.0, 1e-3) && near(p.y, 20.0, 1e-3), "coaxial aligns radial X/Y to (10, 20)");
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        check(near(Math.abs(zAxis.z), 1.0, 1e-4), "coaxial aligns Z axis");
      }
    }

    // 3. Planar (3-DOF: Z plane at distance 15mm + face_to_face; leaves 2D slide + Z spin = 3 DOFs)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {id: "part", initialPose: Transform3.fromTranslation(5.0, -7.0, 100.0), grounded: false, ports: partPorts}
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_planar",
          fromBody: "base",
          fromPort: "top",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Planar,
          align: "face_to_face",
          distance: 15.0
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "planar converged");
      check(res.freeDofs == 3, 'planar leaves 3 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      check(p != null && near(p.z, 45.0, 1e-3), 'planar seated at z = 30 + 15 = 45 (got ${p?.z})');
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        check(near(zAxis.z, -1.0, 1e-4), "planar face_to_face opposes Z normals");
      }
    }

    // 4. Parallel (2-DOF: Z axes parallel; leaves 3 translation + 1 spin = 4 DOFs)
    {
      final tilted = Quat.fromRollPitchYaw(0.5, 0.4, 0.0);
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {
          id: "part",
          initialPose: Transform3(5.0, 6.0, 7.0, tilted.x, tilted.y, tilted.z, tilted.w),
          grounded: false,
          ports: partPorts
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_par",
          fromBody: "base",
          fromPort: "origin",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Parallel
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "parallel converged");
      check(res.freeDofs == 4, 'parallel leaves 4 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        check(near(Math.abs(zAxis.z), 1.0, 1e-4), "parallel aligns Z axes");
      }
    }

    // 5. Perpendicular (1-DOF: Z axes at 90deg from identity seed; leaves 5 DOFs)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {id: "part", initialPose: Transform3.identity(), grounded: false, ports: partPorts}
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_perp",
          fromBody: "base",
          fromPort: "origin",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Perpendicular
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "perpendicular converged from identity seed");
      check(res.freeDofs == 5, 'perpendicular leaves 5 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        check(near(zAxis.z, 0.0, 1e-4), "perpendicular Z dot Z == 0");
      }
    }

    // 6. Distance (1-DOF: Euclidean distance 25mm from coincident seed; leaves 5 DOFs)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {id: "part", initialPose: Transform3.identity(), grounded: false, ports: partPorts}
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_dist",
          fromBody: "base",
          fromPort: "origin",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Distance,
          distance: 25.0
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "distance converged from coincident seed");
      check(res.freeDofs == 5, 'distance leaves 5 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      if (p != null) {
        final d = Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z);
        check(near(d, 25.0, 1e-3), 'distance == 25mm (got $d)');
      }
    }

    // 7. Angle (1-DOF: 45deg dihedral from parallel identity seed; leaves 5 DOFs)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: basePorts},
        {id: "part", initialPose: Transform3.identity(), grounded: false, ports: partPorts}
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_ang",
          fromBody: "base",
          fromPort: "origin",
          toBody: "part",
          toPort: "mount",
          kind: ConstraintMateKind.Angle,
          angleDeg: 45.0
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "angle converged from parallel seed");
      check(res.freeDofs == 5, 'angle leaves 5 free DOFs (got ${res.freeDofs})');
      final p = res.poses.get("part");
      if (p != null) {
        final zAxis = p.transformVector(0.0, 0.0, 1.0);
        final angleDeg = Math.acos(Math.min(1.0, Math.max(-1.0, zAxis.z))) * 180.0 / Math.PI;
        check(near(angleDeg, 45.0, 1e-3), 'angle == 45deg (got $angleDeg)');
      }
    }
  }

  static function testPlanarAndCoaxialValidOverlap():Void {
    final bodies:Array<ConstraintBody> = [
      {
        id: "housing",
        initialPose: Transform3.identity(),
        grounded: true,
        ports: [
          "bore" => Transform3.fromTranslation(25.0, -15.0, 40.0),
          "seat" => Transform3.fromTranslation(25.0, -15.0, 40.0)
        ]
      },
      {
        id: "bearing",
        initialPose: Transform3.fromTranslation(100.0, 80.0, 5.0),
        grounded: false,
        ports: [
          "shaft" => Transform3.identity(),
          "flange" => Transform3.identity()
        ]
      }
    ];
    final mates:Array<ConstraintMate> = [
      {
        id: "seat_planar",
        fromBody: "housing",
        fromPort: "seat",
        toBody: "bearing",
        toPort: "flange",
        kind: ConstraintMateKind.Planar,
        align: "face_to_face"
      },
      {
        id: "bore_coaxial",
        fromBody: "housing",
        fromPort: "bore",
        toBody: "bearing",
        toPort: "shaft",
        kind: ConstraintMateKind.Coaxial
      }
    ];
    final res = AssemblyConstraintSolver.solve(bodies, mates);
    check(res.converged, "planar + coaxial converged");
    check(res.freeDofs == 1, 'planar + coaxial leaves 1 free spin DOF (got ${res.freeDofs})');
    check(res.movableBodies.length == 1 && res.movableBodies[0] == "bearing", "bearing is movable on spin DOF");
    check(res.impliedMates.length == 0, "planar + coaxial is valid overlap, NOT implied");
    check(res.conflictingMates.length == 0, "planar + coaxial has 0 conflicts");
    check(res.unsatisfiedMates.length == 0, "planar + coaxial has 0 unsatisfied mates");
    final p = res.poses.get("bearing");
    check(p != null && near(p.x, 25.0, 1e-3) && near(p.y, -15.0, 1e-3) && near(p.z, 40.0, 1e-3),
      "bearing seated at housing bore (25, -15, 40)");
    if (p != null) {
      final zAxis = p.transformVector(0.0, 0.0, 1.0);
      check(near(zAxis.z, -1.0, 1e-4), "bearing face_to_face Z opposes housing");
    }
  }

  static function testImpliedRedundantMateWarning():Void {
    final bodies:Array<ConstraintBody> = [
      {
        id: "base",
        initialPose: Transform3.identity(),
        grounded: true,
        ports: ["top" => Transform3.fromTranslation(0.0, 0.0, 10.0)]
      },
      {
        id: "cap",
        initialPose: Transform3.fromTranslation(20.0, 30.0, 50.0),
        grounded: false,
        ports: ["bottom" => Transform3.identity()]
      }
    ];
    final mates:Array<ConstraintMate> = [
      {
        id: "m_coinc",
        fromBody: "base",
        fromPort: "top",
        toBody: "cap",
        toPort: "bottom",
        kind: ConstraintMateKind.Coincident
      },
      {
        id: "m_extra_parallel",
        fromBody: "base",
        fromPort: "top",
        toBody: "cap",
        toPort: "bottom",
        kind: ConstraintMateKind.Parallel
      }
    ];
    final res = AssemblyConstraintSolver.solve(bodies, mates);
    check(res.converged, "redundant system still converges");
    check(res.freeDofs == 0, "redundant coincident + parallel leaves 0 free DOFs");
    check(res.impliedMates.contains("m_extra_parallel"), "m_extra_parallel flagged as truly implied");
    check(!res.impliedMates.contains("m_coinc"), "m_coinc is NOT implied (dropping it drops rank)");
    check(res.conflictingMates.length == 0, "consistent redundant mate is not conflicting");
  }

  static function testConflictingMatesError():Void {
    final bodies:Array<ConstraintBody> = [
      {
        id: "base",
        initialPose: Transform3.identity(),
        grounded: true,
        ports: ["top" => Transform3.identity()]
      },
      {
        id: "plate",
        initialPose: Transform3.fromTranslation(0.0, 0.0, 5.0),
        grounded: false,
        ports: ["bottom" => Transform3.identity()]
      }
    ];
    final mates:Array<ConstraintMate> = [
      {
        id: "m_plane_10",
        fromBody: "base",
        fromPort: "top",
        toBody: "plate",
        toPort: "bottom",
        kind: ConstraintMateKind.Planar,
        distance: 10.0
      },
      {
        id: "m_plane_25",
        fromBody: "base",
        fromPort: "top",
        toBody: "plate",
        toPort: "bottom",
        kind: ConstraintMateKind.Planar,
        distance: 25.0
      }
    ];
    final res = AssemblyConstraintSolver.solve(bodies, mates);
    check(!res.converged, "conflicting planes must not converge");
    check(res.conflictingMates.contains("m_plane_10") && res.conflictingMates.contains("m_plane_25"),
      "both conflicting mates reported");
    check(res.unsatisfiedMates.length == 2, "both conflicting mates unsatisfied");
  }

  static function testClosedFourBarLinkageLoop():Void {
    final bodies:Array<ConstraintBody> = [
      {
        id: "ground",
        initialPose: Transform3.identity(),
        grounded: true,
        ports: [
          "pinA" => Transform3.identity(),
          "pinD" => Transform3.fromTranslation(100.0, 0.0, 0.0)
        ]
      },
      {
        id: "crank",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: [
          "start" => Transform3.identity(),
          "end" => Transform3.fromTranslation(40.0, 0.0, 0.0)
        ]
      },
      {
        id: "coupler",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: [
          "start" => Transform3.identity(),
          "end" => Transform3.fromTranslation(90.0, 0.0, 0.0)
        ]
      },
      {
        id: "rocker",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: [
          "start" => Transform3.identity(),
          "end" => Transform3.fromTranslation(60.0, 0.0, 0.0)
        ]
      }
    ];
    final mates:Array<ConstraintMate> = [
      {
        id: "j_crank",
        fromBody: "ground",
        fromPort: "pinA",
        toBody: "crank",
        toPort: "start",
        kind: ConstraintMateKind.Revolute,
        axis: Vec3(0.0, 0.0, 1.0),
        value: 60.0,
        driven: true
      },
      {
        id: "j_coupler",
        fromBody: "crank",
        fromPort: "end",
        toBody: "coupler",
        toPort: "start",
        kind: ConstraintMateKind.Revolute,
        axis: Vec3(0.0, 0.0, 1.0),
        driven: false
      },
      {
        id: "j_rocker",
        fromBody: "ground",
        fromPort: "pinD",
        toBody: "rocker",
        toPort: "start",
        kind: ConstraintMateKind.Revolute,
        axis: Vec3(0.0, 0.0, 1.0),
        driven: false
      },
      {
        id: "j_close",
        fromBody: "coupler",
        fromPort: "end",
        toBody: "rocker",
        toPort: "end",
        kind: ConstraintMateKind.Revolute,
        axis: Vec3(0.0, 0.0, 1.0)
      }
    ];
    final res = AssemblyConstraintSolver.solve(bodies, mates);
    check(res.converged, "4-bar loop converged");
    check(res.maxPositionError < 1e-3, '4-bar position error < 1e-3mm (got ${res.maxPositionError})');
    check(res.maxAngularError < 1e-5, '4-bar angular error < 1e-5rad (got ${res.maxAngularError})');
    check(res.freeDofs == 0, '4-bar with driven crank has 0 free DOFs (got ${res.freeDofs})');
    check(res.impliedMates.length == 0, "4-bar closure has 0 implied mates");
    check(res.conflictingMates.length == 0, "4-bar closure has 0 conflicts");
    check(res.jointValues.exists("j_coupler") && res.jointValues.exists("j_rocker"),
      "solved joint values reported for dependent joints");

    final couplerPose = res.poses.get("coupler");
    final rockerPose = res.poses.get("rocker");
    check(couplerPose != null && rockerPose != null, "4-bar body poses returned");
    if (couplerPose != null && rockerPose != null) {
      final pC = couplerPose.transformPoint(90.0, 0.0, 0.0);
      final pR = rockerPose.transformPoint(60.0, 0.0, 0.0);
      final gap = Math.sqrt((pC.x - pR.x) * (pC.x - pR.x) + (pC.y - pR.y) * (pC.y - pR.y)
        + (pC.z - pR.z) * (pC.z - pR.z));
      check(gap < 1e-3, '4-bar loop closes geometrically within 1e-3mm (gap=$gap)');
    }
  }

  static function testDualParallelRailsLoop():Void {
    final bodies:Array<ConstraintBody> = [
      {
        id: "rail1",
        initialPose: Transform3.identity(),
        grounded: true,
        ports: ["track" => Transform3.identity()]
      },
      {
        id: "rail2",
        initialPose: Transform3.fromTranslation(0.0, 200.0, 0.0),
        grounded: true,
        ports: ["track" => Transform3.identity()]
      },
      {
        id: "c1",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: ["slide" => Transform3.identity(), "top" => Transform3.fromTranslation(0.0, 0.0, 20.0)]
      },
      {
        id: "c2",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: ["slide" => Transform3.identity(), "top" => Transform3.fromTranslation(0.0, 0.0, 20.0)]
      },
      {
        id: "bridge",
        initialPose: Transform3.identity(),
        grounded: false,
        ports: [
          "left" => Transform3.identity(),
          "right" => Transform3.fromTranslation(0.0, 200.0, 0.0)
        ]
      }
    ];
    final mates:Array<ConstraintMate> = [
      {
        id: "j_rail1",
        fromBody: "rail1",
        fromPort: "track",
        toBody: "c1",
        toPort: "slide",
        kind: ConstraintMateKind.Prismatic,
        axis: Vec3(1.0, 0.0, 0.0),
        value: 75.0,
        driven: true
      },
      {
        id: "j_rail2",
        fromBody: "rail2",
        fromPort: "track",
        toBody: "c2",
        toPort: "slide",
        kind: ConstraintMateKind.Prismatic,
        axis: Vec3(1.0, 0.0, 0.0),
        driven: false
      },
      {
        id: "m_left",
        fromBody: "c1",
        fromPort: "top",
        toBody: "bridge",
        toPort: "left",
        kind: ConstraintMateKind.Fixed
      },
      {
        id: "m_right",
        fromBody: "c2",
        fromPort: "top",
        toBody: "bridge",
        toPort: "right",
        kind: ConstraintMateKind.Fixed
      }
    ];
    final res = AssemblyConstraintSolver.solve(bodies, mates);
    check(res.converged, "dual-rail bridge converged");
    check(res.maxPositionError < 1e-3, 'dual-rail position error < 1e-3mm (got ${res.maxPositionError})');
    final c2Val = res.jointValues.get("j_rail2");
    check(c2Val != null && near(c2Val, 75.0, 1e-3), 'passive carriage c2 tracks driven c1 at 75mm (got $c2Val)');
    final bridgePose = res.poses.get("bridge");
    check(bridgePose != null && near(bridgePose.x, 75.0, 1e-3) && near(bridgePose.z, 20.0, 1e-3),
      "bridge seated at x=75, z=20");
  }

  static function near(a:Float, b:Float, tol:Float):Bool return Math.abs(a - b) <= tol;

  static function check(cond:Bool, msg:String):Void {
    assertions++;
    if (!cond) throw 'AssemblyConstraintSolverTests assertion failed: $msg';
  }
}
