"""Shared release/local build steps. Requires Flutter, Go, protoc and plugins."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from urllib.parse import urlparse, unquote

root = Path(__file__).resolve().parents[1]
client = root / 'client'
build = root / 'build'
build.mkdir(exist_ok=True)
native = client / 'native/utls_bridge'
target = sys.argv[1]
flutter = shutil.which('flutter') or 'flutter'
flags = ['--release']
if os.getenv('GITHUB_REF_TYPE') == 'tag':
    version = next(line.split()[1] for line in (client / 'pubspec.yaml').read_text().splitlines()
                   if line.startswith('version:'))
    if os.environ['GITHUB_REF_NAME'] != 'v' + version.split('+')[0]:
        raise SystemExit('Tag does not match pubspec.yaml')
    # Flutter uses the pubspec build number, including on workflow reruns.


def run(*args, cwd=root, **env):
    subprocess.run(args, cwd=cwd, env={**os.environ, **env}, check=True)


def ffi(name, mode='c-shared', **env):
    run('go', 'build', '-trimpath', '-buildmode=' + mode, '-o', build / name,
        '.', cwd=native, CGO_ENABLED='1', **env)


def app(name, *extra):
    run(flutter, 'build', name, *flags, *extra, cwd=client)


if target == 'prepare':
    for path in ('server/pkg/proto', 'client/lib/generated'):
        (root / path).mkdir(parents=True, exist_ok=True)
    pub = Path(os.environ.get('PUB_CACHE') or
               (Path(os.environ['LOCALAPPDATA']) / 'Pub/Cache' if os.name == 'nt'
                else Path.home() / '.pub-cache'))
    gopath = subprocess.check_output(['go', 'env', 'GOPATH'], text=True).strip()
    os.environ['PATH'] += os.pathsep + str(pub / 'bin') + os.pathsep + str(Path(gopath) / 'bin')
    protoc = ['protoc'] if shutil.which('protoc') else [sys.executable, '-m', 'grpc_tools.protoc']
    run(*protoc, '-Iproto', '--go_out=paths=source_relative:server/pkg/proto',
        '--dart_out=client/lib/generated', *sorted(str(p.relative_to(root)) for p in (root / 'proto').glob('*.proto')))
    run(flutter, 'pub', 'get', cwd=client)
elif target == 'android':
    ndk = os.environ.get('ANDROID_NDK_HOME') or str(Path(os.environ['ANDROID_HOME']) / 'ndk/28.2.13676358')
    run(sys.executable, 'scripts/build_android_core.py', '--ndk', ndk,
        '--abi', 'arm64-v8a', '--abi', 'armeabi-v7a')
    args = ['--target-platform=android-arm,android-arm64', '--obfuscate',
            '--split-debug-info=' + str(build / 'symbols')]
    app('apk', '--split-per-abi', *args)
    app('appbundle', *args)
elif target == 'web':
    run(sys.executable, 'scripts/build_web_core.py')
    app('web', '--no-web-resources-cdn', '--csp')
elif target == 'ios':
    sdk = subprocess.check_output(['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
    opts = f'-isysroot "{sdk}" -arch arm64 -miphoneos-version-min=15.0'
    ffi('libnoct_utls.a', 'c-archive', GOOS='ios', GOARCH='arm64', CC='clang',
        CGO_CFLAGS=opts, CGO_LDFLAGS=opts)
    headers = build / 'ios-headers'
    headers.mkdir(exist_ok=True)
    shutil.copy(build / 'libnoct_utls.h', headers)
    framework = build / 'NoctUtls.xcframework'
    if framework.exists():
        shutil.rmtree(framework)
    run('xcodebuild', '-create-xcframework', '-library', build / 'libnoct_utls.a',
        '-headers', headers, '-output', framework)
    app('ios', '--no-codesign')
elif target == 'macos':
    for arch, cpu in [('arm64', 'arm64'), ('amd64', 'x86_64')]:
        opts = f'-arch {cpu} -mmacosx-version-min=12.0'
        ffi(arch + '.dylib', GOARCH=arch, CC='clang', CGO_CFLAGS=opts, CGO_LDFLAGS=opts)
    lib = build / 'libnoct_utls.dylib'
    run('lipo', '-create', build / 'arm64.dylib', build / 'amd64.dylib', '-output', lib)
    # Reuse the pinned Opus C sources from pub, independent of host Homebrew.
    packages = json.loads((client / '.dart_tool/package_config.json').read_text())
    uri = next(p['rootUri'] for p in packages['packages'] if p['name'] == 'opus_flutter_android')
    source = Path(unquote(urlparse(uri).path)) / 'android/libopus'
    slices = []
    for cpu in ('arm64', 'x86_64'):
        out = build / ('opus-' + cpu)
        run('cmake', '-S', source, '-B', out, '-DCMAKE_POLICY_VERSION_MINIMUM=3.5',
            '-DCMAKE_BUILD_TYPE=Release', '-DBUILD_SHARED_LIBS=ON', '-DBUILD_TESTING=OFF',
            '-DCMAKE_SYSTEM_NAME=Darwin', '-DCMAKE_SYSTEM_PROCESSOR=' + cpu,
            '-DCMAKE_OSX_ARCHITECTURES=' + cpu, '-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0')
        run('cmake', '--build', out, '--target', 'opus', '--parallel', '3')
        slices.append(out / 'libopus.dylib')
    app('macos')
    bundle = client / 'build/macos/Build/Products/Release/noct.app'
    shutil.copy(lib, bundle / 'Contents/Frameworks')
    run('lipo', '-create', *slices, '-output', bundle / 'Contents/Frameworks/libopus.dylib')
    shutil.copy(source / 'COPYING', bundle / 'Contents/Resources/Opus-LICENSE')
    shutil.copy(client / 'assets/icons/calculator-512.png', bundle / 'Contents/Resources')
    run('codesign', '--force', '--deep', '--sign', '-', bundle)
elif target in ('linux', 'windows'):
    ffi('noct_utls.dll' if target == 'windows' else 'libnoct_utls.so')
    app(target)
else:
    raise SystemExit('Unknown target')
