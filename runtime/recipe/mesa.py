#!/usr/bin/env python3
"""Mesa's Zink (OpenGL on Vulkan) as a Windows x64 opengl32.dll, for games that
need desktop OpenGL above Apple's 4.1 (Wine's opengl32 maps to CGL). Zink runs on
winevulkan, and that on MoltenVK.

Only Zink is built: no llvmpipe, so no LLVM inside and the modules are MIT-licensed.
Output in <workspace>/mesa-install/bin: opengl32.dll, libgallium_wgl.dll and libz-1.dll,
and MoltenVK 1.4.2 in <workspace>/moltenvk-1.4.2 (Mesa 25.1's Zink needs Vulkan 1.3
features MoltenVK 1.2.9 lacks; runtime/assemble.py ships it instead of 1.2.9).

Patched (runtime/patches/mesa-zink-moltenvk-wine.patch): Zink's MoltenVK workarounds are
compiled only into macOS builds (MVK_VERSION), and Wine hides VK_MVK_moltenvk, so the patch
turns them on; the PBO upload shader gets a typed output; two samplers named `sampler`
are renamed, a reserved word in Metal's shading language.

  runtime/recipe/mesa.py --workspace work/runtime/phase-2 --toolchains work/runtime/toolchains [--jobs N]
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

REPOSITORY = 'https://gitlab.freedesktop.org/mesa/mesa.git'
TAG = 'mesa-25.1.9'  # 25.2+ needs robustness2 nullDescriptor, which MoltenVK lacks
COMMIT = '4a433b82f7c88ebecda1af6b1da69440b2a6ceb4'
# The Python modules Mesa's generators need, beside meson; in a venv of their own so the
# runtime's pinned toolchain venv stays as it is.
PATCH = ('mesa-zink-moltenvk-wine.patch', 'ae1fde9dad729c7d4c29e0a02358b76c7cd2892b46384803a4fe7043a90c2e85')
PATCH_MARKER = ('src/gallium/drivers/zink/zink_resource.c', 'Riftway spike: MoltenVK through winevulkan')
MOLTENVK = ('https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-macos.tar',
            'MoltenVK-1.4.2-macos.tar', 'f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e')
ROOT = Path(__file__).resolve().parents[2]
PYTHON_MODULES = ['meson==1.9.1', 'mako==1.3.10', 'PyYAML==6.0.3', 'packaging==25.0', 'ninja==1.13.0']

CROSS = """[binaries]
c = 'x86_64-w64-mingw32-clang'
cpp = 'x86_64-w64-mingw32-clang++'
ar = 'x86_64-w64-mingw32-ar'
strip = 'x86_64-w64-mingw32-strip'
windres = 'x86_64-w64-mingw32-windres'

