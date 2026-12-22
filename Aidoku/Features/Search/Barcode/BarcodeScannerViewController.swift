//
//  BarcodeScannerViewController.swift
//  Aidoku
//
//  Camera view that reads the ISBN barcode on the back of a book.
//

import AVFoundation
import UIKit

final class BarcodeScannerViewController: UIViewController {
    private let onScan: (String) -> Void

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "Aidoku.BarcodeScanner")
    private lazy var previewLayer = AVCaptureVideoPreviewLayer(session: session)
    private let batch: Bool
    private var seen = Set<String>()
    private var hasScanned = false

    private let messageLabel = {
        let label = UILabel()
        label.text = NSLocalizedString("SCAN_BARCODE_TEXT")
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    /// - Parameter onScan: Called once with a valid ISBN, after the scanner has been dismissed.
    init(batch: Bool = false, onScan: @escaping (String) -> Void) {
        self.batch = batch
        self.onScan = onScan
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("SCAN_BARCODE")
        view.backgroundColor = .black
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel,
            primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            }
        )

        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
        view.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            messageLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            messageLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -32)
        ])

        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                if !granted || !self.configureSession() {
                    self.messageLabel.text = NSLocalizedString("CAMERA_UNAVAILABLE_TEXT")
                }
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = view.bounds
        updateOrientation()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sessionQueue.async { [session] in
            session.stopRunning()
        }
    }

    private func configureSession() -> Bool {
        let output = AVCaptureMetadataOutput()
        guard
            let device = AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input),
            session.canAddOutput(output)
        else { return false }

        session.beginConfiguration()
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()

        // the available types are only known once the output has been added
        guard output.availableMetadataObjectTypes.contains(.ean13) else { return false }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.ean13]

        updateOrientation()
        sessionQueue.async { [session] in
            session.startRunning()
        }
        return true
    }

    private func updateOrientation() {
        guard
            let connection = previewLayer.connection,
            connection.isVideoOrientationSupported,
            let orientation = view.window?.windowScene?.interfaceOrientation,
            let videoOrientation = AVCaptureVideoOrientation(rawValue: orientation.rawValue)
        else { return }
        connection.videoOrientation = videoOrientation
    }
}

// MARK: AVCaptureMetadataOutputObjectsDelegate
extension BarcodeScannerViewController: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        // japanese books have a second barcode for the price, which isn't a valid isbn
        let codes = metadataObjects
            .compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        if batch {
            for code in codes where BookLookup.isValidISBN(code) || CatalogueSearch.upc(code) != nil {
                guard seen.insert(code).inserted else { continue }
                onScan(code)
                messageLabel.text = "\(seen.count) · \(code)"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            return
        }
        let isbn = codes.first(where: BookLookup.isValidISBN)
        guard !hasScanned, let isbn else { return }
        hasScanned = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss(animated: true) { [onScan] in
            onScan(isbn)
        }
    }
}
