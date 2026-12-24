#!/usr/bin/env python3
"""Isolated fixtures for evidence freshness and workflow supply-chain policy."""
import hashlib, importlib.util, json, os, pathlib, re, subprocess, sys, tempfile, unittest
ROOT = pathlib.Path(__file__).resolve().parents[1]
RUNNER = ROOT/'Tests/run-stage13f-regression.py'
SPEC = importlib.util.spec_from_file_location('native_test_gate', ROOT/'Scripts/native-test-gate.py')
NATIVE_GATE = importlib.util.module_from_spec(SPEC); SPEC.loader.exec_module(NATIVE_GATE)
class RunnerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.base = pathlib.Path(self.temp.name); self.plan = self.base/'plan.json'; self.out = self.base/'out'
    def invoke(self, plan, *options):
        self.plan.write_text(json.dumps(plan))
        return subprocess.run([sys.executable,str(RUNNER),'--plan',str(self.plan),'--out',str(self.out),'--jobs','2',*options],capture_output=True,text=True,timeout=180)
    def cmd(self, rc=0): return [sys.executable,'-c',f'print("fixture"); raise SystemExit({rc})']
    def test_complete(self):
        self.assertEqual(self.invoke({'one':self.cmd(),'two':self.cmd()}).returncode,0)
        summary=json.loads((self.out/'summary.json').read_text()); self.assertTrue(summary['complete']); self.assertEqual(summary['passed'],2)
        metadata=json.loads((self.out/'run.json').read_text()); self.assertEqual(metadata['plan_sha256'],hashlib.sha256(self.plan.read_bytes()).hexdigest()); self.assertEqual(metadata['selected'],['one','two'])
    def test_failure_is_not_success(self):
        self.assertNotEqual(self.invoke({'one':self.cmd(),'two':self.cmd(7)}).returncode,0)
        self.assertFalse(json.loads((self.out/'summary.json').read_text())['complete'])
        self.assertEqual(json.loads((self.out/'two.json').read_text())['returncode'],7)
    def test_refuse_stale_result(self):
        self.out.mkdir(); stale=self.out/'one.json'; stale.write_text('old evidence')
        self.assertNotEqual(self.invoke({'one':self.cmd()}).returncode,0); self.assertEqual(stale.read_text(),'old evidence')
    def test_refuse_path_traversal(self):
        self.assertNotEqual(self.invoke({'../escape':self.cmd()}).returncode,0); self.assertFalse(self.out.exists())
    def test_refuse_reserved_name(self):
        self.assertNotEqual(self.invoke({'summary':self.cmd()}).returncode,0)
    def test_refuse_manifest_artifact_names(self):
        # R4 P2-3: manifest artifacts share the output directory with
        # per-group results; group names must not collide with them.
        for name in ('manifest','manifest-full','manifest-source-only'):
            with self.subTest(name=name):
                self.assertNotEqual(self.invoke({name:self.cmd()}).returncode,0)
                self.assertFalse(self.out.exists())
    def test_manifest_artifacts_recompute(self):
        self.assertEqual(self.invoke({'one':self.cmd()}).returncode,0)
        evidence=json.loads((self.out/'run.json').read_text())['evidence']
        for key in ('source_only_manifest_sha256','source_only_file_count',
                    'excluded_evidence_file_count','git_dirty_files','manifest_files'):
            self.assertIn(key,evidence)
        def rows(name):
            return [tuple(line.split('\t',1)) for line in (self.out/name).read_text().splitlines() if line]
        def aggregate(rs):
            return hashlib.sha256('\n'.join(f'{sha}  {rel}' for sha,rel in sorted(rs,key=lambda r:r[1])).encode()).hexdigest()
        full=rows('manifest-full.tsv'); source=rows('manifest-source-only.tsv')
        self.assertEqual(aggregate(full),evidence['source_manifest_sha256'])
        self.assertEqual(len(full),evidence['source_file_count'])
        self.assertEqual(aggregate(source),evidence['source_only_manifest_sha256'])
        self.assertEqual(len(source),evidence['source_only_file_count'])
        self.assertTrue(all(not rel.startswith('Tests/evidence-') for _,rel in source))
        meta=json.loads((self.out/'manifest.json').read_text())
        self.assertEqual(meta['full']['sha256'],evidence['source_manifest_sha256'])
        self.assertEqual(meta['source_only']['sha256'],evidence['source_only_manifest_sha256'])
        summary=json.loads((self.out/'summary.json').read_text())
        self.assertEqual(summary['evidence']['source_only_manifest_sha256'],evidence['source_only_manifest_sha256'])
        self.assertEqual(summary['evidence']['git_dirty_files'],evidence['git_dirty_files'])
    def test_range(self):
        self.assertEqual(self.invoke({'one':self.cmd(7),'two':self.cmd()},'--offset','1','--limit','1').returncode,0)
        self.assertEqual(json.loads((self.out/'run.json').read_text())['selected'],['two']); self.assertFalse((self.out/'one.json').exists())
    def test_timeout_is_not_success(self):
        command=[sys.executable,'-c','import time; time.sleep(30)']
        self.assertNotEqual(self.invoke({'slow':command},'--script-timeout','2').returncode,0)
        self.assertEqual(json.loads((self.out/'slow.json').read_text())['status'],'timeout')
        self.assertFalse(json.loads((self.out/'summary.json').read_text())['complete'])
        self.assertEqual(json.loads((self.out/'run.json').read_text())['timeouts']['script'],2)
    def test_invalid_timeout(self):
        self.assertNotEqual(self.invoke({'one':self.cmd()},'--script-timeout','0').returncode,0)
        self.assertFalse(self.out.exists())
    def test_empty_range(self):
        self.assertNotEqual(self.invoke({'one':self.cmd()},'--offset','1').returncode,0); self.assertFalse(self.out.exists())
