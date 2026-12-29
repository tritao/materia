package materia.kinematics.solve;

/** Constraints that share one linear dependency; see `ConstraintDiagnosis`. */
class DependencyGroup {
  /** Constraint (owner) IDs, sorted. */
  public final owners:Array<String>;
  /** How many rows could be dropped without losing rank. */
  public final deficiency:Int;
  /** Every row of the group is within tolerance: redundant, not conflicting. */
  public final satisfied:Bool;

  public function new(owners:Array<String>, deficiency:Int, satisfied:Bool) {
    this.owners = owners;
    this.deficiency = deficiency;
    this.satisfied = satisfied;
  }

  public function toString():String
    return (satisfied ? "redundant" : "conflicting") + "(" + owners.join(",") + ")-" + deficiency;
}

/** One independent part of the system: owners that share variables, directly or through each other. */
class DiagnosisSubsystem {

  public function new(public final owners:Array<String>, public final variables:Int, public final rank:Int) {}
}

/** What `ConstraintDiagnosis.diagnose` found. Every list is sorted, so equal systems give equal reports. */
class DiagnosisReport {
  /** Numerical rank of the Jacobian at the evaluated point. */
  public final rank:Int;
  public final degreesOfFreedom:Int;
  /** Owners with a row outside tolerance, whether or not they are in a group. */
  public final unsatisfied:Array<String>;
  /** A kept pivot is within `nearDegenerateRatio` of the rank threshold: rank may change nearby. */
  public final nearDegenerate:Bool;
  /** A repair suggestion, not part of the diagnosis: owners whose removal leaves no dependency. */
  public final suggestedRemovals:Array<String>;

  public function new(public final variables:Int, rank:Int, public final subsystems:Array<DiagnosisSubsystem>,
      public final dependencyGroups:Array<DependencyGroup>,
      unsatisfied:Array<String>, nearDegenerate:Bool, suggestedRemovals:Array<String>) {
    this.rank = rank;
    this.degreesOfFreedom = variables - rank;
    this.unsatisfied = unsatisfied;
    this.nearDegenerate = nearDegenerate;
    this.suggestedRemovals = suggestedRemovals;
  }

  /**
    The same report with some owners left out of its lists. Their rows still count in the rank and
    degrees of freedom; a dependency group keeps its remaining owners, and one with none left (a
    dependency among hidden rows only) goes.
   */
  public function withoutOwners(hidden:(String) -> Bool):DiagnosisReport {
    final shown = (owners:Array<String>) -> [for (owner in owners) if (!hidden(owner)) owner];
    final groups:Array<DependencyGroup> = [];
    for (group in dependencyGroups) {
      final owners = shown(group.owners);
      if (owners.length > 0)
        groups.push(DependencyGroup(owners, Math.min(group.deficiency, owners.length).toInt(), group.satisfied));
    }
    final subsystemList = [for (subsystem in subsystems) DiagnosisSubsystem(shown(subsystem.owners),
      subsystem.variables, subsystem.rank)];
    return DiagnosisReport(variables, rank, subsystemList, groups, shown(unsatisfied), nearDegenerate,
      shown(suggestedRemovals));
  }

  public function redundantOwners():Array<String>
    return ownersOf(true);

  public function conflictingOwners():Array<String>
    return ownersOf(false);

  function ownersOf(satisfied:Bool):Array<String> {
    final result:Array<String> = [];
    for (group in dependencyGroups) {
      if (group.satisfied == satisfied) {
        for (owner in group.owners) {
          if (!result.contains(owner))
            result.push(owner);
        }
      }
    }
    std.Comparison.sort(result);
    return result;
  }
}

/**
  A row graph for `ConstraintDiagnosis.diagnoseSparse` and its envelope
  ordering, computed once by a caller whose structure does not change
  between diagnoses (a drag). `neighbours` must include every pair of rows
  that can share a variable, so no entry ever falls outside the envelope.
 */
typedef RowStructure = {
  var neighbours:Array<Array<Int>>;
  var position:Array<Int>;
  var first:Array<Int>;
}

/** Inputs to `ConstraintDiagnosis.diagnose`. */
typedef DiagnosisInput = {
  /** Row-major, `owners.length` rows by `variables` columns. Rows are residuals divided by their tolerance. */
  var jacobian:Array<Float>;
  var variables:Int;
  /** The constraint each row belongs to; a constraint may own several rows. */
  var owners:Array<String>;
  /** Residuals in the same scaling as the rows: |r| <= 1 is within tolerance. */
  var residuals:Array<Float>;
  /** Owners never suggested for removal (structural rows such as arc endpoint rules). */
  @:optional var protectedOwners:Array<String>;
  /** Pivots below this fraction of the largest are rank-deficient. Default 1e-9. */
  @:optional var rankTolerance:Float;
}

/*
	Constraint diagnosis over a Jacobian, independent of what produced it
	(`cad/plans/CONSTRAINT_SOLVING.md`, C1):
	1. rows are split into subsystems that share no variable;
	2. each subsystem is equilibrated (rows, then columns, to unit norm) and
	   factored by Householder QR with column pivoting of its transpose, so
	   pivots pick independent rows; rank uses a threshold relative to the
	   largest pivot;
	3. every dependent row yields its fundamental circuit (the independent
	   rows it is a combination of); circuits sharing an owner merge into one
	   `DependencyGroup`, which does not depend on the pivot order;
	4. a group is redundant when all its rows are within tolerance, otherwise
	   conflicting.
*/
/** What `sparseFactor` leaves: dependent rows and their circuits, and the factor itself for `freedom`. */
private typedef SparseFactor = {
  var circuits:Array<Array<Int>>;
  var dropped:Array<Bool>;
  var nearDegenerate:Bool;
  /** The equilibrated rows, in their original order. */
  var rows:Array<SparseRow>;
  /** L of the kept rows' Gram matrix, by factored position (dropped rows are identity rows). */
  var envelope:Array<Array<Float>>;
  var first:Array<Int>;
  /** Each original row's factored position. */
  var position:Array<Int>;
  /** Whether each factored position was dropped as dependent. */
  var droppedInOrder:Array<Bool>;
}

