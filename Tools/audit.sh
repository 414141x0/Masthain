#!/bin/zsh
# Pure Embedded Swift audit & verification for Masthain:
# 1. Enforces ZERO Apple framework imports and ZERO unsafe code across all Masthain sources.
# 2. Compiles MasthainCore + MasthainUI in pure Embedded Swift (-strict-memory-safety -warnings-as-errors)
#    for BOTH macOS and iOS (arm64-apple-ios27.0, apple-a15).
# 3. Links and executes MasthainEmbeddedMain verifying live Mastodon connectivity + iPhone/macOS UI.
set -euo pipefail
setopt extendedglob

root=${0:A:h:h}
ws=${root:h}

TC_DEFAULT="${SWIFT_TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-DEVELOPMENT-SNAPSHOT-2026-08-21-a.xctoolchain/usr}"
if [[ -x "$TC_DEFAULT/bin/swiftc" ]]; then
    TC="$TC_DEFAULT"
else
    TC="$(dirname "$(dirname "$(which swiftc)")")"
fi
swiftc="$TC/bin/swiftc"
ld="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/ld"

print "=== 1. Auditing Masthain + NetTypes + ASN1 + CryptoCore + CryptoX509 + TLSTypes + TLSCore + TLS (zero Apple frameworks, zero curl, zero unsafe) ==="
crypto_embedded=(
    "$ws/swift-cryptography/Sources/CTimingSafe"
    "$ws/swift-cryptography/Sources/NetTypes"
    "$ws/swift-cryptography/Sources/ASN1"
    "$ws/swift-cryptography/Sources/CryptoCore"
    "$ws/swift-cryptography/Sources/CryptoX509"
    "$ws/swift-cryptography/Sources/CryptoCoreTests"
)
apple_imports='^\s*(public\s+|internal\s+|private\s+|fileprivate\s+|package\s+)?import\s+(Foundation|UIKit|AppKit|SwiftUI|CoreGraphics|QuartzCore|Metal|Accelerate|CoreText|CoreFoundation|AVFoundation|AVFAudio|Darwin|simd|Combine|Observation|CoreData|WebKit|Network|Dispatch|Security|CFNetwork|CryptoKit)\b'
if grep -rnE "$apple_imports" "$root/Sources" "${crypto_embedded[@]}" "$ws/swift-tls/Sources"; then
    print "ERROR: Found forbidden Apple framework import!"
    exit 1
fi
print "Zero Apple framework imports: OK"

if sed 's,//.*,,' "$root"/Sources/**/*.(swift|h|c)(N) "$ws"/swift-cryptography/Sources/{CTimingSafe,NetTypes,ASN1,CryptoCore,CryptoX509,CryptoCoreTests}/**/*.(swift|h|c)(N) "$ws"/swift-tls/Sources/**/*.(swift|h|c)(N) | grep -nE '/usr/bin/curl'; then
    print "ERROR: Found forbidden /usr/bin/curl invocation in code!"
    exit 1
fi
print "Zero /usr/bin/curl invocations: OK"

if sed 's,//.*,,' "$root"/Sources/**/*.swift "$ws"/swift-cryptography/Sources/{NetTypes,ASN1,CryptoCore,CryptoX509,CryptoCoreTests}/**/*.swift "$ws"/swift-tls/Sources/**/*.swift | grep -nE '(^|[^a-zA-Z])(unsafe|@safe|@unchecked)([^a-zA-Z]|$)|Unsafe[A-Z][a-zA-Z]*Pointer'; then
    print "ERROR: Found forbidden unsafe construct!"
    exit 1
fi
print "Zero unsafe code: OK"

