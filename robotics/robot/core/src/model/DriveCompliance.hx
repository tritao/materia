package materia.robot.model;

import materia.robot.model.DriveLoads.AxisLoad;

/** Elastic coordinates shared by every driven axis, including rigid motor constraints. */
class DriveCompliance {
  public final compliance:Array<Array<Float>>;

  public function new(loads:Array<AxisLoad>,
      ?model:RobotModel,
      ?matrix:Array<Array<Float>>,
      ?response:(JointCoupling) -> Float) {
    var result:Array<Array<Float>>;
    if (matrix != null) {
      result = matrix;
    } else if (model != null) {
      final count = loads.length;
      result = [for (_ in 0...count) [for (_ in 0...count) 0.0]];
      final touches = [for (network in model.elasticNetworks) [for (load in loads) networkTouches(model,
        load.axis,
        network)]];
      final assigned = [for (_ in 0...count) false];
      for (start in 0...count) {
        if (!assigned[start]) {
          final group = [start];
          assigned[start] = true;
          var changed = true;
          while (changed) {
            changed = false;
            for (candidate in 0...count) {
              if (!assigned[candidate]) {
                var connected = false;
                for (member in group) {
                  for (a in loads[member].motors) {
                    for (b in loads[candidate].motors) {
                      if (a.actuator.id
                        == b.actuator.id) {
                        connected = true;
                      }
                    }
                  }
                  for (network in touches) {
                    if (network[member] && network[candidate]) connected = true;
                  }
                }
                if (connected) {
                  group.push(candidate);
                  assigned[candidate] = true;
                  changed = true;
                }
              }
            }
          }
          final block = [for (index in group) loads[index]];
          if (DriveLoads.uncontrolledAxes(block).length > 0) continue;
          var hasNetwork = false;
          for (network in touches) {
            for (index in group) {
              if (network[index]) hasNetwork = true;
            }
          }
          var blockMatrix:Array<Array<Float>>;
          var losses:Array<Float> = [];
          if (hasNetwork) {
            final solved = ElasticSolve(model, block, response);
            blockMatrix = solved.compliance;
            losses = solved.backlash;
          } else {
            final scalar = DriveCompliance(block);
            blockMatrix = scalar.compliance;
            losses = [for (load in block) load.backlash];
          }
          for (row in 0...group.length) {
            final axis = group[row];
            for (column in 0...group.length) result[axis][group[column]] = blockMatrix[row][column];
            loads[axis].backlash = losses[row];
            for (networkIndex in 0
              ...model.elasticNetworks.length) {
              if (touches[networkIndex][axis]) {
                EngineeringAssumptions.merge(loads[axis].assumptions,
                  model.elasticNetworks[networkIndex].assumptions);
              }
            }
          }
        }
      }
      for (axis in 0...count) {
        loads[axis].stiffness = result[axis][axis] > 1e-20 ? 1.0 / result[axis][axis] : 0.0;
      }
    } else {
      final count = loads.length;
      final ids:Array<String> = [];
      for (load in loads) {
        for (motor in load.motors) {
          if (!ids.contains(motor.actuator.id))
            ids.push(motor.actuator.id);
        }
      }
      final rows:Array<Array<Float>> = [];
      final springs:Array<Float> = [];
      final losses:Array<Float> = [];
      for (id in ids) {
        final row = [for (_ in 0...count) 0.0];
        var spring = 0.0;
        var loss = 0.0;
        for (axis in 0...count) {
          for (motor in loads[axis].motors) {
            if (motor.actuator.id == id) {
              row[axis] = motor.ratio;
              if (motor.stiffness > 0.0) spring = spring == 0.0 ? motor.stiffness : Math.min(spring, motor.stiffness);
              loss = Math.max(loss, motor.backlash);
            }
          }
        }
        rows.push(row);
        springs.push(spring);
        losses.push(loss);
      }
      final stiffness = [for (_ in 0...count) [for (_ in 0...count) 0.0]];
      final rigid:Array<Array<Float>> = [];
      for (motor in 0...rows.length) {
        final row = rows[motor];
        if (springs[motor] > 0.0) {
          for (i in 0...count) {
            for (j in 0...count) stiffness[i][j] += springs[motor] * row[i] * row[j];
          }
        } else {
          // Keep only independent constraints, so parallel rigid drives do not make the solve singular.
          final residual = row.copy();
          for (basis in rigid) {
            var dot = 0.0;
            for (i in 0...count) dot += residual[i] * basis[i];
            for (i in 0...count) residual[i] -= dot * basis[i];
          }
          var norm = 0.0;
          for (value in residual) norm += value * value;
          if (norm > 1e-20) {
            norm = Math.sqrt(norm);
            for (i in 0...count) residual[i] /= norm;
            rigid.push(residual);
          }
        }
      }
      final size = count + rigid.length;
      final system = [for (i in 0...size) [for (j in 0...size) if (i < count
        && j < count) stiffness[i][j] else if (i < count) rigid[j - count][i] else if (j < count) rigid[i - count][j]
        else 0.0]];
      final inverse = invert(system);
      result = [for (i in 0...count) [for (j in 0...count) inverse[i][j]]];
      // Project independent motor lost-motion bounds through the full coordinate Jacobian.
      final gram = [for (_ in 0...count) [for (_ in 0...count) 0.0]];
      for (row in rows) {
        for (i in 0...count) {
          for (j in 0...count) gram[i][j] += row[i] * row[j];
        }
      }
      final projection = invert(gram);
      for (axis in 0...count) {
        for (other in loads) {
          for (motor in other.motors) {
            if (rows[ids.indexOf(motor.actuator.id)][axis]
              != 0.0) {
              EngineeringAssumptions.merge(loads[axis].assumptions,
                motor.assumptions);
            }
          }
        }
        loads[axis].stiffness = result[axis][axis] > 1e-20 ? 1.0 / result[axis][axis] : 0.0;
        loads[axis].backlash = 0.0;
        for (motor in 0...rows.length) {
          var factor = 0.0;
          for (j in 0...count) factor += projection[axis][j] * rows[motor][j];
          loads[axis].backlash += Math.abs(factor) * losses[motor];
        }
      }
    }
    compliance = result;
    for (load in loads) load.elastic = this;
  }