class ConstraintDiagnosis {
  /**
    Thresholds, in one place (sketches and assembly closures both use these defaults):
    - rank tolerance, default 1e-6: rows closer than this (relative, after equilibration) are dependent. It is
      also the smallest tolerance the sparse path can decide (`SPARSE_TOLERANCE`): a Gram pivot is about the
      square of a row's distance and is accurate to ~1e-16.
    - `MEMBER_TOLERANCE` 1e-7: a circuit coefficient below this share of the largest is not a member.
    - `NEAR_DEGENERATE_RATIO` 1e3: a kept row within this factor of the rank threshold is flagged near-degenerate.
    - `INDEPENDENT_PIVOT` 1e-8: with a smaller rank tolerance, the Gram pivot that still proves independence.
    Elsewhere: `SolverSettings.tolerance` (sketch residual), `LevenbergMarquardt.STATIONARY_RATIO` (when a stop
    is a least-squares point), and the witness steps (`SketchSolver`: 2% of the sketch size;
    `AssemblyLoopSolver.WITNESS_STEP`: 1e-3 of driven coordinates).
   */
  public static inline final DEFAULT_RANK_TOLERANCE:Float = 1e-6;
  /** Share of a circuit's largest coefficient below which an owner is not a member. */
  static inline final MEMBER_TOLERANCE:Float = 1e-7;
  /** How far above the rank threshold a pivot must be not to count as near-degenerate. */
  static inline final NEAR_DEGENERATE_RATIO:Float = 1e3;

  public static function diagnose(input:DiagnosisInput):DiagnosisReport {
    final rows = input.owners.length;
    final columns = input.variables;
    if (columns < 0 || input.jacobian.length != rows * columns)
      throw 'Diagnosis Jacobian has ${input.jacobian.length} entries, expected $rows x $columns';
    if (input.residuals.length != rows)
      throw 'Diagnosis has ${input.residuals.length} residuals for $rows rows';
    final tolerance = input.rankTolerance ?? DEFAULT_RANK_TOLERANCE;
    if (!(tolerance > 0) || tolerance >= 1)
      throw "Diagnosis rank tolerance must be in (0, 1)";

    final unsatisfiedRow = [for (row in 0...rows) !(Math.abs(input.residuals[row]) <= 1)];
    final subsystems:Array<DiagnosisSubsystem> = [];
    final circuits:Array<Array<Int>> = [];
    var rank = 0;
    var nearDegenerate = false;
    for (component in components(input, rows, columns)) {
      final result = factor(input, component.rows, component.columns, tolerance);
      rank += result.rank;
      nearDegenerate = nearDegenerate || result.nearDegenerate;
      for (circuit in result.circuits)
        circuits.push(circuit);
      subsystems.push(DiagnosisSubsystem(uniqueOwners(input.owners, component.rows), component.columns.length,
        result.rank));
    }
    subsystems.sort((a, b) -> std.Comparison.compare(a.owners.join(","), b.owners.join(",")));

    final groups = mergeCircuits(input.owners, circuits, unsatisfiedRow);
    final unsatisfied = uniqueOwners(input.owners, [for (row in 0...rows) if (unsatisfiedRow[row]) row]);
    final protectedOwners = input.protectedOwners ?? [];
    return DiagnosisReport(columns, rank, subsystems, groups, unsatisfied, nearDegenerate,
      suggestRemovals(input.owners, groups, protectedOwners));
  }

  /**
    `diagnose` for sparse rows (`index`/`value` pairs, each variable once
    per row), without a dense QR in the usual cases. JJᵀ (equilibrated) is
    factored by Cholesky in reverse Cuthill-McKee order. A Gram pivot is
    about the square of the row's distance from the earlier rows, and is
    accurate to about 1e-16, so with a rank tolerance t of at least
    `SPARSE_TOLERANCE` a pivot of at most t² drops the row as dependent
    (its fundamental circuit read from the factor) and any other keeps it.
    With a smaller t the sparse path can only prove clear independence
    (pivot ≥ `INDEPENDENT_PIVOT`); anything else goes to the dense QR.
   */
  public static function diagnoseSparse(rows:Array<SparseRow>, variables:Int,
      owners:Array<String>,
      residuals:Array<Float>, ?rankTolerance:Float, ?protectedOwners:Array<String>,
      ?structure:RowStructure):DiagnosisReport {
    if (rows.length != owners.length || rows.length != residuals.length)
      throw 'Diagnosis has ${rows.length} rows, ${owners.length} owners and ${residuals.length} residuals';
    final tolerance = rankTolerance ?? DEFAULT_RANK_TOLERANCE;
    final factored = sparseFactor(rows, tolerance, structure);
    if (factored != null) {
      final unsatisfiedRow = [for (row in 0...rows.length) !(Math.abs(residuals[row]) <= 1)];
      final groups = mergeCircuits(owners, factored.circuits, unsatisfiedRow);
      final unsatisfied = uniqueOwners(owners, [for (row in 0...rows.length) if (unsatisfiedRow[row]) row]);
      return DiagnosisReport(variables, rows.length - factored.circuits.length,
        sparseSubsystems(rows, owners, variables, factored.dropped), groups, unsatisfied, factored.nearDegenerate,
        suggestRemovals(owners, groups, protectedOwners ?? []));
    }
    if (!(tolerance > 0) || tolerance >= 1)
      throw "Diagnosis rank tolerance must be in (0, 1)";
    final unsatisfiedRow = [for (row in 0...rows.length) !(Math.abs(residuals[row]) <= 1)];
    final subsystems:Array<DiagnosisSubsystem> = [];
    final circuits:Array<Array<Int>> = [];
    var rank = 0;
    var nearDegenerate = false;
    for (component in sparseComponents(rows, owners, variables)) {
      final colMap = Map<Int, Int>();
      for (i in 0...component.columns.length) colMap.set(component.columns[i], i);
      final localRows:Array<SparseRow> = [];
      for (rowId in component.rows) {
        final src = rows[rowId];
        final idx:Array<Int> = [];
        final val:Array<Float> = [];
        for (e in 0...src.index.length) {
          if (src.value[e] != 0) {
            final localCol = colMap.get(src.index[e]);
            if (localCol != null) {
              idx.push(localCol);
              val.push(src.value[e]);
            }
          }
        }
        localRows.push(SparseRow(index: idx, value: val));
      }
      final result = sparseGivensFactor(localRows, component.rows, component.columns.length, tolerance);
      rank += result.rank;
      nearDegenerate = nearDegenerate || result.nearDegenerate;
      for (circuit in result.circuits)
        circuits.push(circuit);
      subsystems.push(DiagnosisSubsystem(uniqueOwners(owners, component.rows), component.columns.length,
        result.rank));
    }
    subsystems.sort((a, b) -> std.Comparison.compare(a.owners.join(","), b.owners.join(",")));
    final groups = mergeCircuits(owners, circuits, unsatisfiedRow);
    final unsatisfied = uniqueOwners(owners, [for (row in 0...rows.length) if (unsatisfiedRow[row]) row]);
    return DiagnosisReport(variables, rank, subsystems, groups, unsatisfied, nearDegenerate,
      suggestRemovals(owners, groups, protectedOwners ?? []));
  }

