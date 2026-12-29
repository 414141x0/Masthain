#!/bin/zsh
# Builds and launches the live interactive Masthain macOS Metal app using ONLY local workspace libraries.
set -euo pipefail
setopt extendedglob

root=${0:A:h:h}
ws=${root:h}

XCTC="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr"
swiftc="$XCTC/bin/swiftc"
clang="$XCTC/bin/clang"
ld="$XCTC/bin/ld"
sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

out="$root/.build/app-release"
mkdir -p "$out/cloomkit"

# Reuse pre-built identical upstream release objects via APFS hardlinks when available
peer="$ws/LinearLab/.build/app-release"
if [[ -d "$peer" ]]; then
    for f in "$peer"/*; do
        base=$(basename "$f")
        case "$base" in
            Linear*|Masthain*|cloomkit) continue ;;
        esac
        [[ -f "$f" && ! -f "$out/$base" ]] && ln -f "$f" "$out/$base"
    done
fi

cp "$ws/loom/Sources/CLoomKit/include/kit.h" "$out/cloomkit/kit.h"
cat << 'EOF' > "$out/cloomkit/module.modulemap"
module CLoomKit {
    header "kit.h"
    export *
}
EOF

if [[ ! -f "$out/CLoomSystem.o" || "$ws/loom/Sources/CLoomSystem/sound.c" -nt "$out/CLoomSystem.o" ]]; then
    "$clang" -target arm64-apple-macos27.0 -isysroot "$sdk" -O2 -I "$ws/loom/Sources/CLoomSystem/include" \
        -c "$ws/loom/Sources/CLoomSystem/sound.c" -o "$out/CLoomSystem.o"
fi

if [[ ! -f "$out/CLoomKit.o" || "$ws/loom/Sources/CLoomKit/kit.m" -nt "$out/CLoomKit.o" ]]; then
    "$clang" -target arm64-apple-macos27.0 -isysroot "$sdk" -O2 -fobjc-arc -I "$ws/loom/Sources/CLoomKit/include" \
        -c "$ws/loom/Sources/CLoomKit/kit.m" -o "$out/CLoomKit.o"
fi

flags=(
    -target arm64-apple-macos27.0
    -sdk "$sdk"
    -O -wmo
    -swift-version 6
    -enable-experimental-feature Lifetimes
    -enable-experimental-feature SafeInteropWrappers
    -strict-memory-safety
    -I "$out"
    -I "$out/cloomkit"
    -I "$ws/swift-simd/Sources/CMatrix"
    -I "$ws/swift-parallel/Sources/CParallel"
    -I "$ws/swift-cryptography/Sources/CTimingSafe/include"
    -I "$ws/swift-tls13/Sources/CTLSNet/include"
    -I "$ws/swift-gpu/Sources/CMetalBytes"
    -I "$ws/loom/Sources/CLoomSystem/include"
)

packages=(
    "swift-simd:SIMDKit"
    "swift-simd:MatrixKit"
    "swift-parallel:Parallel"
    "swift-color:ColorKit"
    "swift-curves:CurveKit"
    "swift-locale:LocaleKit"
    "swift-gpu:GPU"
    "swift-gpu:GPUMetal"
    "swift-cg:Raster"
    "swift-cg:CG"
    "swift-cg:PackedBits"
    "swift-cg:ByteCodecs"
    "swift-cg:ImageCodecs"
    "swift-cryptography:NetTypes"
    "swift-cryptography:ASN1"
    "swift-cryptography:CryptoCore"
    "swift-cryptography:CryptoX509"
    "swift-tls13:TLSTypes"
    "swift-tls13:TLS13Core"
    "swift-tls13:TLS13"
    "swift-media:MediaBits"
    "swift-media:Movies"
    "swift-media:Film"
    "swift-media:Sound"
    "swift-font:FontCore"
    "swift-font:FontUnicode"
    "swift-font:FontPhrases"
    "swift-font:FontParser"
    "swift-font:FontShaper"
    "swift-font:FontHinting"
    "swift-font:FontGraphics"
    "swift-font:FontLayout"
    "swift-font:FontRules"
    "swift-font:FontDrawing"
    "swift-font:FontText"
    "swift-font:FontSystem"
    "swift-font:FontSubsetter"
    "swift-font:FontBuilding"
    "swift-symbols:VectorSymbols"
    "swift-ca:Timing"
)

for entry in "${packages[@]}"; do
    pkg="${entry%%:*}"
    m="${entry#*:}"
    srcdir="$ws/$pkg/Sources/$m"
    files=("$srcdir"/**/*.swift)
    newest=("$srcdir"/**/*.swift(om[1]))
    if [[ -f "$out/$m.o" && "$out/$m.o" -nt "$newest" ]]; then
        continue
    fi
    extra=(-package-name "${pkg//-/_}")
    if [[ "$m" == "NetTypes" || "$m" == "ASN1" || "$m" == "CryptoCore" || "$m" == "CryptoX509" || "$m" == "TLSTypes" || "$m" == "TLS13Core" || "$m" == "TLS13" ]]; then
        extra+=(-enable-upcoming-feature InternalImportsByDefault -enable-upcoming-feature NonisolatedNonsendingByDefault)
    fi
    case "$m" in
        Film|Sound|FontPhrases|FontSubsetter|FontBuilding) extra+=(-Onone) ;;
    esac
    "$swiftc" "${flags[@]}" "${extra[@]}" -parse-as-library -suppress-warnings \
        -module-name "$m" -emit-module -emit-module-path "$out/$m.swiftmodule" \
        -emit-object -o "$out/$m.o" "${files[@]}"
    print "$m: ok"
