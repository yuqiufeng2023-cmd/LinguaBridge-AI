#!/usr/bin/env python3
"""Check unsigned IPA structure, isolation and equality to the reviewed built app."""
import argparse
import hashlib
import posixpath
import unicodedata
import pathlib
import plistlib
import stat
import struct
import zipfile

ROOT = 'Payload/LinguaBridge.app/'
EXT = ROOT + 'PlugIns/BroadcastOCR.appex/'
KB_EXT = ROOT + 'PlugIns/KeyboardExtension.appex/'
SAFARI_EXT = ROOT + 'PlugIns/SafariExtension.appex/'
EXTENSIONS = (EXT, KB_EXT, SAFARI_EXT)
MACH_MAGICS = {b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xce\xfa\xed\xfe',
               b'\xfe\xed\xfa\xce', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca',
               b'\xca\xfe\xba\xbf', b'\xbf\xba\xfe\xca'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_exact(stream, n):
    data = stream.read(n)
    require(len(data) == n, 'truncated Mach-O')
    return data


def check_device_binary(stream, size, name, executable=False, dylib=False):
    # The reviewed iPhoneOS build uses thin little-endian ARM64 Mach-O.
    # A simulator ARM64 slice alone is NOT sufficient: LC_BUILD_VERSION must be iOS (2).
    header = read_exact(stream, 32)
    magic, cpu, _, kind, count, commands_size, _, _ = struct.unpack('<8I', header)
    require(magic == 0xfeedfacf and cpu == 0x0100000c, f'{name}: not thin ARM64 Mach-O')
    require(not executable or kind == 2, f'{name}: not executable')
    require(not dylib or kind == 6, f'{name}: not a dynamic library')
    require(0 < count <= 65536 and 8*count <= commands_size <= min(size-32, 16*1024*1024), f'{name}: invalid load-command size')
    commands = read_exact(stream, commands_size)
    at, platforms, signatures = 0, [], []
    text_found = False
    dependencies, rpaths = [], []
    for _ in range(count):
        require(at+8 <= len(commands), f'{name}: invalid command header')
        cmd, length = struct.unpack_from('<2I', commands, at)
        require(length >= 8 and length % 8 == 0 and at+length <= len(commands), f'{name}: invalid command length')
        if cmd == 0x32:  # LC_BUILD_VERSION
            require(length >= 24, f'{name}: truncated platform command')
            platform, minimum, _, tools = struct.unpack_from('<4I', commands, at+8)
            require(length == 24+8*tools, f'{name}: malformed platform tools')
            require(not executable or minimum == 0x120000, f'{name}: wrong Mach-O minimum OS')
            platforms.append(platform)
        elif cmd == 0x19:  # LC_SEGMENT_64: simulator linkers may inject entitlements into Mach-O sections.
            require(length >= 72, f'{name}: truncated segment')
            sections = struct.unpack_from('<I', commands, at+64)[0]
            require(72+80*sections == length, f'{name}: malformed segment sections')
            _, _, segname, vmaddr, vmsize, fileoff, filesize, _, initprot, _, _ = struct.unpack_from('<2I16s4Q4I', commands, at)
            require(fileoff <= size and filesize <= size-fileoff and filesize <= vmsize, f'{name}: segment outside file')
            for i in range(sections):
                section, section_seg, addr, secsize, offset, _, reloff, nreloc, flags, *_ = struct.unpack_from('<16s16s2Q8I', commands, at+72+80*i)
                section = section.split(b'\0', 1)[0]
                require(section_seg == segname and vmaddr <= addr <= vmaddr+vmsize and secsize <= vmaddr+vmsize-addr, f'{name}: section outside virtual segment')
                if secsize and (flags & 0xff) not in (1, 0xc, 0x12):  # zero-fill sections occupy no file bytes
                    require(fileoff <= offset <= fileoff+filesize and secsize <= fileoff+filesize-offset, f'{name}: section outside file segment')
                    if segname.rstrip(b'\0') == b'__TEXT' and section == b'__text' and initprot & 4:
                        require(offset >= 32+commands_size, f'{name}: code overlaps load commands')
                        text_found = True
                require(not nreloc or reloff <= size and nreloc*8 <= size-reloff, f'{name}: relocations outside file')
                require(section not in (b'__entitlements', b'__ents_der'), f'{name}: embedded simulator signing entitlements')
        elif cmd in (0xc, 0x80000018, 0x8000001f, 0x20, 0x80000023, 0x8000001c):
            # Load/re-export/weak/upward/lazy dylib and LC_RPATH.
            minimum_length = 12 if cmd == 0x8000001c else 24
            require(length >= minimum_length, f'{name}: truncated dylib/rpath')
            start = struct.unpack_from('<I', commands, at+8)[0]
            require(minimum_length <= start < length, f'{name}: invalid dylib/rpath string')
            value = commands[at+start:at+length]
            require(b'\0' in value, f'{name}: unterminated dylib/rpath')
            value = value.split(b'\0', 1)[0].decode('utf-8')
            require(value, f'{name}: empty dylib/rpath')
            (rpaths if cmd == 0x8000001c else dependencies).append(value)
        elif cmd == 0x1d:  # LC_CODE_SIGNATURE; linker ad-hoc signature is permitted, entitlements are not.
            require(length == 16, f'{name}: malformed signature command')
            signatures.append(struct.unpack_from('<2I', commands, at+8))
        at += length
    require(at == len(commands) and platforms == [2], f'{name}: platform is not exclusively iPhoneOS')
    require(text_found, f'{name}: missing file-backed executable code')
    require(len(signatures) <= 1, f'{name}: multiple signatures')
    for offset, length in signatures:
        require(12 <= length <= 16*1024*1024 and offset >= 32+commands_size and offset+length <= size, f'{name}: invalid signature range')
        stream.seek(offset)
        sig = read_exact(stream, length)
        magic, blob_size, entries = struct.unpack_from('>3I', sig)
        require(magic == 0xfade0cc0 and 0 < entries <= 64 and 12+8*entries <= blob_size <= length, f'{name}: invalid signature superblob')
        slots, ranges = set(), []
        for i in range(entries):
            slot, pos = struct.unpack_from('>2I', sig, 12+8*i)
            require(12+8*entries <= pos <= blob_size-8, f'{name}: invalid signature blob')
            blob_magic, blob_length = struct.unpack_from('>2I', sig, pos)
            require(8 <= blob_length <= blob_size-pos, f'{name}: invalid signature blob length')
            require(slot not in slots and all(pos+blob_length <= a or b <= pos for a,b in ranges), f'{name}: duplicate or overlapping signature blob')
            slots.add(slot); ranges.append((pos,pos+blob_length))
            if slot == 0 or 0x1000 <= slot <= 0x1005:
                require(blob_magic == 0xfade0c02 and blob_length >= 44, f'{name}: invalid CodeDirectory')
                require(struct.unpack_from('>I', sig, pos+12)[0] & 2, f'{name}: non-ad-hoc CodeDirectory')
            require(slot not in (5, 7) and blob_magic not in (0xfade7171, 0xfade7172), f'{name}: signed entitlements leaked into unsigned IPA')
            require((slot != 0x10000 and blob_magic != 0xfade0b01) or (slot == 0x10000 and blob_magic == 0xfade0b01 and blob_length == 8), f'{name}: certificate signature leaked into unsigned IPA')

        require(0 in slots, f'{name}: signature without primary CodeDirectory')

    return dependencies, rpaths, kind


def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024*1024), b''):
        h.update(chunk)
    return h.digest()


