import materia.kinematics.AssemblyConstrainedDrag;
import materia.kinematics.AssemblyConstraintSolver;
import materia.kinematics.AssemblyConstraintSolver.ConstraintBody;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMate;
import materia.kinematics.AssemblyConstraintSolver.ConstraintMateKind;
import materia.kinematics.AssemblyMateInference;
import materia.kinematics.AssemblyMateInference.InferredJointKind;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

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
    testMateToJointInference();
    testConstrainedDragRotorCarriageAndFourBar();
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

  static function testMateToJointInference():Void {
    // 1. planar + coaxial -> Revolute with exact pivot & axis (including non-origin bore)
    {
      final bodies:Array<ConstraintBody> = [
        {
          id: "housing",
          initialPose: Transform3.fromTranslation(10.0, 5.0, 0.0),
          grounded: true,
          ports: [
            "bore" => Transform3.fromTranslation(15.0, -20.0, 40.0),
            "seat" => Transform3.fromTranslation(15.0, -20.0, 40.0)
          ]
        },
        {
          id: "bearing",
          initialPose: Transform3.fromTranslation(90.0, 60.0, 10.0),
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
      check(res.converged, "inference planar+coaxial converged");
      check(res.inferredJoints.length == 1, 'planar+coaxial infers 1 joint (got ${res.inferredJoints.length})');
      final j = res.inferredJoints[0];
      check(j.kind == InferredJointKind.Revolute, 'planar+coaxial inferred Revolute (got ${j.kind})');
      check(j.parentBody == "housing" && j.childBody == "bearing", "inferred revolute parent=housing child=bearing");
      check(near(j.pivot.x, 25.0, 1e-3) && near(j.pivot.y, -15.0, 1e-3) && near(j.pivot.z, 40.0, 1e-3),
        'inferred revolute world pivot=(25,-15,40) (got ${j.pivot.x},${j.pivot.y},${j.pivot.z})');
      check(near(j.parentPivot.x, 15.0, 1e-3) && near(j.parentPivot.y, -20.0, 1e-3)
        && near(j.parentPivot.z, 40.0, 1e-3),
        "inferred revolute parent-local pivot=(15,-20,40)");
      check(near(j.axis.x, 0.0, 1e-4) && near(j.axis.y, 0.0, 1e-4) && near(Math.abs(j.axis.z), 1.0, 1e-4),
        'inferred revolute axis along Z (got ${j.axis.x},${j.axis.y},${j.axis.z})');
      check(j.mateIds.length == 2, "inferred revolute records both mate IDs");
    }

    // 2. 2x orthogonal planar -> Prismatic along intersection line (+X)
    {
      final rotX90 = Quat.axisAngle(1.0, 0.0, 0.0, Math.PI * 0.5);
      final sidePort = Transform3(0.0, 12.0, 0.0, rotX90.x, rotX90.y, rotX90.z, rotX90.w);
      final bodies:Array<ConstraintBody> = [
        {
          id: "rail",
          initialPose: Transform3.identity(),
          grounded: true,
          ports: [
            "top_plane" => Transform3.fromTranslation(0.0, 0.0, 20.0),
            "side_plane" => sidePort
          ]
        },
        {
          id: "carriage",
          initialPose: Transform3.fromTranslation(45.0, 30.0, 80.0),
          grounded: false,
          ports: [
            "bottom_face" => Transform3.identity(),
            "side_face" => Transform3(0.0, 0.0, 0.0, rotX90.x, rotX90.y, rotX90.z, rotX90.w)
          ]
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_top",
          fromBody: "rail",
          fromPort: "top_plane",
          toBody: "carriage",
          toPort: "bottom_face",
          kind: ConstraintMateKind.Planar,
          align: "coincident"
        },
        {
          id: "m_side",
          fromBody: "rail",
          fromPort: "side_plane",
          toBody: "carriage",
          toPort: "side_face",
          kind: ConstraintMateKind.Planar,
          align: "coincident"
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "2x orthogonal planar converged");
      check(res.freeDofs == 1, '2x orthogonal planar leaves 1 free DOF (got ${res.freeDofs})');
      check(res.inferredJoints.length == 1, '2x orthogonal planar infers 1 joint (got ${res.inferredJoints.length})');
      final j = res.inferredJoints[0];
      check(j.kind == InferredJointKind.Prismatic, '2x orthogonal planar inferred Prismatic (got ${j.kind})');
      check(j.parentBody == "rail" && j.childBody == "carriage", "inferred prismatic parent=rail child=carriage");
      check(near(Math.abs(j.axis.x), 1.0, 1e-4) && near(j.axis.y, 0.0, 1e-4) && near(j.axis.z, 0.0, 1e-4),
        'inferred prismatic slide axis along X (got ${j.axis.x},${j.axis.y},${j.axis.z})');
    }

    // 3. fixed / coincident -> 0 DOF -> no inferred joint
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: ["p" => Transform3.identity()]},
        {
          id: "part",
          initialPose: Transform3.fromTranslation(10.0, 0.0, 0.0),
          grounded: false,
          ports: ["p" => Transform3.identity()]
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_coinc",
          fromBody: "base",
          fromPort: "p",
          toBody: "part",
          toPort: "p",
          kind: ConstraintMateKind.Coincident
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "coincident converged");
      check(res.inferredJoints.length == 0, "coincident produces 0 inferred joints");
      final report = AssemblyMateInference.inferBody(bodies, mates, res.poses, "part");
      check(report.freeDofs == 0 && report.joint == null, "coincident has freeDofs == 0 and null joint");
    }

    // 4. coaxial alone -> 2 DOF -> NOT 1-DOF (no inferred joint)
    {
      final bodies:Array<ConstraintBody> = [
        {id: "base", initialPose: Transform3.identity(), grounded: true, ports: ["bore" => Transform3.identity()]},
        {
          id: "pin",
          initialPose: Transform3.fromTranslation(5.0, 5.0, 10.0),
          grounded: false,
          ports: ["axis" => Transform3.identity()]
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_coax",
          fromBody: "base",
          fromPort: "bore",
          toBody: "pin",
          toPort: "axis",
          kind: ConstraintMateKind.Coaxial
        }
      ];
      final res = AssemblyConstraintSolver.solve(bodies, mates);
      check(res.converged, "coaxial alone converged");
      check(res.inferredJoints.length == 0, "coaxial alone (2 DOF) produces 0 inferred 1-DOF joints");
      final report = AssemblyMateInference.inferBody(bodies, mates, res.poses, "pin");
      check(report.freeDofs == 2 && report.joint == null,
        'coaxial alone reports freeDofs == 2 (got ${report.freeDofs})');
    }
  }

  static function testConstrainedDragRotorCarriageAndFourBar():Void {
    // 1. Dragging a rim point on a planar + coaxial seated rotor rotates it purely around its bore axis
    {
      final bodies:Array<ConstraintBody> = [
        {
          id: "housing",
          initialPose: Transform3.identity(),
          grounded: true,
          ports: [
            "bore" => Transform3.fromTranslation(20.0, -10.0, 30.0),
            "seat" => Transform3.fromTranslation(20.0, -10.0, 30.0)
          ]
        },
        {
          id: "rotor",
          initialPose: Transform3.fromTranslation(20.0, -10.0, 30.0),
          grounded: false,
          ports: [
            "shaft" => Transform3.identity(),
            "flange" => Transform3.identity()
          ]
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_seat",
          fromBody: "housing",
          fromPort: "seat",
          toBody: "rotor",
          toPort: "flange",
          kind: ConstraintMateKind.Planar,
          align: "face_to_face"
        },
        {
          id: "m_bore",
          fromBody: "housing",
          fromPort: "bore",
          toBody: "rotor",
          toPort: "shaft",
          kind: ConstraintMateKind.Coaxial
        }
      ];
      final solved = AssemblyConstraintSolver.solve(bodies, mates);
      check(solved.converged, "rotor initial solve converged");
      final startPose = solved.poses.get("rotor") ?? Transform3.identity();
      // Grab rim point at +40mm along rotor local +X in world space
      final rimWorld = startPose.transformPointVec(Vec3(40.0, 0.0, 0.0));
      final drag = AssemblyConstrainedDrag.start(bodies, mates, solved, "rotor", rimWorld).unwrap();

      // Pull rim toward 90deg around Z AND pull +25mm off-plane to verify hard planar/coaxial clamping!
      final step1 = drag.moveTo(20.0, -10.0 + 40.0, 30.0 + 25.0);
      check(step1.converged, "rotor drag step1 converged");
      check(step1.maxPositionError < 1e-3, 'rotor drag bore/face pos error < 1e-3mm (got ${step1.maxPositionError})');
      final p1 = step1.poses.get("rotor") ?? Transform3.identity();
      check(near(p1.x, 20.0, 1e-3) && near(p1.y, -10.0, 1e-3) && near(p1.z, 30.0, 1e-3),
        'rotor origin stayed locked on bore (20,-10,30) (got ${p1.x},${p1.y},${p1.z})');
      final z1 = p1.transformVector(0.0, 0.0, 1.0);
      check(near(z1.z, -1.0, 1e-4), "rotor face_to_face normal stayed locked");
      final rim1 = step1.grabbedPoint;
      check(near(rim1.x, 20.0, 1e-2) && near(rim1.y, 30.0, 1e-2) && near(rim1.z, 30.0, 1e-3),
        'rotor rim rotated to (20, 30, 30) on circle (got ${rim1.x},${rim1.y},${rim1.z})');

      // Dragging grounded housing must be rejected cleanly
      check(AssemblyConstrainedDrag.start(bodies, mates, solved, "housing", Vec3(0.0, 0.0, 0.0)).isErr(),
        "dragging grounded body returns Err");
    }

    // 2. Dragging a 2x orthogonal planar carriage translates it purely along the X rail axis
    {
      final rotX90 = Quat.axisAngle(1.0, 0.0, 0.0, Math.PI * 0.5);
      final sidePort = Transform3(0.0, 12.0, 0.0, rotX90.x, rotX90.y, rotX90.z, rotX90.w);
      final bodies:Array<ConstraintBody> = [
        {
          id: "rail",
          initialPose: Transform3.identity(),
          grounded: true,
          ports: [
            "top_plane" => Transform3.fromTranslation(0.0, 0.0, 20.0),
            "side_plane" => sidePort
          ]
        },
        {
          id: "carriage",
          initialPose: Transform3.fromTranslation(10.0, 12.0, 20.0),
          grounded: false,
          ports: [
            "bottom_face" => Transform3.identity(),
            "side_face" => Transform3(0.0, 0.0, 0.0, rotX90.x, rotX90.y, rotX90.z, rotX90.w)
          ]
        }
      ];
      final mates:Array<ConstraintMate> = [
        {
          id: "m_top",
          fromBody: "rail",
          fromPort: "top_plane",
          toBody: "carriage",
          toPort: "bottom_face",
          kind: ConstraintMateKind.Planar,
          align: "coincident"
        },
        {
          id: "m_side",
          fromBody: "rail",
          fromPort: "side_plane",
          toBody: "carriage",
          toPort: "side_face",
          kind: ConstraintMateKind.Planar,
          align: "coincident"
        }
      ];
      final solved = AssemblyConstraintSolver.solve(bodies, mates);
      check(solved.converged, "carriage initial solve converged");
      final p0 = solved.poses.get("carriage") ?? Transform3.identity();
      final drag = AssemblyConstrainedDrag.start(bodies, mates, solved, "carriage", Vec3(p0.x, p0.y, p0.z)).unwrap();
      // Pull +65mm in X AND +30mm off-rail in Y and Z
      final step = drag.moveTo(p0.x + 65.0, p0.y + 30.0, p0.z + 30.0);
      check(step.converged, "carriage drag converged");
      check(step.maxPositionError < 1e-3, 'carriage plane error < 1e-3mm (got ${step.maxPositionError})');
      final p1 = step.poses.get("carriage") ?? Transform3.identity();
      check(near(p1.x, p0.x + 65.0, 1e-2), 'carriage slid +65mm along X (got dx=${p1.x - p0.x})');
      check(near(p1.y, 12.0, 1e-3) && near(p1.z, 20.0, 1e-3),
        'carriage stayed locked on Y=12, Z=20 planes (got ${p1.y},${p1.z})');
    }

    // 3. Dragging a 4-bar linkage coupler moves all links along the closed loop (< 1e-3 mm closure error)
    {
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
          ports: ["start" => Transform3.identity(), "end" => Transform3.fromTranslation(40.0, 0.0, 0.0)]
        },
        {
          id: "coupler",
          initialPose: Transform3.identity(),
          grounded: false,
          ports: ["start" => Transform3.identity(), "end" => Transform3.fromTranslation(90.0, 0.0, 0.0)]
        },
        {
          id: "rocker",
          initialPose: Transform3.identity(),
          grounded: false,
          ports: ["start" => Transform3.identity(), "end" => Transform3.fromTranslation(60.0, 0.0, 0.0)]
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
      final solved = AssemblyConstraintSolver.solve(bodies, mates);
      check(solved.converged, "4-bar drag initial solve converged");
      final crankBefore = solved.jointValues.get("j_crank") ?? 0.0;
      final couplerStart = solved.poses.get("coupler") ?? Transform3.identity();
      final midGrab = couplerStart.transformPointVec(Vec3(45.0, 0.0, 0.0));
      final drag = AssemblyConstrainedDrag.start(bodies, mates, solved, "coupler", midGrab).unwrap();

      // Drag coupler midpoint smoothly over 3 frames
      var last = drag.moveTo(midGrab.x - 10.0, midGrab.y + 8.0, midGrab.z);
      last = drag.moveTo(midGrab.x - 20.0, midGrab.y + 12.0, midGrab.z);
      last = drag.moveTo(midGrab.x - 28.0, midGrab.y + 10.0, midGrab.z);
      check(last.converged, "4-bar coupler drag converged");
      check(last.maxPositionError < 1e-3, '4-bar coupler drag closure error < 1e-3mm (got ${last.maxPositionError})');
      final crankAfter = last.jointValues.get("j_crank") ?? 0.0;
      check(Math.abs(crankAfter - crankBefore) > 5.0,
        'dragging coupler rotated crank (${crankBefore} -> ${crankAfter} deg)');

      final cPose = last.poses.get("coupler") ?? Transform3.identity();
      final rPose = last.poses.get("rocker") ?? Transform3.identity();
      final pC = cPose.transformPoint(90.0, 0.0, 0.0);
      final pR = rPose.transformPoint(60.0, 0.0, 0.0);
      final gap = Math.sqrt((pC.x - pR.x) * (pC.x - pR.x) + (pC.y - pR.y) * (pC.y - pR.y)
        + (pC.z - pR.z) * (pC.z - pR.z));
      check(gap < 1e-3, '4-bar loop stayed closed geometrically during drag (gap=$gap)');
    }
  }

  static function near(a:Float, b:Float, tol:Float):Bool return Math.abs(a - b) <= tol;

  static function check(cond:Bool, msg:String):Void {
    assertions++;
    if (!cond) throw 'AssemblyConstraintSolverTests assertion failed: $msg';
  }
}
