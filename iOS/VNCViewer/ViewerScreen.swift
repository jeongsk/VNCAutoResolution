import RFBClient
import SwiftUI
import UIKit

/// 원격 화면. 핀치로 확대, 드래그로 이동, 탭으로 클릭. 툴바에서 키보드와 접속 끊기.
struct ViewerScreen: View {
    let model: ViewerModel
    @State private var keyboardShown = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                RemoteScreenView(model: model, keyboardShown: $keyboardShown)
                    .ignoresSafeArea(.container, edges: .bottom)
                if model.image == nil {
                    ProgressView(model.phase == .connecting ? "접속 중…" : "화면을 받는 중…")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("끊기") { model.disconnect() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        keyboardShown.toggle()
                    } label: {
                        Image(systemName: keyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                    }
                    .disabled(model.image == nil)
                }
            }
        }
    }

    private var title: String {
        if case .connected(let name) = model.phase { return name }
        return ""
    }
}

/// UIScrollView(확대·이동) 안에 화면 이미지를 둔다. 키보드 입력은 `KeyInputView`가 받는다.
private struct RemoteScreenView: UIViewRepresentable {
    let model: ViewerModel
    @Binding var keyboardShown: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .black
        scroll.delegate = context.coordinator
        scroll.maximumZoomScale = 4
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.addSubview(context.coordinator.imageView)
        scroll.addSubview(context.coordinator.keyInput)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        scroll.addGestureRecognizer(tap)
        context.coordinator.scrollView = scroll
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let c = context.coordinator
        c.model = model
        c.update(image: model.image, generation: model.sizeGeneration)
        if keyboardShown != c.keyInput.isFirstResponder {
            if keyboardShown { c.keyInput.becomeFirstResponder() } else { c.keyInput.resignFirstResponder() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var model: ViewerModel
        let imageView = UIImageView()
        let keyInput = KeyInputView()
        weak var scrollView: UIScrollView?
        private var fittedGeneration = -1
        private var imageSize = CGSize.zero

        init(model: ViewerModel) {
            self.model = model
            super.init()
            imageView.contentMode = .scaleToFill
            imageView.layer.magnificationFilter = .nearest
            keyInput.onText = { [weak self] in self?.model.type($0) }
            keyInput.onKey = { [weak self] in self?.model.press($0) }
        }

        func update(image: CGImage?, generation: Int) {
            guard let image, let scroll = scrollView else { return }
            imageView.image = UIImage(cgImage: image)
            let size = CGSize(width: image.width, height: image.height)
            guard size != imageSize || generation != fittedGeneration else { return }
            imageSize = size
            fittedGeneration = generation
            // 화면 크기가 바뀌면 전체가 보이게 맞춘다. 이미지 뷰 좌표 = 프레임버퍼 픽셀 좌표.
            scroll.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: size)
            scroll.contentSize = size
            let bounds = scroll.bounds.size
            let fit = bounds.width > 0 ? min(bounds.width / size.width, bounds.height / size.height) : 1
            scroll.minimumZoomScale = fit
            scroll.zoomScale = fit
            centerContent(scroll)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent(scrollView) }

        private func centerContent(_ scroll: UIScrollView) {
            let x = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
            let y = max(0, (scroll.bounds.height - scroll.contentSize.height) / 2)
            scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard imageView.image != nil else { return }
            let p = gesture.location(in: imageView)
            guard p.x >= 0, p.y >= 0, p.x < imageSize.width, p.y < imageSize.height else { return }
            model.click(x: Int(p.x), y: Int(p.y))
        }
    }
}

/// 보이지 않는 키 입력 뷰. 글자는 keysym으로, 지우기는 BackSpace로 보낸다. 키보드 위에 Esc·Tab 버튼을 둔다.
final class KeyInputView: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onKey: ((UInt32) -> Void)?

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }   // 비어 있어도 deleteBackward가 오도록.

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable

    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onKey?(Keysym.backSpace) }

    private lazy var accessory: UIView = {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        bar.items = [
            UIBarButtonItem(title: "Esc", primaryAction: UIAction { [weak self] _ in self?.onKey?(Keysym.escape) }),
            UIBarButtonItem(title: "Tab", primaryAction: UIAction { [weak self] _ in self?.onKey?(Keysym.tab) }),
            .flexibleSpace(),
        ]
        return bar
    }()

    override var inputAccessoryView: UIView? { accessory }
}
