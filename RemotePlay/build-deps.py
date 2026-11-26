#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Chendoom
"""Builds the libraries chiaki-ng's core needs, as static libraries, for one slice.

Usage: build-deps.py <slice> [--prefix]

A slice is a platform and a processor: macos-arm64, macos-x86_64, xros-arm64 or
xrsimulator-arm64. The versions and SHA-256 sums are the ones chiaki-ng's own
Mac app pins (chiaki-ng-swift, Tools/Dependencies/sources.py). Everything lands
in a prefix under ~/Library/Caches/vision-captain-remote-play, keyed by this
file, the sources and the SDK, so every worktree shares one build. Set
VC_REMOTE_PLAY_CACHE to keep it somewhere else.
"""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

SOURCES = {
    "openssl": ("3.6.4", "https://github.com/openssl/openssl/releases/download/openssl-3.6.4/openssl-3.6.4.tar.gz",
                "9bffaa1ad1e07b354c21bd3324ec02fa15579f45a7d0494b3e74bc449b7333ef"),
    "nghttp2": ("1.70.0", "https://github.com/nghttp2/nghttp2/releases/download/v1.70.0/nghttp2-1.70.0.tar.xz",
                "e05cb1388eaca3830aded4ccf20044b6e1ac1a61411dcca11b0437c4285c8bc2"),
    "curl": ("8.22.0", "https://curl.se/download/curl-8.22.0.tar.bz2",
             "5d956a6a22b3c279f50c421ee5d3c9e9d660cb6f115dcf881b579e952130549c"),
    "opus": ("1.6.1", "https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz",
             "6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1"),
}
ORDER = ("openssl", "nghttp2", "curl", "opus")
MINIMUM = "26.0"
CROSS_SEARCH = [f"-DCMAKE_FIND_ROOT_PATH_MODE_{kind}=BOTH" for kind in ("PACKAGE", "LIBRARY", "INCLUDE")]
SLICES = {
    "macos-arm64": {"sdk": "macosx", "arch": "arm64", "triple": f"arm64-apple-macos{MINIMUM}",
                    "openssl": "darwin64-arm64-cc", "cmake": []},
    "macos-x86_64": {"sdk": "macosx", "arch": "x86_64", "triple": f"x86_64-apple-macos{MINIMUM}",
                     "openssl": "darwin64-x86_64-cc", "cmake": ["-DCMAKE_SYSTEM_PROCESSOR=x86_64"]},
    "xros-arm64": {"sdk": "xros", "arch": "arm64", "triple": f"arm64-apple-xros{MINIMUM}",
                   "openssl": "darwin64-arm64-cc",
                   "cmake": ["-DCMAKE_SYSTEM_NAME=visionOS", "-DCMAKE_OSX_SYSROOT=xros", *CROSS_SEARCH]},
    "xrsimulator-arm64": {"sdk": "xrsimulator", "arch": "arm64", "triple": f"arm64-apple-xros{MINIMUM}-simulator",
                          "openssl": "darwin64-arm64-cc",
                          "cmake": ["-DCMAKE_SYSTEM_NAME=visionOS", "-DCMAKE_OSX_SYSROOT=xrsimulator",
                                    *CROSS_SEARCH]},
}
EXCLUDED_PREFIXES = "/opt/homebrew;/usr/local;/opt/local"

arguments = sys.argv[1:]
if not arguments or arguments[0] not in SLICES or arguments[1:] not in ([], ["--prefix"]):
    raise SystemExit(f"usage: build-deps.py {'|'.join(SLICES)} [--prefix]")
SLICE_NAME = arguments[0]
SLICE = SLICES[SLICE_NAME]
CROSS = SLICE["sdk"] != "macosx"


def output(*command):
    return subprocess.check_output(command, text=True).strip()


SDK = output("xcrun", "--sdk", SLICE["sdk"], "--show-sdk-path")
TOOLCHAIN = {
    "sdk": output("xcrun", "--sdk", SLICE["sdk"], "--show-sdk-version"),
    "clang": output("xcrun", "clang", "--version"),
}
KEY = hashlib.sha256(Path(__file__).read_bytes() + json.dumps(SOURCES, sort_keys=True).encode()
                     + json.dumps(TOOLCHAIN, sort_keys=True).encode()).hexdigest()[:16]
CACHE = Path(os.environ.get("VC_REMOTE_PLAY_CACHE") or Path.home() / "Library/Caches/vision-captain-remote-play")
DOWNLOADS = CACHE / "downloads"
ROOT = CACHE / "deps" / f"{SLICE_NAME}-{KEY}"
PREFIX = ROOT / "prefix"
TARGET_FLAGS = f"-target {SLICE['triple']} -isysroot {SDK}"
ENV = {key: value for key, value in os.environ.items() if key in ("PATH", "HOME", "TMPDIR", "DEVELOPER_DIR")}
ENV.update(SDKROOT=SDK, LC_ALL="C", TZ="UTC",
           CC=output("xcrun", "--find", "clang"), CXX=output("xcrun", "--find", "clang++"),
           PKG_CONFIG_PATH=str(PREFIX / "lib/pkgconfig"), PKG_CONFIG_LIBDIR=str(PREFIX / "lib/pkgconfig"))
JOBS = str(os.cpu_count() or 4)