  /** Rows joined through shared nonzero variables and shared owners; untouched columns are omitted. */
  static function sparseComponents(rows:Array<SparseRow>, owners:Array<String>,
      variables:Int):Array<{
        rows:Array<Int>,
        columns:Array<Int>
      }> {
    final m = rows.length, parent = [for (i in 0...m) i];
    final firstRowOfColumn = [for (_ in 0...variables) -1];
    final firstRowOfOwner = Map<String, Int>();
    for (row in 0...m) {
      final owner = owners[row];
      final seen = firstRowOfOwner.get(owner);
      if (seen == null) firstRowOfOwner.set(owner, row);
      else join(parent, row, seen);
      final src = rows[row];
      for (e in 0...src.index.length) {
        if (src.value[e] != 0) {
          final column = src.index[e];
          if (firstRowOfColumn[column] < 0) firstRowOfColumn[column] = row;
          else join(parent, row, firstRowOfColumn[column]);
        }
      }
    }
    final slot = [for (_ in 0...m) -1];
    final result:Array<{rows:Array<Int>, columns:Array<Int>}> = [];
    for (row in 0...m) {
      final root = find(parent, row);
      if (slot[root] < 0) {
        slot[root] = result.length;
        result.push({rows: [], columns: []});
      }
      result[slot[root]].rows.push(row);
    }
    for (column in 0...variables) {
      if (firstRowOfColumn[column] >= 0)
        result[slot[find(parent, firstRowOfColumn[column])]].columns.push(column);
    }
    return result;
  }

  /**
    Exact sparse Givens QR of A = Jᵀ (no Gram squaring, accurate at every tolerance)
    in RCM row order. Processes variables in ascending order of their first RCM
    constraint so banded graphs keep a narrow active front.
   */
  static function sparseGivensFactor(source:Array<SparseRow>, rowIds:Array<Int>,
      variableCount:Int, tolerance:Float):{
        rank:Int,
        circuits:Array<Array<Int>>,
        nearDegenerate:Bool
      } {
    final n = source.length;
    if (variableCount == 0 || n == 0)
      return {rank: 0, circuits: [], nearDegenerate: false};
    final equilibrated = equilibrate(source), rows = equilibrated.rows;
    final structure = rowGraph(rows);
    final pos = structure.position;
    final orig = [for (_ in 0...n) 0];
    for (r in 0...n) orig[pos[r]] = r;

    // Collect each variable's nonzero entries across the RCM-ordered constraints.
    final colCols:Array<Array<Int>> = [for (_ in 0...variableCount) []];
    final colVals:Array<Array<Float>> = [for (_ in 0...variableCount) []];
    for (r in 0...n) {
      final p = pos[r], row = rows[r];
      for (e in 0...row.index.length) {
        final v = row.value[e];
        if (v != 0) {
          final c = row.index[e];
          colCols[c].push(p);
          colVals[c].push(v);
        }
      }
    }
    final activeVars:Array<{first:Int, variable:Int}> = [];
    for (v in 0...variableCount) {
      final cols = colCols[v];
      if (cols.length == 0) continue;
      // Sort entries by RCM position p (usually 2-6 entries: insertion sort is fastest).
      final vals = colVals[v];
      for (i in 1...cols.length) {
        var cp = cols[i], cv = vals[i], j = i - 1;
        while (j >= 0 && cols[j] > cp) {
          cols[j + 1] = cols[j];
          vals[j + 1] = vals[j];
          j--;
        }
        cols[j + 1] = cp;
        vals[j + 1] = cv;
      }
      // Merge any duplicate constraint entries (should not occur for distinct variable indices).
      var w = 0;
      for (i in 0...cols.length) {
        if (w > 0 && cols[i] == cols[w - 1]) {
          vals[w - 1] += vals[i];
        }
        else {
          cols[w] = cols[i];
          vals[w] = vals[i];
          w++;
        }
      }
      if (w < cols.length) {
        cols.truncate(w);
        vals.truncate(w);
      }
      activeVars.push({first: cols[0], variable: v});
    }
    activeVars.sort((a, b) -> std.Comparison.compare(a.first, b.first));

    final rCols:Array<Array<Int>> = [for (_ in 0...n) []];
    final rVals:Array<Array<Float>> = [for (_ in 0...n) []];

    final eliminate = (zCols:Array<Int>, zVals:Array<Float>) -> {
      while (zCols.length > 0) {
        final p = zCols[0];
        if (rCols[p].length == 0) {
          if (zVals[0] < 0) {
            for (k in 0...zVals.length) zVals[k] = -zVals[k];
          }
          rCols[p] = zCols;
          rVals[p] = zVals;
          break;
        }
        final rc = rCols[p], rv = rVals[p];
        final a = rv[0], b = zVals[0];
        if (b == 0) {
          zCols.shift();
          zVals.shift();
          continue;
        }
        final absA = Math.abs(a), absB = Math.abs(b);
        var c:Float, s:Float;
        if (absA >= absB) {
          final t = b / a;
          var u = Math.sqrt(1 + t * t);
          if (a < 0) u = -u;
          c = 1 / u;
          s = t * c;
        } else {
          final t = a / b;
          var u = Math.sqrt(1 + t * t);
          if (b < 0) u = -u;
          s = 1 / u;
          c = t * s;
        }
        final nrc:Array<Int> = [p], nrv:Array<Float> = [c * a + s * b];
        final nzc:Array<Int> = [], nzv:Array<Float> = [];
        var ir = 1, iz = 1;
        while (ir < rc.length && iz < zCols.length) {
          final cr = rc[ir], cz = zCols[iz];
          if (cr < cz) {
            final vr = rv[ir++];
            final nr = c * vr, nz = -s * vr;
            if (nr != 0) {
              nrc.push(cr);
              nrv.push(nr);
            }
            if (nz != 0) {
              nzc.push(cr);
              nzv.push(nz);
            }
          } else if (cz < cr) {
            final vz = zVals[iz++];
            final nr = s * vz, nz = c * vz;
            if (nr != 0) {
              nrc.push(cz);
              nrv.push(nr);
            }
            if (nz != 0) {
              nzc.push(cz);
              nzv.push(nz);
            }
          } else {
            final vr = rv[ir++], vz = zVals[iz++];
            final nr = c * vr + s * vz, nz = -s * vr + c * vz;
            if (nr != 0) {
              nrc.push(cr);
              nrv.push(nr);
            }
            if (nz != 0) {
              nzc.push(cr);
              nzv.push(nz);
            }
          }
        }
        while (ir < rc.length) {
          final cr = rc[ir], vr = rv[ir++];
          final nr = c * vr, nz = -s * vr;
          if (nr != 0) {
            nrc.push(cr);
            nrv.push(nr);
          }
          if (nz != 0) {
            nzc.push(cr);
            nzv.push(nz);
          }
        }
        while (iz < zCols.length) {
          final cz = zCols[iz], vz = zVals[iz++];
          final nr = s * vz, nz = c * vz;
          if (nr != 0) {
            nrc.push(cz);
            nrv.push(nr);
          }
          if (nz != 0) {
            nzc.push(cz);
            nzv.push(nz);
          }
        }
        rCols[p] = nrc;
        rVals[p] = nrv;
        zCols = nzc;
        zVals = nzv;
      }
    };

    for (entry in activeVars) {
      final v = entry.variable;
      eliminate(colCols[v], colVals[v]);
    }

    var largest = 0.0;
    for (p in 0...n) {
      if (rVals[p].length > 0 && rVals[p][0] > largest) largest = rVals[p][0];
    }
    final dropped = [for (_ in 0...n) false];
    var rank = 0, smallestKept = Math.POSITIVE_INFINITY;
    for (p in 0...n) {
      if (largest == 0 || rCols[p].length == 0 || rVals[p][0] <= tolerance * largest) {
        dropped[p] = true;
        if (rCols[p].length > 1) {
          final tailCols = rCols[p].slice(1), tailVals = rVals[p].slice(1);
          rCols[p] = [];
          rVals[p] = [];
          eliminate(tailCols, tailVals);
        } else {
          rCols[p] = [];
          rVals[p] = [];
        }
      } else {
        rank++;
        if (rVals[p][0] < smallestKept) smallestKept = rVals[p][0];
      }
    }

    final circuits:Array<Array<Int>> = [];
    for (p in 0...n) {
      if (!dropped[p]) continue;
      final x = [for (_ in 0...p) 0.0];
      var i = p - 1;
      while (i >= 0) {
        if (!dropped[i] && rCols[i].length > 0) {
          final cols = rCols[i], vals = rVals[i];
          var sum = 0.0;
          for (e in 1...cols.length) {
            final c = cols[e];
            if (c > p) break;
            if (c == p) {
              sum += vals[e];
              break;
            }
            if (!dropped[c]) sum -= vals[e] * x[c];
          }
          if (sum != 0) x[i] = sum / vals[0];
        }
        i--;
      }
      var biggest = 0.0;
      for (value in x) {
        final av = Math.abs(value);
        if (av > biggest) biggest = av;
      }
      final circuit = [rowIds[orig[p]]];
      for (member in 0...p) {
        if (!dropped[member] && biggest > 0 && Math.abs(x[member]) > MEMBER_TOLERANCE * biggest)
          circuit.push(rowIds[orig[member]]);
      }
      circuits.push(circuit);
    }
    final nearDegenerate = rank > 0 && smallestKept < NEAR_DEGENERATE_RATIO * tolerance * largest;
    return {rank: rank, circuits: circuits, nearDegenerate: nearDegenerate};
  }