done

loom_own=(
    -package-name Loom
    -enable-upcoming-feature InternalImportsByDefault
    -enable-upcoming-feature NonisolatedNonsendingByDefault
)

for m in LoomFoundation LoomFlow LoomLayout LoomLight Loom LoomGPU LoomAgents LoomViews LoomCharts LoomDocuments LoomSystem LoomMedia LoomApple; do
    srcdir="$ws/loom/Sources/$m"
    files=("$srcdir"/**/*.swift)
    newest=("$srcdir"/**/*.swift(om[1]))
    if [[ -f "$out/$m.o" && "$out/$m.o" -nt "$newest" ]]; then
        continue
    fi
    mode=()
    [[ $m == Loom(Views|Charts|Documents|Media|Apple) ]] && mode=(-default-isolation MainActor)
    "$swiftc" "${flags[@]}" "${loom_own[@]}" "${mode[@]}" -parse-as-library -suppress-warnings \
        -module-name "$m" -emit-module -emit-module-path "$out/$m.swiftmodule" \
        -emit-object -o "$out/$m.o" "${files[@]}"
    print "$m: ok"
done

app_flags=(
    "${flags[@]}"
    -enable-upcoming-feature InternalImportsByDefault
    -enable-upcoming-feature NonisolatedNonsendingByDefault
)

newest_core=("$root"/Sources/MasthainCore/*.swift(om[1]))
if [[ ! -f "$out/MasthainCore.o" || "$newest_core" -nt "$out/MasthainCore.o" || "$out/TLS13.o" -nt "$out/MasthainCore.o" ]]; then
    "$swiftc" "${app_flags[@]}" -parse-as-library \
        -module-name MasthainCore -emit-module -emit-module-path "$out/MasthainCore.swiftmodule" \
        -emit-object -o "$out/MasthainCore.o" "$root"/Sources/MasthainCore/*.swift
    print "MasthainCore: ok"
fi

newest_ui=("$root"/Sources/MasthainUI/*.swift(om[1]))
if [[ ! -f "$out/MasthainUI.o" || "$newest_ui" -nt "$out/MasthainUI.o" || "$out/MasthainCore.o" -nt "$out/MasthainUI.o" ]]; then
    "$swiftc" "${app_flags[@]}" -default-isolation MainActor -parse-as-library \
        -module-name MasthainUI -emit-module -emit-module-path "$out/MasthainUI.swiftmodule" \
        -emit-object -o "$out/MasthainUI.o" "$root"/Sources/MasthainUI/*.swift
    print "MasthainUI: ok"
fi

if [[ ! -f "$out/MasthainApp.o" || "$root/Sources/MasthainApp/main.swift" -nt "$out/MasthainApp.o" || "$out/MasthainUI.o" -nt "$out/MasthainApp.o" ]]; then
    "$swiftc" "${app_flags[@]}" -default-isolation MainActor \
        -module-name MasthainApp -emit-object -o "$out/MasthainApp.o" \
        "$root/Sources/MasthainApp/main.swift"
    print "MasthainApp: ok"
fi

"$clang" -target arm64-apple-macos27.0 -isysroot "$sdk" -fuse-ld="$ld" \
    "$out"/*.o \
    -L "$sdk/usr/lib/swift" \
    -L "$XCTC/lib/swift/macosx" \
    -Wl,-dead_strip -Wl,-dead_strip_dylibs -Wl,-x -Wl,-no_exported_symbols \
    -framework AppKit -framework Metal -framework QuartzCore -framework Carbon \
    -framework AudioToolbox -framework CoreAudio -framework Foundation \
    -o "$out/Masthain"

print "Built $out/Masthain!"
if [[ "${1:-}" != "--build-only" ]]; then
    exec "$out/Masthain"
fi
