"""Build the native library for Flutter Android targets after make proto."""
import argparse
import os
from pathlib import Path
import platform
import subprocess

CLIENT = Path(__file__).resolve().parents[1] / 'client'
ARCHES = {
    'arm64-v8a': ('arm64', 'aarch64-linux-android'),
    'armeabi-v7a': ('arm', 'armv7a-linux-androideabi'),
    'x86_64': ('amd64', 'x86_64-linux-android'),
}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--ndk', type=Path, default=os.environ.get('ANDROID_NDK_HOME'))
    parser.add_argument('--abi', choices=ARCHES, action='append')
    args = parser.parse_args()
    if not args.ndk:
        parser.error('Provide --ndk or ANDROID_NDK_HOME')
    system = platform.system().lower()
    host = f'{system}-x86_64'
    clang = args.ndk.resolve() / 'toolchains/llvm/prebuilt' / host / 'bin/clang'
    if system == 'windows':
        clang = clang.with_suffix('.exe')
    if not clang.is_file():
        parser.error(f'Missing NDK compiler at {clang}')
    for abi in args.abi or ARCHES:
        arch, triple = ARCHES[abi]
        target = CLIENT / 'android/app/src/main/jniLibs' / abi / 'libnoct_utls.so'
        target.parent.mkdir(parents=True, exist_ok=True)
        (target.parent / 'libnoct.so').unlink(missing_ok=True)
        env = dict(os.environ, GOOS='android', GOARCH=arch, CGO_ENABLED='1',
                   CC=f'"{clang.as_posix()}" --target={triple}24')
        if arch == 'arm':
            env['GOARM'] = '7'
        subprocess.run(['go', 'build', '-trimpath', '-buildmode=c-shared',
                        '-o', target, '.'], env=env, check=True,
                       cwd=CLIENT / 'native/utls_bridge')


if __name__ == '__main__':
    main()
