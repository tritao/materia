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
parser.add_argument('--variants',nargs='+',choices=['stock','amin-1e-8','scale-relative','scale-sqrt','sphere-center'],default=['stock','amin-1e-8','scale-relative','scale-sqrt','sphere-center'])
parser.add_argument('--loaded',action='store_true',help='Also run one-second loaded-contact fixtures at authored scale')
parser.add_argument('--transformed',action='store_true',help='Rotate plate 45 degrees about Y and translate it in world space')
parser.add_argument('--shapes',action='store_true',help='Also test boxes, cylinders, horizontal capsules and bore-bridging spheres')
parser.add_argument('--partition-dir',type=Path,help='Fixture exported by CabinetAssembly collision-fixture; enables production partition references')
parser.add_argument('--legacy-ccd',action='store_true',help='Compare MuJoCo libccd against its default native convex collision routine')
options=parser.parse_args()
if options.partition_dir:
    fixture=json.loads((options.partition_dir/'plate.json').read_text())
    expected={'lengthUnit':'m','width':0.02,'depth':0.012,'zMin':-0.0015,'thickness':0.003,'boreRadius':0.0017}
    if any(fixture.get(key) != value for key,value in expected.items()):
        raise ValueError('Exported partition dimensions must match the analytic plate')
    hulls=fixture['hulls']
    if not hulls or any(len(hull) < 12 or len(hull) % 3 for hull in hulls):
        raise ValueError('Exported partition has invalid hull vertices')
    for axis,(lo,hi) in enumerate([(-0.01,0.01),(-0.006,0.006),(-0.0015,0.0015)]):
        values=[hull[i] for hull in hulls for i in range(axis,len(hull),3)]
        if abs(min(values)-lo) > 1e-12 or abs(max(values)-hi) > 1e-12:
            raise ValueError('Exported partition vertex bounds do not match the analytic plate')
root=Path(__file__).resolve().parents[3]
build=options.build_dir.resolve()
out=options.output_dir.resolve()
out.mkdir(parents=True,exist_ok=True)
source=root/'simkit/vendor/mujoco/src/engine/engine_collision_sdf.c'
subprocess.run(['cmake','--build',str(build),'--target','nativekit_sim_mujoco_drilled_sdf','--parallel','4'],check=True)
commands=subprocess.check_output(['ninja','-C',str(build),'-t','commands','nativekit_sim_mujoco_drilled_sdf'],text=True).splitlines()
(out/'build-commands.txt').write_text('\n'.join(commands)+'\n')
(out/'inputs.json').write_text(json.dumps({'engineSourceSha256':hashlib.sha256(source.read_bytes()).hexdigest(), 'benchmarkSourceSha256':hashlib.sha256(Path(__file__).with_name('drilled_sdf.cpp').read_bytes()).hexdigest(), 'sphereCandidateSha256':hashlib.sha256(Path(__file__).with_name('sphere_center_candidate.inc').read_bytes()).hexdigest(), 'variants':options.variants, 'loaded':options.loaded, 'nativeCcd':not options.legacy_ccd,'transformed':options.transformed,'shapes':options.shapes, 'partitionFiles':({f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in options.partition_dir.glob('*') if f.is_file()} if options.partition_dir else {})},indent=2)+'\n')
compile=next(c for c in commands if c.startswith('ccache ') and ' -c ' +str(source) in c)
args=shlex.split(compile)[1:]
for flag in ['-MD','-MT','-MF','-o','-c']:
    i=args.index(flag)
    del args[i:i+(1 if flag=='-MD' else 2)]
