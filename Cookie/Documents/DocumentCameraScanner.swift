import AVFoundation
import PDFKit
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

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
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
            let pdf = PDFDocument()
            for index in 0..<scan.pageCount {
                let image = scan.imageOfPage(at: index)
                if let page = PDFPage(image: image) {
                    pdf.insert(page, at: index)
                }
            }
            guard let data = pdf.dataRepresentation(), !data.isEmpty else {
                onFailure("Couldn’t create a PDF from the scanned pages.")
                return
            }
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmm"
            let filename = "Scanned-\(formatter.string(from: Date())).pdf"
            onScannedPDF(data, filename)
        }
    }
}
