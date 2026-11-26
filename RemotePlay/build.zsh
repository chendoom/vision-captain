#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Chendoom
# Builds chiaki-ng's core and Vision Captain's bridge over it into
# Core/Binaries/VCRemotePlay.xcframework, for the Mac, the Vision Pro and its
# simulator. The first run takes several minutes; after that the finished
# framework is copied from a cache keyed by everything it is built from, so
# every worktree shares one build.
#
# The core is built from a copy in the cache, with RemotePlay/patches put on
# the copy. The submodule's own files are never changed, so a build that is
# stopped leaves nothing behind in it, and two builds can't collide.
#
# The licence texts of everything in the framework go with it, in
# VCRemotePlay.xcframework/Licences, and into Core/Notices/Licences, which the
# RemotePlayNotices target puts in both apps (see the end of this file).
#
# Usage: RemotePlay/build.zsh [--force]
# Needs: brew install cmake ninja pkgconf, and python3
# VC_REMOTE_PLAY_CACHE names another folder for the cache, for a build from
# nothing. The default is ~/Library/Caches/vision-captain-remote-play.
set -e
setopt pipefail
here=${0:A:h}
repo=${here:h}
out=$repo/Core/Binaries/VCRemotePlay.xcframework
notices=$repo/Core/Notices/Licences
cache=${VC_REMOTE_PLAY_CACHE:-$HOME/Library/Caches/vision-captain-remote-play}
# build-deps.py reads the same variable.
mkdir -p $cache
# The path with no symbolic links in it: copying the core refuses to write
# through one, and a temporary folder is usually under one (/var, /tmp).
cache=${cache:A}
export VC_REMOTE_PLAY_CACHE=$cache
slices=(macos-arm64 macos-x86_64 xros-arm64 xrsimulator-arm64)
minimum=26.0

for tool in cmake ninja pkg-config python3; do
  command -v $tool >/dev/null || { print -u2 "Missing build tool: $tool (brew install cmake ninja pkgconf)"; exit 1 }
done
if [[ ! -e $here/chiaki-ng-core/CMakeLists.txt ]]; then
  git -C $repo submodule update --init RemotePlay/chiaki-ng-core
fi