link=shlex.split(next(c for c in commands if ' -o sim_mujoco/nativekit_sim_mujoco_drilled_sdf ' in c))[2:-2]
summary=[]
for name in options.variants:
    amin={'stock':None,'amin-1e-8':'1e-8','scale-relative':'relative','scale-sqrt':'relative-sqrt','sphere-center':'sphere'}[name]
    executable=out/name
    if amin:
        text=source.read_text(); old='const mjtNum amin = 1e-4;'
        if text.count(old) != 1: raise RuntimeError('Pinned MuJoCo line search changed; review the experiment')
        patched=out/(name+'.c')
        if amin == 'sphere':
            signature='int mjc_SDF(const mjModel* m, mjData* d, mjPreContact* con, int g1, int g2, mjtNum margin) {'
            if text.count(signature) != 1: raise RuntimeError('Pinned SDF signature changed')
            candidate=Path(__file__).with_name('sphere_center_candidate.inc').read_text()
            text=text.replace(signature,signature+'\n'+candidate)
        elif amin.startswith('relative'):
            text=text.replace('#include <math.h>','#include <math.h>\n#include <float.h>')
            text=text.replace('const mjData* d, int niter) {','const mjData* d, int niter, mjtNum lengthscale) {')
            text=text.replace(old,'const mjtNum amin = '+('sqrt(DBL_EPSILON)' if amin == 'relative-sqrt' else 'DBL_EPSILON')+' * lengthscale;')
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
            result=subprocess.run([str(executable),str(scale)]+(['--transformed'] if options.transformed else [])+(['--legacy-ccd'] if options.legacy_ccd else []),stdout=stdout,stderr=stderr)
        rows=[json.loads(s) for s in (out/(stem+'.jsonl')).read_text().splitlines()]
        if len(rows) != 18:
            raise RuntimeError(f'{stem}: incomplete benchmark ({len(rows)} rows); inspect {stem}.log')
        record={'variant':name,'scale':scale,'exitCode':result.returncode,'rows':len(rows),
                'missed':sum(r['missed'] for r in rows),
                'falseContacts':sum(r['falseContacts'] for r in rows),
                'badInterfaceNormals':sum(r['badInterfaceNormals'] for r in rows),'nativeCcd':not options.legacy_ccd,'transformed':options.transformed,
                'elapsedMs':sum(r['elapsedMs'] for r in rows)}
        summary.append(record)
        print(json.dumps(record),flush=True)
    if options.loaded:
        with (out/(name+'-loaded.jsonl')).open('w') as stdout, (out/(name+'-loaded.log')).open('w') as stderr:
            result=subprocess.run([str(executable),'--loaded']+(['--transformed'] if options.transformed else [])+(['--legacy-ccd'] if options.legacy_ccd else []),stdout=stdout,stderr=stderr)
        rows=[json.loads(s) for s in (out/(name+'-loaded.jsonl')).read_text().splitlines()]
        if len(rows) != 6: raise RuntimeError(f'{name}: incomplete loaded fixtures; inspect log')
        record={'variant':name,'mode':'loaded','nativeCcd':not options.legacy_ccd,'transformed':options.transformed,'exitCode':result.returncode,'rows':len(rows),
                'refused':sum(not r['accepted'] for r in rows),'elapsedMs':sum(r['elapsedMs'] for r in rows)}
        summary.append(record)
        print(json.dumps(record),flush=True)
    if options.shapes:
        command=[str(executable),'--shapes']+(['--transformed'] if options.transformed else [])+(['--legacy-ccd'] if options.legacy_ccd else [])
        if options.partition_dir: command += ['--partition',str(options.partition_dir.resolve())]
        with (out/(name+'-shapes.jsonl')).open('w') as stdout, (out/(name+'-shapes.log')).open('w') as stderr:
            result=subprocess.run(command,stdout=stdout,stderr=stderr)
        rows=[json.loads(s) for s in (out/(name+'-shapes.jsonl')).read_text().splitlines()]
        expected=24 if options.partition_dir else 14
        if len(rows) != expected: raise RuntimeError(f'{name}: incomplete shape fixtures; inspect log')
        record={'variant':name,'mode':'shapes','nativeCcd':not options.legacy_ccd,'transformed':options.transformed,'exitCode':result.returncode,'rows':len(rows),
                'refused':sum(not r['accepted'] for r in rows),'elapsedMs':sum(r['elapsedMs'] for r in rows)}
        summary.append(record)
        print(json.dumps(record),flush=True)
(out/'summary.json').write_text(json.dumps(summary,indent=2)+'\n')
if any(r['exitCode'] != 0 for r in summary if r['variant'] in ('scale-relative','scale-sqrt','sphere-center')):
    raise RuntimeError('Experimental candidate failed; inspect raw benchmark evidence')
