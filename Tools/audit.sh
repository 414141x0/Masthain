#!/bin/zsh
# Compiles everything but the window as Embedded Swift, with strict memory safety and warnings as errors, checks that none of it says `unsafe`,
# and runs the app without a window against a server that it has with it. Usage: Tools/audit.sh [path to swiftc]   (after `swift build`)
#
# LOOM is where Loom is, if not where `swift build` has put it. What it needs is made only once: that takes some minutes.
set -eo pipefail
root=${0:A:h:h} swiftc=${1:-swiftc}
export CHECKOUTS=$root/.build/checkouts OUT=${OUT:-$root/.build/embedded} SDKROOT=${SDKROOT:-$(xcrun --show-sdk-path)}
loom=${LOOM:-$CHECKOUTS/loom} runtime=$OUT/runtime
[[ -f $OUT/birds && -z $(find $loom/Sources -name "*.swift" -newer $OUT/birds) ]] || $loom/Tools/audit.sh $swiftc

flags=(-O -wmo -parse-as-library -swift-version 6 -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -enable-experimental-feature SafeInteropWrappers
       -strict-memory-safety -enable-upcoming-feature InternalImportsByDefault -enable-upcoming-feature NonisolatedNonsendingByDefault -I $OUT -I $runtime -I $OUT/executors
       -I $CHECKOUTS/swift-parallel/Sources/CParallel -I $CHECKOUTS/swift-sync/Sources/CSync/include -I $CHECKOUTS/swift-cryptography/Sources/CTimingSafe/include -I $CHECKOUTS/swift-tls/Sources/CTLSNet/include -I $loom/Sources/CLoomSystem/include)
build() { # module, folder, more flags
    $swiftc $flags ${@:3} -module-name $1 -emit-module -emit-module-path $OUT/$1.swiftmodule -emit-object -o $OUT/$1.o $2/**/*.swift 2> $OUT/log || { print "$1: FAILED"; grep -aE "error:|warning:|Stack dump" -A3 $OUT/log | head -40; exit 1 }
}
for m in JSON NetTypes ASN1 CryptoCore CryptoX509 TLSTypes TLSCore TLS; do build $m $CHECKOUTS/*/Sources/$m(/[1]) -suppress-warnings -package-name net; done
for m in MasthainCore MasthainUI; do
    build $m $root/Sources/$m -warnings-as-errors $([[ $m == *UI ]] && print -- -default-isolation MainActor)
    if sed 's,//.*,,' $root/Sources/$m/*.swift | grep -nE '(^|[^a-zA-Z])(unsafe|@safe|@unchecked)([^a-zA-Z]|$)|Unsafe[A-Z][a-zA-Z]*Pointer'; then print "$m: contains unsafe code"; exit 1; fi
    print "$m: ok ($(stat -f %z $OUT/$m.o) bytes)"
done
link=(-framework AudioToolbox -framework CoreAudio -Xlinker -dead_strip -lc++ -Xlinker -dead_strip_dylibs $runtime/libswift_Concurrency.a ${swiftc:A:h:h}/lib/swift/embedded/arm64-apple-macos/libswiftUnicodeDataTables.a $OUT/executors/*.o)
$swiftc $flags -warnings-as-errors $link -module-name Example $root/Tests/Embedded/Main.swift $OUT/*.o -o $OUT/masthain
$OUT/masthain /System/Library/Fonts/Supplemental/Arial.ttf
print "$(stat -f %z $OUT/masthain) bytes, needs $(otool -L $OUT/masthain | tail -n +2 | awk '{print $1}' | xargs)"