  /** Omitted axes carry zero external force; their elastic coordinates remain free. */
  public static function project(solved:DriveCompliance,
      all:Array<AxisLoad>, selected:Array<AxisLoad>):DriveCompliance {
    final indices = [for (load in selected) all.indexOf(load)];
    return DriveCompliance(selected,
      null,
      [for (row in indices) [for (column in indices) solved.compliance[row][column]]]);
  }

  public function deflections(forces:Array<Float>):Array<Float> {
    if (forces.length
      != compliance.length) {
      throw 'Drive compliance needs ${compliance.length} axis forces, got ${forces.length}';
    }
    final result:Array<Float> = [];
    for (row in compliance) {
      var value = 0.0;
      for (i in 0...forces.length) value += row[i] * forces[i];
      result.push(value);
    }
    return result;
  }

  static function networkTouches(model:RobotModel, axis:String, target:ElasticNetwork):Bool {
    final reached = [axis];
    var changed = true;
    while (changed) {
      changed = false;
      for (coupling in model.couplings) {
        if (reached.contains(coupling.leader) && !reached.contains(coupling.follower)) {
          reached.push(coupling.follower);
          changed = true;
        }
        if (reached.contains(coupling.follower) && !reached.contains(coupling.leader)) {
          reached.push(coupling.leader);
          changed = true;
        }
      }
      for (network in model.elasticNetworks) {
        var touches = false;
        for (span in network.spans) {
          for (term in span.terms) {
            if (reached.contains(term.joint)) touches = true;
          }
        }
        if (touches) {
          for (span in network.spans) {
            for (term in span.terms) {
              if (!reached.contains(term.joint)) {
                reached.push(term.joint);
                changed = true;
              }
            }
          }
        }
      }
    }
    for (span in target.spans) {
      for (term in span.terms) {
        if (reached.contains(term.joint)) return true;
      }
    }
    return false;
  }

  public static function invert(matrix:Array<Array<Float>>):Array<Array<Float>> {
    final count = matrix.length;
    final work = [for (i in 0...count) matrix[i].concat([for (j in 0...count) i == j ? 1.0 : 0.0])];
    for (column in 0...count) {
      var pivot = column;
      for (row in column + 1...count) {
        if (Math.abs(work[row][column]) > Math.abs(work[pivot][column])) pivot = row;
      }
      if (Math.abs(work[pivot][column]) < 1e-20) throw 'Driven axes have a singular coupling Jacobian';
      final swap = work[column];
      work[column] = work[pivot];
      work[pivot] = swap;
      final scale = work[column][column];
      for (j in 0...2 * count) work[column][j] /= scale;
      for (row in 0...count) {
        if (row != column) {
          final factor = work[row][column];
          for (j in 0...2 * count) work[row][j] -= factor * work[column][j];
        }
      }
    }
    return [for (row in work) row.slice(count)];
  }
}