class WorkflowTests(unittest.TestCase):
    def test_pins(self):
        s=(ROOT/'.github/workflows/build-ios.yml').read_text()
        pins=re.findall(r'uses: ([\w/-]+)@([^\s]+)',s)
        self.assertEqual(len(pins),6)
        self.assertEqual(set(pins),{('actions/checkout','08c6903cd8c0fde910a37f88322edcfb5dd907a8'),('actions/upload-artifact','b7c566a772e6b6bfb58ed0dc250532a479d7789f')})
        self.assertEqual(s.count('persist-credentials: false'),3); self.assertIn('contents: read',s); self.assertEqual(s.count('github.run_attempt'),3)
    def test_release_gate(self):
        s=(ROOT/'.github/workflows/build-ios.yml').read_text(); self.assertIn('needs: regression',s); self.assertNotIn('continue-on-error:',s); self.assertIn('python3 Tests/test-regression-runner.py',s)
# C19 historical aggregate runners are retained, but do not constitute new
# independent plan groups. Any new runner, whatever its naming scheme, must be reviewed.
LEGACY_AGGREGATE_RUNNERS = frozenset({
    'Tests/run-linux-smoke.sh',
    'Tests/run-stage11b-smoke.sh',
    'Tests/run-stage11d-smoke.sh',
    'Tests/run-stage11e-smoke.sh',
    'Tests/run-stage11f-smoke.sh',
    'Tests/run-stage11g-smoke.sh',
    'Tests/run-stage11h-smoke.sh',
    'Tests/run-stage11i-smoke.sh',
    'Tests/run-stage11j-smoke.sh',
    'Tests/run-stage11k-smoke.sh',
    'Tests/run-stage11l-smoke.sh',
    'Tests/run-stage11m-smoke.sh',
    'Tests/run-stage11n-smoke.sh',
    'Tests/run-stage11o-smoke.sh',
    'Tests/run-stage11p-smoke.sh',
    'Tests/run-stage11q-smoke.sh',
    'Tests/run-stage11r-smoke.sh',
    'Tests/run-stage11s-smoke.sh',
    'Tests/run-stage11t-smoke.sh',
    'Tests/run-stage11u-smoke.sh',
    'Tests/run-stage11u-strict.sh',
    'Tests/run-stage11v-smoke.sh',
    'Tests/run-stage11w-smoke.sh',
    'Tests/run-stage11x-smoke.sh',
    'Tests/run-stage11y-smoke.sh',
    'Tests/run-stage11z-smoke.sh',
})

