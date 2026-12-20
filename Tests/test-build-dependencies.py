#!/usr/bin/env python3
"""Portable mutation tests for dependency and build-graph gates."""
import importlib.util
import json
import plistlib
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('deps', ROOT/'Scripts/check-build-dependencies.py')
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)

class DependencyTests(unittest.TestCase):
    def setUp(self):
        tmp=tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup); self.root=Path(tmp.name)
        for name in (m.PROJECT,m.LOCK):
            target=self.root/name; target.parent.mkdir(parents=True,exist_ok=True); shutil.copyfile(ROOT/name,target)
        (self.root/'LinguaBridge').mkdir()
        for p in (ROOT/'LinguaBridge').glob('*.swift'): (self.root/'LinguaBridge'/p.name).touch()
        (self.root/'BroadcastOCR').mkdir()
        for target in ('LinguaBridge','BroadcastOCR'):
            shutil.copyfile(ROOT/target/'RegionCapture.entitlements', self.root/target/'RegionCapture.entitlements')
        (self.root/'KeyboardExtension').mkdir()
        for p in (ROOT/'KeyboardExtension').glob('*.swift'): (self.root/'KeyboardExtension'/p.name).touch()
        shutil.copyfile(ROOT/'KeyboardExtension/KeyboardExtension.entitlements', self.root/'KeyboardExtension/KeyboardExtension.entitlements')
        (self.root/'NativeTests').mkdir()
        for p in (ROOT/'NativeTests').glob('*.swift'): (self.root/'NativeTests'/p.name).touch()
        (self.root/'Vendor/COpus').mkdir(parents=True)
        (self.root/'Vendor/COpus/Package.swift').touch()
    def check(self,checkout=None): m.check(self.root,checkout)
    def mutate(self,old,new):
        p=self.root/m.PROJECT; s=p.read_text(); self.assertIn(old,s); p.write_text(s.replace(old,new,1))
    def lock(self,callback):
        p=self.root/m.LOCK; d=json.loads(p.read_text()); callback(d); p.write_text(json.dumps(d))
    def reject(self):
        with self.assertRaises((ValueError,OSError)): self.check()
    def test_baseline(self): self.check()
    def test_multiline_comments_and_quoted_keys(self):
        self.mutate('isa = PBXNativeTarget; buildConfigurationList', '"isa" = PBXNativeTarget; /* comment */\n buildConfigurationList'); self.check()
    def test_renumbered_project(self):
        p=self.root/m.PROJECT; import re
        p.write_text(re.sub(r'\b[0-9A-F]{24}\b',lambda match: 'F'+match[0][1:],p.read_text())); self.check()
    def test_duplicate_object_key(self):
        p=self.root/m.PROJECT; s=p.read_text(); line=next(x for x in s.splitlines() if 'isa = PBXNativeTarget;' in x)
        p.write_text(s.replace(line,line+'\n'+line)); self.reject()
    def test_unreferenced_source_phase(self):
        self.mutate('buildPhases = (000000000000000000000004,','buildPhases = ('); self.reject()
    def test_duplicate_build_setting(self):
        self.mutate('SWIFT_VERSION = 5.0;', 'SWIFT_VERSION = 5.0; SWIFT_VERSION = 5.0;'); self.reject()
    def test_lock_revision(self): self.lock(lambda d:d['pins'][0]['state'].update(revision='a'*40)); self.reject()
    def test_extra_pin(self): self.lock(lambda d:d['pins'].append(d['pins'][0])); self.reject()
    def test_lock_missing(self): (self.root/m.LOCK).unlink(); self.reject()
    def test_project_revision(self): self.mutate('revision = '+m.REVISION,'revision = '+'a'*40); self.reject()
    def test_source_missing(self): (self.root/'LinguaBridge/API.swift').unlink(); self.reject()
    def test_unwired_source(self): (self.root/'LinguaBridge/Unwired.swift').touch(); self.reject()
    def test_framework_removed(self): self.mutate('files = (000000000000000000000112, 000000000000000000000302,);','files = ();'); self.reject()
    def test_copus_framework_removed(self): self.mutate('files = (000000000000000000000112, 000000000000000000000302,);','files = (000000000000000000000112,);'); self.reject()
    def test_local_package_path_changed(self): self.mutate('relativePath = Vendor/COpus;','relativePath = Vendor/Other;'); self.reject()
    def test_local_package_unreferenced(self): self.mutate('packageReferences = (000000000000000000000110, 000000000000000000000300,);','packageReferences = (000000000000000000000110,);'); self.reject()
    def test_copus_product_removed(self): self.mutate('packageProductDependencies = (000000000000000000000111, 000000000000000000000301,);','packageProductDependencies = (000000000000000000000111,);'); self.reject()
    def test_copus_product_renamed(self): self.mutate('productName = COpus;','productName = OtherCodec;'); self.reject()
    def test_copus_package_swapped(self): self.mutate('package = 000000000000000000000300; productName = COpus;','package = 000000000000000000000110; productName = COpus;'); self.reject()
    def test_vendored_package_missing(self): (self.root/'Vendor/COpus/Package.swift').unlink(); self.reject()
    def test_extension_unsafe(self): self.mutate('APPLICATION_EXTENSION_API_ONLY = YES','APPLICATION_EXTENSION_API_ONLY = NO'); self.reject()
    def test_swift_mode(self): self.mutate('SWIFT_VERSION = 5.0','SWIFT_VERSION = 6.0'); self.reject()
    def test_strict_concurrency_removed(self): self.mutate('SWIFT_STRICT_CONCURRENCY = complete;',''); self.reject()
    def test_strict_concurrency_downgraded(self): self.mutate('SWIFT_STRICT_CONCURRENCY = complete;','SWIFT_STRICT_CONCURRENCY = minimal;'); self.reject()
    def test_duplicate_concurrency_setting(self): self.mutate('SWIFT_STRICT_CONCURRENCY = complete;','SWIFT_STRICT_CONCURRENCY = complete; SWIFT_STRICT_CONCURRENCY = minimal;'); self.reject()
    def test_native_global_warning_gate(self): self.mutate('SWIFT_STRICT_CONCURRENCY = complete;','SWIFT_STRICT_CONCURRENCY = complete; SWIFT_TREAT_WARNINGS_AS_ERRORS = YES;'); self.reject()
    def test_native_source_missing(self): (self.root/'NativeTests/ProductionModuleTests.swift').unlink(); self.reject()
    def test_native_host_changed(self): self.mutate('TEST_HOST = "$(BUILT_PRODUCTS_DIR)/LinguaBridge.app/LinguaBridge"','TEST_HOST = "invalid"'); self.reject()
    def test_app_vad_required(self): self.mutate('LINGUABRIDGE_REQUIRE_VAD','OTHER_FLAG'); self.reject()
    def checkout(self):
        p=self.root/'packages'; (p/'checkouts/VoiceActivityDetector').mkdir(parents=True); return p
    def test_checkout_matches(self):
        p=self.checkout()
        with patch.object(m.subprocess,'check_output',side_effect=[m.REVISION,'']): self.check(p)
    def test_checkout_wrong_commit(self):
        p=self.checkout()
        with patch.object(m.subprocess,'check_output',return_value='b'*40), self.assertRaises(ValueError): self.check(p)
    def test_checkout_dirty(self):
        p=self.checkout()
        with patch.object(m.subprocess,'check_output',side_effect=[m.REVISION,' M Package.swift']), self.assertRaises(ValueError): self.check(p)
    def test_checkout_unexpected(self):
        p=self.checkout(); (p/'checkouts/Extra').mkdir()
        with self.assertRaises(ValueError): self.check(p)
    def test_app_entitlements_removed(self):
        self.mutate('CODE_SIGN_ENTITLEMENTS = LinguaBridge/RegionCapture.entitlements;', ''); self.reject()
    def test_extension_entitlements_swapped(self):
        self.mutate('CODE_SIGN_ENTITLEMENTS = BroadcastOCR/RegionCapture.entitlements;', 'CODE_SIGN_ENTITLEMENTS = LinguaBridge/RegionCapture.entitlements;'); self.reject()
    def test_capability_moved_to_native(self):
        p=self.root/m.PROJECT; project=m.parse_project(p.read_text()); objects=project['objects']
        attrs=objects[project['rootObject']]['attributes']['TargetAttributes']
        app=next(k for k,v in objects.items() if v.get('isa')=='PBXNativeTarget' and v.get('name')=='LinguaBridge')
        native=next(k for k,v in objects.items() if v.get('isa')=='PBXNativeTarget' and v.get('name')=='LinguaBridgeNativeTests')
        self.assertIn(app,attrs); self.assertNotIn(native,attrs)
        self.mutate(app+' = { CreatedOnToolsVersion',native+' = { CreatedOnToolsVersion'); self.reject()
    def test_capability_disabled(self):
        self.mutate('com.apple.ApplicationGroups.iOS = { enabled = 1; };','com.apple.ApplicationGroups.iOS = { enabled = 0; };'); self.reject()
    def test_group_changed(self):
        self.mutate('REGION_CAPTURE_GROUP = group.com.linguabridge.ai.interpreter;', 'REGION_CAPTURE_GROUP = group.example.wrong;'); self.reject()
    def test_team_changed(self):
        self.mutate('DEVELOPMENT_TEAM = "";', 'DEVELOPMENT_TEAM = ABC123;'); self.reject()
    def test_bundle_identifier_changed(self):
        self.mutate('PRODUCT_BUNDLE_IDENTIFIER = com.linguabridge.ai.interpreter.BroadcastOCR;', 'PRODUCT_BUNDLE_IDENTIFIER = com.example.wrong;'); self.reject()
    def test_entitlements_strict(self):
        for target in ('LinguaBridge','BroadcastOCR'):
            p=self.root/target/'RegionCapture.entitlements'
            original=p.read_bytes()
            for data in ({}, {'com.apple.security.application-groups':['group.wrong']},
                         {'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)'], 'get-task-allow':True}):
                with self.subTest(target=target,data=data):
                    p.write_bytes(plistlib.dumps(data)); self.reject()
            p.write_bytes(original)
        self.check()
    def test_keyboard_entitlements_strict(self):
        p=self.root/'KeyboardExtension/KeyboardExtension.entitlements'
        original=p.read_bytes()
        for data in ({}, {'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)']},
                     {'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)'],
                      'keychain-access-groups':['$(AppIdentifierPrefix)com.linguabridge.ai.interpreter']},
                     {'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)'],
                      'keychain-access-groups':['$(AppIdentifierPrefix)com.linguabridge.ai.interpreter.shared'], 'get-task-allow':True}):
            with self.subTest(data=data):
                p.write_bytes(plistlib.dumps(data)); self.reject()
        p.write_bytes(original)
        app=self.root/'LinguaBridge/RegionCapture.entitlements'
        original_app=app.read_bytes()
        app.write_bytes(plistlib.dumps({'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)']})); self.reject()
        app.write_bytes(original_app); self.check()
    def test_keyboard_bundle_identifier_changed(self):
        self.mutate('PRODUCT_BUNDLE_IDENTIFIER = com.linguabridge.ai.interpreter.KeyboardExtension;', 'PRODUCT_BUNDLE_IDENTIFIER = com.example.wrong;'); self.reject()
    def test_keyboard_unwired_source(self): (self.root/'KeyboardExtension/Unwired.swift').touch(); self.reject()
    def test_keyboard_embed_removed(self):
        self.mutate('files = (000000000000000000000209, 00000000000000000000040C,);','files = (000000000000000000000209,);'); self.reject()
    def test_entitlements_missing(self):
        (self.root/'BroadcastOCR/RegionCapture.entitlements').unlink(); self.reject()
    def test_add_signing_overrides(self):
        p=self.root/m.PROJECT; original=p.read_text()
        for key in ('CODE_SIGN_IDENTITY','PROVISIONING_PROFILE_SPECIFIER','PROVISIONING_PROFILE','CODE_SIGNING_ALLOWED','CODE_SIGNING_REQUIRED','CODE_SIGN_LOCAL_EXECUTION_IDENTITY','"DEVELOPMENT_TEAM[sdk=iphoneos*]"','"CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]"'):
            with self.subTest(key=key):
                p.write_text(original)
                self.mutate('SWIFT_VERSION = 5.0;', f'SWIFT_VERSION = 5.0; {key} = "override";'); self.reject()
        p.write_text(original); self.check()
    def test_pipeline_wiring(self):
        build=(ROOT/'Scripts/build-ios.sh').read_text(); workflow=(ROOT/'.github/workflows/build-ios.yml').read_text(); live=(ROOT/'LinguaBridge/LiveProtocol.swift').read_text()
        self.assertIn('-disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile',build)
        self.assertLess(build.index('python3 Scripts/check-build-dependencies.py'),build.index('xcodebuild -resolvePackageDependencies'))
        self.assertLess(build.index('--check-checkout'),build.index('-configuration Debug'))
        self.assertEqual(build.count('"${package_flags[@]}"'),3)
        self.assertIn('test-build-dependencies.py',workflow); self.assertIn('package-resolution.log',workflow)
        self.assertIn('#elseif LINGUABRIDGE_REQUIRE_VAD\n#error(',live)

if __name__=='__main__': unittest.main(verbosity=2)
