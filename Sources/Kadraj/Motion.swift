import AppKit
import QuartzCore

/// Uygulamanın tek hareket dili.
///
/// - Sık kullanılan, klavyeyle tetiklenen yüzeyler (seçim katmanı, düzenleyicinin açılması)
///   hiç hareket etmez: günde onlarca kez görülen bir şeyi canlandırmak onu yavaşlatır.
/// - Gelip giden yüzeyler (bildirim, kaydırmalı yakalama paneli) hızlı başlayıp yumuşak
///   duran bir eğriyle girer ve geldiği yoldan çıkar. Çıkış girişten kısadır.
/// - "Hareketi azalt" açıksa kayma yerine yalnızca saydamlık değişir.
enum Motion {
    /// Güçlü ease-out: harekete hemen başlar, sona doğru yavaşlar.
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

    static let enterDuration: TimeInterval = 0.22
    static let exitDuration: TimeInterval = 0.16

    static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Pencereyi `offset` kadar uzaktan ve saydam başlatıp yerine getirir.
    static func present(_ window: NSWindow, from offset: CGVector) {
        let target = window.frame
        window.alphaValue = 0
        if !reduceMotion {
            window.setFrame(target.offsetBy(dx: offset.dx, dy: offset.dy), display: false)
        }
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = enterDuration
            ctx.timingFunction = easeOut
            window.animator().alphaValue = 1
            if !reduceMotion { window.animator().setFrame(target, display: true) }
        }
    }

    /// Pencereyi `offset` yönüne (geldiği yola) doğru kaydırıp kaybeder.
    static func dismiss(_ window: NSWindow, to offset: CGVector, completion: (() -> Void)? = nil) {
        let target = window.frame.offsetBy(dx: offset.dx, dy: offset.dy)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = exitDuration
            ctx.timingFunction = easeOut
            window.animator().alphaValue = 0
            if !reduceMotion { window.animator().setFrame(target, display: true) }
        }, completionHandler: {
            window.orderOut(nil)
            completion?()
        })
    }
}
