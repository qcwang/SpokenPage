import SwiftUI

struct WorkspaceView: View {
    @ObservedObject var store: AppStore
    @UIState private var historyOpen = true
    @FocusState private var searching: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = min(284, max(226, proxy.size.width * 0.217))
            VStack(spacing: 0) {
                toolbar(compact: proxy.size.width < 1024)
                Rectangle().fill(Ink.hairline).frame(height: 1)
                HStack(alignment: .top, spacing: 0) {
                    if historyOpen {
                        history
                            .frame(width: width)
                        Rectangle().fill(Ink.hairline).frame(width: 1)
                    }
                    VStack(spacing: 10) {
                        if !store.status.isEmpty && !store.recording {
                            taskBanner.padding(.horizontal, 18)
                        }
                        if store.recording {
                            RecordingPane(store: store)
                        } else if let project = store.current {
                            DocumentPane(store: store, project: project)
                                .id(project.id)
                        } else {
                            welcome
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Ink.workspace)
            }
            .background(Ink.chrome)
            .overlay(alignment: .topLeading) {
                Button("搜索资料库") {
                    historyOpen = true
                    DispatchQueue.main.async { searching = true }
                }
                .keyboardShortcut("f", modifiers: .command)
                .frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
            }
        }
        .frame(minWidth: 900, minHeight: 590)
        .foregroundStyle(Ink.text)
        .tint(Ink.teal)
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $store.settingsOpen) {
            ModelSettingsView(store: store)
                .interactiveDismissDisabled(store.configuring != nil)
        }
    }

    private func toolbar(compact: Bool) -> some View {
        let copyTarget = store.focus.rawValue
        let hasText = !store.recording && !(store.current?.text(store.focus).isEmpty ?? true)
        return HStack(spacing: compact ? 7 : 10) {
            HStack(spacing: 7) {
                if let icon = Ink.appIcon {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: compact ? 38 : 46, height: compact ? 38 : 46)
                        .accessibilityHidden(true)
                }
                Text("声落纸").font(.system(size: compact ? 18 : 21, weight: .semibold))
            }
            .padding(.trailing, compact ? 2 : 10)
            if !historyOpen {
                ToolGlyph(icon: "sidebar.left", label: "展开录音库") { historyOpen = true }
            }
            separator.padding(.horizontal, compact ? 3 : 20)
            sourceButtons(compact: compact)
            Spacer(minLength: 5)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.secondary)
                TextField("搜索", text: $store.search).textFieldStyle(.plain)
                    .focused($searching).onExitCommand { store.search = ""; searching = false }
                    .help("搜索标题、稿件和简报问答    ⌘F")
                if !store.search.isEmpty {
                    Button { store.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
            }
            .font(.system(size: 14))
            .padding(.horizontal, 9)
            .frame(width: compact ? 172 : 220, height: 35)
            .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(searching ? Ink.teal : Ink.hairline))
            .onChange(of: searching) { _, active in if active { historyOpen = true } }
            separator
            ToolGlyph(icon: "doc.on.doc", label: "复制" + copyTarget, action: store.copyText)
                .disabled(!hasText)
            Menu {
                Button("导出" + copyTarget + "为 TXT") { store.export(markdown: false) }
                Button("导出" + copyTarget + "为 Markdown") { store.export(markdown: true) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 18))
                    Image(systemName: "chevron.down").font(.system(size: 11))
                }
                .frame(width: 48, height: 34)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize().disabled(!hasText)
            .help("导出" + copyTarget)
            .accessibilityLabel("导出" + copyTarget)
        }
        .padding(.leading, compact ? 91 : 108).padding(.trailing, 15)
        .frame(height: 61)
        .background(TitleDragRegion())
    }

    private var separator: some View {
        Rectangle().fill(Ink.hairline).frame(width: 1, height: 21).padding(.horizontal, 4)
    }

    private func sourceButtons(compact: Bool) -> some View {
        Group {
            Button(action: store.startRecording) {
                Label("新录音", systemImage: "mic")
            }
            .buttonStyle(PaperButton(prominent: true, horizontal: compact ? 10 : 20))
            .help("新录音    ⌘N")
            Button(action: store.importAudio) {
                Label("导入音频", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(PaperButton(horizontal: compact ? 10 : 20))
            .help("导入音频    ⌘O")
        }.disabled(store.busy)
    }

    private var taskBanner: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(store.status).font(.system(size: 13)).lineLimit(2)
            Spacer()
            if let id = store.jobID, id != store.current?.id {
                Button("查看") {
                    store.select(id)
                    if store.selected == id && store.questionID != nil {
                        store.focus = .minutes
                        store.showingQuestions = true
                    }
                }.buttonStyle(.link)
            }
            if store.canCancel {
                Button("取消", action: store.cancel).buttonStyle(.bordered)
            }
        }.padding(.horizontal, 15).frame(minHeight: 42)
            .background(Ink.selected, in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 9)
    }

    private var welcome: some View {
        VStack(spacing: 17) {
            PaperMark(side: 166)
            Text("把声音写下来").font(.system(size: 27, weight: .semibold))
            Text("在这台 Mac 上录音、转写和整理，音频与文稿保存在本机。")
                .font(.system(size: 15)).foregroundStyle(Ink.secondary)
            HStack(spacing: 10) { sourceButtons(compact: false) }
                .padding(.top, 10)
            if ModelKind.asr.path(in: store.modelPaths) == nil {
                Button("设置转写模型") { store.settings(for: .asr) }.buttonStyle(.link)
            }
            Text("也可以拖入单个 M4A、WAV 或 MP3 文件")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(0.44), in: RoundedRectangle(cornerRadius: 15))
        .padding(.top, 10)
    }

    private var history: some View {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: store.projects) { calendar.startOfDay(for: $0.updated) }
        let dates = groups.keys.sorted(by: >)
        return VStack(spacing: 0) {
            Button {
                historyOpen = false
                searching = false
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "books.vertical")
                    Text("录音库")
                    Spacer()
                    Image(systemName: "sidebar.left").font(.system(size: 14)).foregroundStyle(Ink.secondary)
                }
                .font(.system(size: 17, weight: .medium))
                .padding(.horizontal, 19).frame(height: 61)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).help("收起录音库").accessibilityLabel("收起录音库")
            if dates.isEmpty {
                Text(store.search.isEmpty ? "暂无录音" : "未找到匹配的录音")
                    .font(.system(size: 13)).foregroundStyle(Ink.secondary).padding(.vertical, 27)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(dates, id: \.self) { date in
                            dayTitle(date).frame(height: 44)
                            ForEach(groups[date] ?? []) { project in
                                HistoryRow(store: store, project: project)
                            }
                        }
                    }.padding(.horizontal, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity)
            }
            if dates.isEmpty { Spacer(minLength: 0) }
            Divider().padding(.horizontal, 12)
            Button {
                store.settings()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "gearshape")
                    Text("设置")
                    Text("本地模型").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
                .padding(.horizontal, 16).frame(height: 39).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设置本地模型和下载位置    ⌘,")
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Ink.paper.opacity(0.9))
    }

    private func dayTitle(_ date: Date) -> some View {
        let calendar = Calendar.current
        let prefix = calendar.isDateInToday(date) ? "今天 · " : (calendar.isDateInYesterday(date) ? "昨天 · " : "")
        let label = "\(calendar.component(.year, from: date))年\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
        return (Text(prefix).fontWeight(.medium) + Text(label))
            .font(.system(size: 14)).foregroundStyle(Ink.secondary)
            .padding(.leading, 11).padding(.top, 6)
    }
}

