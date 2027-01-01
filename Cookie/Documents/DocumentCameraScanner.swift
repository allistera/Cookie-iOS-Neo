import AVFoundation
import SwiftUI
import UIKit
import VisionKit

enum CameraAccessOutcome: Equatable {
    case authorized
    case denied
    case unavailable
}

@MainActor
enum CameraPermissionGate {
    /// Requests camera access strictly when the user first taps "Scan with camera".
    static func requestOnFirstNeed() async -> CameraAccessOutcome {
        guard VNDocumentCameraViewController.isSupported else {
            return .unavailable
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return .authorized
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .authorized : .denied
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }
}

/// Wraps VisionKit's native document scanner and combines scanned pages into a
/// single PDF ready for multipart upload to `POST /files`.
struct DocumentCameraScanner: UIViewControllerRepresentable {
    let onScannedPDF: (Data, String) -> Void
    let onCancel: () -> Void
    let onFailure: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScannedPDF: onScannedPDF, onCancel: onCancel, onFailure: onFailure)
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @MainActor VNDocumentCameraViewControllerDelegate {
        let onScannedPDF: (Data, String) -> Void
        let onCancel: () -> Void
        let onFailure: (String) -> Void

        init(
            onScannedPDF: @escaping (Data, String) -> Void,
            onCancel: @escaping () -> Void,
            onFailure: @escaping (String) -> Void
        ) {
            self.onScannedPDF = onScannedPDF
            self.onCancel = onCancel
            self.onFailure = onFailure
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            onFailure("Scanning didn’t finish. Try again.")
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            Task { @MainActor in
                do {
                    let writer = try ScanWriter()
                    for index in 0..<scan.pageCount {
                        try Task.checkCancellation()
                        try await writer.append(scan.imageOfPage(at: index))
                    }
                    let data = try await writer.finish()
                    let stamp = CookieDateFormatters.format(Date(), dateFormat: "yyyy-MM-dd-HHmm")
                    onScannedPDF(data, "Scanned-\(stamp).pdf")
                } catch let error as DocumentImport.Failure {
                    onFailure(error.localizedDescription)
                } catch {
                    onFailure("Couldn’t create a PDF from the scanned pages.")
                }
            }
        }
    }
}

/// Write and release one page at a time instead of retaining every camera image.
private actor ScanWriter {
    private let url: URL
    private let context: CGContext

    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else {
            throw DocumentImport.Failure.unreadable
        }
        self.url = url
        self.context = context
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func append(_ image: UIImage) throws {
        autoreleasepool {
            var page = CGRect(origin: .zero, size: image.size)
            let box = NSData(bytes: &page, length: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: box] as CFDictionary)
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            image.draw(in: page)
            UIGraphicsPopContext()
            context.endPDFPage()
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= DocumentImport.maxFileBytes else { throw DocumentImport.Failure.tooLarge }
    }

    func finish() async throws -> Data {
        context.closePDF()
        return try await DocumentImport.read(url)
    }
}
