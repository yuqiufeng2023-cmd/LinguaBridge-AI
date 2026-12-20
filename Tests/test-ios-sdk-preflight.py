#!/usr/bin/env python3
"""Portable mocked checks; no assertion of real SDK compilation."""
import importlib.util, pathlib, tempfile, unittest
from unittest.mock import patch
ROOT=pathlib.Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('sdkcheck', ROOT/'Scripts/check-ios-sdk.py')
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
class SDKTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.versions={'iphoneos':'27.0','iphonesimulator':'27.0'}; self.calls=[]; self.bad_path=False; self.fail_target=None
    def fake(self,*args):
        self.calls.append(args); sdk=args[2]
        if args[-1]=='--show-sdk-version': return self.versions[sdk]
        if args[-1]=='--show-sdk-path': return self.tmp.name+'/absent' if self.bad_path else self.tmp.name
        if '-typecheck' in args and sdk==self.fail_target:
            raise m.subprocess.CalledProcessError(1,args,output='mock SDK symbol unavailable')
        return ''
    def check(self):
        with patch.object(m,'run',side_effect=self.fake): m.check()
    def test_both_targets(self):
        self.check(); cmds=[a for a in self.calls if '-typecheck' in a]
        self.assertEqual(len(cmds),2)
        self.assertEqual([a[a.index('-target')+1] for a in cmds],['arm64-apple-ios18.0','arm64-apple-ios18.0-simulator'])
        self.assertTrue(all(a[a.index('-swift-version')+1]=='5' for a in cmds))
    def test_ios18(self):
        self.versions=dict.fromkeys(self.versions,'18.0'); self.check()
    def test_old_simulator(self):
        self.versions['iphonesimulator']='17.5'
        with self.assertRaises(ValueError): self.check()
        self.assertFalse(any('-typecheck' in a for a in self.calls))
    def test_mismatch(self):
        self.versions['iphonesimulator']='26.0'
        with self.assertRaises(ValueError): self.check()
    def test_invalid_version(self):
        self.versions['iphoneos']='unknown'
        with self.assertRaises(ValueError): self.check()
    def test_missing_path(self):
        self.bad_path=True
        with self.assertRaises(ValueError): self.check()
    def test_symbol_failure(self):
        self.fail_target='iphoneos'
        with self.assertRaises(m.subprocess.CalledProcessError): self.check()
        self.assertEqual(len([a for a in self.calls if '-typecheck' in a]),1)
    def test_simulator_failure(self):
        self.fail_target='iphonesimulator'
        with self.assertRaises(m.subprocess.CalledProcessError): self.check()
    def test_wiring(self):
        build=(ROOT/'Scripts/build-ios.sh').read_text(); workflow=(ROOT/'.github/workflows/build-ios.yml').read_text()
        self.assertLess(build.index('python3 Scripts/check-ios-sdk.py'),build.index('xcodebuild -project'))
        self.assertIn('sdk-preflight.log',workflow)
        self.assertIn('Tests/test-ios-sdk-preflight.py',workflow)
if __name__=='__main__': unittest.main()