# Everything the framework is built from: the core's commit and any local
# change to it, the bridge, the build files and the compiler.
key=$( {
  git -C $here/chiaki-ng-core rev-parse HEAD
  git -C $here/chiaki-ng-core status --porcelain
  git -C $here/chiaki-ng-core diff
  cat $here/CMakeLists.txt $here/build.zsh $here/build-deps.py
  cat $here/patches/*.patch(N)
  find $here/bridge -type f | LC_ALL=C sort | while read -r file; do print -r -- $file:t; cat $file; done
  xcrun clang --version
  for sdk in macosx xros xrsimulator; do xcrun --sdk $sdk --show-sdk-version; done
} | shasum -a 256 | cut -c1-16 )
built=$cache/frameworks/$key/VCRemotePlay.xcframework

if [[ $1 == --force ]]; then rm -rf $cache/frameworks/$key $cache/core/$key; fi
if [[ ! -d $built ]]; then
  # One build of a key at a time, on this Mac. A second one waits, then finds
  # the framework made.
  mkdir -p $cache/core
  zmodload zsh/system
  : >> $cache/core/$key.lock
  zsystem flock -t 7200 $cache/core/$key.lock
fi
if [[ ! -d $built ]]; then
  work=$cache/core/$key
  mkdir -p $work
  # The core as it stands in the submodule, local changes included, copied
  # afresh each time, with our patches put on the copy.
  coresrc=$work/source
  rm -rf $coresrc
  mkdir -p $coresrc
  ( cd $here/chiaki-ng-core
    git ls-files -z --cached --others --exclude-standard | while IFS= read -r -d '' file; do
      if [[ -e $file || -L $file ]]; then print -rN -- $file; fi
    done | cpio -0 -pdm --quiet $coresrc )
  patches=($here/patches/*.patch(N))
  for patch in $patches; do
    patch -p1 --quiet -d $coresrc < $patch \
      || { print -u2 "RemotePlay/patches/$patch:t doesn't go on to the core"; exit 1 }
  done
  for slice in $slices; do
    print "== Remote Play: $slice"
    prefix=$(python3 $here/build-deps.py $slice | tail -1)
    platform=()
    case $slice in
      macos-x86_64) platform=(-DCMAKE_SYSTEM_PROCESSOR=x86_64) ;;
      xros-*) platform=(-DCMAKE_SYSTEM_NAME=visionOS -DCMAKE_OSX_SYSROOT=xros) ;;
      xrsimulator-*) platform=(-DCMAKE_SYSTEM_NAME=visionOS -DCMAKE_OSX_SYSROOT=xrsimulator) ;;
    esac
    if [[ $slice != macos-* ]]; then
      platform+=(-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH
        -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH)
    fi
    PKG_CONFIG_PATH=$prefix/lib/pkgconfig PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig \
      cmake -S $here -B $work/$slice -G Ninja \
      -DVC_CORE_SOURCE_DIR=$coresrc \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_OSX_ARCHITECTURES=${slice#*-} \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=$minimum \
      -DCMAKE_PREFIX_PATH=$prefix \
      -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
      -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF \
      -DOPENSSL_ROOT_DIR=$prefix -DOPENSSL_USE_STATIC_LIBS=ON \
      -DCURL_DIR=$prefix/lib/cmake/CURL \
      -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      $platform > $work/$slice.log 2>&1 || { tail -40 $work/$slice.log >&2; exit 1 }
    cmake --build $work/$slice --target VCRemotePlayBridge --parallel >> $work/$slice.log 2>&1 \
      || { grep -B2 -A30 -m3 "error" $work/$slice.log >&2; tail -20 $work/$slice.log >&2; exit 1 }
    # One archive per slice: the bridge, the core and the libraries under it.
    mkdir -p $work/merged/$slice
    xcrun libtool -static -no_warning_for_no_symbols -o $work/merged/$slice/libVCRemotePlay.a \
      $work/$slice/**/*.a(.) \
      $prefix/lib/libcurl.a $prefix/lib/libssl.a $prefix/lib/libcrypto.a $prefix/lib/libnghttp2.a $prefix/lib/libopus.a \
      2>> $work/$slice.log
  done
  # The licence texts of what is in the framework: the libraries build-deps.py
  # built (the same for every slice), the core, the libraries the core carries
  # in its own source, and our patches to the core, which are the notice that
  # it is modified.
  licences=$work/licences
  rm -rf $licences
  mkdir -p $licences/chiaki-ng-core/patches
  cp -R $prefix/share/licenses/ $licences/
  cp $coresrc/LICENSE $licences/chiaki-ng-core/LICENSE
  for file in $coresrc/src/lib/*/(LICENSE|License|COPYING)*(.N); do
    mkdir -p $licences/chiaki-ng-core/lib/$file:h:t
    cp $file $licences/chiaki-ng-core/lib/$file:h:t/
  done
  # The core's own list of those libraries, and, for one that has no licence
  # file, the notice at the head of its header.
  cp $coresrc/src/lib/README.md $licences/chiaki-ng-core/lib/README.md
  for folder in $coresrc/src/lib/*(/); do
    [[ -d $licences/chiaki-ng-core/lib/$folder:t ]] && continue
    for header in $folder/*.h(.N[1]); do
      mkdir -p $licences/chiaki-ng-core/lib/$folder:t
      sed -n '1,/\*\//p' $header > $licences/chiaki-ng-core/lib/$folder:t/NOTICE-from-$header:t.txt
    done
  done
  {
    print "chiaki-ng-core, commit $(git -C $here/chiaki-ng-core rev-parse HEAD)"
    print "https://github.com/chiaki-ng/chiaki-ng-core"
    print
    if (( $#patches )); then
      print "Modified by Vision Captain. This build is not the core as its authors"
      print "published it: the patches in the folder beside this file were put on"
      print "it before it was built."
      for patch in $patches; do print "  patches/$patch:t"; cp $patch $licences/chiaki-ng-core/patches/; done
    else
      print "Built as its authors published it, with no changes."
    fi
  } > $licences/chiaki-ng-core/MODIFIED.txt
  mkdir -p $work/merged/macos
  xcrun lipo -create $work/merged/macos-arm64/libVCRemotePlay.a $work/merged/macos-x86_64/libVCRemotePlay.a \
    -output $work/merged/macos/libVCRemotePlay.a
  staging=$cache/frameworks/$key.partial-$$
  rm -rf $staging
  mkdir -p $staging
  xcodebuild -create-xcframework \
    -library $work/merged/macos/libVCRemotePlay.a -headers $here/bridge/include \
    -library $work/merged/xros-arm64/libVCRemotePlay.a -headers $here/bridge/include \
    -library $work/merged/xrsimulator-arm64/libVCRemotePlay.a -headers $here/bridge/include \
    -output $staging/VCRemotePlay.xcframework > /dev/null
  cp -R $licences $staging/VCRemotePlay.xcframework/Licences
  mkdir -p $cache/frameworks
  rm -rf $cache/frameworks/$key
  mv $staging $cache/frameworks/$key
  rm -rf $work/macos-* $work/xros-* $work/xrsimulator-* $work/merged $work/source
fi

if [[ ! -d $out || "$(cat $out/.key 2>/dev/null)" != $key ]]; then
  rm -rf $out
  mkdir -p $out:h
  cp -R $built $out
  print -r -- $key > $out/.key
fi

# The notices that go inside both apps. Core/Package.swift's RemotePlayNotices
# target copies Core/Notices/Licences whole into its resource bundle
# (VisionHDMICore_RemotePlayNotices.bundle in each app): the third-party
# texts from the framework, and Vision Captain's own licence and notices.
fresh=$out:h/Notices.partial-$$
rm -rf $fresh
mkdir -p $fresh
cp -R $out/Licences $fresh/ThirdParty
for file in LICENSE LICENSING.md docs/third-party.md docs/licences/Apache-2.0.txt; do
  if [[ -e $repo/$file ]]; then cp $repo/$file $fresh/$file:t; fi
done
if ! diff -rq $fresh $notices > /dev/null 2>&1; then
  rm -rf $notices
  mv $fresh $notices
else
  rm -rf $fresh
fi
print "Remote Play framework: $out ($key)"
