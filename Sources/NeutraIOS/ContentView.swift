import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var vm = NeutraViewModel()
    @State private var prompt: String = ""
    @State private var showChats = false

    var body: some View {
        ZStack {
            Color(hex: 0x090B10).ignoresSafeArea()

            VStack(spacing: 0) {
                header

                if showChats {
                    chatList
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            if let session = vm.currentSession {
                                if session.messages.isEmpty {
                                    welcome
                                } else {
                                    ForEach(Array(session.messages.enumerated()), id: \.element.id) { index, msg in
                                        MessageRow(
                                            message: msg,
                                            isStreaming: vm.isBusy && index == session.messages.count - 1 && !msg.isUser
                                        )
                                        .id(msg.id)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .onChange(of: vm.currentSession?.messages.last?.text) { _, _ in
                        if let last = vm.currentSession?.messages.last {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                inputBar
            }
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: [.purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 38, height: 38)
                    .overlay(Text("✦").foregroundColor(.white).bold())

                VStack(alignment: .leading, spacing: 2) {
                    Text("NEUTRA").foregroundColor(.white).font(.system(size: 18, weight: .heavy))
                    Text(statusText).foregroundColor(.gray).font(.system(size: 12))
                }
            }
            Spacer()
            HStack(spacing: 8) {
                if let s = vm.currentSession, !s.messages.isEmpty {
                    Button { vm.clearCurrent() } label: {
                        Image(systemName: "trash")
                            .foregroundColor(.gray)
                            .frame(width: 40, height: 40)
                            .background(Color(hex: 0x131722))
                            .clipShape(Circle())
                    }
                }
                Button { showChats.toggle() } label: {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Color(hex: 0x131722))
                        .clipShape(Circle())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var statusText: String {
        switch vm.status {
        case .online: return "Qwen 3:4B · Online"
        case .thinking: return "Qwen 3 · думает..."
        case .typing: return "Qwen 3 · печатает..."
        }
    }

    private var chatList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Чаты").foregroundColor(.white).bold()
                Spacer()
                Button("+ Новый") { vm.newChat(); showChats = false }
                    .foregroundColor(.cyan)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(vm.sessions) { s in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.title).foregroundColor(.white).lineLimit(1)
                                Text("\(s.messages.count) сообщ.").foregroundColor(.gray).font(.caption)
                            }
                            Spacer()
                            if vm.sessions.count > 1 {
                                Button { vm.deleteChat(s.id) } label: {
                                    Image(systemName: "xmark").foregroundColor(.gray)
                                }
                            }
                        }
                        .padding(10)
                        .background(s.id == vm.currentSessionId ? Color.purple.opacity(0.2) : Color.clear)
                        .cornerRadius(12)
                        .onTapGesture { vm.selectChat(s.id); showChats = false }
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding(12)
        .background(Color(hex: 0x131722))
        .cornerRadius(20)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 60)
            Text("Чем помочь сегодня?").foregroundColor(.white).font(.title2).bold()
            Text("Прямой поток с вашего ПК · Без задержек").foregroundColor(.gray).font(.footnote)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom) {
            TextField("Спросите что угодно...", text: $prompt, axis: .vertical)
                .foregroundColor(.white)
                .padding(.vertical, 8)
                .lineLimit(1...5)

            Button {
                if vm.isBusy { vm.stop() } else { vm.send(prompt); prompt = "" }
            } label: {
                Image(systemName: vm.isBusy ? "stop.fill" : "arrow.up")
                    .foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(vm.isBusy ? Color.red.opacity(0.6) : Color.purple)
                    .clipShape(Circle())
            }
            .disabled(!vm.isBusy && prompt.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(hex: 0x131722))
        .cornerRadius(28)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let isStreaming: Bool

    var body: some View {
        if message.isUser {
            HStack {
                Spacer()
                Text(message.text)
                    .foregroundColor(.white)
                    .padding(12)
                    .background(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .cornerRadius(18)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                Text("✦")
                    .foregroundColor(.cyan)
                    .frame(width: 30, height: 30)
                    .background(Color(hex: 0x131722))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 6) {
                    if message.isError {
                        Text(message.text).foregroundColor(.red)
                    } else {
                        let blocks = parseMarkdown(message.text, isStreaming: isStreaming)
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                            switch block {
                            case .paragraph(let attributed):
                                Text(attributed).foregroundColor(.white)
                            case .code(let lang, let code):
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(lang)
                                        .font(.caption2)
                                        .foregroundColor(.gray)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(hex: 0x161B24))
                                    ScrollView(.horizontal) {
                                        Text(code)
                                            .font(.system(size: 13, design: .monospaced))
                                            .foregroundColor(Color(hex: 0xD6E2F0))
                                            .padding(12)
                                    }
                                }
                                .background(Color(hex: 0x0D1117))
                                .cornerRadius(10)
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color(hex: 0x131722))
                .cornerRadius(18)
            }
        }
    }
}

enum MdBlock {
    case paragraph(AttributedString)
    case code(String, String)
}

func parseMarkdown(_ text: String, isStreaming: Bool) -> [MdBlock] {
    var blocks: [MdBlock] = []
    let lines = text.components(separatedBy: "\n")
    var i = 0
    var para = ""

    func flush() {
        if !para.isEmpty {
            blocks.append(.paragraph(inlineAttributed(para)))
            para = ""
        }
    }

    while i < lines.count {
        let line = lines[i]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") {
            flush()
            let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            var code = ""
            i += 1
            while i < lines.count {
                if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    i += 1
                    break
                }
                code += lines[i]
                if i < lines.count - 1 { code += "\n" }
                i += 1
            }
            blocks.append(.code(lang.isEmpty ? "text" : lang, code.trimmingCharacters(in: .newlines)))
            continue
        }
        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            flush()
        } else {
            if !para.isEmpty { para += "\n" }
            para += line
        }
        i += 1
    }
    flush()

    if isStreaming {
        if let last = blocks.last, case .paragraph(var attr) = last {
            attr += AttributedString(" ▍", attributes: AttributeContainer([.foregroundColor: UIColor.cyan]))
            blocks[blocks.count - 1] = .paragraph(attr)
        } else {
            blocks.append(.paragraph(AttributedString("▍", attributes: AttributeContainer([.foregroundColor: UIColor.cyan]))))
        }
    }
    return blocks
}

func inlineAttributed(_ src: String) -> AttributedString {
    var result = AttributedString(src)
    if let regex = try? NSRegularExpression(pattern: "\\*\\*(.+?)\\*\\*") {
        let ns = src as NSString
        for m in regex.matches(in: src, range: NSRange(location: 0, length: ns.length)).reversed() {
            if let r = Range(m.range(at: 1), in: src) {
                let inner = String(src[r])
                if let range = result.range(of: inner) {
                    result[range].font = .system(size: 15, weight: .bold)
                }
            }
        }
    }
    if let regex = try? NSRegularExpression(pattern: "`([^`]+)`") {
        let ns = src as NSString
        for m in regex.matches(in: src, range: NSRange(location: 0, length: ns.length)).reversed() {
            if let r = Range(m.range(at: 1), in: src) {
                let inner = String(src[r])
                if let range = result.range(of: inner) {
                    result[range].font = .system(size: 14, design: .monospaced)
                    result[range].foregroundColor = .cyan
                }
            }
        }
    }
    return result
}

extension Color {
    init(hex: Int) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}