def compare_built_app(z, files, built_app):
    """Compare every regular file and its execution bits to the original build tree."""
    built_app = pathlib.Path(built_app)
    require(built_app.is_dir() and not built_app.is_symlink(), 'invalid built app directory')
    expected = {}
    for p in built_app.rglob('*'):
        mode = p.lstat().st_mode
        require(stat.S_ISDIR(mode) or stat.S_ISREG(mode), f'unsupported built app entry: {p}')
        if stat.S_ISREG(mode):
            expected[ROOT+p.relative_to(built_app).as_posix()] = p
    require(set(expected) == set(files), 'IPA and built app file inventory differ: '
            + str(sorted(set(expected)^set(files))[:10]))
    for name,p in expected.items():
        entry = files[name]
        require(p.stat().st_size == entry.file_size and
                (p.stat().st_mode & 0o111) == ((entry.external_attr >> 16) & 0o111),
                f'{name}: size or executable permissions differ from built app')
        with p.open('rb') as original, z.open(entry) as packed:
            require(digest(original) == digest(packed), f'{name}: bytes differ from built app')


def system_library(value):
    return value.startswith(('/System/Library/', '/usr/lib/'))


def verify_dependencies(binaries):
    for name,(deps,rpaths,_) in binaries.items():
        executable_dir = EXT.rstrip('/') if name.startswith(EXT) else KB_EXT.rstrip('/') if name.startswith(KB_EXT) else ROOT.rstrip('/')
        loader_dir = posixpath.dirname(name)
        main = executable_dir + ('/BroadcastOCR' if name.startswith(EXT) else '/KeyboardExtension' if name.startswith(KB_EXT) else '/LinguaBridge')
        def expand(path, loader):
            for token,base in (('@loader_path',loader),('@executable_path',executable_dir)):
                if path == token or path.startswith(token+'/'):
                    return posixpath.normpath(base+path[len(token):])
            return posixpath.normpath(path)
        # Main executable's rpaths may be inherited by a loaded library.
        search = [expand(p, loader_dir) for p in rpaths]
        search += [expand(p, executable_dir) for p in binaries[main][1]]
        for dep in deps:
            if dep.startswith('@rpath/'):
                candidates = [posixpath.normpath(p+'/'+dep[7:]) for p in search]
            else:
                candidates = [expand(dep, loader_dir)]
            require(any((p in binaries and binaries[p][2] == 6) or (system_library(p) and
                        (not dep.startswith('@rpath/') or
                         (p.startswith('/usr/lib/swift/') and posixpath.basename(p).startswith('libswift') and p.endswith('.dylib'))))
                        for p in candidates),
                    f'{name}: unresolved bundled dylib {dep}')