  /** Below this rank tolerance a Gram pivot cannot be told from rounding, so only clear independence is decided here. */
  public static inline final SPARSE_TOLERANCE:Float = DEFAULT_RANK_TOLERANCE;
  /** Gram pivots in (t², `AMBIGUOUS_BAND` t²] are left to the dense QR. */
  static inline final AMBIGUOUS_BAND:Float = 100;
  /** A pivot that proves independence whatever the tolerance. */
  static inline final INDEPENDENT_PIVOT:Float = 1e-8;

  /**
    Cholesky of JJᵀ with dependent rows dropped. Returns each dropped row's
    fundamental circuit (the row and the kept rows its coefficients reach)
    and which rows were dropped; null when a pivot is ambiguous.
   */
  static function sparseFactor(source:Array<SparseRow>, tolerance:Float,
      ?structure:RowStructure):Null<SparseFactor> {
    // Dependent at or below t², independent above `AMBIGUOUS_BAND` t² (a Gram pivot carries rounding of order
    // ε·κ², so a dependent row's can land just above t²; between the two the dense QR decides); near-degenerate
    // below (1e3 t)², as the dense flag.
    final decides = tolerance >= SPARSE_TOLERANCE;
    final dependentPivot = decides ? tolerance * tolerance : -1.0;
    final keptPivot = decides ? AMBIGUOUS_BAND * tolerance * tolerance : INDEPENDENT_PIVOT;
    final nearPivot = decides ? 1e6 * tolerance * tolerance : 0.0;
    var nearDegenerate = false;
    final m = source.length;
    final equilibrated = equilibrate(source);
    final rows = equilibrated.rows;
    final scale = equilibrated.scale;
    if (structure == null) structure = rowGraph(rows);
    final neighbours = structure.neighbours;
    final ordering = structure;
    final first = structure.first;
    final original = [for (_ in 0...m) 0];
    for (row in 0...m) original[ordering.position[row]] = row;
    final envelope = EnvelopeCholesky.zero(first);
    for (a in 0...m) {
      final pa = ordering.position[a];
      envelope[pa][pa - first[pa]] = scale[a] > 0 ? 1 : 0;
      if (scale[a] > 0) {
        for (b in neighbours[a]) {
          final pb = ordering.position[b];
          if (pb < pa && scale[b] > 0) envelope[pa][pb - first[pa]] = dot(rows[a], rows[b]);
        }
      }
    }
    final dropped = [for (_ in 0...m) false];
    final droppedRows:Array<Int> = [];
    final droppedFactors:Array<Array<Float>> = [];
    for (p in 0...m) {
      final rowFirst = first[p];
      for (q in rowFirst...p) {
        if (dropped[q]) {
          envelope[p][q - rowFirst] = 0;
          continue;
        }
        var sum = envelope[p][q - rowFirst];
        final from = rowFirst > first[q] ? rowFirst : first[q];
        for (k in from...q) sum -= envelope[p][k - rowFirst] * envelope[q][k - first[q]];
        envelope[p][q - rowFirst] = sum / envelope[q][q - first[q]];
      }
      var pivot = envelope[p][p - rowFirst];
      for (k in rowFirst...p) pivot -= envelope[p][k - rowFirst] * envelope[p][k - rowFirst];
      if (pivot > keptPivot) {
        envelope[p][p - rowFirst] = Math.sqrt(pivot);
        if (pivot < nearPivot) nearDegenerate = true;
      } else if (pivot <= dependentPivot) {
        dropped[p] = true;
        droppedRows.push(p);
        droppedFactors.push(envelope[p].copy());
        for (k in 0...envelope[p].length) envelope[p][k] = 0;
        envelope[p][p - rowFirst] = 1;
      } else {
        return null;
      }
    }
    // Independent rows cannot outnumber the variables they touch: if they seem to, a pivot was misjudged.
    final touched = Map<Int, Bool>();
    var keptCount = 0;
    for (row in source) {
      for (variable in row.index) touched.set(variable, true);
    }
    for (flag in dropped) {
      if (!flag) keptCount++;
    }
    var touchedCount = 0;
    for (_ in touched.keys()) touchedCount++;
    if (keptCount > touchedCount) return null;
    // A dropped row's factor row y solves L y = G[kept, row]; Lᵀ c = y gives its coefficients over earlier kept rows.
    final circuits:Array<Array<Int>> = [];
    for (index in 0...droppedRows.length) {
      final p = droppedRows[index];
      final y = droppedFactors[index];
      final rowFirst = first[p];
      final c = [for (_ in 0...p) 0.0];
      for (q in rowFirst...p) c[q] = y[q - rowFirst];
      // y is zero before first[p], but the coefficients can reach further back through earlier rows.
      var r = p - 1;
      while (r >= 0) {
        if (dropped[r])
          c[r] = 0;
        else if (c[r] != 0) {
          c[r] /= envelope[r][r - first[r]];
          for (q in first[r]...r) c[q] -= envelope[r][q - first[r]] * c[r];
        }
        r--;
      }
      var biggest = 0.0;
      for (value in c) biggest = Math.max(biggest, Math.abs(value));
      final circuit = [original[p]];
      for (q in 0...p) {
        if (biggest > 0 && Math.abs(c[q]) > MEMBER_TOLERANCE * biggest)
          circuit.push(original[q]);
      }
      circuits.push(circuit);
    }
    return {
      circuits: circuits,
      dropped: [for (row in 0...m) dropped[ordering.position[row]]],
      nearDegenerate: nearDegenerate,
      rows: rows,
      envelope: envelope,
      first: first,
      position: ordering.position,
      droppedInOrder: dropped
    };
  }

