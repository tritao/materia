#!/usr/bin/env python3
"""Research comparison only, not a production MuJoCo patch.

Link copied SDF engine objects before the static MuJoCo archive, so the archive's
original SDF object is not selected. Existing libraries and running simulations
are unaffected. Requires the repository's current Ninja/GCC build layout.
"""
from pathlib import Path
import subprocess, shlex, json
import argparse, hashlib
parser=argparse.ArgumentParser(description='Isolated SDF line-search experiment; never edits vendored sources or the backend library.')
parser.add_argument('--build-dir', required=True, type=Path, help='Existing Ninja SimKit build with drilled_sdf target built')
parser.add_argument('--output-dir', required=True, type=Path, help='Separate experiment artifact directory')
options=parser.parse_args()
root=Path(__file__).resolve().parents[3]
build=options.build_dir.resolve()
out=options.output_dir.resolve()
out.mkdir(parents=True,exist_ok=True)
source=root/'simkit/vendor/mujoco/src/engine/engine_collision_sdf.c'
subprocess.run(['cmake','--build',str(build),'--target','nativekit_sim_mujoco_drilled_sdf','--parallel','4'],check=True)
commands=subprocess.check_output(['ninja','-C',str(build),'-t','commands','nativekit_sim_mujoco_drilled_sdf'],text=True).splitlines()
(out/'build-commands.txt').write_text('\n'.join(commands)+'\n')
(out/'inputs.json').write_text(json.dumps({'engineSourceSha256':hashlib.sha256(source.read_bytes()).hexdigest(), 'benchmarkSourceSha256':hashlib.sha256(Path(__file__).with_name('drilled_sdf.cpp').read_bytes()).hexdigest()},indent=2)+'\n')
compile=next(c for c in commands if c.startswith('ccache ') and ' -c ' +str(source) in c)
args=shlex.split(compile)[1:]
for flag in ['-MD','-MT','-MF','-o','-c']:
    i=args.index(flag)
    del args[i:i+(1 if flag=='-MD' else 2)]
link=shlex.split(next(c for c in commands if ' -o sim_mujoco/nativekit_sim_mujoco_drilled_sdf ' in c))[2:-2]
summary=[]
for name,amin in [('stock',None),('amin-1e-8','1e-8'),('scale-relative','relative')]:
    executable=out/name
    if amin:
        text=source.read_text(); old='const mjtNum amin = 1e-4;'
        if text.count(old) != 1: raise RuntimeError('Pinned MuJoCo line search changed; review the experiment')
        patched=out/(name+'.c')
        if amin == 'relative':
            text=text.replace('#include <math.h>','#include <math.h>\n#include <float.h>')
            text=text.replace('const mjData* d, int niter) {','const mjData* d, int niter, mjtNum lengthscale) {')
            text=text.replace(old,'const mjtNum amin = DBL_EPSILON * lengthscale;')
            text=text.replace('mjtNum alpha = 2.;','mjtNum alpha = 2. * lengthscale;')
            text=text.replace('stepGradient(x, m, &sdf, d, m->opt.sdf_iterations)', 'stepGradient(x, m, &sdf, d, m->opt.sdf_iterations, lengthscale)')
            text=text.replace('stepGradient(x, m, &sdf, d, 1)', 'stepGradient(x, m, &sdf, d, 1, lengthscale)')
            text=text.replace('  // create sdf pointers\n', '  const mjtNum lengthscale = mju_max(aabb[3]-aabb[0], mju_max(aabb[4]-aabb[1], aabb[5]-aabb[2]));\n\n  // create sdf pointers\n')
        else: text=text.replace(old,'const mjtNum amin = '+amin+';')
        patched.write_text(text)
        obj=out/(name+'.o')
        subprocess.run(args+['-c',str(patched),'-o',str(obj)],cwd=build,check=True)
        cmd=link.copy(); cmd[cmd.index('-o')+1]=str(executable)
        cmd.insert(cmd.index('lib/libmujoco.a'),str(obj))
        subprocess.run(cmd,cwd=build,check=True,stdout=(out/(name+'-link.log')).open('w'),stderr=subprocess.STDOUT)
    else: executable=build/'sim_mujoco/nativekit_sim_mujoco_drilled_sdf'
    for scale in [0.1,1,10,1000]:
        stem=f'{name}-scale-{scale:g}'
        with (out/(stem+'.jsonl')).open('w') as stdout, (out/(stem+'.log')).open('w') as stderr:
            result=subprocess.run([str(executable),str(scale)],stdout=stdout,stderr=stderr)
        rows=[json.loads(s) for s in (out/(stem+'.jsonl')).read_text().splitlines()]
        if len(rows) != 18:
            raise RuntimeError(f'{stem}: incomplete benchmark ({len(rows)} rows); inspect {stem}.log')
        record={'variant':name,'scale':scale,'exitCode':result.returncode,'rows':len(rows),
                'missed':sum(r['missed'] for r in rows),
                'falseContacts':sum(r['falseContacts'] for r in rows),
                'badInterfaceNormals':sum(r['badInterfaceNormals'] for r in rows)}
        summary.append(record)
        print(json.dumps(record),flush=True)
(out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n')
if any(r['exitCode'] != 0 for r in summary if r['variant'] == 'scale-relative'):
    raise RuntimeError('Scale-relative candidate failed; inspect raw benchmark evidence')
