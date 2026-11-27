#!/bin/bash
set -euo pipefail

# Build artifact assembly only. Never modifies an installed app or a document.
binary=$1
app=$2
openssl_lib=$3
worker=$4
remote=$5
compiler=$6
runtime_root=${7:-../sputnik-lang}
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Frameworks" "$contents/Resources"
# Export the identity embedded in the UI binary; repackaging must not relabel
# an existing build using today's checkout or a newer compiler beside it.
build_info=$(mktemp)
trap 'rm -f -- "$build_info"' EXIT
"$binary" --build-info > "$build_info"
[[ "$(plutil -extract schema raw -o - "$build_info")" == sputnik.notebook.build.v1 ]]
expected_compiler=$(plutil -extract sputnik.compilerSHA256 raw -o - "$build_info")
actual_compiler=$(shasum -a 256 "$compiler" | awk '{print $1}')
if [[ "$expected_compiler" != "$actual_compiler" ]]; then
    echo "Notebook build identity: compiler differs from the one recorded in the UI; rebuild Notebook before packaging" >&2
    exit 1
fi
# Replace Mach-O files by rename, not in-place truncation. An already-running
# development window must retain its old mapped executable/libraries.
copy_macho() {
    local staged
    staged=$(mktemp "$2.next.XXXXXX")
    cp -L "$1" "$staged"
    chmod 755 "$staged"
    mv -f "$staged" "$2"
}
copy_macho "$binary" "$contents/MacOS/SputnikNotebook"
copy_macho "$worker" "$contents/MacOS/sputnik-notebook-worker"
copy_macho "$remote" "$contents/MacOS/sputnik-notebook-remote"
copy_macho "$compiler" "$contents/MacOS/sputnik"
# The helper shares the app's bundled libraries, not Homebrew search paths.
xcrun install_name_tool -add_rpath @executable_path/../Frameworks "$contents/MacOS/sputnik-notebook-worker"
xcrun install_name_tool -add_rpath @executable_path/../Frameworks "$contents/MacOS/sputnik-notebook-remote"
xcrun install_name_tool -add_rpath @executable_path/../Frameworks "$contents/MacOS/sputnik"
cp tools/notebook-macos/Info.plist "$contents/Info.plist"
notebook_version=$(plutil -extract notebook.version raw -o - "$build_info")
notebook_build=$(plutil -extract notebook.build raw -o - "$build_info")
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $notebook_version" "$contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $notebook_build" "$contents/Info.plist"
cp "$build_info" "$contents/Resources/build-info.json"
chmod 644 "$contents/Resources/build-info.json"
cat > "$contents/Resources/distribution-info.json" <<'EOF'
{
  "schema": "sputnik.notebook.distribution.v1",
  "signature": "ad-hoc",
  "developerID": false,
  "notarized": false
}
EOF
cp tools/notebook-macos/Assets/AppIcon.icns "$contents/Resources/AppIcon.icns"
cp -R tools/notebook-macos/Assets/GraphPaper "$contents/Resources/"
cp -R "$(dirname "$binary")/MarkdownPreview" "$contents/Resources/"

# Notebook presentation helpers are part of the host's source import library.
# They must work after moving the app, without a registry install or checkout.
essentials="$contents/Resources/notebook-essentials"
mkdir -p "$essentials/src"
cp "$runtime_root/packages/notebook_ui/sputnik.build.yaml" "$essentials/"
cp "$runtime_root/packages/notebook_ui/README.md" "$essentials/"
cp "$runtime_root/packages/notebook_ui/src/"*.s "$essentials/src/"

