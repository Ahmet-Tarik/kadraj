# Kadraj

## Türkçe

Kadraj, macOS menü çubuğundan ekran görüntüsü alır, görüntüleri düzenler, ekranı kaydeder ve Vision ile görüntülerden metin tanır. Ekran çevirisi macOS 15 veya üzerini gerektirir.

- Gereksinimler: macOS 14+, Translation çerçevesini içeren macOS SDK’sı (Xcode 16+) ve Python 3.
- `./build.sh` ile derleyin ve `open build/Kadraj.app` ile açın. İlk derlemede yerel imzalama kimliği oluşturulur.
- Teknolojiler: Swift, Swift Package Manager, AppKit, ScreenCaptureKit, Vision, Apple Translation ve Python.
- Ayrıntılı kullanım: [Türkçe kılavuz](GUIDE.tr.md).

## English

Kadraj is a macOS menu bar app for taking and editing screenshots, recording the screen, and recognizing text with Vision. Screen translation requires macOS 15 or later.

- Requirements: macOS 14+, a macOS SDK with the Translation framework (Xcode 16+), and Python 3.
- Build with `./build.sh` and launch with `open build/Kadraj.app`. The first build creates a local signing identity.
- Stack: Swift, Swift Package Manager, AppKit, ScreenCaptureKit, Vision, Apple Translation, and Python.

Bu proje yapay zeka kodlama araçları (Claude Code / Gemini) yardımıyla geliştirildi; kodu inceleyip test ettim.

This project was developed with the help of AI coding tools (Claude Code / Gemini). I reviewed and tested the code.
