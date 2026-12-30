import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

/// Signing in to a cloud drive: a code for the drive's own app on another
/// device, or the drive's page here, which hands over a ticket.
@Observable
final class DriveLogin {
    enum Phase: Equatable {
        case loading
        case code(String)
        /// Scanned, to be confirmed on the phone.
        case scanned
        /// Signed in; the drive is being opened.
        case opening
        case failed(String)
    }

    let kind: ServerKind
    /// The server whose sign-in is replaced, "" for a new one.
    let server: String
    /// The code of a television this phone signs in for; "" for itself.
    let television: String
    private(set) var phase = Phase.loading
    /// The drive as it was saved.
    private(set) var done: API.MountServer?
    /// The television has it.
    private(set) var isGiven = false
    @ObservationIgnored private var id = 0
    @ObservationIgnored private var last: API.DriveSignIn?
    @ObservationIgnored private var shownAt = Date.distantPast
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ kind: ServerKind, server: String, television: String = "") { (self.kind, self.server, self.television) = (kind, server, television) }

    /// The drive's sign-in page made for phones.
    func page() async -> API.Page? {
        do { return try await Backend.shared.hostDrivePage(kind.id) } catch { withMotion(.fade) { phase = .failed(error.localizedDescription) }; return nil }
    }

    /// Shows a code until it was confirmed. A new one comes by itself.
    func showCode() {
        stop()
        withMotion(.fade) { phase = .loading }
        work = Task {
            // Listening before it begins: the first code may be there at once.
            let news = Backend.shared.events(API.Events.driveSignIn), events = Task { for await e in news { take(e) } }
            defer { events.cancel() }
            do {
                let s = try await Backend.shared.hostDriveSignIn(kind.id, serverID: server)
                id = s.id
                if let l = last { take(l) }
                while !Task.isCancelled { try await Task.sleep(for: .seconds(60)) }
            } catch is CancellationError {} catch { withMotion(.fade) { phase = .failed(error.localizedDescription) } }
        }
    }

    /// A code with most of its time left: some live for two minutes.
    func freshCode() async -> String? {
        if case .code(let t) = phase, shownAt.timeIntervalSinceNow > -20 { return t }
        showCode()
        for _ in 0..<100 {
            try? await Task.sleep(for: .milliseconds(150))
            switch phase {
            case .code(let t): return t
            case .loading: continue
            default: return nil
            }
        }
        return nil
    }

    private func take(_ e: API.DriveSignIn) {
        last = e
        guard e.id == id, done == nil else { return }
        withMotion(.fade) {
            switch e.phase {
            case "qr": (phase, shownAt) = (.code(e.qr), .now)
            case "scanned": phase = .scanned
            case "opening": phase = .opening
            case "error": phase = .failed(e.error)
            case "cancelled": phase = .failed(L("drives.expired"))
            case "done": if let s = e.server { finish(s) }
            default: break
            }
        }
    }

    /// The page has signed somebody in.
    func use(ticket: String) {
        stop()
        withMotion(.fade) { phase = .opening }
        work = Task {
            if !television.isEmpty {
                do { try await Backend.shared.hostDriveGive(television, ticket: ticket); Haptics.success(); isGiven = true } catch is CancellationError {} catch { withMotion(.fade) { phase = .failed(error.localizedDescription) } }
                return
            }
            do { finish(try await Backend.shared.hostDriveTicket(kind.id, serverID: server, ticket: ticket)) } catch is CancellationError {} catch { withMotion(.fade) { phase = .failed(error.localizedDescription) } }
        }
    }

    private func finish(_ s: API.MountServer) {
        Task {
            await AppModel.shared.refresh()
            Haptics.success()
            done = s
        }
    }

    /// Back to the drive's page.
    func reset() { stop(); withMotion(.fade) { phase = .loading } }

    func stop() {
        work?.cancel()
        work = nil
        if id != 0 { let i = id; Task { try? await Backend.shared.hostDriveCancel(i) } }
        (id, last) = (0, nil)
    }

    /// What stands below the code.
    var says: String {
        switch phase {
        case .loading, .code: kind.codeIsPage ? L("drives.scanPhone") : kind.id == "pan123" ? L("drives.scanOrWeChat") : kind.hasCode ? L("drives.scan", ["app": L("drives.apps.\(kind.id)")]) : L("drives.scanIPhone")
        case .scanned: L("drives.confirmOnPhone")
        case .opening: L("drives.opening", ["name": kind.name])
        case .failed(let t): t
        }
    }
}

/// A code for a camera, black on white with its margin.
struct ScanCode: View {
    let text: String
    let label: String
    @State private var image: CGImage?
    var body: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white)
            .overlay { if let image { Image(decorative: image, scale: 1).interpolation(.none).resizable().padding(26).transition(.opacity) } }
            .task(id: text) { withMotion(.fade) { image = Self.code(text) } }
            .accessibilityElement().accessibilityLabel(label)
            #if DEBUG
            .accessibilityValue(text) // what a test hands to the other device
            #endif
    }

    private static func code(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        (f.message, f.correctionLevel) = (Data(text.utf8), "M")
        return f.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }

    /// The code as a picture of its own, large and with its margin.
    static func picture(_ text: String) -> UIImage? {
        guard let c = code(text) else { return nil }
        let side = CGFloat(900), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { x in
            UIColor.white.setFill()
            x.fill(CGRect(x: 0, y: 0, width: side, height: side))
            x.cgContext.interpolationQuality = .none
            UIImage(cgImage: c).draw(in: CGRect(x: 70, y: 70, width: side - 140, height: side - 140))
        }
    }
}
