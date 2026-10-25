import SwiftUI

/// 접속 화면. 주소·포트·계정 이름은 저장하고, 암호는 저장하지 않는다.
struct ConnectView: View {
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = 5900
    @AppStorage("username") private var username = ""
    @State private var password = ""
    @State private var model = ViewerModel()
    @State private var showViewer = false

    private var canConnect: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && !password.isEmpty
            && (1...65535).contains(port)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac") {
                    TextField("주소 (예: macmini.local, 192.168.0.10)", text: $host)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("포트", value: $port, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                }
                Section {
                    TextField("계정 이름", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("암호", text: $password)
                        .textContentType(.password)
                } header: {
                    Text("맥 계정")
                } footer: {
                    Text("Mac의 시스템 설정 > 일반 > 공유 > 화면 공유가 켜져 있어야 합니다.")
                }
                if case .failed(let message) = model.phase {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button("접속") { connect() }
                        .disabled(!canConnect)
                }
            }
            .navigationTitle("VNCViewer")
        }
        .fullScreenCover(isPresented: $showViewer) {
            ViewerScreen(model: model)
        }
        .onChange(of: model.phase) { _, phase in
            if case .failed = phase { showViewer = false }
            if phase == .idle { showViewer = false }
        }
    }

    private func connect() {
        model.connect(
            host: host.trimmingCharacters(in: .whitespaces), port: UInt16(port),
            username: username, password: password)
        showViewer = true
    }
}