  /**
    How free each variable is: 1 − P_ii for the projector P onto the rows' span (after the diagnosis's
    equilibration), so 0 for a variable the rows fix and up to 1 for one they do not touch. A variable is
    still free when its value exceeds `FREE_TOLERANCE`: some motion the rows allow moves it.

    With G = LLᵀ the Gram matrix of the independent rows (dependent rows dropped as in `diagnoseSparse`),
    P_ii = Σ v_p v_q (G⁻¹)_pq over the rows p, q that touch variable i. Two such rows share a variable, so the
    entry lies in the factor's envelope, where Takahashi's equations give G⁻¹ (a selected inversion) in
    O(rows · envelope width²): the cost of the factor, not of a solve per variable.
   */
  public static function freedom(rows:Array<SparseRow>, variables:Int,
      ?rankTolerance:Float,
      ?structure:RowStructure):Array<Float> {
    final tolerance = rankTolerance ?? DEFAULT_RANK_TOLERANCE;
    if (rows.length == 0) return [for (_ in 0...variables) 1.0];
    final factored = sparseFactor(rows, Math.max(tolerance, SPARSE_TOLERANCE), structure);
    // Near a degenerate pose the Gram matrix squares a poor conditioning: there, only the dense basis is accurate.
    if (factored == null || factored.nearDegenerate) return denseFreedom(rows, variables, tolerance);
    final m = rows.length;
    final envelope = factored.envelope;
    final first = factored.first;
    final position = factored.position;
    final dropped = factored.droppedInOrder;
    var kept = 0;
    for (p in 0...m) {
      if (!dropped[p]) kept++;
    }
    final result = [for (_ in 0...variables) 1.0];
    final touched = [for (_ in 0...variables) false];
    for (row in factored.rows) {
      for (variable in row.index) touched[variable] = true;
    }
    // As many independent rows as touched variables: they fix every one of them.
    var touchedCount = 0;
    for (flag in touched) {
      if (flag) touchedCount++;
    }
    if (kept >= touchedCount) {
      for (variable in 0...variables) {
        if (touched[variable]) result[variable] = 0;
      }
      return result;
    }
    final inverse = selectedInverse(envelope, first, dropped);
    final columns:Array<Array<{position:Int, value:Float}>> = [for (_ in 0...variables) []];
    for (row in 0...m) {
      final entries = factored.rows[row];
      final p = position[row];
      if (dropped[p]) continue;
      for (e in 0...entries.index.length) columns[entries.index[e]].push({position: p, value: entries.value[e]});
    }
    for (variable in 0...variables) {
      final column = columns[variable];
      if (column.length == 0) {
        if (touched[variable]) result[variable] = 1;
        continue;
      }
      var projected = 0.0;
      for (a in column) {
        for (b in column) {
          final high = a.position > b.position ? a.position : b.position;
          final low = a.position > b.position ? b.position : a.position;
          projected += a.value * b.value * inverse[high][low - first[high]];
        }
      }
      result[variable] = Math.max(0, 1 - projected);
    }
    return result;
  }

  /**
    The entries of (LLᵀ)⁻¹ inside L's envelope (same shape: row p, columns first[p]..p), by Takahashi's
    equations on L = L̃Δ with L̃ unit lower: column i, from the last up, is Z_ki = −Σ_{q>i} L̃_qi Z_qk for the rows
    k > i whose envelope reaches i, and Z_ii = 1/Δ_i² − Σ_{q>i} L̃_qi Z_qi. A dropped row is an identity row.
   */
  static function selectedInverse(envelope:Array<Array<Float>>, first:Array<Int>,
      dropped:Array<Bool>):Array<Array<Float>> {
    final m = envelope.length;
    final z = [for (p in 0...m) [for (_ in first[p]...p + 1) 0.0]];
    // The rows below each column inside the envelope, and L̃ there.
    final below:Array<Array<Int>> = [for (_ in 0...m) []];
    for (p in 0...m) {
      for (k in first[p]...p) below[k].push(p);
    }
    final diagonal = [for (p in 0...m) envelope[p][p - first[p]]];
    final entry = (high:Int, low:Int) -> z[high][low - first[high]];
    var i = m - 1;
    while (i >= 0) {
      if (dropped[i]) {
        z[i][i - first[i]] = 1;
        i--;
        continue;
      }
      final rowsBelow = below[i];
      final unit = [for (q in rowsBelow) envelope[q][i - first[q]] / diagonal[i]];
      for (k in rowsBelow) {
        var sum = 0.0;
        for (index in 0...rowsBelow.length) {
          final q = rowsBelow[index];
          final factor = unit[index];
          if (factor == 0) continue;
          sum += factor * (q > k ? entry(q, k) : entry(k, q));
        }
        z[k][i - first[k]] = -sum;
      }
      var diagonalSum = 0.0;
      for (index in 0...rowsBelow.length) {
        final factor = unit[index];
        if (factor != 0) diagonalSum += factor * z[rowsBelow[index]][i - first[rowsBelow[index]]];
      }
      z[i][i - first[i]] = 1 / (diagonal[i] * diagonal[i]) - diagonalSum;
      i--;
    }
    return z;
  }