# Source/native packages compile against this compiler's extension ABI even
# after the application is moved away from the development checkout.
for folder in runtime bytecode frontend profile optimizer frozen spec package notebook buildsys third_party/tomlplusplus; do
    [[ -d "$runtime_root/$folder" ]] || continue
    while IFS= read -r -d '' source; do
        relative=${source#"$runtime_root/"}
        target="$contents/Resources/sputnik-sdk/$relative"
        mkdir -p "$(dirname "$target")"
        cp -p "$source" "$target"
    done < <(find "$runtime_root/$folder" -type f \( -name '*.h' -o -name '*.hpp' -o -name '*.inc' -o -name '*.def' \) -print0)
done
for name in tomlplusplus libyaml; do
    license="$runtime_root/third_party/$name/LICENSE"
    if [[ -f "$license" ]]; then
        mkdir -p "$contents/Resources/licenses"
        cp -p "$license" "$contents/Resources/licenses/$name.txt"
    fi
done

# Follow actual linkage, including optional runtime crypto backends. Leaving a
# Homebrew dependency of a bundled library unresolved makes the app work only
# on the build machine. System frameworks and Swift's OS libraries stay shared.
sources=("$binary" "$worker" "$remote" "$compiler")
outputs=("$contents/MacOS/SputnikNotebook" "$contents/MacOS/sputnik-notebook-worker" "$contents/MacOS/sputnik-notebook-remote" "$contents/MacOS/sputnik")
index=0
while (( index < ${#sources[@]} )); do
    source_file=${sources[$index]}
    file=${outputs[$index]}
    while IFS= read -r dependency; do
        case "$dependency" in
            /System/Library/*|/usr/lib/*) continue ;;
            /*) resolved=$dependency ;;
            @rpath/*|@loader_path/*)
                resolved="$(dirname "$source_file")/${dependency##*/}"
                if ! test -f "$resolved"; then resolved="$openssl_lib/${dependency##*/}"; fi ;;
            *) echo "Cannot bundle dependency: $dependency" >&2; exit 1 ;;
        esac
        test -f "$resolved" || { echo "Missing dependency: $dependency" >&2; exit 1; }
        name=${dependency##*/}
        if [[ "$name" == libpcre2-8*.dylib ]]; then
            header="$(dirname "$resolved")/../include/pcre2.h"
            test -f "$header" || { echo "Missing PCRE2 SDK header: $header" >&2; exit 1; }
            cp "$header" "$contents/Resources/sputnik-sdk/pcre2.h"
        fi
        destination="$contents/Frameworks/$name"
        found=false
        for (( previous=1; previous<${#outputs[@]}; previous++ )); do
            if [[ "${outputs[$previous]}" == "$destination" ]]; then
                cmp -s "${sources[$previous]}" "$resolved" || {
                    echo "Conflicting dependency names: $name" >&2; exit 1;
                }
                found=true
                break
            fi
        done
        if [[ "$found" == false ]]; then
            copy_macho "$resolved" "$destination"
            chmod u+w "$destination"
            xcrun install_name_tool -id "@rpath/$name" "$destination"
            sources+=("$resolved")
            outputs+=("$destination")
            # Keep license notices with optional Homebrew dependencies too.
            for notice in LICENSE.txt LICENSE LICENCE.md COPYING COPYING.LESSERv3; do
                license="$(dirname "$resolved")/../$notice"
                if test -f "$license"; then
                    cp "$license" "$contents/Resources/$name-$notice"
                fi
            done
        fi
        xcrun install_name_tool -change "$dependency" "@rpath/$name" "$file"
    done < <(otool -L "$source_file" | sed -E '1d; s/^[[:space:]]*//; s/ \(compatibility version.*$//')
    index=$((index + 1))
done
minimum_os=$(
    for file in "${outputs[@]}"; do
        xcrun vtool -show-build "$file"
    done | awk '$1 == "minos" { split($2, v, "."); key=v[1]*1000000+v[2]*1000+v[3]; if(key>largest){largest=key; version=$2} } END { if(version != "") print version; else print "14.0" }'
)
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $minimum_os" "$contents/Info.plist"
cp /etc/ssl/cert.pem "$contents/Resources/ca-certificates.crt"
if test -f "$openssl_lib/../LICENSE.txt"; then
    cp "$openssl_lib/../LICENSE.txt" "$contents/Resources/OpenSSL-LICENSE.txt"
fi
cat > "$contents/Resources/THIRD_PARTY_NOTICES.md" <<'EOF'
# Third-party notices

The Frameworks directory contains the non-system libraries used by this build.
Their license texts are included in Resources, named after each library.
Additional SDK notices are in Resources/licenses.

System frameworks and system Swift libraries are supplied by macOS.

Included third-party license files:

EOF
for notice in "$contents/Resources/"*-LICENSE* "$contents/Resources/"*-LICENCE* "$contents/Resources/"*-COPYING*; do
    [[ -f "$notice" ]] || continue
    printf -- '- `%s`\n' "${notice##*/}" >> "$contents/Resources/THIRD_PARTY_NOTICES.md"
done
# Ad-hoc development signature, NOT Developer ID signing/notarization.
for (( index=1; index<${#outputs[@]}; index++ )); do
    codesign --force --sign - "${outputs[$index]}"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "Built $app (minimum macOS $minimum_os, including bundled dependencies)"
