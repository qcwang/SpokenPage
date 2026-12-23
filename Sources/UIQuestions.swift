import SwiftUI

struct BriefChat: View {
    @ObservedObject var store: AppStore
    let project: Project
    @UIState private var input = ""
    @FocusState private var typing: Bool

    private var turns: [BriefExchange] { project.questions ?? [] }
    private var available: Bool {
        !project.text(.minutes).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var question: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var tooLong: Bool { question.unicodeScalars.count > 500 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("简报问答", systemImage: "bubble.left.and.bubble.right")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(Ink.teal)
                Text("仅引用当前简报原文").foregroundStyle(Ink.secondary)
                Spacer()
                if !turns.isEmpty { Text("\(turns.count) 条提问").foregroundStyle(Ink.secondary) }
            }
            .font(.system(size: 13)).frame(height: 46)
            if turns.isEmpty {
                VStack(spacing: 14) {
                    Text("想从简报里了解什么？").font(.system(size: 19, weight: .semibold))
                    HStack(spacing: 10) {
                        ForEach(["讨论了什么？", "做了哪些决定？", "有哪些待办事项？"], id: \.self) { item in
                            Button(item) { send(item) }
                                .buttonStyle(PaperButton(height: 32, horizontal: 12))
                                .disabled(store.busy || !available)
                        }
                    }
                    Text("问答记录随这条录音保存在本机").font(.system(size: 13)).foregroundStyle(Ink.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 22) {
                            ForEach(turns) { turn in exchange(turn) }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 6).padding(.top, 6)
                    }
                    .onAppear { reader.scrollTo("end", anchor: .bottom) }
                    .onChange(of: turns.last?.id) { _, _ in reader.scrollTo("end", anchor: .bottom) }
                    .onChange(of: turns.last?.answer) { _, _ in reader.scrollTo("end", anchor: .bottom) }
                }
            }
            if !available {
                Text("这份简报已清空，生成或填写简报后可继续提问。").foregroundStyle(Ink.secondary)
                    .padding(.vertical, 18)
            } else {
                HStack(spacing: 10) {
                    TextField("输入关于这份简报的问题", text: $input, axis: .vertical)
                        .lineLimit(1...4).textFieldStyle(.plain).focused($typing)
                        .font(.system(size: 16)).onSubmit { send(question) }
                        .onAppear { typing = true }
                    if tooLong {
                        Text("最多 500 字").font(.caption).foregroundStyle(.red)
                    }
                    Button { send(question) } label: {
                        Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white).frame(width: 34, height: 34)
                            .background(Ink.teal, in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("发送问题").help("发送问题（回车）")
                    .disabled(store.busy || question.isEmpty || tooLong)
                    .opacity(store.busy || question.isEmpty || tooLong ? 0.4 : 1)
                }
                .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 9)
                .background(.white, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(typing ? Ink.teal.opacity(0.65) : Ink.hairline))
                .padding(.top, 8).padding(.bottom, 18)
            }
        }
    }

    private func send(_ text: String) {
        if store.ask(text, in: project.id) {
            if text == question { input = "" }
            typing = true
        }
    }

    private func exchange(_ turn: BriefExchange) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .trailing, spacing: 5) {
                Text(turn.date, format: .dateTime.year().month().day().hour().minute())
                    .font(.system(size: 12)).foregroundStyle(Ink.secondary)
                Text(verbatim: turn.question).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Ink.selected, in: RoundedRectangle(cornerRadius: 14))
            }.padding(.leading, 60).frame(maxWidth: .infinity, alignment: .trailing)
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "doc.text").foregroundStyle(Ink.teal).padding(.top, 3)
                VStack(alignment: .leading, spacing: 6) {
                    if turn.version != project.briefVersion {
                        Text("基于早期版本的简报").font(.caption).foregroundStyle(Ink.secondary)
                    }
                    if let answer = turn.answer {
                        DraftReader.inline(answer.replacingOccurrences(of: "(?m)^- ", with: "• ", options: .regularExpression))
                            .textSelection(.enabled).lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if store.questionID == turn.id {
                        Text("正在查找原文…").foregroundStyle(Ink.secondary)
                    } else {
                        HStack {
                            Text("回答已中断").foregroundStyle(Ink.secondary)
                            Button("重新提问") { send(turn.question) }.buttonStyle(.link)
                                .disabled(store.busy || !available)
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Ink.paper, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.hairline))
            .padding(.trailing, 44)
        }
        .font(.system(size: 16))
    }
}
