#!/usr/bin/env python3
"""Independent, deduplicated historical runner; preserves original test commands.
Each case gets an isolated executable and log; failures do not skip other cases.
"""
import argparse, concurrent.futures, json, os, pathlib, re, shlex, subprocess, tempfile, time
ROOT = pathlib.Path(__file__).resolve().parents[1]
os.chdir(ROOT)
p = argparse.ArgumentParser(); p.add_argument('--logs', required=True); p.add_argument('--jobs', type=int, default=3); p.add_argument('--only', default=''); a=p.parse_args()
logs=pathlib.Path(a.logs).resolve(); logs.mkdir(parents=True,exist_ok=True)
cases={}
def direct(name, sources, flags=()):
    cases.setdefault(name, ['swiftc','-swift-version','5',*flags,*sources])
def script(name): cases.setdefault(name,['bash','Tests/'+name+'.sh'])
for line in pathlib.Path('Tests/run-linux-smoke.sh').read_text().splitlines():
    if line.startswith('swiftc '):
        cmd=shlex.split(line.split(' -o ')[0]); name=pathlib.Path(cmd[-1]).stem
        cases[name]=cmd
    elif line.startswith('bash Tests/'):
        script(pathlib.Path(line.split()[1]).stem)
R='LinguaBridge/RegionCaptureChannel.swift'; A='LinguaBridge/API.swift'; P='LinguaBridge/PositionedTranslation.swift'; M='LinguaBridge/MediaSubtitle.swift'; L='LinguaBridge/LiveProtocol.swift'
for stages,src in [('10L',[A,L]),('11B 11D 11E 11F 9Q 9R 9S',[A,P]),('11G',[A,P,M]),('11H 11I',[A,P]),('11A 11J 11K 11L 11M 11N 11O 11P 11R 9O 9Z 9U 9X 9W 8Z 9I',[R]),('11Q 11S 11T',[A,P,R]),('11U 11V 11W 11X 11Y',[R]),('11Z',[A,P,R])]:
    for stage in stages.split():
        name='Build110Stage'+stage+'Smoke'; direct(name,src+['Tests/'+name+'.swift'], ['-warnings-as-errors'] if stage in ['11V','11W','11X','11Y','11Z'] else [])
for stage in 'u v w x y z'.split(): script('run-stage11'+stage+'-replay')
direct('Stage11VMix',[R,'Tests/Stage11VMix.swift'])
cases['project-portable']=['bash','Tests/run-build110-review.sh']
# Run recent changes first, and expensive historical compilations concurrently.
items=sorted(cases.items(),key=lambda x:(0 if x[0] in ('Build110Stage11ZSmoke','run-stage11z-replay') else 1 if x[0].startswith('run-stage11') else 2,x[0]))
if a.only: items=[x for x in items if re.search(a.only,x[0])]
(logs/'plan.json').write_text(json.dumps(dict(items),indent=2))
def run(item):
    name,cmd=item; start=time.monotonic(); rc=1
    with tempfile.TemporaryDirectory(prefix='lb-reg-') as tmp, (logs/(name+'.log')).open('w') as f:
        f.write('$ '+shlex.join(cmd)+'\n'); f.flush()
        try:
            if cmd[0]=='swiftc':
                exe=tmp+'/test'; rc=subprocess.run(cmd+['-o',exe],stdout=f,stderr=subprocess.STDOUT,timeout=180).returncode
                if rc==0: rc=subprocess.run([exe]+(['11V'] if name=='Stage11VMix' else []),stdout=f,stderr=subprocess.STDOUT,timeout=120).returncode
            else: rc=subprocess.run(cmd,stdout=f,stderr=subprocess.STDOUT,timeout=240).returncode
        except subprocess.TimeoutExpired: rc=124; f.write('\nTIMEOUT\n')
    result={'case':name,'rc':rc,'seconds':round(time.monotonic()-start,1)}
    (logs/(name+'.json')).write_text(json.dumps(result)); print(('PASS' if rc==0 else 'FAIL')+' '+name+' '+str(result['seconds'])+'s',flush=True)
    return result
with concurrent.futures.ThreadPoolExecutor(max_workers=a.jobs) as ex: results=list(ex.map(run,items))
(logs/'results.json').write_text(json.dumps(results,indent=2)); print(f"TOTAL {len(results)} PASS {sum(r['rc']==0 for r in results)} FAIL {sum(r['rc']!=0 for r in results)}",flush=True)
raise SystemExit(any(r['rc'] for r in results))