def digest_of(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fetch(name):
    _, url, digest = SOURCES[name]
    DOWNLOADS.mkdir(parents=True, exist_ok=True)
    archive = DOWNLOADS / url.rsplit("/", 1)[1]
    if archive.exists() and digest_of(archive) == digest:
        return archive
    partial = archive.with_suffix(archive.suffix + f".partial-{os.getpid()}")
    result = subprocess.run(["/usr/bin/curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3",
                             "--output", str(partial), url])
    if result.returncode or digest_of(partial) != digest:
        partial.unlink(missing_ok=True)
        raise SystemExit(f"No source for {name} matched SHA-256 {digest}")
    partial.replace(archive)
    return archive


def run(command, directory, log, env=ENV):
    with log.open("a") as out:
        out.write("\n" + repr(command) + "\n")
        out.flush()
        result = subprocess.run(command, cwd=directory, env=env, stdout=out, stderr=subprocess.STDOUT)
    if result.returncode:
        print("\n".join(log.read_text(errors="replace").splitlines()[-60:]), file=sys.stderr)
        raise SystemExit(f"Dependency build failed; see {log}")


def cmake(directory, log, *options):
    flags = f"-target {SLICE['triple']}"
    run(["cmake", "-S", str(directory), "-B", str(directory / "build"), "-G", "Ninja",
         f"-DCMAKE_INSTALL_PREFIX={PREFIX}", "-DCMAKE_INSTALL_LIBDIR=lib", f"-DCMAKE_PREFIX_PATH={PREFIX}",
         f"-DCMAKE_IGNORE_PREFIX_PATH={EXCLUDED_PREFIXES}", "-DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF",
         "-DCMAKE_FIND_USE_SYSTEM_PACKAGE_REGISTRY=OFF", "-DCMAKE_BUILD_TYPE=Release",
         f"-DCMAKE_OSX_ARCHITECTURES={SLICE['arch']}", f"-DCMAKE_OSX_DEPLOYMENT_TARGET={MINIMUM}",
         f"-DCMAKE_C_FLAGS={flags}", f"-DCMAKE_CXX_FLAGS={flags}",
         "-DBUILD_SHARED_LIBS=OFF", "-DCMAKE_POSITION_INDEPENDENT_CODE=ON", "-DBUILD_TESTING=OFF",
         "-DCMAKE_POLICY_VERSION_MINIMUM=3.5", *SLICE["cmake"], *options], directory, log)
    run(["cmake", "--build", "build", "--parallel", JOBS], directory, log)
    run(["cmake", "--install", "build"], directory, log)


def build(name):
    stamp = ROOT / f"{name}.complete"
    if stamp.exists():
        return
    version = SOURCES[name][0]
    directory = ROOT / f"{name}-{version}"
    if not directory.exists():
        subprocess.run(["tar", "-xf", str(fetch(name)), "-C", str(ROOT)], check=True)
    log = ROOT / f"{name}.log"
    print(f"Building {name} {version} for {SLICE_NAME}; log: {log}", flush=True)
    if name == "openssl":
        env = dict(ENV, CC=f"{ENV['CC']} {TARGET_FLAGS}")
        run(["./Configure", SLICE["openssl"], "no-shared", "no-tests", "no-module", "no-legacy", "no-apps",
             "no-async", "no-docs", f"--prefix={PREFIX}", "--libdir=lib"], directory, log, env)
        run(["make", "-j", JOBS, "build_libs"], directory, log, env)
        run(["make", "install_dev"], directory, log, env)
    elif name == "nghttp2":
        cmake(directory, log, "-DENABLE_LIB_ONLY=ON", "-DBUILD_STATIC_LIBS=ON", "-DENABLE_DOC=OFF")
    elif name == "opus":
        cmake(directory, log, "-DOPUS_BUILD_TESTING=OFF", "-DOPUS_BUILD_PROGRAMS=OFF",
              "-DOPUS_INSTALL_PKG_CONFIG_MODULE=ON", "-DOPUS_INSTALL_CMAKE_CONFIG_MODULE=ON")
    elif name == "curl":
        cmake(directory, log, "-DBUILD_STATIC_LIBS=ON", "-DBUILD_CURL_EXE=OFF", "-DBUILD_LIBCURL_DOCS=OFF",
              "-DBUILD_MISC_DOCS=OFF", "-DCURL_USE_OPENSSL=ON", f"-DOPENSSL_ROOT_DIR={PREFIX}",
              "-DOPENSSL_USE_STATIC_LIBS=ON", "-DUSE_APPLE_SECTRUST=ON", "-DCURL_CA_BUNDLE=none",
              "-DCURL_CA_PATH=none", "-DCURL_USE_LIBPSL=OFF", "-DCURL_USE_LIBSSH2=OFF", "-DCURL_USE_LIBSSH=OFF",
              "-DUSE_NGHTTP2=ON", "-DUSE_NGTCP2=OFF", "-DUSE_LIBIDN2=OFF", "-DCURL_BROTLI=OFF", "-DCURL_ZSTD=OFF",
              "-DCURL_ZLIB=OFF", "-DCURL_DISABLE_LDAP=ON", "-DCURL_DISABLE_LDAPS=ON")
    notices = PREFIX / "share/licenses" / name
    notices.mkdir(parents=True, exist_ok=True)
    for pattern in ("COPYING*", "LICENSE*", "COPYRIGHT*"):
        for notice in directory.glob(pattern):
            if notice.is_file():
                (notices / notice.name).write_bytes(notice.read_bytes())
    stamp.write_text(f"{SOURCES[name][1]}\nSHA-256: {SOURCES[name][2]}\n")


if arguments[1:] == ["--prefix"]:
    print(PREFIX)
else:
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / "build.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for dependency in ORDER:
            build(dependency)
    print(PREFIX)
