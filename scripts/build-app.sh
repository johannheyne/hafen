#!/bin/bash
# Baut Hafen.app nach ./build/Hafen.app
#
# Optionale Umgebungsvariablen:
#   SIGN_IDENTITY   Developer-ID-Identität, z. B. "Developer ID Application: Name (TEAMID)".
#                   Ohne: Ad-hoc-Signatur (startet nur auf diesem Mac bzw. per Rechtsklick → Öffnen).
#   NOTARY_PROFILE  Keychain-Profil von `xcrun notarytool store-credentials` (nur mit SIGN_IDENTITY).
#                   Notarisiert, stapelt das Ticket und erzeugt build/Hafen.zip zum Verteilen.
#   VERSION         CFBundleShortVersionString (Standard: 1.0)
#   BUILD_NUMBER    CFBundleVersion (Standard: 1)
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
VERSION="${VERSION:-1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

# Prüfungen vor dem (langsamen) Bauen
if [ -n "$NOTARY_PROFILE" ] && [ -z "$SIGN_IDENTITY" ]; then
    echo "Fehler: NOTARY_PROFILE gesetzt, aber SIGN_IDENTITY fehlt." >&2
    echo "       Notarisieren erfordert eine Developer-ID-Signatur, z. B.:" >&2
    echo "       SIGN_IDENTITY=\"Developer ID Application: Name (TEAMID)\" NOTARY_PROFILE=$NOTARY_PROFILE $0" >&2
    exit 1
fi
if [ -n "$SIGN_IDENTITY" ] && ! security find-identity -v -p codesigning | grep -qF "$SIGN_IDENTITY"; then
    echo "Fehler: Signier-Identität \"$SIGN_IDENTITY\" nicht im Schlüsselbund gefunden." >&2
    echo "       Verfügbar: security find-identity -v -p codesigning" >&2
    exit 1
fi

APP="build/Hafen.app"
ZIP="build/Hafen.zip"
# Universal Binary (Apple Silicon + Intel); benötigt Xcode (nicht nur die Command Line Tools).
ARCHS=(--arch arm64 --arch x86_64)
# SwiftPM linkt über clang mit --sysroot; daraus liest clang die SDK-Version nicht und trägt sonst die
# Deployment-Version (14.0) als SDK ins Binary ein → macOS zeigt die App im alten Look (ohne Liquid Glass).
# Mit -isysroot für den Link-Schritt landet die echte SDK-Version (z. B. 27.x) im LC_BUILD_VERSION.
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
BUILD_FLAGS=("${ARCHS[@]}" -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK_PATH")
swift build -c release "${BUILD_FLAGS[@]}"

BIN="$(swift build -c release "${BUILD_FLAGS[@]}" --show-bin-path)/Hafen"
rm -rf "$APP" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hafen"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# Übersetzungen (en = Quellsprache und Fallback, de = Localizable.strings mit deutschen Texten)
for LPROJ in Resources/Localization/*.lproj; do
    cp -R "$LPROJ" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
    <key>CFBundleName</key><string>Hafen</string>
    <key>CFBundleDisplayName</key><string>Hafen</string>
    <key>CFBundleIdentifier</key><string>local.hafen.app</string>
    <key>CFBundleExecutable</key><string>Hafen</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key><string>Hafen needs administrator privileges to manage /etc/hosts and certificates.</string>
</dict>
</plist>
PLIST

if [ -n "$SIGN_IDENTITY" ]; then
    # Developer ID mit Hardened Runtime und sicherem Zeitstempel (Voraussetzung für die Notarisierung).
    # Keine Entitlements nötig: Die App ist nicht sandboxed; caddy, php-fpm, mysqld, mailpit, osascript
    # und security laufen als eigenständige Kindprozesse mit eigener Signatur und unterliegen nicht der
    # Hardened Runtime von Hafen. Es werden keine fremden Bibliotheken in den eigenen Prozess geladen,
    # kein JIT, keine DYLD-Variablen und keine Apple Events an andere Apps gesendet
    # (`do shell script` wertet osascript selbst aus). Netzwerkzugriff braucht ohne Sandbox kein Entitlement.
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$APP"
else
    # Ad-hoc-Signatur: läuft auf diesem Mac, auf anderen Macs blockiert Gatekeeper (Rechtsklick → Öffnen).
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"

if [ -n "$NOTARY_PROFILE" ]; then
    echo "→ Notarisierung (kann einige Minuten dauern) …"
    ditto -c -k --keepParent "$APP" "$ZIP"
    NOTARY_OUT="$(xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || true
    echo "$NOTARY_OUT"
    if ! grep -q "status: Accepted" <<<"$NOTARY_OUT"; then
        SUBMISSION_ID="$(awk '/^ *id:/ { print $2; exit }' <<<"$NOTARY_OUT")"
        echo "Fehler: Notarisierung fehlgeschlagen." >&2
        if [ -n "$SUBMISSION_ID" ]; then
            echo "       Details: xcrun notarytool log $SUBMISSION_ID --keychain-profile \"$NOTARY_PROFILE\"" >&2
        fi
        rm -f "$ZIP"
        exit 1
    fi
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    # Nach dem Stapeln neu zippen, damit das Ticket im verteilten Archiv enthalten ist.
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
fi

if [ -n "$SIGN_IDENTITY" ]; then
    # Gatekeeper-Prüfung; ohne Notarisierung meldet spctl hier „Unnotarized Developer ID“ (rejected).
    spctl --assess --type execute -vv "$APP" || [ -z "$NOTARY_PROFILE" ]
fi

echo "✓ $APP gebaut (Version $VERSION, Build $BUILD_NUMBER)"
[ -f "$ZIP" ] && echo "✓ $ZIP notarisiert und bereit zum Verteilen"
exit 0
