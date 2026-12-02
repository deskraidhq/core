#!/bin/zsh
# Assembles Dist/DeskRaidHelper.app: the deskraid-helper executable inside the bundle Input
# Monitoring is keyed by (S0.1), with its Info.plist, its two entitlements and a signature.
#
# Signing identity, in order:
#   BOSSRUSH_SIGN_IDENTITY, when set (helper-release.yml imports a Developer ID certificate and
#   exports it), then the Apple Development identity below, then ad-hoc — ad-hoc still embeds the
#   entitlements, which is what Scripts/check-entitlements.sh reads on a runner with no certificate.
# A Developer ID signature is given a secure timestamp because notarization requires one; the
# development signature is not, so a local build of this bundle never needs the network.
set -eu

repo_dir=${0:A:h:h}
development_identity="Apple Development: Federico Vitale (UZ2N8V7C8Y)"
team=${BOSSRUSH_TEAM_ID:-9FMWXUVHRW}
bundle_id=app.deskraid.helper
# The version a release reports in its status reply is its tag's (v0.1.2 -> 0.1.2), so the pin in the
# app says what shipped; any other build is marked as not a release.
if [[ "${GITHUB_REF:-}" == refs/tags/v* ]]; then
    info_version=${GITHUB_REF_NAME#v}
else
    info_version=${BOSSRUSH_HELPER_VERSION:-0.0.0-dev}
fi
info_build=1
app="$repo_dir/Dist/DeskRaidHelper.app"

print "==> Building deskraid-helper (release)"
swift build --package-path "$repo_dir" -c release --product deskraid-helper
bin_dir=$(swift build --package-path "$repo_dir" -c release --show-bin-path)
[[ -x "$bin_dir/deskraid-helper" ]] || { print -u2 "error: no deskraid-helper in $bin_dir"; exit 1 }

print "==> Assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/deskraid-helper" "$app/Contents/MacOS/deskraid-helper"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>${bundle_id}</string>
    <key>CFBundleExecutable</key><string>deskraid-helper</string>
    <key>CFBundleName</key><string>DeskRaidHelper</string>
    <key>CFBundleDisplayName</key><string>DeskRaid Helper</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>${info_version}</string>
    <key>CFBundleVersion</key><string>${info_build}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <!-- No Dock icon and no window of its own: the helper's surfaces are the app's. -->
    <key>LSUIElement</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist" > /dev/null

identity=${BOSSRUSH_SIGN_IDENTITY:-}
if [[ -z "$identity" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -qF "$development_identity"; then
        identity=$development_identity
    fi
fi

stamp=(--timestamp=none)
[[ "$identity" == "Developer ID Application:"* ]] && stamp=(--timestamp)
if [[ -n "$identity" ]]; then
    print "==> Signing with $identity"
    codesign --force --sign "$identity" --team "$team" --options runtime "${stamp[@]}" \
        --entitlements "$repo_dir/Scripts/helper.entitlements" "$app"
else
    # No certificate on this machine (a CI runner without the release environment): ad-hoc still
    # carries the entitlements, so the gate reads what ships. Such a bundle has no Input Monitoring
    # grant and is not distributable.
    print -u2 "note: no signing identity available, signing ad-hoc; the bundle is not distributable"
    codesign --force --sign - --options runtime --entitlements "$repo_dir/Scripts/helper.entitlements" "$app"
fi
codesign --verify --strict "$app"

print "built $app"
print "     bundle id $bundle_id, signed with ${identity:-ad-hoc}"
