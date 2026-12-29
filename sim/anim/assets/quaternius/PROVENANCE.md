# Quaternius assets

- `worker.glb` — the Quaternius worker as bought (see `License.txt`). Its rig has no ankle joints (feet are IK controls), so
  humankit treats it as a plain walker that cannot crouch, kneel or hold a foot.
- `worker-ual.glb` — generated, not authored: the worker's mesh, materials and bind-pose proportions on the Universal Animation
  Library skeleton, with all 79 library clips. Rebuild with

      cd sim/anim/tools/ual
      python3 reskin_worker.py --worker ../../assets/quaternius/worker.glb \
          --library ../../assets/quaternius-ual/ual-work.glb --out ../../assets/quaternius/worker-ual.glb

  Every other joint plays the library's rotations unchanged. The legs are baked per character: for each clip, on a time grid of
  its own keys, the hips travel is scaled by the legs' length and set in height so the lowest ankle or toe is where the
  library's is, and a two-bone solve gives the thighs, shins and feet rotations that put each foot where the library's is (a hip
  width further out, at the invented ankle's height, same orientation), so planted feet stay planted whatever the proportions. The
  hips sit at the thigh sockets, as the library's do. The ankle and toe joints are invented (the worker has none), under its foot
  controls. A character of other proportions needs its own run; so does any clip added to the library. See `reskin_worker.py`.

  This is the default worker. Known limit: its arms are shorter than the library character's (0.41 m against 0.54 m), so four
  low-shelf layouts of the rack sweep (right hand, yawed) are out of reach and it leans to its limit on others (balance margin
  -0.13 m against the library's -0.08 m).