def check_runner_inventory(paths, plan):
    referenced = {part for command in plan.values() for part in command}
    extras = set(paths) - referenced
    if extras != LEGACY_AGGREGATE_RUNNERS:
        raise ValueError(f'Unexpected runner inventory: {sorted(extras ^ LEGACY_AGGREGATE_RUNNERS)}')

class UnifiedPlanTests(unittest.TestCase):
    def test_all_runner_inventory(self):
        plan=json.loads((ROOT/'Tests/stage16h-regression-plan.json').read_text())
        paths={str(p.relative_to(ROOT)) for p in (ROOT/'Tests').rglob('run-*.sh')}
        check_runner_inventory(paths,plan)
        for new in ('Tests/run-stage17a-smoke.sh','Tests/run-other-name.sh','Tests/nested/run-custom.sh'):
            with self.subTest(new=new), self.assertRaises(ValueError):
                check_runner_inventory(paths | {new},plan)
    def test_early_gate_and_diagnostics(self):
        workflow=(ROOT/'.github/workflows/build-ios.yml').read_text()
        planning=workflow.split('  regression:',1)[0]
        self.assertIn('python3 Tests/test-build-dependencies.py',planning)
        self.assertIn('python3 Scripts/check-build-dependencies.py',planning)
        for name in ('ipa-isolation.log','simulator-architecture.txt'):
            self.assertIn('/lingua-build/'+name,workflow)
        build=(ROOT/'Scripts/build-ios.sh').read_text()
        self.assertIn('--built-app "$out/derived-device/Build/Products/Release-iphoneos/LinguaBridge.app"',build)
        self.assertLess(build.index('python3 Scripts/check-unsigned-ipa.py'),build.index('mv "$out/ipa-candidate.zip"'))

    def test_exact_plan_union(self):
        old=json.loads((ROOT/'Tests/stage14f-regression-plan.json').read_text())
        # C11 fixes the missing API.swift dependency without changing the historical plan.
        self.assertNotIn('LinguaBridge/API.swift',old['HistorySmoke'])
        old['HistorySmoke'].insert(old['HistorySmoke'].index('LinguaBridge/HistoryTools.swift'),'LinguaBridge/API.swift')
        new=json.loads((ROOT/'Tests/stage16h-regression-plan.json').read_text())
        extras=[ROOT/'Tests/run-stage15c-smoke.sh']+sorted((ROOT/'Tests').glob('run-stage16*.sh'))+sorted((ROOT/'Tests').glob('run-consolidated-*-smoke.sh'))
        self.assertEqual(dict(list(new.items())[:len(old)]),old)
        self.assertEqual(dict(list(new.items())[len(old):]),{p.stem:['bash',str(p.relative_to(ROOT))] for p in extras})
        self.assertEqual(len(new),len(old)+len(extras))
        for command in new.values():
            for path in command:
                if path.endswith(('.swift','.sh')): self.assertTrue((ROOT/path).is_file(),path)
    def test_native_target_wiring(self):
        import xml.etree.ElementTree as ET
        spec=importlib.util.spec_from_file_location('deps', ROOT/'Scripts/check-build-dependencies.py')
        deps=importlib.util.module_from_spec(spec); spec.loader.exec_module(deps)
        project=deps.parse_project((ROOT/deps.PROJECT).read_text()); objects=project['objects']
        targets={objects[key]['name']:key for key in objects[project['rootObject']]['targets']}
        target=targets['LinguaBridgeNativeTests']; app=targets['LinguaBridge']
        self.assertEqual(objects[target]['productType'],'com.apple.product-type.bundle.unit-test')
        def phase(key, isa):
            return next(objects[x] for x in objects[key]['buildPhases'] if objects[x]['isa']==isa)
        configurations=objects[objects[app]['buildConfigurationList']]['buildConfigurations']
        debug=next(objects[x] for x in configurations if objects[x]['name']=='Debug')
        self.assertEqual(debug['buildSettings']['ENABLE_TESTABILITY'],'YES')
        self.assertEqual([objects[x]['target'] for x in objects[target]['dependencies']],[app])
        native_files=phase(target,'PBXSourcesBuildPhase')['files']
        native_refs={objects[x]['fileRef'] for x in native_files}
        self.assertEqual({objects[x]['path'] for x in native_refs},{'ProductionModuleTests.swift'})
        self.assertFalse(native_refs.intersection(objects[x]['fileRef'] for x in phase(app,'PBXSourcesBuildPhase')['files']))
        self.assertNotIn(objects[target]['productReference'],[objects[x]['fileRef'] for x in phase(app,'PBXCopyFilesBuildPhase')['files']])
        scheme=ET.parse(ROOT/'LinguaBridge.xcodeproj/xcshareddata/xcschemes/LinguaBridge.xcscheme')
        testables=scheme.findall('./TestAction/Testables/TestableReference/BuildableReference')
        self.assertEqual([x.get('BlueprintIdentifier') for x in testables],[target])
        source=(ROOT/'NativeTests/ProductionModuleTests.swift').read_text()
        self.assertIn('@testable import LinguaBridge',source)
        self.assertGreaterEqual(len(re.findall(r'func test[A-Z]',source)),8)
        self.assertEqual(NATIVE_GATE.expected_tests(source),len(re.findall(r'func test[A-Z]',source)))
    def test_native_test_gate(self):
        s=(ROOT/'.github/workflows/build-ios.yml').read_text()
        self.assertLess(s.index('bash Scripts/test-ios.sh'),s.index('bash Scripts/build-ios.sh'))
        self.assertIn('native-tests.xcresult',s)
        script=(ROOT/'Scripts/test-ios.sh').read_text()
        self.assertIn('-only-testing:LinguaBridgeNativeTests',script)
        self.assertIn('CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_LOCAL_EXECUTION_IDENTITY="Ad Hoc" test',script)
        self.assertNotIn('CODE_SIGNING_ALLOWED=YES',(ROOT/'Scripts/build-ios.sh').read_text())
        self.assertIn('python3 Scripts/native-test-gate.py NativeTests/ProductionModuleTests.swift',script)
    def test_experimental_full_build_gate(self):
        workflow=(ROOT/'.github/workflows/build-ios.yml').read_text()
        build=(ROOT/'Scripts/build-ios.sh').read_text()
        probe=(ROOT/'Tests/check-stage16e7-native-sdk.sh').read_text()
        self.assertIn('runs-on: macos-26-intel',workflow)
        self.assertLess(workflow.index('bash Tests/check-stage16e7-native-sdk.sh'),workflow.index('bash Scripts/build-ios.sh'))
        self.assertIn('experimental-check',probe)
        self.assertNotIn('swiftc -typecheck',probe)
        self.assertIn('LINGUABRIDGE_HOST_INFOPLIST=LinguaBridge/Info.plist LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=',build)
        self.assertIn('LINGUABRIDGE_HOST_INFOPLIST=LinguaBridge/Info-SCK-Experimental.plist LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=LINGUABRIDGE_SCK_PROBE',build)
        self.assertEqual(build.count('"${mode_flags[@]}" build'),2)
        self.assertEqual(build.count('"${bundle_flags[@]}" 2>&1'),2)
        self.assertLess(build.index('No IPA generated'),build.index('mkdir -p "$out/package/Payload"'))
        self.assertIn('lingua-sck-check/*.xcresult',workflow)
    def test_missing_native_tools_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); bin=base/'bin';bin.mkdir()
            # Invoke Bash by absolute path; only dirname is needed before tool detection.
            (bin/'dirname').symlink_to('/usr/bin/dirname')
            result=subprocess.run(['/bin/bash',str(ROOT/'Scripts/test-ios.sh'),str(base/'out')],env=dict(os.environ,PATH=str(bin)),capture_output=True,text=True,timeout=60)
            self.assertEqual(result.returncode,2)
            self.assertIn('No native tests performed',result.stderr)
            self.assertFalse((base/'out').exists())
    def test_shards_cover_unified_plan_without_duplicate_calls(self):
        workflow=(ROOT/'.github/workflows/build-ios.yml').read_text()
        plan=json.loads((ROOT/'Tests/stage16h-regression-plan.json').read_text())
        matrix=json.loads(subprocess.check_output([sys.executable,str(ROOT/'Scripts/regression-plan-matrix.py'),str(ROOT/'Tests/stage16h-regression-plan.json')],text=True))
        offsets=matrix['offset']; limit=matrix['limit'][0]
        self.assertIn('matrix: ${{ fromJSON(needs.regression-plan.outputs.matrix) }}',workflow)
        self.assertIn('needs: regression-plan',workflow)
        self.assertIn('--limit ${{ matrix.limit }}',workflow)
        self.assertIn('matrix=$(python3 Scripts/regression-plan-matrix.py Tests/stage16h-regression-plan.json)',workflow)
        self.assertIn('matrix: ${{ steps.plan.outputs.matrix }}',workflow)
        self.assertIn('printf \'matrix=%s\\n\' "$matrix" >> "$GITHUB_OUTPUT"',workflow)
        self.assertEqual(offsets,list(range(0,len(plan),limit)))
        self.assertEqual([i for start in offsets for i in range(start,min(start+limit,len(plan)))],list(range(len(plan))))
        self.assertFalse(re.search(r'\bbash Tests/run-(?:stage16|consolidated)',workflow))
        self.assertEqual(workflow.count('python3 Tests/run-stage13f-regression.py'),1)