build_target() {
    local target_os=$1
    local triple sdk
    local -a cpu_flags
    if [[ "$target_os" == "ios" ]]; then
        sdk="/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
        triple="arm64-apple-ios27.0"
        cpu_flags=(-Xfrontend -target-cpu -Xfrontend apple-a15)
    else
        sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
        triple="arm64-apple-macos27.0"
        cpu_flags=()
    fi

    zsh "$root/Tools/build-deps.sh" "$target_os"

    local out="$root/.build/embedded/$target_os"
    local flags=(
        -target "$triple"
        "${cpu_flags[@]}"
        -sdk "$sdk"
        -O -wmo
        -swift-version 6
        -enable-experimental-feature Embedded
        -enable-experimental-feature Lifetimes
        -enable-experimental-feature SafeInteropWrappers
        -strict-memory-safety
        -warnings-as-errors
        -Wwarning EmbeddedRestrictions
        -Xfrontend -sil-verify-none
        -enable-upcoming-feature InternalImportsByDefault
        -enable-upcoming-feature NonisolatedNonsendingByDefault
        -I "$out"
        -I "$out/cexecutors"
        -I "$ws/swift-sync/Sources/CSync/include"
        -I "$ws/swift-simd/Sources/CMatrix"
        -I "$ws/swift-parallel/Sources/CParallel"
        -I "$ws/swift-cryptography/Sources/CTimingSafe/include"
        -I "$ws/swift-tls/Sources/CTLSNet/include"
        -I "$ws/loom/Sources/CLoomSystem/include"
    )

    print "=== Building MasthainCore ($target_os Embedded Swift) ==="
    local newest_core=("$root"/Sources/MasthainCore/*.swift(om[1]))
    if [[ ! -f "$out/MasthainCore.o" || "$newest_core" -nt "$out/MasthainCore.o" || "$out/TLS.o" -nt "$out/MasthainCore.o" || "$out/Loom.o" -nt "$out/MasthainCore.o" ]]; then
        "$swiftc" "${flags[@]}" -parse-as-library \
            -module-name MasthainCore \
            -emit-module -emit-module-path "$out/MasthainCore.swiftmodule" \
            -emit-object -o "$out/MasthainCore.o" \
            "$root"/Sources/MasthainCore/*.swift
    fi
    print "MasthainCore ($target_os): ok ($(stat -f %z "$out/MasthainCore.o") bytes)"

    print "=== Building MasthainUI ($target_os Embedded Swift) ==="
    local newest_ui=("$root"/Sources/MasthainUI/*.swift(om[1]))
    if [[ ! -f "$out/MasthainUI.o" || "$newest_ui" -nt "$out/MasthainUI.o" || "$out/MasthainCore.o" -nt "$out/MasthainUI.o" || "$out/LoomMedia.o" -nt "$out/MasthainUI.o" || "$out/Loom.o" -nt "$out/MasthainUI.o" ]]; then
        "$swiftc" "${flags[@]}" -Osize -default-isolation MainActor -parse-as-library \
            -module-name MasthainUI \
            -emit-module -emit-module-path "$out/MasthainUI.swiftmodule" \
            -emit-object -o "$out/MasthainUI.o" \
            "$root"/Sources/MasthainUI/*.swift
    fi
    print "MasthainUI ($target_os): ok ($(stat -f %z "$out/MasthainUI.o") bytes)"
}

mode=${1:-all}

if [[ "$mode" == "macos" || "$mode" == "all" ]]; then
    build_target macos
    out="$root/.build/embedded/macos"
    sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    print "=== Compiling & Linking MasthainEmbeddedMain (pure Embedded Swift verifier) ==="
    if [[ ! -f "$out/MasthainEmbeddedMain.o" || "$root/Sources/MasthainEmbeddedMain/Main.swift" -nt "$out/MasthainEmbeddedMain.o" || "$out/MasthainUI.o" -nt "$out/MasthainEmbeddedMain.o" ]]; then
        "$swiftc" \
            -target arm64-apple-macos27.0 -sdk "$sdk" -Onone -wmo -swift-version 6 \
            -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -enable-experimental-feature SafeInteropWrappers \
            -strict-memory-safety -warnings-as-errors -Wwarning EmbeddedRestrictions -Xfrontend -sil-verify-none -default-isolation MainActor \
            -enable-upcoming-feature InternalImportsByDefault -enable-upcoming-feature NonisolatedNonsendingByDefault \
            -I "$out" -I "$out/cexecutors" -I "$ws/swift-sync/Sources/CSync/include" -I "$ws/swift-simd/Sources/CMatrix" -I "$ws/swift-parallel/Sources/CParallel" -I "$ws/swift-cryptography/Sources/CTimingSafe/include" -I "$ws/swift-tls/Sources/CTLSNet/include" -I "$ws/loom/Sources/CLoomSystem/include" \
            -parse-as-library -module-name MasthainEmbeddedMain \
            -emit-object -o "$out/MasthainEmbeddedMain.o" \
            "$root/Sources/MasthainEmbeddedMain/Main.swift"
    fi
    "$TC/bin/clang" \
        -target arm64-apple-macos27.0 -isysroot "$sdk" -fuse-ld="$ld" \
        "$out"/*.o \
        "$TC/lib/swift/embedded/arm64-apple-macos/libswift_Concurrency.a" \
        "$TC/lib/swift/embedded/arm64-apple-macos/libswiftUnicodeDataTables.a" \
        -Wl,-dead_strip -Wl,-dead_strip_dylibs -Wl,-x -Wl,-no_exported_symbols \
        -lc++ \
        -framework AudioToolbox -framework CoreAudio \
        -o "$out/MasthainEmbeddedMain"

    print "=== Running MasthainEmbeddedMain ==="
    "$out/MasthainEmbeddedMain" /System/Library/Fonts/Supplemental/Arial.ttf
    print "MasthainEmbeddedMain binary size: $(stat -f %z "$out/MasthainEmbeddedMain") bytes"
    print "Exported global symbols: $("$TC/bin/llvm-nm" -g --defined-only "$out/MasthainEmbeddedMain" | wc -l | tr -d ' ')"
    print "Mach-O segments:"
    /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/size -m "$out/MasthainEmbeddedMain" | grep -E 'Segment (__TEXT|__DATA_CONST|__DATA):|total'
    print "Linked dylibs:"
    "$TC/bin/llvm-objdump" --macho --dylibs-used "$out/MasthainEmbeddedMain"
fi

if [[ "$mode" == "ios" || "$mode" == "all" ]]; then
    build_target ios
fi

print "=== Masthain Pure Embedded Swift Audit Complete ==="
