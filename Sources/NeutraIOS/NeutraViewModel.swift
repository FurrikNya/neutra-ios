import Foundation
import SwiftUI
import UIKit

struct ChatMessage: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    let isUser: Bool
    var isError: Bool = false

    init(id: UUID = UUID(), text: String, isUser: Bool, isError: Bool = false) {
        self.id = id
        self.text = text
        self.isUser = isUser
        self.isError = isError
    }
}

struct ChatSession: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var messages: [ChatMessage]

    init(id: UUID = UUID(), title: String = "Новый чат", messages: [ChatMessage] = []) {
        self.id = id
        self.title = title
        self.messages = messages
    }
}

enum ChatStatus {
    case online, thinking, typing
}

final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var _done = false
    private var _continuation: CheckedContinuation<Void, Never>?

    var done: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _done }
        set { lock.lock(); _done = newValue; lock.unlock() }
    }

    func waitDone() async {
        await withCheckedContinuation { cont in
            lock.lock()
            if _done {
                lock.unlock()
                cont.resume()
            } else {
                _continuation = cont
                lock.unlock()
            }
        }
    }

    func complete() {
        lock.lock()
        _done = true
        let cont = _continuation
        _continuation = nil
        lock.unlock()
        cont?.resume()
    }

    func reset() {
        lock.lock()
        _done = false
        _continuation = nil
        lock.unlock()
    }
}

@MainActor
final class NeutraViewModel: ObservableObject {
    @Published var sessions: [ChatSession] = []
    @Published var currentSessionId: UUID?
    @Published var status: ChatStatus = .online
    @Published var serverURL: String = "https://epic-quail-0608.a.tuna.free"
    @Published var apiKey: String = "my_secret_123"

    private var streamTask: Task<Void, Never>?
    private var typingTask: Task<Void, Never>?
    private var receiveBuffer: [Character] = []
    private let streamState = StreamState()

    private let prefsKey = "neutra_sessions_v1"

    init() {
        load()
        if sessions.isEmpty {
            let s = ChatSession()
            sessions = [s]
            currentSessionId = s.id
        } else if currentSessionId == nil {
            currentSessionId = sessions.first?.id
        }
    }

    var currentSession: ChatSession? {
        sessions.first { $0.id == currentSessionId }
    }

    var isBusy: Bool { status != .online }

    func save() {
        do {
            let data = try JSONEncoder().encode(sessions)
            UserDefaults.standard.set(data, forKey: prefsKey)
            if let id = currentSessionId {
                UserDefaults.standard.set(id.uuidString, forKey: prefsKey + "_current")
            }
        } catch {}
    }

    func load() {
        if let data = UserDefaults.standard.data(forKey: prefsKey),
           let decoded = try? JSONDecoder().decode([ChatSession].self, from: data) {
            sessions = decoded
        }
        if let idStr = UserDefaults.standard.string(forKey: prefsKey + "_current"),
           let id = UUID(uuidString: idStr) {
            currentSessionId = id
        }
    }

    func newChat() {
        stop()
        let s = ChatSession()
        sessions.append(s)
        currentSessionId = s.id
        save()
    }

    func selectChat(_ id: UUID) {
        stop()
        currentSessionId = id
        save()
    }

    func deleteChat(_ id: UUID) {
        guard sessions.count > 1 else { return }
        if currentSessionId == id { stop() }
        sessions.removeAll { $0.id == id }
        if currentSessionId == id { currentSessionId = sessions.first?.id }
        save()
    }

    func clearCurrent() {
        guard !isBusy, let idx = sessions.firstIndex(where: { $0.id == currentSessionId }) else { return }
        sessions[idx].messages.removeAll()
        save()
    }

    func send(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isBusy, let sid = currentSessionId,
              let sIdx = sessions.firstIndex(where: { $0.id == sid }) else { return }

        if sessions[sIdx].title == "Новый чат" {
            sessions[sIdx].title = String(clean.prefix(40))
        }

        sessions[sIdx].messages.append(ChatMessage(text: clean, isUser: true))
        sessions[sIdx].messages.append(ChatMessage(text: "", isUser: false))
        let aiIndex = sessions[sIdx].messages.count - 1

        let history = sessions[sIdx].messages.prefix(aiIndex).map { msg in
            ["role": msg.isUser ? "user" : "assistant", "content": msg.text]
        }

        receiveBuffer.removeAll()
        streamState.reset()
        status = .thinking

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.streamFromServer(history: Array(history)) { chunk in
                    await MainActor.run {
                        self.receiveBuffer.append(contentsOf: chunk)
                        if self.status == .thinking {
                            self.status = .typing
                            self.startTypingTimer(sessionId: sid)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.streamState.complete()
                    self.typingTask?.cancel()
                    if let idx = self.sessions.firstIndex(where: { $0.id == sid }),
                       let mIdx = self.sessions[idx].messages.indices.last,
                       !self.sessions[idx].messages[mIdx].isUser {
                        self.sessions[idx].messages[mIdx] = ChatMessage(
                            text: "Ошибка соединения: \(error.localizedDescription)",
                            isUser: false,
                            isError: true
                        )
                    }
                    self.status = .online
                }
            }
            await MainActor.run {
                self.streamState.complete()
            }
            await self.typingTask?.value
            await MainActor.run {
                if self.currentSessionId == sid {
                    self.status = .online
                }
                self.save()
            }
        }
    }

    private func startTypingTimer(sessionId: UUID) {
        typingTask?.cancel()
        let state = streamState
        typingTask = Task { [weak self] in
            guard let self else { return }

            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
                group.addTask {
                    await state.waitDone()
                }
                await group.next()
                group.cancelAll()
            }

            while !Task.isCancelled {
                let ch: Character? = await MainActor.run {
                    if !self.receiveBuffer.isEmpty {
                        return self.receiveBuffer.removeFirst()
                    } else {
                        return nil
                    }
                }

                if let ch {
                    await MainActor.run {
                        if let idx = self.sessions.firstIndex(where: { $0.id == sessionId }),
                           let mIdx = self.sessions[idx].messages.indices.last,
                           !self.sessions[idx].messages[mIdx].isUser {
                            self.sessions[idx].messages[mIdx].text.append(ch)
                        }
                    }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                } else {
                    if state.done { break }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        typingTask?.cancel()
        streamTask = nil
        typingTask = nil
        streamState.complete()
        status = .online
        save()
    }

    private func streamFromServer(
        history: [[String: String]],
        onToken: @escaping @Sendable (String) async -> Void
    ) async throws {
        guard let url = URL(string: serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat") else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "X-API-Key")

        let body: [String: Any] = ["messages": history]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        var buffer = Data()
        for try await byte in bytes {
            buffer.append(byte)
            if let str = decodeUtf8Safe(buffer) {
                buffer.removeAll(keepingCapacity: true)
                if !str.isEmpty {
                    await onToken(str)
                }
            }
        }
        if let rest = decodeUtf8Safe(buffer), !rest.isEmpty {
            await onToken(rest)
        }
    }
}

private func decodeUtf8Safe(_ data: Data) -> String? {
    guard !data.isEmpty else { return nil }
    let b0 = data[0]
    let expected: Int
    switch b0 {
    case 0x00..<0x80: expected = 1
    case 0xC0..<0xE0: expected = 2
    case 0xE0..<0xF0: expected = 3
    case 0xF0..<0xF8: expected = 4
    default: return nil
    }
    guard data.count >= expected else { return nil }
    let slice = data.prefix(expected)
    return String(data: slice, encoding: .utf8)
}