class MatrixFixtures(unittest.TestCase):
    def test_matrix_expands_and_rejects_bad_plans(self):
        with tempfile.TemporaryDirectory() as tmp:
            plan=pathlib.Path(tmp)/'plan.json'
            def invoke(value):
                plan.write_text(value)
                return subprocess.run([sys.executable,str(ROOT/'Scripts/regression-plan-matrix.py'),str(plan)],capture_output=True,text=True)
            for count in (1,22,23,205,220,221):
                with self.subTest(count=count):
                    result=invoke(json.dumps({str(i):['true'] for i in range(count)}))
                    self.assertEqual(result.returncode,0,result.stderr)
                    matrix=json.loads(result.stdout)
                    self.assertEqual(matrix['offset'],list(range(0,count,22)))
                    self.assertEqual(matrix['limit'],[22])
            for invalid in ('{}','[]','{"a":1,"a":2}'):
                self.assertNotEqual(invoke(invalid).returncode,0)

class NativeGateFixtures(unittest.TestCase):
    source=(ROOT/'NativeTests/ProductionModuleTests.swift').read_text()
    @staticmethod
    def log(*summaries, source=None):
        names=NATIVE_GATE.expected_names(source or NativeGateFixtures.source)
        events='\n'.join(f"Test Case '-[LinguaBridgeNativeTests.ProductionModuleTests {n}]' {status}." for n in sorted(names) for status in ('started','passed'))
        return events+'\n'+'\n'.join(summaries)+"\n** TEST SUCCEEDED **\n"
    def test_exact_native_count(self):
        n=NATIVE_GATE.expected_tests(self.source)
        self.assertEqual(NATIVE_GATE.check_log(self.source,self.log(f'Executed {n} tests, with 0 failures (0 unexpected)')),n)
    def test_future_native_test_is_automatically_required(self):
        source=self.source.replace('final class ProductionModuleTests: XCTestCase {','final class ProductionModuleTests: XCTestCase {\n  func testFutureCase() {}')
        n=NATIVE_GATE.expected_tests(self.source)+1
        self.assertEqual(NATIVE_GATE.check_log(source,self.log(f'Executed {n} tests, with 0 failures',source=source)),n)
        with self.assertRaises(ValueError):
            NATIVE_GATE.check_log(source,self.log(f'Executed {n-1} tests, with 0 failures'))
    def test_actor_class_and_extra_suite(self):
        for prefix in ('@MainActor ', '@MainActor\n'):
            source=self.source.replace('final class ProductionModuleTests',prefix+'final class ProductionModuleTests')
            self.assertEqual(NATIVE_GATE.expected_tests(source),13)
            with self.assertRaises(ValueError):
                NATIVE_GATE.expected_tests(source+'\n@MainActor final class Other: XCTestCase {}\n')
    def test_removed_required_test_rejected(self):
        with self.assertRaises(ValueError):
            NATIVE_GATE.expected_tests(self.source.replace('func testHostConnectsWindowScene','func removedHostConnectsWindowScene'))
    def test_partial_failed_skipped_or_no_success_rejected(self):
        n=NATIVE_GATE.expected_tests(self.source)
        good=f'Executed {n} tests, with 0 failures'
        for log in (self.log('Executed 0 tests, with 0 failures'), self.log(good,'Executed 6 tests, with 0 failures'), self.log(f'Executed {n} tests, with 1 failure'), self.log(f'Executed {n} tests, with 1 test skipped and 0 failures'), self.log(f'Executed {n} tests, 1 test skipped, and with 0 failures'), good, self.log()):
            with self.subTest(log=log), self.assertRaises(ValueError): NATIVE_GATE.check_log(self.source,log)
    def test_exact_case_identity_rejects_false_green(self):
        good=self.log('Executed 13 tests, with 0 failures')
        line=next(x for x in good.splitlines() if 'testHostConnectsWindowScene' in x and 'passed' in x)
        for bad in (good.replace(line+'\n',''),good.replace(line,line+'\n'+line),good.replace('testHostConnectsWindowScene','testUnexpectedCase'),good.replace('LinguaBridgeNativeTests.ProductionModuleTests','WrongSuite'),good.replace(line,line.replace('passed','skipped'))):
            with self.subTest(log=bad), self.assertRaises(ValueError): NATIVE_GATE.check_log(self.source,bad)
        with self.assertRaises(ValueError): NATIVE_GATE.expected_names(self.source+'\nfinal class Other: XCTestCase {}\n')

