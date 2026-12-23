import SwiftUI

struct DocumentPane: View {
    @ObservedObject var store: AppStore
    let project: Project
    @FocusState private var renaming: Bool
    @UIState private var editing: DraftKind?
    @FocusState private var editorFocused: DraftKind?
    private var chatting: Bool { store.focus == .minutes && store.showingQuestions }

    private var canGenerate: Bool {
        !store.busy && !project.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func locked(_ kind: DraftKind) -> Bool {
        store.jobID == project.id && store.jobKind == kind
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 680
            let narrow = geo.size.width < 780
            let inset: CGFloat = narrow ? 18 : 28
            VStack(spacing: 0) {
                titleBar(compact: compact)
                AudioStrip(store: store, duration: project.duration, compact: compact || chatting,
                           showWaveform: !chatting)
                Rectangle().fill(Ink.hairline).frame(height: 1)
                HStack(spacing: narrow ? 7 : 18) {
                    ForEach(DraftKind.allCases, id: \.self) { kind in
                        draftTab(kind, compact: narrow || compact)
                    }
                    Spacer(minLength: 4)
                    saveStatus(iconOnly: narrow && !chatting && store.focus == .minutes && !project.text(.minutes).isEmpty)
                    if store.focus == .minutes && editing == nil &&
                        (!project.text(.minutes).isEmpty || project.questions?.isEmpty == false) {
                        Button { store.showingQuestions.toggle() } label: {
                            Label(chatting ? "返回简报" : "提问", systemImage: chatting ? "chevron.left" : "bubble.left.and.bubble.right")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Ink.teal)
                                .padding(.horizontal, 11).frame(height: 34)
                                .background(Ink.selected, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain).fixedSize()
                        .help(chatting ? "返回简报纪要" : "向这份简报提问，查看历史问答")
                    }
                    if !chatting {
                        if !project.text(store.focus).isEmpty || editing == store.focus || store.focus == .transcript {
                            editButton
                        }
                        generationButton
                    }
                }
                .padding(.top, compact ? 0 : 9)
                .frame(height: compact ? 52 : 65, alignment: .bottom)
                Rectangle().fill(Ink.hairline).frame(height: 1)
                // Keep each tab mounted so tab switches preserve its scroll position.
                ZStack {
                    ForEach(DraftKind.allCases, id: \.self) { kind in
                        let active = store.focus == kind && !chatting
                        manuscript(kind, compact: compact)
                            .opacity(active ? 1 : 0)
                            .disabled(!active)
                            .allowsHitTesting(active)
                            .accessibilityHidden(!active)
                    }
                    if chatting { BriefChat(store: store, project: project) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.leading, inset)
            .padding(.trailing, compact ? 18 : 22)
        }
        .background(.white.opacity(0.48))
        .onChange(of: store.focus) { _, _ in editing = nil; store.showingQuestions = false }
        .onChange(of: store.jobKind) { _, job in
            if store.jobID == project.id && editing == job { editing = nil }
        }
    }

    private func titleBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            TextField("未命名录音", text: Binding(get: { project.title }, set: { value in
                if store.current?.id == project.id { store.rename(value) }
            }))
            .textFieldStyle(.plain)
            .focused($renaming)
            .foregroundStyle(renaming || project.title.isEmpty ? Ink.text : Color.clear)
            .overlay(alignment: .leading) {
                if !renaming && !project.title.isEmpty {
                    Text(project.title).lineLimit(1).truncationMode(.tail)
                        .contentShape(Rectangle()).onTapGesture { renaming = true }
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: compact ? 24 : 32, weight: .bold))
            .accessibilityLabel("录音标题")
            .help(project.title.isEmpty ? "点击修改标题" : project.title + " · 点击修改标题")
            speakerMenu
            Menu {
                Button("重新转写", action: store.transcribe).disabled(store.busy)
                Button("删除录音和稿件…", role: .destructive) { store.delete(project.id) }
                    .disabled(store.busy)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16)).frame(width: 28, height: 32)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("录音操作").help("重新转写、删除")
        }
        .frame(height: compact ? 58 : 81)
    }

    private var speakerMenu: some View {
        Menu {
            Button("自动识别并重新转写") { store.transcribe(speakers: 0) }
            Menu("指定人数重新转写") {
                ForEach(2...8, id: \.self) { count in
                    Button("\(count) 人") { store.transcribe(speakers: count) }
                }
            }
            Button("普通转写（不区分）") { store.transcribe(speakers: 1) }
            if project.previousTranscript != nil {
                Divider()
                Button("恢复上次转写前的原稿…", action: store.restoreTranscript)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "person.2")
                Text("区分说话人")
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Ink.teal)
            .padding(.horizontal, 9).frame(height: 30)
            .background(Ink.selected, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .disabled(store.busy)
        .accessibilityLabel("区分说话人")
        .help("按声音标注说话人A、B、C。新录音默认自动识别，同一录音内标签保持一致。")
    }

    private func saveStatus(iconOnly: Bool) -> some View {
        Button { store.save() } label: {
            HStack(spacing: 6) {
                Image(systemName: store.saveState.contains("失败") ? "exclamationmark.triangle" :
                        store.saveState.contains("已保存") ? "checkmark" : "clock")
                if !iconOnly { Text(store.saveState) }
            }
            .font(.system(size: 14))
            .foregroundStyle(store.saveState.contains("失败") ? Color.red : Ink.secondary)
            .lineLimit(1)
        }
        .buttonStyle(.plain)
        .help(store.saveState + " · 立即保存").accessibilityLabel(store.saveState)
    }

    private func draftTab(_ kind: DraftKind, compact: Bool) -> some View {
        let active = store.focus == kind
        return Button {
            store.showingQuestions = false
            store.focus = kind
        } label: {
            Text(kind.rawValue)
                .font(.system(size: compact ? 16 : 18, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Ink.teal : Ink.text)
                .padding(.horizontal, compact ? 7 : 10)
                .frame(height: compact ? 52 : 56)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if active { Capsule().fill(Ink.teal).frame(height: 3) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var editButton: some View {
        let active = editing == store.focus
        return Button {
            if active {
                editorFocused = nil
                editing = nil
                store.save()
            } else {
                editing = store.focus
            }
        } label: {
            Label(active ? "完成" : "编辑", systemImage: active ? "checkmark" : "pencil")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Ink.teal)
                .frame(width: 69, height: 34)
                .background(Ink.selected.opacity(active ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked(store.focus))
        .help(active ? "保存并查看排版" : "编辑" + store.focus.rawValue + "，支持 Markdown 标题、列表和加粗")
    }

    private func manuscript(_ kind: DraftKind, compact: Bool) -> some View {
        let content = project.text(kind)
        return VStack(spacing: 0) {
            if kind == .transcript && !project.message.isEmpty && !locked(kind) {
                HStack(spacing: 8) {
                    Text(project.transcriptionNotice).font(.system(size: 13)).lineLimit(4).help(project.transcriptionNotice)
                    Spacer()
                    if let time = project.firstReviewTime {
                        Button("回听 " + Ink.clock(time)) {
                            store.seek(time)
                            if !store.playing { store.togglePlay() }
                        }
                    }
                    Button("重新转写", action: store.transcribe).disabled(store.busy)
                }
                .padding(10).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .padding(.top, 10)
            }
            if project.stale(kind) {
                Label("原稿已修改，可重新生成", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13)).foregroundStyle(Ink.teal)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 5).padding(.top, 12)
            }
            if editing == kind {
                editor(kind, compact: compact)
            } else if !content.isEmpty {
                DraftReader(text: content, kind: kind, compact: compact)
            } else {
                VStack(spacing: 14) {
                    PaperMark(side: compact ? 85 : 132)
                    if locked(kind) {
                        Text(kind == .transcript ? "正在转写原稿…" : "正在生成" + kind.rawValue + "…")
                    } else if kind == .transcript {
                        HStack(spacing: 18) {
                            if project.message.isEmpty {
                                Button("转写录音", action: store.transcribe).disabled(store.busy)
                            }
                            Button("输入原稿") { editing = kind }
                        }.buttonStyle(.link)
                    } else if project.transcript.isEmpty {
                        Button("前往原稿，转写录音或输入正文") { store.focus = .transcript }
                            .buttonStyle(.link)
                    } else {
                        Text(kind == .polish ? "去掉口头语，保留你的原意" : "整理讨论要点、决定和待办")
                    }
                }
                .font(.system(size: 16)).foregroundStyle(Ink.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var generationButton: some View {
        let target: DraftKind = store.focus == .polish ? .polish : .minutes
        let title = store.focus == .transcript ? "生成简报纪要" :
            (project.text(target).isEmpty ? "生成" + target.rawValue : "重新生成")
        return HStack(spacing: 0) {
            Button { store.generate(target) } label: {
                Text(title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).fixedSize()
                    .frame(width: 122, height: 37)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("生成" + target.rawValue)
            .accessibilityLabel("生成" + target.rawValue)
            Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 19)
            Menu {
                Button("生成简报纪要") { store.generate(.minutes) }
                Button("生成精修稿") { store.generate(.polish) }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 37, height: 37).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("选择要生成的稿件")
        }
        .foregroundStyle(.white)
        .background(Ink.button, in: RoundedRectangle(cornerRadius: 10))
        .disabled(!canGenerate)
        .opacity(canGenerate ? 1 : 0.5)
    }

    private func editor(_ kind: DraftKind, compact: Bool) -> some View {
        let value = Binding<String>(
            get: { project.text(kind) },
            set: { text in
                guard store.current?.id == project.id, !locked(kind) else { return }
                store.edit(text, kind: kind)
            }
        )
        return TextEditor(text: value)
            .scrollContentBackground(.hidden)
            .focused($editorFocused, equals: kind)
            .onAppear { if editing == kind { editorFocused = kind } }
            .font(.system(size: compact ? 16 : 18))
            .lineSpacing(compact ? 5 : 4)
            .padding(.top, compact ? 14 : 20)
            .padding(.bottom, 14)
            .disabled(locked(kind))
            .accessibilityLabel(kind.rawValue)
    }
}
