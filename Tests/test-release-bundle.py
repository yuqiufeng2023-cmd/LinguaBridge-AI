#!/usr/bin/env python3
"""Synthetic package fixtures plus source-target wiring checks (no Xcode)."""
import importlib.util
import json
import pathlib
import plistlib
import re
import shutil
import struct
import zipfile
import tempfile
import unittest

root = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('release_bundle', root/'Scripts/check-release-bundle.py')
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

ipa_spec = importlib.util.spec_from_file_location('unsigned_ipa', root/'Scripts/check-unsigned-ipa.py')
ipa = importlib.util.module_from_spec(ipa_spec)
ipa_spec.loader.exec_module(ipa)


def write(path, content):
    path.write_bytes(plistlib.dumps(content))


def modify(path, key, value):
    info = plistlib.loads(path.read_bytes()); info[key] = value; write(path, info)


class BundleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = pathlib.Path(self.temp.name)/'LinguaBridge.app'
        self.ext = self.app/'PlugIns/BroadcastOCR.appex'
        self.kb = self.app/'PlugIns/KeyboardExtension.appex'
        self.ext.mkdir(parents=True)
        self.kb.mkdir(parents=True)
        for name, folder, suffix in [('LinguaBridge', self.app, ''), ('BroadcastOCR', self.ext, '.BroadcastOCR'), ('KeyboardExtension', self.kb, '.KeyboardExtension')]:
            info = plistlib.loads((root/name/'Info.plist').read_bytes())
            info.update(CFBundleIdentifier='com.linguabridge.ai.interpreter'+suffix, CFBundleExecutable=name,
                        RegionCaptureGroup='group.com.linguabridge.ai.interpreter', MinimumOSVersion='18.0')
            if name == 'BroadcastOCR': info['NSExtension']['NSExtensionPrincipalClass'] = 'BroadcastOCR.SampleHandler'
            if name == 'KeyboardExtension': info['NSExtension']['NSExtensionPrincipalClass'] = 'KeyboardExtension.KeyboardViewController'
            write(folder/'Info.plist', info)
            (folder/name).write_bytes(b'synthetic executable fixture, not a Mach-O')
            shutil.copyfile(root/name/'PrivacyInfo.xcprivacy', folder/'PrivacyInfo.xcprivacy')

        shutil.copyfile(root/'LinguaBridge/ThirdPartyNotices.txt', self.app/'ThirdPartyNotices.txt')

    def reject(self):
        with self.assertRaises((ValueError, OSError, KeyError, TypeError, plistlib.InvalidFileException)):
            release.validate(self.app, root)

    def test_valid(self): release.validate(self.app, root)
    def test_missing_extension(self): shutil.rmtree(self.ext); self.reject()
    def test_missing_keyboard(self): shutil.rmtree(self.kb); self.reject()
    def test_missing_keyboard_manifest(self): (self.kb/'PrivacyInfo.xcprivacy').unlink(); self.reject()
    def test_keyboard_principal(self):
        info=plistlib.loads((self.kb/'Info.plist').read_bytes()); info['NSExtension']['NSExtensionPrincipalClass']='Wrong.KeyboardViewController'; write(self.kb/'Info.plist',info); self.reject()
    def test_keyboard_extension_point(self):
        info=plistlib.loads((self.kb/'Info.plist').read_bytes()); info['NSExtension']['NSExtensionPointIdentifier']='com.apple.share-services'; write(self.kb/'Info.plist',info); self.reject()
    def test_keyboard_open_access(self):
        info=plistlib.loads((self.kb/'Info.plist').read_bytes()); info['NSExtension']['NSExtensionAttributes']['RequestsOpenAccess']=False; write(self.kb/'Info.plist',info); self.reject()
    def test_keyboard_identifier(self): modify(self.kb/'Info.plist','CFBundleIdentifier','other.app.KeyboardExtension'); self.reject()
    def test_missing_extension_manifest(self): (self.ext/'PrivacyInfo.xcprivacy').unlink(); self.reject()
    def test_missing_host_manifest(self): (self.app/'PrivacyInfo.xcprivacy').unlink(); self.reject()
    def test_invalid_manifest(self): (self.ext/'PrivacyInfo.xcprivacy').write_text('invalid'); self.reject()
    def test_mismatch_manifest(self): write(self.ext/'PrivacyInfo.xcprivacy', {}); self.reject()
    def test_missing_executable(self): (self.ext/'BroadcastOCR').unlink(); self.reject()
    def test_empty_executable(self): (self.app/'LinguaBridge').write_bytes(b''); self.reject()
    def test_path_executable(self): modify(self.ext/'Info.plist','CFBundleExecutable','../LinguaBridge'); self.reject()
    def test_version(self): modify(self.ext/'Info.plist','CFBundleVersion','109'); self.reject()
    def test_identifier(self): modify(self.ext/'Info.plist','CFBundleIdentifier','other.app'); self.reject()
    def test_group(self): modify(self.ext/'Info.plist','RegionCaptureGroup','group.wrong'); self.reject()
    def test_unresolved_group(self): modify(self.app/'Info.plist','RegionCaptureGroup','$(REGION_CAPTURE_GROUP)'); self.reject()
    def test_extension_mode(self): modify(self.ext/'Info.plist','NSExtension',{}); self.reject()
    def test_unresolved_principal(self):
        info=plistlib.loads((self.ext/'Info.plist').read_bytes()); info['NSExtension']['NSExtensionPrincipalClass']='$(PRODUCT_MODULE_NAME).SampleHandler'; write(self.ext/'Info.plist',info); self.reject()

    def test_both_groups_wrong(self):
        for folder in (self.app,self.ext): modify(folder/'Info.plist','RegionCaptureGroup','group.wrong')
        self.reject()
    def test_both_ids_wrong(self):
        modify(self.app/'Info.plist','CFBundleIdentifier','other.app'); modify(self.ext/'Info.plist','CFBundleIdentifier','other.app.BroadcastOCR'); self.reject()
    def test_minimum_os(self): modify(self.app/'Info.plist','MinimumOSVersion','27.0'); self.reject()
    def test_missing_notices(self): (self.app/'ThirdPartyNotices.txt').unlink(); self.reject()
    def test_changed_notices(self): (self.app/'ThirdPartyNotices.txt').write_text('wrong'); self.reject()
    def test_missing_permission(self): modify(self.app/'Info.plist','NSMicrophoneUsageDescription',''); self.reject()
    def test_wrong_principal(self):
        info=plistlib.loads((self.ext/'Info.plist').read_bytes()); info['NSExtension']['NSExtensionPrincipalClass']='Wrong.SampleHandler'; write(self.ext/'Info.plist',info); self.reject()
    def test_unexpected_background(self): modify(self.app/'Info.plist','UIBackgroundModes',['audio','screen-capture']); self.reject()
    def test_unexpected_experimental_marker(self): modify(self.app/'Info.plist','LinguaBridgeExperimentalScreenBackground',True); self.reject()
    def test_experimental_separation(self):
        with self.assertRaises(ValueError): release.validate(self.app,root,experimental=True)
        modify(self.app/'Info.plist','UIBackgroundModes',['audio','screen-capture'])
        modify(self.app/'Info.plist','LinguaBridgeExperimentalScreenBackground',True)
        self.reject()
        release.validate(self.app,root,experimental=True)
        modify(self.ext/'Info.plist','UIBackgroundModes',['screen-capture'])
        with self.assertRaises(ValueError): release.validate(self.app,root,experimental=True)
    def test_executable_symlink(self):
        exe=self.app/'LinguaBridge'; exe.unlink(); exe.symlink_to(self.ext/'BroadcastOCR'); self.reject()