  /** A variable is still free when its `freedom` exceeds this. */
  public static inline final FREE_TOLERANCE:Float = 1e-6;

  /** `freedom` by modified Gram-Schmidt over dense rows, when the sparse factor cannot decide a pivot. */
  static function denseFreedom(source:Array<SparseRow>, variables:Int,
      tolerance:Float):Array<Float> {
    final rows = equilibrate(source).rows;
    final basis:Array<Array<Float>> = [];
    for (row in rows) {
      final v = [for (_ in 0...variables) 0.0];
      for (e in 0...row.index.length) v[row.index[e]] += row.value[e];
      for (_ in 0...2) {
        for (b in basis) {
          var d = 0.0;
          for (i in 0...variables) d += v[i] * b[i];
          for (i in 0...variables) v[i] -= d * b[i];
        }
      }
      var norm = 0.0;
      for (value in v) norm += value * value;
      norm = Math.sqrt(norm);
      if (norm > tolerance) basis.push([for (value in v) value / norm]);
    }
    return [for (i in 0...variables) {
      var projected = 0.0;
      for (b in basis) projected += b[i] * b[i];
      Math.max(0, 1 - projected);
    }];
  }

  /**
    The rows equilibrated as `factor` does (rows, columns, rows), so a variable in small units is not a
    dependency; `scale` is each row's norm before the last normalization (0 for an empty row).
   */
  static function equilibrate(source:Array<SparseRow>):{
    rows:Array<SparseRow>,
    scale:Array<Float>
  } {
    final rows = [for (row in source) SparseRow(index: row.index, value: row.value.copy())];
    normalizeRows(rows);
    final columnNorm = Map<Int, Float>();
    for (row in rows) {
      for (e in 0...row.index.length) {
        final old = columnNorm.get(row.index[e]);
        columnNorm.set(row.index[e], (old ?? 0) + row.value[e] * row.value[e]);
      }
    }
    for (row in rows) {
      for (e in 0...row.index.length) {
        final norm = columnNorm.get(row.index[e]);
        if (norm != null && norm > 0) row.value[e] /= Math.sqrt(norm);
      }
    }
    return {rows: rows, scale: normalizeRows(rows)};
  }

  /** Rows are adjacent when they share a variable; ordered by reverse Cuthill-McKee. */
  public static function rowGraph(rows:Array<SparseRow>):RowStructure {
    final rowsOf = Map<Int, Array<Int>>();
    for (row in 0...rows.length) {
      for (variable in rows[row].index) {
        var list = rowsOf.get(variable);
        if (list == null) {
          list = [];
          rowsOf.set(variable, list);
        }
        list.push(row);
      }
    }
    final neighbours:Array<Array<Int>> = [for (_ in 0...rows.length) []];
    for (list in rowsOf) {
      for (a in list) {
        for (b in list) {
          if (a != b && !neighbours[a].contains(b)) neighbours[a].push(b);
        }
      }
    }
    final ordering = EnvelopeCholesky.order(neighbours);
    return {neighbours: neighbours, position: ordering.position, first: ordering.first};
  }

  /** Scales each row to unit norm in place; returns the norms before scaling (0 for an empty row, left as is). */
  static function normalizeRows(rows:Array<SparseRow>):Array<Float> {
    return [for (row in rows) {
      var sum = 0.0;
      for (value in row.value) sum += value * value;
      final norm = Math.sqrt(sum);
      if (norm > 0) {
        for (e in 0...row.value.length) row.value[e] /= norm;
      }
      norm;
    }];
  }

  static function dot(a:SparseRow, b:SparseRow):Float {
    var sum = 0.0;
    for (i in 0...a.index.length) {
      for (j in 0...b.index.length) {
        if (a.index[i] == b.index[j]) sum += a.value[i] * b.value[j];
      }
    }
    return sum;
  }

  /** Subsystems as `components` finds them (shared nonzero variable or owner), from sparse rows. */
  static function sparseSubsystems(rows:Array<SparseRow>, owners:Array<String>,
      variables:Int,
      dropped:Array<Bool>):Array<DiagnosisSubsystem> {
    final m = rows.length;
    final parent = [for (i in 0...m) i];
    final firstRowOfColumn = [for (_ in 0...variables) -1];
    final firstRowOfOwner = Map<String, Int>();
    for (row in 0...m) {
      final seen = firstRowOfOwner.get(owners[row]);
      if (seen == null) firstRowOfOwner.set(owners[row], row);
      else join(parent, row, seen);
      for (e in 0...rows[row].index.length) {
        if (rows[row].value[e] != 0) {
          final column = rows[row].index[e];
          if (firstRowOfColumn[column] < 0) firstRowOfColumn[column] = row;
          else join(parent, row, firstRowOfColumn[column]);
        }
      }
    }
    final slot = [for (_ in 0...m) -1];
    final members:Array<Array<Int>> = [];
    final columnCounts:Array<Int> = [];
    for (row in 0...m) {
      final root = find(parent, row);
      if (slot[root] < 0) {
        slot[root] = members.length;
        members.push([]);
        columnCounts.push(0);
      }
      members[slot[root]].push(row);
    }
    for (column in 0...variables) {
      if (firstRowOfColumn[column] >= 0) columnCounts[slot[find(parent, firstRowOfColumn[column])]]++;
    }
    final result = [for (i in 0...members.length) DiagnosisSubsystem(uniqueOwners(owners, members[i]),
      columnCounts[i],
      [for (row in members[i]) if (!dropped[row]) row].length)];
    result.sort((a, b) -> std.Comparison.compare(a.owners.join(","), b.owners.join(",")));
    return result;
  }

