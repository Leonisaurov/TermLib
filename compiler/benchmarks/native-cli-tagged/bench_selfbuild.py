#!/usr/bin/env python3
"""Tagged cold/warm native LuaNC self-build measurements."""
import argparse, hashlib, json, os, random, shutil, statistics, subprocess, tempfile, time
from pathlib import Path
p=argparse.ArgumentParser(); p.add_argument('--cli',required=True); p.add_argument('--runtime',required=True); p.add_argument('--source',required=True); p.add_argument('--samples',type=int,default=5); p.add_argument('--seed',type=int,default=8345202); a=p.parse_args()
base=Path(tempfile.mkdtemp(prefix='luanc-selfbuild-tagged-')); rng=random.Random(a.seed); rows=[]
def digest(b): return hashlib.sha256(b).hexdigest()
def run(cmd,env):
 t=time.perf_counter(); q=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE); ms=(time.perf_counter()-t)*1000
 if q.returncode: raise RuntimeError(f'{cmd} exit={q.returncode}: {q.stderr.decode(errors="replace")[-1200:]}')
 return ms,q.stdout,q.stderr
for rep in range(a.samples):
 order=['cold','warm']; rng.shuffle(order)
 for mode in order:
  cache=base/f'{mode}-{rep}'/'cache'; out=base/f'{mode}-{rep}'/'luanc'; log=base/f'{mode}-{rep}'/'profile.log'; cache.parent.mkdir(parents=True)
  env=os.environ.copy(); env.update(LUANC_CACHE=str(cache),LUANC_DYNPROFILE=str(log),LUANC_RUNTIME_DIR=a.runtime,HOME=str(base/'home'))
  cmd=[a.cli,'compile',a.source,'--root',str(Path(a.source).resolve().parent.parent/'src'),'-o',str(out)]
  if mode=='warm': run(cmd,env)
  log.unlink(missing_ok=True)
  ms,co,ce=run(cmd,env)
  check=subprocess.run([str(out),'version'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  if check.returncode: raise RuntimeError(f'compiled CLI version check failed: {check.stderr.decode(errors="replace")}')
  lines=log.read_text().splitlines() if log.exists() else []
  rows.append(dict(rep=rep,mode=mode,ms=round(ms,3),artifact_sha256=digest(out.read_bytes()),run_stdout=check.stdout.decode(errors='replace').strip(),run_stdout_sha256=digest(check.stdout),compile_stderr=ce.decode(errors='replace').strip(),cc_units=sum('phase=cc ' in x for x in lines),phases=lines,profile_path=str(log)))
summary=dict(cli=a.cli,source=a.source,runtime=a.runtime,samples=a.samples,seed=a.seed,scratch=str(base),rows=rows,medians_ms={m:statistics.median(r['ms'] for r in rows if r['mode']==m) for m in ('cold','warm')})
text=json.dumps(summary,indent=2); (base/'summary.json').write_text(text+'\n'); print(text)
