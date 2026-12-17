#!/usr/bin/env python3
"""Build the LAN/Cloud/Camera components of Open Bamboo Networking for iPad and Android."""
import argparse
import os
from pathlib import Path
import subprocess
from android_ndk import ANDROID_API, ANDROID_SDKS, cmake_common_args, find_ndk, host_prebuilt_dir, is_android_sdk, space_free_root
ROOT = Path(__file__).resolve().parents[1]
SSL_COMMIT = '938b2b47eb2a7c2d12fd0f23aa14b560249883ca' # OpenSSL 3.5.10

def run(args, **kw):
    subprocess.run([str(x) for x in args], check=True, **kw)

def replace_function(source, signature, body):
    """Adapt only the pinned desktop implementation and fail on upstream drift."""
    marker = signature + "\n{"
    if source.count(marker) != 1:
        raise RuntimeError(f"Unexpected upstream function: {signature}")
    start = source.index(marker) + len(marker)
    end = source.index("\n}", start)
    return source[:start] + "\n    " + body + source[end:]


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--sdk', choices=['iphoneos','iphonesimulator','android-arm64','android-x86_64'], required=True)
    p.add_argument('--jobs', type=int, default=8)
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
    # Reuse the upstream LAN print helpers; omit Agent's desktop/cloud dispatch.
    code=(ROOT/'Vendor/OpenBambooNetworking/src/print_job.cpp').read_text()
    cut=code.index('\nnamespace obn {\n', code.index('} // namespace obn::print_job'))
    generated=ROOT/'Build/network-source'
    generated.mkdir(parents=True,exist_ok=True)
    # Configurable port keeps loopback tests unprivileged; production defaults to 990.
    code=code[:cut].replace('cfg.port     = p.use_ssl_for_ftp ? 990 : 21;', 'cfg.port     = bs_ftp_port;')
    (generated/'print_job_lan.cpp').write_text('extern thread_local int bs_ftp_port;\n'+code)
    # Let iOS background/disposal interrupt a blocked MJPEG read without freeing
    # the tunnel while its reader owns it. Upstream remains untouched.
    camera=(ROOT/'Vendor/OpenBambooNetworking/stubs/BambuSource.cpp').read_text()
    camera += "\nOBN_EXPORT void Bambu_CancelRead(void* handle) { auto* t=static_cast<Tunnel*>(handle); if(t && t->fd != obn::os::kInvalidSocket) ::shutdown(t->fd, SHUT_RDWR); }\n"
    camera=camera.replace('log_fmt(t->logger, t->log_ctx, "Bambu_Create: url=%.160s%s", path,\n            std::strlen(path) > 160 ? "..." : "");', 'log_fmt(t->logger, t->log_ctx, "Bambu_Create: camera requested (credentials omitted)");')
    camera=camera.replace('log_fmt(t->logger, t->log_ctx, "open_tutk: starting TUTK session url=%.160s", t->url.raw_url.c_str());', 'log_fmt(t->logger, t->log_ctx, "open_tutk: starting remote camera (credentials omitted)");')
    (generated/'BambuSourceIOS.cpp').write_text(camera)
    # Desktop loads BambuSource into a separate DSO. With one static iOS image,
    # its global log-forwarder re-enters the TLS registry's mutex on first use.
    source_log=(ROOT/'Vendor/OpenBambooNetworking/stubs/source_log.cpp').read_text()
    source_log=source_log.replace('    obn::log::set_forward(forward_emit, forward_threshold);', '    // The tablet shares the main logger; no cross-DSO forwarding.')
    # Desktop diagnostics contain identifiers, topics and URLs. Mobile UI
    # errors travel through the structured bridge, never the desktop log sink.
    source_log = replace_function(source_log, 'LogLevel current_log_level()', 'return LL_OFF;')
    (generated/'SourceLogIOS.cpp').write_text(source_log)
    log = (ROOT/'Vendor/OpenBambooNetworking/src/log.cpp').read_text()
    log = replace_function(log, 'Level threshold()', 'return LVL_OFF;')
    log = replace_function(log, 'void emit(Level lvl, const char* file, int line, const char* func, const char* fmt, ...)', 'return;')
    (generated/'MobileLog.cpp').write_text(log)
    # This app has no user-selectable verification bypass.
    tls = (ROOT/'Vendor/OpenBambooNetworking/src/lan_tls.cpp').read_text()
    tls = replace_function(tls, 'bool verify_enabled()', 'return true;')
    (generated/'MobileLanTls.cpp').write_text(tls)
    # On Linux/Android, VM profiler and GC signals interrupt poll() and
    # SO_RCVTIMEO/SO_SNDTIMEO socket syscalls with EINTR regardless of SA_RESTART.
    # Generate EINTR-safe copies without touching the upstream submodule.
    os_compat=(ROOT/'Vendor/OpenBambooNetworking/src/os_compat.cpp').read_text()
    os_poll_old=(
        '    pollfd pfd{};\n'
        '    pfd.fd = static_cast<int>(s);\n'
        '    pfd.events = events;\n'
        '    int rc = ::poll(&pfd, 1, timeout_ms);\n'
        '    if (rc > 0 && out_revents) *out_revents = pfd.revents;\n'
        '    return rc;'
    )
    os_poll_new=(
        '    pollfd pfd{};\n'
        '    pfd.fd = static_cast<int>(s);\n'
        '    pfd.events = events;\n'
        '    const bool has_deadline = timeout_ms > 0;\n'
        '    const auto deadline = has_deadline\n'
        '        ? std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms)\n'
        '        : std::chrono::steady_clock::time_point{};\n'
        '    for (;;) {\n'
        '        int wait_ms = timeout_ms;\n'
        '        if (has_deadline) {\n'
        '            const auto rem = std::chrono::duration_cast<std::chrono::milliseconds>(\n'
        '                deadline - std::chrono::steady_clock::now()).count();\n'
        '            if (rem <= 0) return 0;\n'
        '            wait_ms = static_cast<int>(rem);\n'
        '        }\n'
        '        int rc = ::poll(&pfd, 1, wait_ms);\n'
        '        if (rc < 0 && errno == EINTR) continue;\n'
        '        if (rc > 0 && out_revents) *out_revents = pfd.revents;\n'
        '        return rc;\n'
        '    }'
    )
    if '#include <cerrno>' not in os_compat or os_poll_old not in os_compat:
        raise RuntimeError('Unexpected upstream os_compat.cpp structure')
    os_compat=os_compat.replace('#include <cerrno>', '#include <cerrno>\n#include <chrono>', 1).replace(os_poll_old, os_poll_new, 1)
    (generated/'os_compat.cpp').write_text(os_compat)

    net_compat=(ROOT/'Vendor/OpenBambooNetworking/src/net_compat.cpp').read_text()
    net_poll_old=(
        '    pollfd pfd{};\n'
        '    pfd.fd      = fd;\n'
        '    pfd.events  = events;\n'
        '    pfd.revents = 0;\n'
        '    return ::poll(&pfd, 1, timeout_ms);'
    )
    net_poll_new=(
        '    pollfd pfd{};\n'
        '    pfd.fd      = fd;\n'
        '    pfd.events  = events;\n'
        '    pfd.revents = 0;\n'
        '    const bool has_deadline = timeout_ms > 0;\n'
        '    const auto deadline = has_deadline\n'
        '        ? std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms)\n'
        '        : std::chrono::steady_clock::time_point{};\n'
        '    for (;;) {\n'
        '        int wait_ms = timeout_ms;\n'
        '        if (has_deadline) {\n'
        '            const auto rem = std::chrono::duration_cast<std::chrono::milliseconds>(\n'
        '                deadline - std::chrono::steady_clock::now()).count();\n'
        '            if (rem <= 0) return 0;\n'
        '            wait_ms = static_cast<int>(rem);\n'
        '        }\n'
        '        int rc = ::poll(&pfd, 1, wait_ms);\n'
        '        if (rc < 0 && errno == EINTR) continue;\n'
        '        return rc;\n'
        '    }'
    )
    if '#include <atomic>' not in net_compat or net_poll_old not in net_compat:
        raise RuntimeError('Unexpected upstream net_compat.cpp structure')
    net_compat=net_compat.replace('#include <atomic>', '#include <atomic>\n#include <cerrno>\n#include <chrono>', 1).replace(net_poll_old, net_poll_new, 1)
    (generated/'net_compat.cpp').write_text(net_compat)

    tls_dial=(ROOT/'Vendor/OpenBambooNetworking/src/tls_dial.cpp').read_text()
    tls_connect_old='    if (SSL_connect(ssl) != 1) {\n        store_openssl_error("SSL_connect");'
    tls_connect_new=(
        '    const auto hs_deadline = std::chrono::steady_clock::now() +\n'
        '        std::chrono::milliseconds(timeout_ms > 0 ? timeout_ms : 30000);\n'
        '    int hs_rc = 0;\n'
        '    for (;;) {\n'
        '        ERR_clear_error();\n'
        '        hs_rc = SSL_connect(ssl);\n'
        '        if (hs_rc == 1) break;\n'
        '        const int err = SSL_get_error(ssl, hs_rc);\n'
        '        short ev = 0;\n'
        '        if (err == SSL_ERROR_WANT_READ) ev = obn::net::poll_event::in;\n'
        '        else if (err == SSL_ERROR_WANT_WRITE) ev = obn::net::poll_event::out;\n'
        '        else if (err == SSL_ERROR_SYSCALL && obn::os::last_socket_error() == EINTR) continue;\n'
        '        else break;\n'
        '        const auto now = std::chrono::steady_clock::now();\n'
        '        if (now >= hs_deadline) break;\n'
        '        const auto rem = std::chrono::duration_cast<std::chrono::milliseconds>(hs_deadline - now).count();\n'
        '        if (obn::os::poll_one(fd, ev, static_cast<int>(rem > 0 ? rem : 1)) <= 0) break;\n'
        '    }\n'
        '    if (hs_rc != 1) {\n'
        '        store_openssl_error("SSL_connect");'
    )
    if tls_connect_old not in tls_dial:
        raise RuntimeError('Unexpected upstream tls_dial.cpp structure')
    tls_dial=tls_dial.replace(tls_connect_old, tls_connect_new, 1)
    (generated/'tls_dial.cpp').write_text(tls_dial)

    # OpenSSL 3.x requires an empty thread-local error queue before SSL I/O;
    # otherwise a leftover error from data_ssl causes SSL_get_error() on ctrl_ssl
    # to report SSL_ERROR_SSL instead of SSL_ERROR_WANT_READ.
    ftps=(ROOT/'Vendor/OpenBambooNetworking/src/ftps.cpp').read_text()
    # A data connection can complete with a fresh TLS session. Require the
    # expected identity on both fresh and resumed sessions before any file I/O.
    ftps_patches=[
        ('    return data_ssl;', """    if (p.tls_verify_hostname.empty() ||
        SSL_get_verify_result(data_ssl) != X509_V_OK ||
        !verify_peer_cn(data_ssl, p.tls_verify_hostname, err)) {
        SSL_free(data_ssl);
        err = "FTPS data channel identity verification failed";
        return nullptr;
    }
    return data_ssl;"""),
        ('X509_CHECK_FLAG_ALWAYS_CHECK_SUBJECT,', 'X509_CHECK_FLAG_ALWAYS_CHECK_SUBJECT | X509_CHECK_FLAG_NO_WILDCARDS,'),
        ('        int r = op(ssl);', '        ERR_clear_error();\n        int r = op(ssl);'),
        ('        const int rc = SSL_shutdown(ssl);', '        ERR_clear_error();\n        const int rc = SSL_shutdown(ssl);'),
        ('        int r = SSL_write(ssl, p + off, static_cast<int>(len - off));', '        ERR_clear_error();\n        int r = SSL_write(ssl, p + off, static_cast<int>(len - off));'),
        ('        int r = SSL_read(ssl, buf, static_cast<int>(max_len));', '        ERR_clear_error();\n        int r = SSL_read(ssl, buf, static_cast<int>(max_len));'),
    ]
    for old, new in ftps_patches:
        if ftps.count(old) != 1:
            raise RuntimeError(f'Unexpected upstream ftps.cpp structure: missing {old!r}')
        ftps=ftps.replace(old, new, 1)
    (generated/'ftps.cpp').write_text(ftps)

    cmake=ROOT/'.tools/bin/cmake'
    env=dict(os.environ,PATH=str(ROOT/'.tools/bin')+os.pathsep+os.environ['PATH'])
    if android:
        common = cmake_common_args(ndk, a.sdk, prefix)
        run([cmake,'-S',ROOT/'Core/Networking','-B',base/'network',*common,f'-DOPENSSL_ROOT_DIR={prefix}'],env=env)
    else:
        sdk=subprocess.check_output(['xcrun','--sdk',a.sdk,'--show-sdk-path'],text=True).strip()
        run([cmake,'-S',ROOT/'Core/Networking','-B',base/'network','-G','Ninja','-DCMAKE_SYSTEM_NAME=iOS',f'-DCMAKE_OSX_SYSROOT={sdk}','-DCMAKE_OSX_ARCHITECTURES=arm64','-DCMAKE_OSX_DEPLOYMENT_TARGET=18.0','-DCMAKE_BUILD_TYPE=Release',f'-DCMAKE_PREFIX_PATH={prefix}',f'-DOPENSSL_ROOT_DIR={prefix}','-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY'],env=env)
    run([cmake,'--build',base/'network','--parallel',a.jobs],env=env)
if __name__=='__main__': main()