  /**
    Combines reports of disjoint parts of one system with `variables` in
    all: ranks add, lists concatenate (sorted), and variables no part
    touches count as free.
   */
  public static function merge(reports:Array<DiagnosisReport>, variables:Int):DiagnosisReport {
    var rank = 0;
    var nearDegenerate = false;
    var subsystems:Array<DiagnosisSubsystem> = [];
    var groups:Array<DependencyGroup> = [];
    final unsatisfied:Array<String> = [];
    final suggestions:Array<String> = [];
    for (report in reports) {
      rank += report.rank;
      nearDegenerate = nearDegenerate || report.nearDegenerate;
      for (subsystem in report.subsystems) subsystems.push(subsystem);
      for (group in report.dependencyGroups) groups.push(group);
      for (owner in report.unsatisfied) {
        if (!unsatisfied.contains(owner)) unsatisfied.push(owner);
      }
      for (owner in report.suggestedRemovals) {
        if (!suggestions.contains(owner)) suggestions.push(owner);
      }
    }
    // Sort by precomputed keys: joining owner lists inside the comparator dominated merging many parts.
    final subsystemKeys = [for (subsystem in subsystems) {key: subsystem.owners.join(","), value: subsystem}];
    subsystemKeys.sort((a, b) -> std.Comparison.compare(a.key, b.key));
    subsystems = [for (entry in subsystemKeys) entry.value];
    final groupKeys = [for (group in groups) {key: group.owners.join(","), value: group}];
    groupKeys.sort((a, b) -> std.Comparison.compare(a.key, b.key));
    groups = [for (entry in groupKeys) entry.value];
    std.Comparison.sort(unsatisfied);
    std.Comparison.sort(suggestions);
    return DiagnosisReport(variables, rank, subsystems, groups, unsatisfied, nearDegenerate, suggestions);
  }

  /** Rows joined through shared variables and shared owners; columns no row touches are left out (free). */
  static function components(input:DiagnosisInput, rows:Int, columns:Int):Array<{rows:Array<Int>, columns:Array<Int>}> {
    final parent = [for (i in 0...rows) i];
    final firstRowOfColumn = [for (_ in 0...columns) -1];
    final firstRowOfOwner = Map<String, Int>();
    for (row in 0...rows) {
      final owner = input.owners[row];
      if (firstRowOfOwner.exists(owner))
        join(parent, row, firstRowOfOwner.get(owner));
      else
        firstRowOfOwner.set(owner, row);
      for (column in 0...columns) {
        if (input.jacobian[row * columns + column] != 0) {
          if (firstRowOfColumn[column] < 0)
            firstRowOfColumn[column] = row;
          else
            join(parent, row, firstRowOfColumn[column]);
        }
      }
    }
    // Roots are row indices; `slot[root]` is the root's component in order of first appearance.
    final slot = [for (_ in 0...rows) -1];
    final result:Array<{rows:Array<Int>, columns:Array<Int>}> = [];
    for (row in 0...rows) {
      final root = find(parent, row);
      if (slot[root] < 0) {
        slot[root] = result.length;
        result.push({rows: [], columns: []});
      }
      result[slot[root]].rows.push(row);
    }
    for (column in 0...columns) {
      if (firstRowOfColumn[column] >= 0)
        result[slot[find(parent, firstRowOfColumn[column])]].columns.push(column);
    }
    return result;
  }

  /**
    Rank and fundamental circuits of one component. Works on A = Jᵀ
    (variables × rows) stored column-major (`a[j * m + i] = J[row j][var i]`),
    so a column pivot is a constraint row and inner loops are contiguous.
   */
  static function factor(input:DiagnosisInput, rowIds:Array<Int>, columnIds:Array<Int>,
      tolerance:Float):{
        rank:Int,
        circuits:Array<Array<Int>>,
        nearDegenerate:Bool
      } {
    final m = columnIds.length, n = rowIds.length;
    if (m == 0 || n == 0)
      return {rank: 0, circuits: [], nearDegenerate: false};
    // Column-major: a[j * m + i] = J[row j][variable i], equilibrated.
    final a = [for (_ in 0...(m * n)) 0.0];
    for (j in 0...n) {
      final rowBase = rowIds[j] * input.variables;
      final colBase = j * m;
      for (i in 0...m)
        a[colBase + i] = input.jacobian[rowBase + columnIds[i]];
    }
    for (pass in 0...2) {
      for (j in 0...n) {
        final colBase = j * m;
        var norm = 0.0;
        for (i in 0...m) {
          final v = a[colBase + i];
          norm += v * v;
        }
        norm = Math.sqrt(norm);
        if (norm > 0) {
          for (i in 0...m)
            a[colBase + i] /= norm;
        }
      }
      if (pass == 1)
        break;
      for (i in 0...m) {
        var norm = 0.0;
        for (j in 0...n) {
          final v = a[j * m + i];
          norm += v * v;
        }
        norm = Math.sqrt(norm);
        if (norm > 0) {
          for (j in 0...n)
            a[j * m + i] /= norm;
        }
      }
    }

    // Householder QR with column pivoting; `permutation[k]` is the local row pivoted to position k.
    final permutation = [for (j in 0...n) j];
    final norms = [for (j in 0...n) columnNorm(a, m, j, 0)];
    final origNorms = norms.copy();
    final v = [for (_ in 0...m) 0.0];
    final steps = m < n ? m : n;
    var rank = 0, largest = 0.0, smallestKept = Math.POSITIVE_INFINITY;
    for (k in 0...steps) {
      var best = k;
      for (j in (k + 1)...n) {
        if (norms[j] > norms[best])
          best = j;
      }
      if (best != k) {
        final kBase = k * m, bBase = best * m;
        for (i in 0...m) {
          final t = a[kBase + i];
          a[kBase + i] = a[bBase + i];
          a[bBase + i] = t;
        }
        final tp = permutation[k];
        permutation[k] = permutation[best];
        permutation[best] = tp;
        final tn = norms[k];
        norms[k] = norms[best];
        norms[best] = tn;
        final to = origNorms[k];
        origNorms[k] = origNorms[best];
        origNorms[best] = to;
      }
      final kBase = k * m;
      final alpha = columnNorm(a, m, k, k);
      if (k == 0)
        largest = alpha;
      if (largest == 0 || alpha <= tolerance * largest)
        break;
      // Reflect rows k..m-1 so column k becomes (−sign·alpha, 0, …).
      final sign = a[kBase + k] >= 0 ? 1.0 : -1.0;
      var lastNz = k;
      var vv = 0.0;
      for (i in k...m) {
        var vi = a[kBase + i];
        if (i == k) vi += sign * alpha;
        v[i] = vi;
        if (vi != 0) {
          vv += vi * vi;
          lastNz = i;
        }
      }
      if (vv > 0) {
        final invVv = 2.0 / vv;
        for (j in k...n) {
          final jBase = j * m;
          var dot = 0.0;
          for (i in k...(lastNz + 1)) {
            final vi = v[i];
            if (vi != 0) dot += vi * a[jBase + i];
          }
          if (dot == 0) continue;
          final f = dot * invVv;
          for (i in k...(lastNz + 1)) {
            final vi = v[i];
            if (vi != 0) a[jBase + i] -= f * vi;
          }
        }
      }
      rank++;
      if (alpha < smallestKept) smallestKept = alpha;
      for (j in (k + 1)...n) {
        final nj = norms[j];
        if (nj == 0) continue;
        final akj = a[j * m + k];
        final temp = nj * nj - akj * akj;
        final orig = origNorms[j];
        if (temp <= 1e-4 * orig * orig) {
          final recomputed = columnNorm(a, m, j, k + 1);
          norms[j] = recomputed;
          origNorms[j] = recomputed;
        } else {
          norms[j] = Math.sqrt(temp);
        }
      }
    }

    // Each dependent row j >= rank: solve R11 x = R12[:, j]; its circuit is j plus the pivots with weight.
    final circuits:Array<Array<Int>> = [];
    for (j in rank...n) {
      final x = [for (_ in 0...rank) 0.0];
      final jBase = j * m;
      var i = rank - 1;
      while (i >= 0) {
        var sum = a[jBase + i];
        for (c in (i + 1)...rank)
          sum -= a[c * m + i] * x[c];
        x[i] = sum / a[i * m + i];
        i--;
      }
      var biggest = 0.0;
      for (value in x) {
        final av = Math.abs(value);
        if (av > biggest) biggest = av;
      }
      final circuit = [rowIds[permutation[j]]];
      for (c in 0...rank) {
        if (biggest > 0 && Math.abs(x[c]) > MEMBER_TOLERANCE * biggest)
          circuit.push(rowIds[permutation[c]]);
      }
      circuits.push(circuit);
    }
    final nearDegenerate = rank > 0 && smallestKept < NEAR_DEGENERATE_RATIO * tolerance * largest;
    return {rank: rank, circuits: circuits, nearDegenerate: nearDegenerate};
  }

