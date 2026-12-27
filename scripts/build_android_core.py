"""Build the native library for Flutter Android targets after make proto."""
import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

CLIENT = Path(__file__).resolve().parents[1] / 'client'
NATIVE = CLIENT / 'native/utls_bridge'
ARCHES = {
    'arm64-v8a': ('arm64', 'aarch64-linux-android'),
    'armeabi-v7a': ('arm', 'armv7a-linux-androideabi'),
    'x86_64': ('amd64', 'x86_64-linux-android'),
}


def arm64_modfile(work):
    # Android can hide /proc/self/auxv from a Go shared library. Kernel
    # version alone cannot tell whether an ARM translator implements MRS.
    # Keep HWCAP detection, but use baseline ARM64 on failure. Patch only a
    # disposable copy of the pinned dependency, never the shared module cache.
    module = json.loads(subprocess.check_output(
        ['go', 'mod', 'download', '-json', 'golang.org/x/sys'], cwd=NATIVE))
    source = Path(module['Dir'])
    cpu = Path('cpu/cpu_linux_arm64.go')
    original = (source / cpu).read_text(encoding='utf-8')
    probe = ('if linuxKernelCanEmulateCPUID() {\n'
             '\t\t\treadARM64Registers()\n'
             '\t\t} else {\n'
             '\t\t\treadLinuxProcCPUInfo()\n'
             '\t\t}')
    if module['Version'] != 'v0.51.0' or original.count(probe) != 1:
        raise RuntimeError('Review x/sys/cpu Android ARM64 fallback after dependency update')
    local = work / 'sys'
    shutil.copytree(source, local, copy_function=shutil.copyfile)
    (local / cpu).write_text(original.replace(probe, 'setMinimalFeatures()'), encoding='utf-8')
    mod = work / 'android.mod'
    shutil.copyfile(NATIVE / 'go.sum', mod.with_suffix('.sum'))
    # Go embeds replacement paths in shared objects. Keep host paths out.
    relative = Path(os.path.relpath(local, NATIVE)).as_posix()
    mod.write_text((NATIVE / 'go.mod').read_text(encoding='utf-8')
                   + '\nreplace golang.org/x/sys => ' + relative + '\n',
                   encoding='utf-8')
    return mod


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
    scratch = CLIENT.parent / 'build'
    scratch.mkdir(exist_ok=True)
    for abi in args.abi or ARCHES:
        arch, triple = ARCHES[abi]
        target = CLIENT / 'android/app/src/main/jniLibs' / abi / 'libnoct_utls.so'
        target.parent.mkdir(parents=True, exist_ok=True)
        (target.parent / 'libnoct.so').unlink(missing_ok=True)
        env = dict(os.environ, GOOS='android', GOARCH=arch, CGO_ENABLED='1',
                   CC=f'"{clang.as_posix()}" --target={triple}24')
        if arch == 'arm':
            env['GOARM'] = '7'
        with tempfile.TemporaryDirectory(dir=scratch) as work:
            flags = ['-modfile=' + str(arm64_modfile(Path(work)))] if arch == 'arm64' else []
            subprocess.run(['go', 'build', *flags, '-trimpath', '-buildmode=c-shared',
                            '-o', target, '.'], env=env, check=True, cwd=NATIVE)


if __name__ == '__main__':
    main()
