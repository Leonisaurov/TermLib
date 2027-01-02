import argparse, hashlib, json, os, random, shutil, statistics, subprocess, tempfile, time
from pathlib import Path
ap=argparse.ArgumentParser()
ap.add_argument("--cli", required=True)
ap.add_argument("--runtime", required=True)
ap.add_argument("--samples", type=int, default=5)
ap.add_argument("--seed", type=int, default=8345201)
args=ap.parse_args()
cli=args.cli
samples=args.samples
seed=args.seed
base=Path(tempfile.mkdtemp(prefix='luanc-native-tagged-'))
scenarios=('cold','warm','body-edit','dependency-edit','interface-edit')
rng=random.Random(seed)
rows=[]
base_main='local d = require("dep")\nprint("value", d.value)\n'
base_dep='return { value = "base" }\n'
variants={
 'body-edit': ('local d = require("dep")\nprint("body", d.value)\n', base_dep),
 'dependency-edit': (base_main, 'return { value = "dependency" }\n'),
 'interface-edit': ('local d = require("dep")\nprint("label", d.label)\n', 'return { label = "interface" }\n'),
}
def sha(b): return hashlib.sha256(b).hexdigest()
def call(cmd, env, cwd):
 t=time.perf_counter(); p=subprocess.run(cmd,cwd=cwd,env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE); dt=(time.perf_counter()-t)*1000
 if p.returncode: raise RuntimeError(f'{cmd}: {p.returncode}: {p.stderr.decode(errors="replace")[-1000:]}')
 return dt,p.stdout,p.stderr
def write_fixture(root, main, dep):
 root.mkdir(parents=True,exist_ok=True); (root/'main.lua').write_text(main); (root/'dep.lua').write_text(dep)
for rep in range(samples):
 order=list(scenarios); rng.shuffle(order)
 for scenario in order:
  # Stable project/output path within each scenario makes binary hashes comparable.
  root=base/scenario/'project'; cache=base/scenario/f'cache-{rep}'; out=base/scenario/'app'; log=base/scenario/f'profile-{rep}.log'
  root.parent.mkdir(parents=True,exist_ok=True)
  shutil.rmtree(root,ignore_errors=True)
  out.unlink(missing_ok=True); log.unlink(missing_ok=True)
  write_fixture(root,base_main,base_dep)
  env=os.environ.copy(); env['LUANC_CACHE']=str(cache); env['LUANC_DYNPROFILE']=str(log); env['HOME']=str(base/'home'); env['LUANC_RUNTIME_DIR']=args.runtime
  cmd=[cli,'compile',str(root/'main.lua'),'--root',str(root),'-o',str(out)]
  if scenario!='cold': call(cmd,env,root)
  if scenario in variants:
   m,d=variants[scenario]; write_fixture(root,m,d)
  log.unlink(missing_ok=True)
  ms,co,ce=call(cmd,env,root)
  run=subprocess.run([str(out)],cwd=root,env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  if run.returncode: raise RuntimeError(f'run {scenario}: {run.returncode} {run.stderr.decode(errors="replace")}')
  phases=log.read_text().splitlines() if log.exists() else []
  cached=any('(cached)' in x for x in (co+ce).decode(errors='replace').splitlines())
  row={'rep':rep,'scenario':scenario,'ms':round(ms,3),'compile_stdout':co.decode(errors='replace').strip(),'compile_stderr':ce.decode(errors='replace').strip(),'cached_marker':cached,'artifact_sha256':sha(out.read_bytes()),'run_stdout':run.stdout.decode(errors='replace').strip(),'run_stdout_sha256':sha(run.stdout),'run_exit':run.returncode,'cc_units':sum('phase=cc ' in x for x in phases),'phases':phases,'profile_path':str(log)}
  expected={'cold':'value\tbase','warm':'value\tbase','body-edit':'body\tbase','dependency-edit':'value\tdependency','interface-edit':'label\tinterface'}[scenario]
  if row['run_stdout']!=expected: raise RuntimeError(f'wrong behavior {scenario}: {row["run_stdout"]!r} != {expected!r}')
  rows.append(row)
summary={'cli':cli,'version':subprocess.run([cli,'version'],capture_output=True,text=True).stdout.strip(),'samples':samples,'seed':seed,'scratch':str(base),'rows':rows,'medians_ms':{s:statistics.median(r['ms'] for r in rows if r['scenario']==s) for s in scenarios}}
text=json.dumps(summary,indent=2)
(base/'summary.json').write_text(text+'\n')
print(text)
