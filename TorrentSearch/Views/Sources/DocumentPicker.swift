import SwiftUI
import UniformTypeIdentifiers

/// 使用 UIKit 原生 UIDocumentPickerViewController 选择模块 ZIP。
/// SwiftUI .fileImporter 在部分真机 iOS 上存在无法点选文件的兼容问题，这里改用 UIKit 封装。
struct ModuleDocumentPicker: UIViewControllerRepresentable {
    let onPicked: (Result<URL, Error>) -> Void
    let onCancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPicked: onPicked, onCancelled: onCancelled)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // asCopy: true 由系统把文件复制到 App 临时目录，回调后可直接读取
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.zipArchive, .item],
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPicked: (Result<URL, Error>) -> Void
        private let onCancelled: () -> Void

        init(
            onPicked: @escaping (Result<URL, Error>) -> Void,
            onCancelled: @escaping () -> Void
        ) {
            self.onPicked = onPicked
            self.onCancelled = onCancelled
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                onCancelled()
                return
            }
            onPicked(.success(url))
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancelled()
        }
    }
}