class BuildFreshnessTests(unittest.TestCase):
    def test_simulator_architecture_is_consistent_without_changing_device_build(self):
        # Execute both real scripts with fake tools; inspect the actual argv.
        # A mocked build fails deliberately; this is not native execution.
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); bindir=base/'bin'; bindir.mkdir()
            tools={
                'uname': '#!/bin/sh\nprintf "%s\\n" "$MOCK_ARCH"\n',
                'xcodebuild': '#!/bin/sh\nprintf "%s\\n" "$*" >> "$MOCK_LOG"\ncase "$*" in *" build"|*" test") exit 42;; esac\n',
                'xcrun': '#!/bin/sh\ncase "$*" in *simctl*) echo \'{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"isAvailable":true,"name":"iPhone 17","udid":"mock-udid"}]}}\';; *) echo 26.0;; esac\n',
                'python3': '#!/bin/sh\ncase "$1" in Scripts/check-*) exit 0;; esac\nexec "'+sys.executable+'" "$@"\n',
            }
            for name, body in tools.items():
                p=bindir/name; p.write_text(body); p.chmod(0o755)
            for arch in ('x86_64','arm64','unsupported'):
                for script in ('test-ios.sh','build-ios.sh'):
                    with self.subTest(arch=arch,script=script):
                        log=base/f'{arch}-{script}.log'
                        env=dict(os.environ,PATH=str(bindir)+os.pathsep+os.environ.get('PATH',''),MOCK_ARCH=arch,MOCK_LOG=str(log))
                        env.pop('LINGUABRIDGE_SIMULATOR_UDID',None)
                        r=subprocess.run(['bash',str(ROOT/'Scripts'/script),str(base/f'{arch}-{script}')],env=env,capture_output=True,text=True,timeout=60)
                        if arch=='unsupported':
                            self.assertEqual(r.returncode,2); self.assertFalse(log.exists()); continue
                        self.assertNotEqual(r.returncode,0)
                        calls=log.read_text().splitlines()
                        sim=[x for x in calls if x.endswith(' test') or (x.endswith(' build') and '-sdk iphonesimulator' in x)]
                        self.assertEqual(len(sim),1)
                        self.assertIn(f'ARCHS={arch} ONLY_ACTIVE_ARCH=YES',sim[0])
                        device=[x for x in calls if x.endswith(' build') and '-sdk iphoneos' in x]
                        self.assertEqual(len(device),int(script=='build-ios.sh'))
                        self.assertTrue(all('ARCHS=' not in x and 'ONLY_ACTIVE_ARCH=' not in x and 'CODE_SIGNING_ALLOWED=NO' in x and 'Ad Hoc' not in x for x in device))
                        self.assertIn('CODE_SIGNING_ALLOWED='+('YES' if script=='test-ios.sh' else 'NO'),sim[0])
                        self.assertEqual('CODE_SIGN_LOCAL_EXECUTION_IDENTITY=Ad Hoc' in sim[0],script=='test-ios.sh')
                        self.assertEqual('CODE_SIGNING_REQUIRED=YES' in sim[0],script=='test-ios.sh')
    def test_partial_and_hidden_output_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); bindir=base/'bin'; bindir.mkdir()
            for name in ['xcodebuild','xcrun']:
                fake=bindir/name; fake.write_text('#!/bin/sh\necho UNEXPECTED_TOOL_CALL\nexit 99\n'); fake.chmod(0o755)
            env=dict(os.environ,PATH=str(bindir)+os.pathsep+os.environ.get('PATH',''))
            for relative in ['package/Payload/old.app','.stale','derived-device']:
                with self.subTest(relative=relative):
                    out=base/relative.replace('/','_'); (out/relative).mkdir(parents=True)
                    r=subprocess.run(['bash',str(ROOT/'Scripts/build-ios.sh'),str(out)],env=env,capture_output=True,text=True,timeout=60)
                    self.assertEqual(r.returncode,2); self.assertIn('fresh output directory',r.stderr)
                    self.assertNotIn('UNEXPECTED_TOOL_CALL',r.stdout+r.stderr); self.assertTrue((out/relative).exists())
    def test_build_evidence_only_output_claimed(self):
        # CI pre-seeds build-evidence.json into the output directory before
        # build-ios.sh runs. That single file must pass the fresh-directory
        # claim (the script then proceeds to the fake xcodebuild, which exits
        # 99) and must survive byte-for-byte; any additional stale content
        # alongside it still rejects the directory with exit 2.
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); bindir=base/'bin'; bindir.mkdir()
            for name in ['xcodebuild','xcrun']:
                fake=bindir/name; fake.write_text('#!/bin/sh\necho UNEXPECTED_TOOL_CALL\nexit 99\n'); fake.chmod(0o755)
            env=dict(os.environ,PATH=str(bindir)+os.pathsep+os.environ.get('PATH',''))
            evidence='{"git_head": "fixture", "git_dirty": false}\n'
            out=base/'evidence-only'; out.mkdir(); (out/'build-evidence.json').write_text(evidence)
            r=subprocess.run(['bash',str(ROOT/'Scripts/build-ios.sh'),str(out)],env=env,capture_output=True,text=True,timeout=60)
            self.assertEqual(r.returncode,99); self.assertIn('UNEXPECTED_TOOL_CALL',r.stdout+r.stderr)
            self.assertNotIn('fresh output directory',r.stderr); self.assertTrue((out/'.build-claimed').exists())
            self.assertEqual((out/'build-evidence.json').read_text(),evidence)
            mixed=base/'evidence-plus-stale'; mixed.mkdir(); (mixed/'build-evidence.json').write_text(evidence); (mixed/'derived-device').mkdir()
            r=subprocess.run(['bash',str(ROOT/'Scripts/build-ios.sh'),str(mixed)],env=env,capture_output=True,text=True,timeout=60)
            self.assertEqual(r.returncode,2); self.assertIn('fresh output directory',r.stderr)
            self.assertNotIn('UNEXPECTED_TOOL_CALL',r.stdout+r.stderr)
            self.assertEqual((mixed/'build-evidence.json').read_text(),evidence)
if __name__=='__main__': unittest.main(verbosity=2)
