#!/bin/zsh
# Builds all local workspace dependencies in pure Embedded Swift for macos or ios.
# Hardlinks identical upstream build artifacts from LinearLab/.build when present to save disk space.
set -euo pipefail
setopt extendedglob

root=${0:A:h:h}
ws=${root:h}
target_os=${1:-macos}

TC_DEFAULT="${SWIFT_TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-DEVELOPMENT-SNAPSHOT-2026-08-21-a.xctoolchain/usr}"
if [[ -x "$TC_DEFAULT/bin/swiftc" ]]; then
    TC="$TC_DEFAULT"
else
    TC="$(dirname "$(dirname "$(which swiftc)")")"
fi
swiftc="$TC/bin/swiftc"
clang="$TC/bin/clang"

if [[ "$target_os" == "ios" ]]; then
    sdk="/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
    triple="arm64-apple-ios27.0"
    cpu_flags=(-Xfrontend -target-cpu -Xfrontend apple-a15)
else
    sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    triple="arm64-apple-macos27.0"
    cpu_flags=()
fi

out="$root/.build/embedded/$target_os"
mkdir -p "$out"

# Reuse pre-built identical upstream Embedded Swift modules via APFS hardlinks when available
peer="$ws/LinearLab/.build/embedded/$target_os"
if [[ -d "$peer" ]]; then
    for f in "$peer"/*; do
        base=$(basename "$f")
        case "$base" in
            Linear*|Masthain*) continue ;;
        esac
        [[ -f "$f" && ! -f "$out/$base" ]] && ln -f "$f" "$out/$base"
    done
fi

if [[ ! -f "$out/CLoomSystem.o" || "$ws/loom/Sources/CLoomSystem/sound.c" -nt "$out/CLoomSystem.o" ]]; then
    "$clang" -target "$triple" -isysroot "$sdk" -O2 -I "$ws/loom/Sources/CLoomSystem/include" \
        -c "$ws/loom/Sources/CLoomSystem/sound.c" -o "$out/CLoomSystem.o"
fi

base_flags=(
    -target "$triple"
    "${cpu_flags[@]}"
    -sdk "$sdk"
    -O -wmo
    -swift-version 6
    -enable-experimental-feature Embedded
    -enable-experimental-feature Lifetimes
    -enable-experimental-feature SafeInteropWrappers
    -strict-memory-safety
    -Xfrontend -sil-verify-none
    -I "$out"
    -I "$ws/swift-simd/Sources/CMatrix"
    -I "$ws/swift-parallel/Sources/CParallel"
    -I "$ws/swift-cryptography/Sources/CTimingSafe/include"
    -I "$ws/swift-tls13/Sources/CTLSNet/include"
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
    "swift-font:FontDrawing"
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
    if [[ "$m" == "FontPhrases" ]]; then
        patch_dir="$out/patched_FontPhrases"
        mkdir -p "$patch_dir"
        cp "${files[@]}" "$patch_dir/"
        sed -i '' 's/import FontUnicode/public import FontUnicode/g' "$patch_dir"/*.swift
        files=("$patch_dir"/*.swift)
    fi
    "$swiftc" "${base_flags[@]}" "${extra[@]}" -parse-as-library -suppress-warnings \
        -module-name "$m" -emit-module -emit-module-path "$out/$m.swiftmodule" \
        -emit-object -o "$out/$m.o" "${files[@]}"
    print "$m ($target_os): ok"
done

loom_own=(
    -package-name Loom
    -enable-upcoming-feature InternalImportsByDefault
    -enable-upcoming-feature NonisolatedNonsendingByDefault
)

for m in LoomFoundation LoomFlow LoomLayout LoomLight Loom LoomGPU LoomAgents LoomViews LoomCharts LoomDocuments LoomSystem; do
    srcdir="$ws/loom/Sources/$m"
    files=("$srcdir"/**/*.swift)
    newest=("$srcdir"/**/*.swift(om[1]))
    if [[ -f "$out/$m.o" && "$out/$m.o" -nt "$newest" ]]; then
        continue
    fi
    mode=()
    [[ $m == Loom(Views|Charts|Documents) ]] && mode=(-default-isolation MainActor)
    "$swiftc" "${base_flags[@]}" "${loom_own[@]}" "${mode[@]}" -parse-as-library -suppress-warnings \
        -module-name "$m" -emit-module -emit-module-path "$out/$m.swiftmodule" \
        -emit-object -o "$out/$m.o" "${files[@]}"
    print "$m ($target_os): ok"
done

print "All workspace Embedded Swift dependencies ready for $target_os."