[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'

[built-in options]
c_link_args = ['-static']
cpp_link_args = ['-static']
"""

OPTIONS = [
    '-Dplatforms=windows', '-Dgallium-drivers=zink', '-Dvulkan-drivers=', '-Dllvm=disabled',
    '-Dopengl=true', '-Dgles1=disabled', '-Dgles2=disabled', '-Degl=disabled', '-Dglx=disabled',
    '-Dgbm=disabled', '-Dgallium-va=disabled',
    '-Dgallium-rusticl=false', '-Dmicrosoft-clc=disabled', '-Dspirv-to-dxil=false',
    '-Dgallium-d3d12-video=disabled', '-Dgallium-d3d12-graphics=disabled', '-Dvideo-codecs=',
    '-Dzstd=disabled', '-Dzlib=enabled', '-Dexpat=disabled', '-Dxmlconfig=disabled',
    '-Dvalgrind=disabled', '-Dlibunwind=disabled', '-Dlmsensors=disabled', '-Dbuild-tests=false',
    '-Dhtml-docs=disabled', '-Dperfetto=false', '-Dteflon=false', '-Dshader-cache=disabled',
    '-Dmesa-clc=auto',
]


def run(*args, **kwargs):
    print('+', ' '.join(str(a) for a in args), flush=True)
    return subprocess.run([str(a) for a in args], check=True, **kwargs)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build(work, tools, jobs):
    source, builddir, install, venv = (work / 'mesa-source', work / 'mesa-build', work / 'mesa-install',
                                       work / 'mesa-venv')
    if not source.exists():
        run('git', 'clone', '--depth', '1', '--branch', TAG, REPOSITORY, source)
    head = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
    if head != COMMIT:
        raise SystemExit(f'Mesa source is at {head}, not {TAG} ({COMMIT})')
    patch = ROOT / 'runtime/patches' / PATCH[0]
    if sha(patch) != PATCH[1]:
        raise SystemExit(f'{PATCH[0]} changed; update its hash in runtime/recipe/mesa.py')
    if PATCH_MARKER[1] not in (source / PATCH_MARKER[0]).read_text():
        run('git', '-C', source, 'apply', patch)
    if not (venv / 'bin/meson').exists():
        run(tools / 'python/bin/python3', '-m', 'venv', venv)
        run(venv / 'bin/pip', 'install', '--quiet', *PYTHON_MODULES)
    cross = work / 'mesa-cross-win64.txt'
    cross.write_text(CROSS)

    env = os.environ.copy()
    env.pop('DESTDIR', None)
    env['PATH'] = ':'.join([str(venv / 'bin'), str(tools / 'llvm-mingw-20251216-ucrt-macos-universal/bin'),
                            str(tools / 'bison/bin'), '/usr/bin', '/bin', '/usr/sbin', '/sbin'])
    setup = [venv / 'bin/meson', 'setup', builddir, source, '--cross-file', cross, '--buildtype=release',
             '-Db_ndebug=true', '--prefix', install, '--strip', '--wrap-mode=default', *OPTIONS]
    if (builddir / 'meson-private/coredata.dat').exists():
        setup.append('--reconfigure')
    run(*setup, env=env)
    run(venv / 'bin/meson', 'compile', '-C', builddir, '-j', jobs, env=env)
    shutil.rmtree(install, ignore_errors=True)
    run(venv / 'bin/meson', 'install', '-C', builddir, '--no-rebuild', env=env)
    files = {str(p.relative_to(install)): sha(p) for p in sorted(install.rglob('*.dll'))}
    url, name, expected = MOLTENVK
    tar = work / 'downloads' / name
    if not tar.exists():
        tar.parent.mkdir(parents=True, exist_ok=True)
        part = Path(str(tar) + '.part')
        run('/usr/bin/curl', '-fL', '--proto', '=https', '--proto-redir', '=https', '--retry', '2', '-o', part, url)
        part.rename(tar)
    if sha(tar) != expected:
        raise SystemExit(f'Hash mismatch for {name}; delete it and retry')
    mvk = work / 'moltenvk-1.4.2'
    shutil.rmtree(mvk, ignore_errors=True)
    mvk.mkdir()
    run('/usr/bin/tar', '-xf', tar, '-C', mvk, 'MoltenVK/LICENSE', 'MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib')
    files['libMoltenVK.dylib'] = sha(mvk / 'MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib')
    (work / 'mesa-build-proof.json').write_text(json.dumps({
        'recipe': 'runtime/recipe/mesa.py', 'repository': REPOSITORY, 'tag': TAG, 'commit': COMMIT,
        'options': OPTIONS, 'patch': {PATCH[0]: PATCH[1]}, 'moltenvk': {'url': url, 'sha256': expected},
        'files': files}, indent=2) + '\n')
    print('Mesa (Zink) build complete', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--workspace', type=Path, required=True)
    parser.add_argument('--toolchains', type=Path, required=True)
    parser.add_argument('--jobs', type=int, choices=range(1, 33), default=8)
    args = parser.parse_args()
    build(args.workspace.resolve(), args.toolchains.resolve(), str(args.jobs))
