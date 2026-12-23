#if os(iOS)
import Foundation
import SwiftUI

private nonisolated final class MixerChatTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated enum MixerServer {
    private nonisolated enum Failure: LocalizedError {
        case address, model, input, response, size, redirect, status(Int)

        var errorDescription: String? {
            switch self {
            case .address:
                return "Enter the server root with HTTPS. HTTP is allowed only for a local IP address, localhost or a .local name. Remove credentials, paths and parameters."
            case .model: return "Enter the installed Ollama model name, including its tag if needed."
            case .input: return "The message is empty or too long. Try a shorter question."
            case .response: return "The server did not return a completed Ollama reply."
            case .size: return "The server response is too large. Try asking for a shorter answer."
            case .redirect: return "Redirect blocked. Enter the final Ollama server address."
            case .status(404): return "Check the server address and make sure that model is installed."
            case .status(let code): return "The chat server returned HTTP \(code)."
            }
        }
    }

    private nonisolated struct Message: Codable {
        let role: String
        let content: String
    }

    private nonisolated struct RequestBody: Encodable {
        let model: String
        let messages: [Message]
        let stream = false
    }

    private nonisolated struct Answer: Decodable {
        let message: Message
        let done: Bool
    }

    private static func localHost(_ host: String) -> Bool {
        if ["localhost", "::1", "[::1]"].contains(host) { return true }
        if host.hasSuffix(".local") {
            return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let bytes = parts.compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == host else { return false }
        return bytes[0] == 127 || bytes[0] == 10 ||
            (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
            (bytes[0] == 192 && bytes[1] == 168)
    }

    static func endpoint(server: String, model: String) throws -> URL {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/+")
        guard !model.isEmpty, model.utf8.count <= 192, model.first?.isLetter == true || model.first?.isNumber == true,
              model.rangeOfCharacter(from: allowed.inverted) == nil,
              !model.contains(".."), !model.contains("//") else { throw Failure.model }
        guard server.utf8.count <= 512, !server.contains("%"), !server.contains("\\"),
              var parts = URLComponents(string: server, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              scheme == "https" || (scheme == "http" && localHost(host)) else { throw Failure.address }
        if let port = parts.port, !(1...65535).contains(port) { throw Failure.address }
        parts.path = "/api/chat"
        guard let url = parts.url else { throw Failure.address }
        return url
    }

    @concurrent
    static func reply(server: String, model: String, instructions: String, prompt: String) async throws -> String {
        try Task.checkCancellation()
        let url = try endpoint(server: server, model: model)
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              prompt.utf8.count <= 131_072, instructions.utf8.count <= 32_768 else { throw Failure.input }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 180
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: MixerChatTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(RequestBody(model: model, messages: [
            Message(role: "system", content: instructions), Message(role: "user", content: prompt)
        ]))
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await readAnswer(session: session, request: request)
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private static func readAnswer(session: URLSession, request: URLRequest) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.response }
        if (300...399).contains(http.statusCode) { throw Failure.redirect }
        guard http.statusCode == 200 else { throw Failure.status(http.statusCode) }
        let limit = 1_048_576
        guard response.expectedContentLength <= Int64(limit) else { throw Failure.size }
        var data = Data()
        for try await byte in bytes {
            if data.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            guard data.count < limit else { throw Failure.size }
            data.append(byte)
        }
        try Task.checkCancellation()
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              answer.done, answer.message.role == "assistant" else { throw Failure.response }
        let text = answer.message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.response }
        guard text.utf8.count <= 65_536 else { throw Failure.size }
        return text
    }
}

struct MixerServerSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mixer.chat.server") private var server = ""
    @AppStorage("mixer.chat.model") private var model = ""
    @State private var remote = false
    @State private var address = ""
    @State private var modelName = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Model source", selection: $remote) {
                        Text("On iPhone").tag(false)
                        Text("Ollama").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    if remote {
                        Text("After you save, your questions and recent chat history go to the server you choose. Use a server you trust. Mixer never switches servers automatically.")
                    } else {
                        Text("Use Apple Intelligence on this iPhone when available. Mixer will not send chat messages to an Ollama server.")
                    }
                }
                if remote {
                    Section {
                        TextField("http://my-computer.local:11434", text: $address)
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Ollama server address")
                        TextField("Installed model name", text: $modelName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Ollama server")
                    } footer: {
                        Text("Use the computer’s network address. Localhost refers to your iPhone. Local HTTP is unencrypted. For other hosts, use HTTPS. Saving does not connect or download a model.")
                    }
                }
                if let errorText {
                    Text(errorText).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Chat model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                remote = !server.isEmpty
                address = server
                modelName = model
            }
            .onChange(of: remote) { errorText = nil }
            .onChange(of: address) { errorText = nil }
            .onChange(of: modelName) { errorText = nil }
        }
    }

    private func save() {
        if remote {
            let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                _ = try MixerServer.endpoint(server: host, model: name)
                model = name
                server = host
            } catch {
                errorText = error.localizedDescription
                return
            }
        } else {
            server = ""
            model = ""
        }
        dismiss()
    }
}
#endif
