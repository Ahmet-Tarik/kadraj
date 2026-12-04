#!/bin/bash
# Kadraj'ı derler ve build/Kadraj.app paketini oluşturur.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Kadraj.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Kadraj "$APP/Contents/MacOS/Kadraj"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Çeviriler: tablolardan üretilir ve denetlenir (eksik çeviri varsa derleme durur).
python3 scripts/build-translations.py
cp -R Resources/Localization "$APP/Contents/Resources/Localization"
# macOS'un uygulamayı bu dillerde "yerelleştirilmiş" sayması için (sağdan sola düzen, sistem düğmeleri)
for l in tr en zh-Hans hi es fr ar bn pt ru ja; do mkdir -p "$APP/Contents/Resources/$l.lproj"; done
# Kalıcı imzalama kimliği: her derleme aynı kimlikle imzalanır, böylece
# macOS ekran kaydı iznini yeniden sormaz. Yoksa bir kez oluşturulur.
KEYCHAIN="$PWD/.signing/kadraj.keychain-db"
[ -f "$KEYCHAIN" ] || ./setup-signing.sh
security unlock-keychain -p "$(cat .signing/keychain-password)" "$KEYCHAIN"
IDENTITY="$(security find-certificate -c "Kadraj Local Signing" -Z "$KEYCHAIN" | awk '/SHA-1/{print $3}')"
codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" "$APP"

echo "Hazır: $(pwd)/$APP"

# ./build.sh --install : Uygulamalar klasörüne kurar ve oradan açar.
# İzinler imza kimliğine bağlı olduğu için yeniden istenmez.
if [ "${1:-}" = "--install" ]; then
    pkill -x Kadraj 2>/dev/null || true
    # Eski kopyanın tamamen kapanmasını bekle (yoksa 'open' -600 hatası verir).
    while pgrep -x Kadraj >/dev/null; do sleep 0.2; done
    rm -rf /Applications/Kadraj.app
    cp -R "$APP" /Applications/Kadraj.app
    open /Applications/Kadraj.app
    echo "Kuruldu: /Applications/Kadraj.app"
fi