  static function columnNorm(a:Array<Float>, m:Int, column:Int, from:Int):Float {
    final colBase = column * m;
    var sum = 0.0;
    for (i in from...m) {
      final v = a[colBase + i];
      sum += v * v;
    }
    return Math.sqrt(sum);
  }

  /** Circuits sharing an owner merge; a group's deficiency is its number of circuits. */
  static function mergeCircuits(owners:Array<String>, circuits:Array<Array<Int>>,
      unsatisfiedRow:Array<Bool>):Array<DependencyGroup> {
    final parent = [for (i in 0...circuits.length) i];
    final circuitOfOwner = Map<String, Int>();
    for (index in 0...circuits.length) {
      for (row in circuits[index]) {
        final seen = circuitOfOwner.get(owners[row]);
        if (seen == null)
          circuitOfOwner.set(owners[row], index);
        else
          join(parent, index, seen);
      }
    }
    // Roots are circuit indices; `slot[root]` is the root's group in order of first appearance.
    final slot = [for (_ in 0...circuits.length) -1];
    final members:Array<Array<String>> = [];
    final counts:Array<Int> = [];
    final satisfied:Array<Bool> = [];
    for (index in 0...circuits.length) {
      final root = find(parent, index);
      if (slot[root] < 0) {
        slot[root] = members.length;
        members.push([]);
        counts.push(0);
        satisfied.push(true);
      }
      final group = slot[root];
      counts[group]++;
      for (row in circuits[index]) {
        if (!members[group].contains(owners[row]))
          members[group].push(owners[row]);
        if (unsatisfiedRow[row])
          satisfied[group] = false;
      }
    }
    final groups = [for (group in 0...members.length) {
      std.Comparison.sort(members[group]);
      DependencyGroup(members[group], counts[group], satisfied[group]);
    }];
    groups.sort((a, b) -> std.Comparison.compare(a.owners.join(","), b.owners.join(",")));
    return groups;
  }

  static function count(counts:Map<String, Int>, key:String):Int {
    final value = counts.get(key);
    return value ?? 0;
  }

  /**
    FreeCAD's heuristic, as a suggestion only: within each group, pick the
    unprotected owner in the most groups, then the one with fewer rows,
    then the one declared last, until the group's deficiency is used up.
   */
  static function suggestRemovals(owners:Array<String>, groups:Array<DependencyGroup>,
      protectedOwners:Array<String>):Array<String> {
    final rowCount = Map<String, Int>();
    final lastIndex = Map<String, Int>();
    final groupCount = Map<String, Int>();
    for (index in 0...owners.length) {
      rowCount.set(owners[index], count(rowCount, owners[index]) + 1);
      lastIndex.set(owners[index], index);
    }
    for (group in groups) {
      for (owner in group.owners)
        groupCount.set(owner, count(groupCount, owner) + 1);
    }
    final result:Array<String> = [];
    for (group in groups) {
      final candidates =
        [for (owner in group.owners) if (!protectedOwners.contains(owner) && !result.contains(owner)) owner];
      candidates.sort((a, b) -> {
        if (count(groupCount, a) != count(groupCount, b))
          return count(groupCount, b) - count(groupCount, a);
        if (count(rowCount, a) != count(rowCount, b))
          return count(rowCount, a) - count(rowCount, b);
        return count(lastIndex, b) - count(lastIndex, a);
      });
      var needed = group.deficiency;
      for (owner in group.owners) {
        if (result.contains(owner))
          needed -= count(rowCount, owner);
      }
      var index = 0;
      while (needed > 0 && index < candidates.length) {
        result.push(candidates[index]);
        needed -= count(rowCount, candidates[index]);
        index++;
      }
    }
    std.Comparison.sort(result);
    return result;
  }

  /** Union-find root, halving the path on the way. */
  static function find(parent:Array<Int>, i:Int):Int {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  /** Joins two sets under the smaller root, so roots follow first appearance. */
  static function join(parent:Array<Int>, a:Int, b:Int):Void {
    final ra = find(parent, a);
    final rb = find(parent, b);
    if (ra < rb)
      parent[rb] = ra;
    else if (rb < ra)
      parent[ra] = rb;
  }

  static function uniqueOwners(owners:Array<String>, rows:Array<Int>):Array<String> {
    final result:Array<String> = [];
    for (row in rows) {
      if (!result.contains(owners[row]))
        result.push(owners[row]);
    }
    std.Comparison.sort(result);
    return result;
  }
}
