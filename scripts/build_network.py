#!/usr/bin/env python3
"""Build pinned OpenSSL for printer FTPS and Android engine hashing."""
import argparse
import os
from pathlib import Path
import subprocess
if __package__:
    from .android_ndk import ANDROID_API, ANDROID_SDKS, clang_bin, find_ndk, host_prebuilt_dir, is_android_sdk, space_free_root
else:
    from android_ndk import ANDROID_API, ANDROID_SDKS, clang_bin, find_ndk, host_prebuilt_dir, is_android_sdk, space_free_root
ROOT = Path(__file__).resolve().parents[1]
SSL_COMMIT = '938b2b47eb2a7c2d12fd0f23aa14b560249883ca' # OpenSSL 3.5.10

def run(args, **kw):
    subprocess.run([str(x) for x in args], check=True, **kw)

def main():
    p = argparse.ArgumentParser()
    p.add_argument('--sdk', choices=['iphoneos','iphonesimulator','android-arm64','android-x86_64'], required=True)
    p.add_argument('--jobs', type=int, default=8)
    p.add_argument('--openssl-only', action='store_true')
    a = p.parse_args()
    android = is_android_sdk(a.sdk)
    ndk = find_ndk() if android else None
    src = ROOT/'Build/dependency-sources/OpenSSL'
    if not src.exists():
        run(['git','clone','--depth','1','--branch','openssl-3.5.10','https://github.com/openssl/openssl.git',src])
    actual = subprocess.check_output(['git','-C',str(src),'rev-parse','HEAD'],text=True).strip()
    if actual != SSL_COMMIT: raise RuntimeError('Unexpected OpenSSL source commit')
    base = ROOT/'Build'/a.sdk
    prefix = base/'prefix'
    build = base/'OpenSSL'
    build.mkdir(parents=True,exist_ok=True)
    if (build/'.installed').is_file() and (build/'.installed').read_text().strip() != SSL_COMMIT:
        raise RuntimeError('OpenSSL install does not match the pinned source')
    if not (build/'.installed').exists():
        sf_root = space_free_root(ROOT)
        sf_src = sf_root/'Build/dependency-sources/OpenSSL'
        sf_base = sf_root/'Build'/a.sdk
        sf_prefix = sf_base/'prefix'
        sf_build = sf_base/'OpenSSL'
        if android:
            spec = ANDROID_SDKS[a.sdk]
            ssl_env = dict(os.environ)
            ssl_env['ANDROID_NDK_ROOT'] = str(ndk)
            ssl_env['ANDROID_NDK_HOME'] = str(ndk)
            ssl_env['PATH'] = str(host_prebuilt_dir(ndk) / 'bin') + os.pathsep + ssl_env['PATH']
            run(['perl',sf_src/'Configure',spec['openssl_target'],f'-D__ANDROID_API__={ANDROID_API}','no-shared','no-tests','no-apps','no-module','no-legacy',f'--prefix={sf_prefix}','--libdir=lib'],cwd=sf_build,env=ssl_env)
            run(['make',f'-j{a.jobs}'],cwd=sf_build,env=ssl_env)
            run(['make','install_sw'],cwd=sf_build,env=ssl_env)
        else:
            target = 'iossimulator-arm64-xcrun' if a.sdk=='iphonesimulator' else 'ios64-xcrun'
            arch = 'arm64-apple-ios18.0' + ('-simulator' if a.sdk=='iphonesimulator' else '')
            run(['perl',sf_src/'Configure',target,'no-shared','no-tests','no-apps','no-module','no-legacy',f'--prefix={sf_prefix}','--libdir=lib',f'-target {arch}'],cwd=sf_build)
            run(['make',f'-j{a.jobs}'],cwd=sf_build)
            run(['make','install_sw'],cwd=sf_build)
        (build/'.installed').write_text(SSL_COMMIT)

    if a.openssl_only:
        return
    obj=base/'printer_tls.o'
    source=ROOT/'app/native/printer_tls.c'
    common=['-O2','-fPIC','-fvisibility=hidden','-Wall','-Wextra','-Werror','-I',prefix/'include','-c',source,'-o',obj]
    if android:
        run([clang_bin(ndk,a.sdk, cxx=False), *common])
    else:
        arch = 'arm64-apple-ios18.0' + ('-simulator' if a.sdk=='iphonesimulator' else '')
        run(['xcrun','--sdk',a.sdk,'clang','-target',arch,*common])
        out=ROOT/'app/ios/PrinterTLS'/a.sdk
        out.mkdir(exist_ok=True,parents=True)
        run(['xcrun','libtool','-static','-o',out/'libPrinterTLS.a',obj,
             prefix/'lib/libssl.a',prefix/'lib/libcrypto.a'])
        print(out/'libPrinterTLS.a')

if __name__ == '__main__':
    main()
