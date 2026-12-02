import SwiftUI

/// A service's secret key: paste, test, save in iCloud Keychain (so the other device has it too).
struct ServiceKeyField: View {
    let account: String
    let name: String
    var hint = ""
    var link: URL?
    @State private var key: String
    @State private var status: Status = .idle

    enum Status: Equatable { case idle, testing, ok, failed(String) }

    init(account: String, name: String, hint: String = "", link: URL? = nil) {
        self.account = account
        self.name = name
        self.hint = hint
        self.link = link
        _key = State(initialValue: Keychain.key(account) ?? "")
    }

    init(_ service: TextService) {
        self.init(account: service.account ?? "", name: service.name, hint: service.keyHint, link: service.console)
    }

    init(_ service: SpeechService) {
        self.init(account: service.account ?? "", name: service.name, hint: service.keyHint, link: service.console)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SecureField("\(name) key", text: $key, prompt: Text(hint.isEmpty ? "Paste your \(name) key" : "Paste your key, \(hint)"))
                    .labelsHidden()
                    #if os(macOS)
                    .textFieldStyle(.roundedBorder)
                    #else
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    #endif
                    .frame(maxWidth: .infinity)
                    .onSubmit(test)
                Button(status == .testing ? "Testing…" : "Save and test", action: test)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || status == .testing)
                    #if os(iOS)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    #endif
            }
            HStack(spacing: 6) {
                switch status {
                case .idle:
                    if let link {
                        Link(destination: link) { Text("Get a key at \(link.host() ?? name)").underline() }
                            .foregroundStyle(.secondary)
                    }
                case .testing:
                    ProgressView().controlSize(.mini)
                case .ok:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Works. Saved in iCloud Keychain.")
                case let .failed(message):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).lineLimit(2)
                }
            }
            #if os(macOS)
            .font(.caption)
            #else
            .font(.footnote)
            #endif
        }
    }

    private func test() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        status = .testing
        Task {
            switch await Chat.validate(account, key: k) {
            case .success:
                Keychain.setKey(k, for: account)
                status = .ok
            case let .failure(error):
                status = .failed(error.localizedDescription)
            }
        }
    }
}

/// A model name kept under `key` in the settings; empty means `placeholder`, the service's default.
struct ModelField: View {
    @AppStorage private var value: String
    let placeholder: String

    init(key: String, placeholder: String) {
        _value = AppStorage(wrappedValue: "", key)
        self.placeholder = placeholder
    }

    var body: some View {
        TextField("Model", text: $value, prompt: Text(placeholder))
            .labelsHidden()
            #if os(macOS)
            .textFieldStyle(.roundedBorder)
            .frame(width: 220)
            #else
            .multilineTextAlignment(.trailing)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            #endif
    }
}