def validate(path, built_app=None, source_root=None):
    """Structural check alone is not inventory proof; CLI additionally requires built_app."""
    source_root = pathlib.Path(source_root or pathlib.Path(__file__).resolve().parents[1])
    with zipfile.ZipFile(path) as z:
        entries = z.infolist()
        names = [e.filename for e in entries]
        require(len(names) == len(set(names)) and z.testzip() is None, 'duplicate entries or invalid archive CRC')
        canonical = set()
        component_spellings = {}
        files = {}
        for e in entries:
            name = e.filename
            parts = name.rstrip('/').split('/')
            require(name == 'Payload/' or name.startswith(ROOT), f'unexpected archive entry: {name}')
            require(all(p not in ('', '.', '..') for p in parts) and '\\' not in name, f'unsafe archive entry: {name}')
            key = unicodedata.normalize('NFC', name.rstrip('/')).casefold()
            require(key not in canonical, f'colliding archive entry: {name}')
            canonical.add(key)
            for i in range(1,len(parts)+1):
                prefix = '/'.join(parts[:i])
                normalized = unicodedata.normalize('NFC', prefix).casefold()
                require(component_spellings.setdefault(normalized,prefix) == prefix, f'colliding archive path component: {name}')
            mode = e.external_attr >> 16
            require(stat.S_IFMT(mode) in (0, stat.S_IFDIR if e.is_dir() else stat.S_IFREG), f'unsupported archive file type: {name}')
            require(not any(p in ('_CodeSignature', 'embedded.mobileprovision', 'embedded.provisionprofile', 'CodeResources') or p.endswith(('.xctest', '.xctestrun', '.mobileprovision', '.provisionprofile', '.swift', '.a')) or p.startswith(('XCTest', 'libXCTest', 'XCUnit', 'XCUIAutomation', 'XCTAutomationSupport')) or p == 'Testing.framework' for p in parts), f'test or signing artifact leaked: {name}')
            require(all(not p.endswith('.appex') or '/'.join(parts[:i+1])+'/' in EXTENSIONS for i,p in enumerate(parts)), f'unexpected extension: {name}')
            if name.startswith(ROOT+'PlugIns/'):
                require(name == ROOT+'PlugIns/' or name.startswith(EXTENSIONS), f'unexpected PlugIns entry: {name}')
            if not e.is_dir():
                files[name] = e
        for name in names:
            parts = name.rstrip('/').split('/')
            require(not any('/'.join(parts[:i]) in files for i in range(1,len(parts))), f'file used as directory: {name}')
        required = set()
        for prefix, target, bid, kind in ((ROOT, 'LinguaBridge', 'com.linguabridge.ai.interpreter', 'APPL'), (EXT, 'BroadcastOCR', 'com.linguabridge.ai.interpreter.BroadcastOCR', 'XPC!'), (KB_EXT, 'KeyboardExtension', 'com.linguabridge.ai.interpreter.KeyboardExtension', 'XPC!')):
            info = plistlib.loads(z.read(prefix+'Info.plist'))
            expected = plistlib.loads((source_root/target/'Info.plist').read_bytes())
            require(info.get('CFBundleIdentifier') == bid and info.get('CFBundlePackageType') == kind, f'{bid}: wrong bundle')
            for key in ('CFBundleVersion','CFBundleShortVersionString'):
                require(info.get(key) == expected[key], f'{bid}: wrong {key}')
            require(info.get('MinimumOSVersion') == '18.0', f'{bid}: wrong minimum OS')
            require(info.get('RegionCaptureGroup') == 'group.com.linguabridge.ai.interpreter', f'{bid}: incorrect App Group')
            require(info.get('CFBundleSupportedPlatforms') == ['iPhoneOS'] and info.get('DTPlatformName') == 'iphoneos', f'{bid}: unexpected platform metadata')
            require(not info.get('LinguaBridgeExperimentalScreenBackground'), f'{bid}: experimental build leaked')
            for key in ('UIBackgroundModes','NSMicrophoneUsageDescription','NSSpeechRecognitionUsageDescription','NSCameraUsageDescription','NSPhotoLibraryUsageDescription','NSLocalNetworkUsageDescription','CFBundleURLTypes','NSAppTransportSecurity'):
                require(info.get(key) == expected.get(key), f'{bid}: changed {key}')
            require(info.get('CFBundleExecutable') == target, f'{bid}: incorrect executable name')
            required.add(prefix+target)
            require(plistlib.loads(z.read(prefix+'PrivacyInfo.xcprivacy')) == plistlib.loads((source_root/target/'PrivacyInfo.xcprivacy').read_bytes()), f'{bid}: privacy manifest differs')
            if prefix == EXT:
                extension = dict(expected['NSExtension'], NSExtensionPrincipalClass='BroadcastOCR.SampleHandler')
                require(info.get('NSExtension') == extension, 'extension metadata differs')
            if prefix == KB_EXT:
                extension = dict(expected['NSExtension'], NSExtensionPrincipalClass='KeyboardExtension.KeyboardViewController')
                require(info.get('NSExtension') == extension, 'keyboard extension metadata differs')
        for name in ('manifest.json', 'content.js', 'background.js', 'popup.html',
                     'popup.js', 'popup.css', 'icon.svg'):
            require(SAFARI_EXT+name in files
                    and z.read(SAFARI_EXT+name) == (source_root/'SafariExtension'/'Resources'/name).read_bytes(),
                    f'safari extension resource missing or differs: {name}')
        require(plistlib.loads(z.read(SAFARI_EXT+'PrivacyInfo.xcprivacy')) == plistlib.loads((source_root/'SafariExtension'/'PrivacyInfo.xcprivacy').read_bytes()), 'safari extension: privacy manifest differs')
        require(plistlib.loads(z.read(SAFARI_EXT+'Info.plist')).get('CFBundleIdentifier') == 'com.linguabridge.ai.interpreter.SafariExtension', 'safari extension: wrong bundle')
        require(z.read(ROOT+'ThirdPartyNotices.txt') == (source_root/'LinguaBridge/ThirdPartyNotices.txt').read_bytes(), 'notices differ')
        require(ROOT+'Assets.car' in files and files[ROOT+'Assets.car'].file_size > 0, 'compiled asset catalog missing or empty')
        # A framework may be statically linked by SwiftPM. Require any actually
        # bundled dynamic framework's executable and verify load dependencies,
        # rather than inventing a fixed VoiceActivityDetector.framework requirement.
        frameworks = { '/'.join(name.split('/')[:i+1])+'/' for name in names for i,p in enumerate(name.split('/')) if p.endswith('.framework') }
        for prefix in frameworks:
            info = plistlib.loads(z.read(prefix+'Info.plist'))
            exe = prefix.rstrip('/').split('/')[-1][:-len('.framework')]
            require(info.get('CFBundleExecutable') == exe and prefix+exe in files, f'{prefix}: missing framework executable')
            required.add(prefix+exe)
        binaries = {}
        executable_names = {ROOT+'LinguaBridge', EXT+'BroadcastOCR', KB_EXT+'KeyboardExtension'}
        for name,e in files.items():
            with z.open(e) as stream:
                first = stream.read(4)
                if first in MACH_MAGICS or name in required or name.endswith('.dylib'):
                    require(e.create_system == 3 and (e.external_attr >> 16) & 0o100, f'{name}: missing Unix execution permissions')
                    stream.seek(0)
                    binaries[name] = check_device_binary(stream, e.file_size, name, name in executable_names, name.endswith('.dylib') or name in required-executable_names)
        require(required <= binaries.keys(), 'host, extension or framework executable missing')
        verify_dependencies(binaries)
        if built_app is not None:
            compare_built_app(z, files, built_app)
    return len(binaries)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=pathlib.Path)
    parser.add_argument('--built-app', type=pathlib.Path, required=True, help='Original checked device build tree (not extracted IPA)')
    parser.add_argument('--source-root', type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    try:
        count = validate(args.ipa, args.built_app, args.source_root)
    except (OSError, ValueError, KeyError, TypeError, struct.error, zipfile.BadZipFile, plistlib.InvalidFileException) as exc:
        parser.exit(1, f'ERROR unsigned IPA validation: {exc}\n')
    print(f'PASS unsigned IPA structure/isolation and built-app file equality: {count} iPhoneOS ARM64 Mach-O files; no test bundles or signing entitlements. Not a cryptographic signature, executable correctness or re-sign/install verification.')


if __name__ == '__main__':
    main()