private struct HistoryRow: View {
    @ObservedObject var store: AppStore
    let project: Project
    @UIState private var hovering = false

    var body: some View {
        let selected = project.id == store.current?.id && !store.recording
        let isJob = project.id == store.jobID
        HStack(spacing: 7) {
            Button { store.select(project.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: isJob ? "hourglass" : "waveform")
                        .font(.system(size: 14)).foregroundStyle(selected ? Ink.teal : Ink.secondary)
                        .frame(width: 20)
                    Text(project.title.isEmpty ? "未命名录音" : project.title)
                        .font(.system(size: 15, weight: selected ? .medium : .regular))
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(store.recording)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(project.title)
            if hovering && !store.busy {
                Button { store.delete(project.id) } label: {
                    Image(systemName: "trash").frame(width: 30, height: 30)
                }.buttonStyle(.plain).help("删除录音和稿件").accessibilityLabel("删除录音和稿件")
            } else {
                Text(Ink.clock(project.duration)).font(.system(size: 13)).monospacedDigit()
                    .foregroundStyle(Ink.secondary)
                    .onTapGesture { if !store.recording { store.select(project.id) } }
            }
        }
        .padding(.leading, 12).padding(.trailing, 10).frame(height: 46)
        .background(selected ? Ink.selected : (hovering ? Color.gray.opacity(0.07) : .clear), in: RoundedRectangle(cornerRadius: 9))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("删除录音和稿件…", role: .destructive) { store.delete(project.id) }
                .disabled(store.busy)
        }
    }
}