class UnsignedIPATests(unittest.TestCase):
    @staticmethod
    def macho(platform=2, cpu=0x0100000c, signed_slot=None, kind=2,
              section=b'__text', segment_extra=0, section_extra=0, dependency=None, rpath=None, blob_magic=None):
        platform_command=struct.pack('<6I',0x32,24,platform,0x120000,0x1a0000,0)
        def string_command(cmd, value, start):
            raw=value.encode()+b'\0'
            length=(start+len(raw)+7)//8*8
            return struct.pack('<3I',cmd,length,start)+bytes(start-12)+raw+bytes(length-start-len(raw))
        extra=b''
        if dependency: extra+=string_command(0xc,dependency,24)
        if rpath: extra+=string_command(0x8000001c,rpath,12)
        signature=b''
        if signed_slot is not None:
            magic=blob_magic or (0xfade7171 if signed_slot==5 else 0xfade7172 if signed_slot==7 else 0xfade0c02)
            blob=struct.pack('>4I',magic,44,0x20001,2)+bytes(28)
            signature=struct.pack('>5I',0xfade0cc0,20+len(blob),1,signed_slot,20)+blob
        code=b'\xc0\x03\x5f\xd6'  # synthetic ARM64 ret opcode, not a launchable program
        commands_size=24+152+len(extra)+(16 if signature else 0)
        offset=32+commands_size
        size=offset+len(code)+len(signature)
        segment=struct.pack('<2I16s4Q4I',0x19,152,b'__TEXT',0,size+segment_extra,0,size+segment_extra,7,5,1,0)
        segment+=struct.pack('<16s16s2Q8I',section,b'__TEXT',offset,len(code)+section_extra,offset,2,0,0,0,0,0,0)
        commands=platform_command+segment+extra
        if signature: commands+=struct.pack('<4I',0x1d,16,offset+len(code),len(signature))
        return struct.pack('<8I',0xfeedfacf,cpu,0,kind,2+bool(dependency)+bool(rpath)+bool(signature),len(commands),0,0)+commands+code+signature

    def entries(self):
        files={}
        for prefix,target,bid in ((ipa.ROOT,'LinguaBridge','com.linguabridge.ai.interpreter'),(ipa.EXT,'BroadcastOCR','com.linguabridge.ai.interpreter.BroadcastOCR'),(ipa.KB_EXT,'KeyboardExtension','com.linguabridge.ai.interpreter.KeyboardExtension')):
            info=plistlib.loads((root/target/'Info.plist').read_bytes())
            info.update(CFBundleIdentifier=bid,RegionCaptureGroup='group.com.linguabridge.ai.interpreter',CFBundleSupportedPlatforms=['iPhoneOS'],DTPlatformName='iphoneos',CFBundleExecutable=target,MinimumOSVersion='18.0')
            if target=='BroadcastOCR': info['NSExtension']['NSExtensionPrincipalClass']='BroadcastOCR.SampleHandler'
            if target=='KeyboardExtension': info['NSExtension']['NSExtensionPrincipalClass']='KeyboardExtension.KeyboardViewController'
            files[prefix+'Info.plist']=plistlib.dumps(info)
            files[prefix+target]=self.macho()
            files[prefix+'PrivacyInfo.xcprivacy']=(root/target/'PrivacyInfo.xcprivacy').read_bytes()
        files[ipa.ROOT+'ThirdPartyNotices.txt']=(root/'LinguaBridge/ThirdPartyNotices.txt').read_bytes()
        files[ipa.ROOT+'Assets.car']=b'synthetic nonempty asset fixture'
        return files

    def archive(self, path, files, no_exec=()):
        with zipfile.ZipFile(path,'w') as z:
            for name,data in files.items():
                entry=zipfile.ZipInfo(name)
                entry.create_system=3
                entry.external_attr=(0o100755 if data[:4] in ipa.MACH_MAGICS and name not in no_exec else 0o100644)<<16
                z.writestr(entry,data)

    def verify(self, files, no_exec=(), reference=None):
        with tempfile.TemporaryDirectory() as tmp:
            p=pathlib.Path(tmp)/'candidate.zip'
            self.archive(p,files,no_exec)
            app=None
            if reference is not None:
                app=pathlib.Path(tmp)/'LinguaBridge.app'
                for name,data in reference.items():
                    target=app/name[len(ipa.ROOT):]
                    target.parent.mkdir(parents=True,exist_ok=True)
                    target.write_bytes(data)
                    target.chmod(0o755 if data[:4] in ipa.MACH_MAGICS else 0o644)
            return ipa.validate(p,app)

    def test_required_resources(self):
        for name in (ipa.ROOT+'PrivacyInfo.xcprivacy',ipa.EXT+'PrivacyInfo.xcprivacy',ipa.KB_EXT+'PrivacyInfo.xcprivacy',ipa.ROOT+'ThirdPartyNotices.txt',ipa.ROOT+'Assets.car'):
            with self.subTest(name=name), self.assertRaises((ValueError,KeyError)):
                f=self.entries(); del f[name]; self.verify(f)
    def test_changed_resources(self):
        for name in (ipa.ROOT+'PrivacyInfo.xcprivacy',ipa.EXT+'PrivacyInfo.xcprivacy',ipa.KB_EXT+'PrivacyInfo.xcprivacy',ipa.ROOT+'ThirdPartyNotices.txt',ipa.ROOT+'Assets.car'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                f=self.entries(); f[name]=plistlib.dumps({}) if name.endswith('xcprivacy') else b''; self.verify(f)
    def test_extra_extension(self):
        f=self.entries(); f[ipa.ROOT+'PlugIns/Extra.appex/Extra']=self.macho()
        with self.assertRaises(ValueError): self.verify(f)
    def test_truncated_segment_and_section(self):
        for data in (self.macho(segment_extra=4096),self.macho(section_extra=4096)):
            with self.subTest(data=data), self.assertRaises(ValueError):
                f=self.entries(); f[ipa.ROOT+'LinguaBridge']=data; self.verify(f)
    def test_no_exec_permissions(self):
        for name in (ipa.ROOT+'LinguaBridge',ipa.EXT+'BroadcastOCR',ipa.KB_EXT+'KeyboardExtension'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.verify(self.entries(),[name])
    def test_renamed_executable(self):
        f=self.entries(); name=ipa.ROOT+'Info.plist'
        info=plistlib.loads(f[name]); info['CFBundleExecutable']='Renamed'; f[name]=plistlib.dumps(info)
        f[ipa.ROOT+'Renamed']=f.pop(ipa.ROOT+'LinguaBridge')
        with self.assertRaises(ValueError): self.verify(f)
    def test_minimum_os_and_principal(self):
        for key,value in [('MinimumOSVersion','99.0'),('NSExtension',{})]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                f=self.entries(); name=ipa.EXT+'Info.plist'; info=plistlib.loads(f[name]); info[key]=value; f[name]=plistlib.dumps(info); self.verify(f)
    def test_code_directory_magic(self):
        f=self.entries(); f[ipa.ROOT+'LinguaBridge']=self.macho(signed_slot=0,blob_magic=0x12345678)
        with self.assertRaises(ValueError): self.verify(f)
    def test_dynamic_dependency_required(self):
        f=self.entries()
        f[ipa.ROOT+'LinguaBridge']=self.macho(dependency='@rpath/Helper.framework/Helper',rpath='@executable_path/Frameworks')
        with self.assertRaises(ValueError): self.verify(f)
        framework=ipa.ROOT+'Frameworks/Helper.framework/'
        f[framework+'Info.plist']=plistlib.dumps({'CFBundleExecutable':'Helper'})
        f[framework+'Helper']=self.macho(kind=6)
        self.assertEqual(self.verify(f),4)
        f[framework+'Helper']=self.macho(kind=6,platform=7)
        with self.assertRaises(ValueError): self.verify(f)
        f[framework+'Helper']=b'not Mach-O'
        with self.assertRaises(ValueError): self.verify(f)
    def test_built_app_equality(self):
        ref=self.entries(); ref[ipa.ROOT+'extra-resource.bin']=b'123'
        self.assertEqual(self.verify(ref,reference=ref),3)
        for action in ('omit','modify','add'):
            with self.subTest(action=action), self.assertRaises(ValueError):
                f=ref.copy()
                if action=='omit': del f[ipa.ROOT+'extra-resource.bin']
                if action=='modify': f[ipa.ROOT+'extra-resource.bin']=b'321'
                if action=='add': f[ipa.ROOT+'unexpected-resource.bin']=b'extra'
                self.verify(f,reference=ref)
    def test_case_collision_and_parent_file(self):
        for name in (ipa.ROOT+'info.plist',ipa.ROOT+'Assets.car/child'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                f=self.entries(); f[name]=b'bad'; self.verify(f)
    def test_cli_requires_original_app(self):
        import subprocess,sys
        with tempfile.TemporaryDirectory() as tmp:
            path=pathlib.Path(tmp)/'candidate.zip'; self.archive(path,self.entries())
            result=subprocess.run([sys.executable,str(root/'Scripts/check-unsigned-ipa.py'),str(path)],capture_output=True,text=True)
            self.assertEqual(result.returncode,2)
            self.assertIn('--built-app',result.stderr)
    def test_cli_positive_and_negative(self):
        import subprocess,sys
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); path=base/'candidate.zip'; app=base/'LinguaBridge.app'
            files=self.entries()
            for name,data in files.items():
                target=app/name[len(ipa.ROOT):]
                target.parent.mkdir(parents=True,exist_ok=True); target.write_bytes(data)
                target.chmod(0o755 if data[:4] in ipa.MACH_MAGICS else 0o644)
            cmd=[sys.executable,str(root/'Scripts/check-unsigned-ipa.py'),str(path),'--built-app',str(app)]
            self.archive(path,files); result=subprocess.run(cmd,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertIn('built-app file equality',result.stdout)
            self.archive(path,files,[ipa.ROOT+'LinguaBridge'])
            result=subprocess.run(cmd,capture_output=True,text=True)
            self.assertEqual(result.returncode,1); self.assertNotIn('PASS',result.stdout)
    def test_zip_entry_types(self):
        for mode in (0o120777,0o010644):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                p=pathlib.Path(tmp)/'candidate.zip'; self.archive(p,self.entries())
                with zipfile.ZipFile(p,'a') as z:
                    e=zipfile.ZipInfo(ipa.ROOT+'bad-file'); e.create_system=3; e.external_attr=mode<<16; z.writestr(e,b'bad')
                with self.assertRaises(ValueError): ipa.validate(p)
    def test_build_script_mocked_packaging_publication(self):
        # No Xcode invocation: fake tools create only synthetic files. All actual
        # bundle/IPA checks and zip/copy/move commands remain real.
        import os, subprocess, sys
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); mock=base/'bin'; mock.mkdir()
            app=base/'LinguaBridge.app'
            for name,data in self.entries().items():
                p=app/name[len(ipa.ROOT):]; p.parent.mkdir(parents=True,exist_ok=True)
                p.write_bytes(data); p.chmod(0o755 if data[:4] in ipa.MACH_MAGICS else 0o644)
            fake_xcode = """#!/bin/bash
set -eu
if [[ "$*" != *" build" ]]; then exit 0; fi
sdk=; out=
while (( $# )); do
    case "$1" in
      -sdk) sdk=$2; shift;;
      -derivedDataPath) out=$2; shift;;
    esac
    shift
done
case "$sdk" in
  iphonesimulator) folder=Debug-iphonesimulator;;
  iphoneos) folder=Release-iphoneos;;
  *) exit 99;;
esac
mkdir -p "$out/Build/Products/$folder"
cp -R "$MOCK_APP" "$out/Build/Products/$folder/"
"""
            real_zip=shutil.which('zip')
            self.assertIsNotNone(real_zip)
            scripts={
                'xcodebuild':fake_xcode,
                'xcrun':'#!/bin/sh\necho 27.0\n',
                'python3':'#!/bin/sh\ncase "$1" in Scripts/check-ios-sdk.py|Scripts/check-build-dependencies.py) exit 0;; esac\nexec "'+sys.executable+'" "$@"\n',
                'zip':'#!/bin/sh\nset -e\n"'+real_zip+'" "$@"\nif [ "$MOCK_CORRUPT" = yes ]; then "'+real_zip+'" -dq "$2" Payload/LinguaBridge.app/Assets.car; fi\n',
            }
            for name,script in scripts.items():
                p=mock/name; p.write_text(script); p.chmod(0o755)
            for corrupt in ('no','yes'):
                out=base/corrupt
                env=dict(os.environ,PATH=str(mock)+os.pathsep+os.environ.get('PATH',''),MOCK_APP=str(app),MOCK_CORRUPT=corrupt)
                result=subprocess.run(['bash',str(root/'Scripts/build-ios.sh'),str(out)],env=env,capture_output=True,text=True,timeout=20)
                with self.subTest(corrupt=corrupt):
                    if corrupt=='no':
                        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                        self.assertTrue((out/'LinguaBridge_unsigned.ipa').is_file())
                        self.assertFalse((out/'ipa-candidate.zip').exists())
                    else:
                        self.assertEqual(result.returncode,1,result.stdout+result.stderr)
                        self.assertFalse((out/'LinguaBridge_unsigned.ipa').exists())
                        self.assertTrue((out/'ipa-candidate.zip').exists())
                        self.assertIn('asset catalog missing',(out/'ipa-isolation.log').read_text())
    def test_source_version_drives_ipa(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=pathlib.Path(tmp); source=base/'sources'; source.mkdir()
            for name in ('LinguaBridge','BroadcastOCR','KeyboardExtension'):
                (source/name).mkdir()
                for file in ('PrivacyInfo.xcprivacy','Info.plist'):
                    shutil.copyfile(root/name/file,source/name/file)
                modify(source/name/'Info.plist','CFBundleVersion','111')
            shutil.copyfile(root/'LinguaBridge/ThirdPartyNotices.txt',source/'LinguaBridge/ThirdPartyNotices.txt')
            f=self.entries(); path=base/'candidate.zip'; self.archive(path,f)
            with self.assertRaises(ValueError): ipa.validate(path,source_root=source)
            for prefix in (ipa.ROOT,ipa.EXT,ipa.KB_EXT):
                name=prefix+'Info.plist'; info=plistlib.loads(f[name]); info['CFBundleVersion']='111'; f[name]=plistlib.dumps(info)
            self.archive(path,f); self.assertEqual(ipa.validate(path,source_root=source),3)

    def test_device_only_and_linker_signature(self):
        f=self.entries(); self.assertEqual(self.verify(f),3)
        f[ipa.ROOT+'LinguaBridge']=self.macho(signed_slot=0)
        self.assertEqual(self.verify(f),3)

    def test_wrong_architecture_platform_or_signing_rejected(self):
        for data in (self.macho(platform=7),self.macho(cpu=0x01000007),self.macho(signed_slot=5),self.macho(signed_slot=7),self.macho(signed_slot=0x10000),b'bad',self.macho()[:-1]):
            with self.subTest(data=data), self.assertRaises(ValueError):
                f=self.entries(); f[ipa.EXT+'BroadcastOCR']=data; self.verify(f)

    def test_test_artifacts_and_unexpected_paths_rejected(self):
        for name in ('PlugIns/LinguaBridgeNativeTests.xctest/fixture','Frameworks/XCTest.framework/XCTest','Frameworks/libXCTestSwiftSupport.dylib','embedded.mobileprovision','_CodeSignature/CodeResources','../other.app/x','Frameworks/Testing.framework/Testing'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                f=self.entries(); f[ipa.ROOT+name]=b'fixture'; self.verify(f)

    def test_nested_simulator_and_wrong_info_rejected(self):
        f=self.entries(); f[ipa.ROOT+'Frameworks/helper.dylib']=self.macho(platform=7,kind=6)
        with self.assertRaises(ValueError): self.verify(f)
        for key,value in [('DTPlatformName','iphonesimulator'),('CFBundleSupportedPlatforms',['iPhoneSimulator']),('RegionCaptureGroup','group.wrong'),('LinguaBridgeExperimentalScreenBackground',True)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                f=self.entries(); name=ipa.EXT+'Info.plist'; info=plistlib.loads(f[name]); info[key]=value; f[name]=plistlib.dumps(info); self.verify(f)

    def test_linked_simulator_entitlement_section_rejected(self):
        for section in (b'__entitlements',b'__ents_der'):
            with self.subTest(section=section), self.assertRaises(ValueError):
                f=self.entries(); f[ipa.ROOT+'LinguaBridge']=self.macho(section=section)
                self.verify(f)

    def test_missing_executable_rejected(self):
        f=self.entries(); del f[ipa.EXT+'BroadcastOCR']
        with self.assertRaises(ValueError): self.verify(f)
    def test_missing_keyboard_rejected(self):
        f=self.entries(); del f[ipa.KB_EXT+'KeyboardExtension']
        with self.assertRaises(ValueError): self.verify(f)
        f=self.entries(); name=ipa.KB_EXT+'Info.plist'; info=plistlib.loads(f[name]); info['NSExtension']={}; f[name]=plistlib.dumps(info)
        with self.assertRaises(ValueError): self.verify(f)


class WiringTests(unittest.TestCase):
    def test_source_target_wiring(self):
        spec=importlib.util.spec_from_file_location('deps', root/'Scripts/check-build-dependencies.py')
        deps=importlib.util.module_from_spec(spec); spec.loader.exec_module(deps)
        project=deps.parse_project((root/deps.PROJECT).read_text()); objs=project['objects']
        targets={objs[key]['name']:key for key in objs[project['rootObject']]['targets']}
        app,ext,kb=targets['LinguaBridge'],targets['BroadcastOCR'],targets['KeyboardExtension']
        def phase(key,isa):
            return next(objs[x] for x in objs[key]['buildPhases'] if objs[x]['isa']==isa)
        def refs(key,isa): return [objs[x]['fileRef'] for x in phase(key,isa)['files']]
        def names(key,isa): return [objs[x]['path'] for x in refs(key,isa)]
        group=next(x for x in objs.values() if x.get('isa')=='PBXGroup' and x.get('path')=='BroadcastOCR')
        self.assertIn('PrivacyInfo.xcprivacy', [objs[x].get('path') for x in group['children']])
        self.assertIn('PrivacyInfo.xcprivacy', names(ext,'PBXResourcesBuildPhase'))
        self.assertIn('PrivacyInfo.xcprivacy', names(app,'PBXResourcesBuildPhase'))
        self.assertIn(objs[ext]['productReference'],refs(app,'PBXCopyFilesBuildPhase'))
        self.assertIn(ext,[objs[x]['target'] for x in objs[app]['dependencies']])
        self.assertIn('RegionCaptureChannel.swift',names(ext,'PBXSourcesBuildPhase'))
        self.assertIn('RegionCaptureChannel.swift',names(app,'PBXSourcesBuildPhase'))
        kb_group=next(x for x in objs.values() if x.get('isa')=='PBXGroup' and x.get('path')=='KeyboardExtension')
        self.assertIn('PrivacyInfo.xcprivacy', [objs[x].get('path') for x in kb_group['children']])
        self.assertIn('KeyboardExtension.entitlements', [objs[x].get('path') for x in kb_group['children']])
        self.assertIn('PrivacyInfo.xcprivacy', names(kb,'PBXResourcesBuildPhase'))
        self.assertIn(objs[kb]['productReference'],refs(app,'PBXCopyFilesBuildPhase'))
        self.assertIn(kb,[objs[x]['target'] for x in objs[app]['dependencies']])
        self.assertEqual(sorted(names(kb,'PBXSourcesBuildPhase')), ['KeyboardCore.swift','KeyboardTranslationClient.swift','KeyboardViewController.swift'])
    def test_entitlements_and_versions(self):
        ent=[]; versions=[]
        for name in ['LinguaBridge','BroadcastOCR']:
            ent.append(plistlib.loads((root/name/'RegionCapture.entitlements').read_bytes())['com.apple.security.application-groups'])
            info=plistlib.loads((root/name/'Info.plist').read_bytes()); versions.append((info['CFBundleVersion'],info['CFBundleShortVersionString']))
        self.assertEqual(ent,[['$(REGION_CAPTURE_GROUP)']]*2)
        self.assertEqual(versions,[('110','0.9.11')]*2)
        app_ent=plistlib.loads((root/'LinguaBridge/RegionCapture.entitlements').read_bytes())
        self.assertEqual(app_ent['keychain-access-groups'],['$(AppIdentifierPrefix)com.linguabridge.ai.interpreter','$(AppIdentifierPrefix)com.linguabridge.ai.interpreter.shared'])
        kb_ent=plistlib.loads((root/'KeyboardExtension/KeyboardExtension.entitlements').read_bytes())
        self.assertEqual(kb_ent,{'com.apple.security.application-groups':['$(REGION_CAPTURE_GROUP)'],'keychain-access-groups':['$(AppIdentifierPrefix)com.linguabridge.ai.interpreter.shared']})
        kb_info=plistlib.loads((root/'KeyboardExtension/Info.plist').read_bytes())
        self.assertEqual((kb_info['CFBundleVersion'],kb_info['CFBundleShortVersionString']),('110','0.9.11'))
        self.assertEqual(kb_info['NSExtension']['NSExtensionPointIdentifier'],'com.apple.keyboard-service')
    def test_regression_plan_preserves_history(self):
        previous=json.loads((root/'Tests/stage13f-regression-plan.json').read_text())
        plan=json.loads((root/'Tests/stage14f-regression-plan.json').read_text())
        self.assertEqual(len(plan),135)
        self.assertEqual(list(plan)[:5],[f'run-stage14{x}-smoke' for x in 'abcde'])
        self.assertEqual(dict(list(plan.items())[5:]),previous)
        for command in plan.values():
            for path in command:
                if path.endswith(('.swift','.sh')): self.assertTrue((root/path).is_file(),path)
    def test_workflow_shards_and_build_gate(self):
        workflow=(root/'.github/workflows/build-ios.yml').read_text()
        import subprocess, sys
        matrix=json.loads(subprocess.check_output([sys.executable,str(root/'Scripts/regression-plan-matrix.py'),str(root/'Tests/stage16h-regression-plan.json')],text=True))
        start=matrix['offset']; count=matrix['limit'][0]
        self.assertIn('matrix: ${{ fromJSON(needs.regression-plan.outputs.matrix) }}',workflow)
        self.assertIn('--offset ${{ matrix.offset }} --limit ${{ matrix.limit }}',workflow)
        self.assertIn('needs: regression-plan',workflow)
        self.assertIn('matrix=$(python3 Scripts/regression-plan-matrix.py Tests/stage16h-regression-plan.json)',workflow)
        unified=json.loads((root/'Tests/stage16h-regression-plan.json').read_text())
        self.assertEqual([i for offset in start for i in range(offset,min(offset+count,len(unified)))],list(range(len(unified))))
        self.assertIn('needs: regression',workflow)
        self.assertIn('fail-fast: false',workflow)
        self.assertIn('--plan Tests/stage16h-regression-plan.json',workflow)
    def test_extension_reasons(self):
        manifest=plistlib.loads((root/'BroadcastOCR/PrivacyInfo.xcprivacy').read_bytes())
        self.assertIs(manifest['NSPrivacyTracking'],False)
        self.assertEqual({e['NSPrivacyAccessedAPIType']:e['NSPrivacyAccessedAPITypeReasons'] for e in manifest['NSPrivacyAccessedAPITypes']},
                         {'NSPrivacyAccessedAPICategorySystemBootTime':['35F9.1'],'NSPrivacyAccessedAPICategoryFileTimestamp':['C617.1'],'NSPrivacyAccessedAPICategoryUserDefaults':['CA92.1']})
        kb_manifest=plistlib.loads((root/'KeyboardExtension/PrivacyInfo.xcprivacy').read_bytes())
        self.assertIs(kb_manifest['NSPrivacyTracking'],False)
        self.assertEqual(kb_manifest['NSPrivacyCollectedDataTypes'],[])
        self.assertEqual({e['NSPrivacyAccessedAPIType']:e['NSPrivacyAccessedAPITypeReasons'] for e in kb_manifest['NSPrivacyAccessedAPITypes']},
                         {'NSPrivacyAccessedAPICategoryUserDefaults':['CA92.1']})


if __name__ == '__main__': unittest.main(verbosity=2)
