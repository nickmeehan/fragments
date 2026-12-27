import FragmentsCore
import SwiftUI

struct PanelRoot: View {
    var model: AppModel

    var body: some View {
        Group {
            switch model.mode {
            case .capture: CaptureView(model: model)
            case .list: ListView(model: model)
            case .detail: DetailView(model: model)
            case .kickoffs: KickoffsView(model: model)
            case .actions: ActionsView(model: model)
            case .actionSettings(let id, let dictation): ActionSettingsView(model: model, id: id, dictation: dictation)
            case .actionProblem(let id, let dictation): ActionProblemView(model: model, id: id, dictation: dictation)
            case .update: UpdateView(model: model)
            }
        }
        .panelChrome()
    }
}

extension View {
    func panelChrome() -> some View {
        frame(width: 680, height: 400)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.quaternary))
    }
}

extension Font {
    static let fragment = Font.system(size: 17, weight: .light, design: .rounded)
    static let fragmentHeading = Font.system(.body, design: .rounded)
}

struct CaptureView: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Editor(text: $model.draft, focused: $focused)
            ViewThatFits(in: .horizontal) {
                ForEach((0...model.actions.filter { $0.on && !$0.isDictation }.count).reversed(), id: \.self) { limit in
                    Footer(model.captureHints(actionLimit: limit))
                }
            }
        }
        .padding(16)
        .modifier(AsksForFocusUntilItSticks(focused: $focused))
    }
}

struct DetailView: View {
    @Bindable var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Editor(text: $model.draft, focused: $focused)
            Footer(["esc back (saves)"])
        }
        .padding(16)
        .modifier(AsksForFocusUntilItSticks(focused: $focused))
    }
}

struct ListView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.fragments.isEmpty {
                Spacer()
                Text("No fragments yet. Press ⌘N to capture one.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                FilterField(
                    prompt: "Filter by title or text…",
                    text: Binding(get: { model.listFilter }, set: { model.setListFilter($0) }),
                    focus: !model.isTitling)
                if model.shown.isEmpty {
                    Text("Nothing matches “\(model.listFilter)”.").foregroundStyle(.secondary).padding(8)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.shown.enumerated()), id: \.element.id) { index, fragment in
                                Row(
                                    fragment: fragment, icon: model.icon(for: fragment),
                                    report: model.reports[fragment.id],
                                    jump: AppModel.jumpChords.indices.contains(index)
                                        ? AppModel.jumpChords[index].symbols : nil,
                                    selected: index == model.selection,
                                    titleDraft: model.isTitling && index == model.selection ? $model.titleDraft : nil
                                )
                                .id(fragment.id)
                            }
                        }
                    }
                    .onChange(of: model.selection) { _, index in
                        if model.shown.indices.contains(index) { proxy.scrollTo(model.shown[index].id) }
                    }
                }
            }
            Footer(footer)
        }
        .padding(16)
    }

    private var footer: [String] {
        if model.isTitling { return ["type a title", "↩ save", "esc cancel"] }
        return [
            "↑↓ move", "↩ open", "⌘1–9 jump", "⌘T title", "⌘N new", "⌘D trash", "⌘, actions",
            model.listFilter.isEmpty ? "esc close" : "esc clear",
        ]
    }
}

private let rowIconWidth: CGFloat = 18

private struct Row: View {
    let fragment: Fragment
    let icon: String
    let report: Report?
    let jump: String?
    let selected: Bool
    let titleDraft: Binding<String>?

    var body: some View {
        HStack(spacing: 10) {
            Text(jump ?? "⌘1")
                .font(.system(.caption, design: .monospaced).bold())
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                .opacity(jump == nil ? 0 : 1)
                .accessibilityHidden(jump == nil)
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: rowIconWidth)
            EditedInPlace(
                Text(fragment.heading), draft: titleDraft, prompt: fragment.firstLine, identifier: "title"
            )
            .font(.fragmentHeading)
            Spacer()
            if let report, report.words != nil || report.sign != nil {
                HStack(spacing: 5) {
                    if let words = report.words {
                        Text(words)
                            .font(.caption)
                            .foregroundStyle(report.state == .needsYou ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    if let sign = report.sign { Dot(sign: sign) }
                }
                .frame(maxWidth: 260, alignment: .trailing)
            } else {
                Text(fragment.createdAt, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("row")
    }
}

private struct Dot: View {
    let sign: Report.Sign
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: 7))
            .foregroundStyle(color)
            .symbolEffect(.pulse.wholeSymbol, options: .repeating, isActive: pulses)
            .accessibilityLabel(label)
            .accessibilityIdentifier("sign")
    }

    private var color: Color {
        switch sign {
        case .needsYou: .orange
        case .working: .green
        }
    }

    private var label: String {
        switch sign {
        case .needsYou: "Needs you"
        case .working: "Working"
        }
    }

    private var pulses: Bool { sign == .working && !reduceMotion }
}

private struct Editor: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        TextEditor(text: $text)
            .font(.fragment)
            .lineSpacing(2)
            .scrollContentBackground(.hidden)
            .focused(focused)
            .accessibilityIdentifier("draft")
    }
}

private let focusAsksSinceSwiftUICanDropOne = 10
private let pauseBetweenFocusAsks = Duration.milliseconds(30)

private struct AsksForFocusUntilItSticks: ViewModifier {
    let focused: FocusState<Bool>.Binding
    var wanted = true

    func body(content: Content) -> some View {
        content.task(id: wanted) {
            guard wanted else { return }
            for _ in 0..<focusAsksSinceSwiftUICanDropOne {
                if !focused.wrappedValue { focused.wrappedValue = true }
                do { try await Task.sleep(for: pauseBetweenFocusAsks) } catch { return }
            }
        }
    }
}

private struct EditedInPlace: View {
    let text: Text
    let draft: Binding<String>?
    let prompt: String
    let identifier: String
    @FocusState private var focused: Bool

    init(_ text: Text, draft: Binding<String>?, prompt: String, identifier: String) {
        self.text = text
        self.draft = draft
        self.prompt = prompt
        self.identifier = identifier
    }

    var body: some View {
        text
            .lineLimit(1)
            .opacity(draft == nil ? 1 : 0)
            .accessibilityHidden(draft != nil)
            .frame(maxWidth: draft == nil ? nil : .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if let draft {
                    TextField(prompt, text: draft)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .modifier(AsksForFocusUntilItSticks(focused: $focused))
                        .accessibilityIdentifier(identifier)
                }
            }
    }
}

private struct Footer: View {
    let items: [String]

    init(_ items: [String]) {
        self.items = items
    }

    var body: some View {
        Text(items.joined(separator: "   ·   "))
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

struct KickoffsView: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FilterField(
                prompt: "Send with…", text: Binding(get: { model.kickoffFilter }, set: { model.setKickoffFilter($0) }))
            if model.kickoffs.isEmpty {
                Text("Nothing on matches “\(model.kickoffFilter)”.").foregroundStyle(.secondary).padding(8)
            }
            VStack(spacing: 2) {
                ForEach(Array(model.kickoffs.enumerated()), id: \.element.id) { index, kickoff in
                    LineRow(
                        name: kickoff.name, icon: kickoff.icon, match: model.kickoffFilter,
                        selected: index == model.kickoffSelection
                    ) {
                        Text(kickoff.chord.symbols).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            Footer(["type to filter", "↑↓ move", "↩ send", "esc back to the draft"])
        }
        .padding(16)
    }
}

private struct FilterField: View {
    let prompt: String
    let text: Binding<String>
    var focus = true
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: text)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityIdentifier("filter")
        }
        .font(.system(size: 17))
        .padding(.horizontal, 8)
        .modifier(AsksForFocusUntilItSticks(focused: $focused, wanted: focus))
    }
}

struct ActionsView: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.actions.isEmpty {
                Heading(title: "Actions")
                Spacer()
                Text("No actions yet. Press o to open the folder yours go in.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.actions.enumerated()), id: \.element.id) { index, action in
                            let selected = index == model.actionSelection
                            if let heading = heading(before: index) { heading.padding(.top, index == 0 ? 0 : 12) }
                            LineRow(
                                name: action.name, icon: action.icon, on: action.on,
                                subtitle: action.origin == .bundled ? "Bundled" : "Yours", selected: selected
                            ) {
                                trailing(action, recording: selected && model.isRecording)
                            }
                            .id(action.id)
                        }
                    }
                }
                .onChange(of: model.actionSelection) { _, index in
                    if model.actions.indices.contains(index) { proxy.scrollTo(model.actions[index].id) }
                }
            }
            Footer(footer)
        }
        .padding(16)
    }

    private func heading(before index: Int) -> Heading? {
        let action = model.actions[index]
        guard index == 0 || model.actions[index - 1].isDictation != action.isDictation else { return nil }
        return action.isDictation
            ? Heading(title: "Dictation", note: "starts as a fragment opens · one at a time")
            : Heading(title: "Actions", note: "a chord sends the fragment")
    }

    private var footer: [String] {
        guard let action = model.selectedAction else { return ["o open folder", "esc back"] }
        if model.isRecording { return ["press the new chord", "esc keeps \(action.chord?.symbols ?? "none")"] }
        let enter = action.manifest == nil ? "↩ why" : "↩ settings"
        if action.isDictation {
            return ["j/k move", action.on ? "space off" : "space use", enter, "o open folder", "esc back"]
        }
        return ["j/k move", "space on/off", "r rebind", enter, "o open folder", "esc back"]
    }

    @ViewBuilder
    private func trailing(_ action: ActionInfo, recording: Bool) -> some View {
        if recording {
            Text(model.recordingProblem ?? "press a ⌘ chord…")
                .font(.caption)
                .foregroundStyle(model.recordingProblem == nil ? Color.accentColor : Color.red)
        } else if action.isBuilding {
            Text("compiling…").font(.caption).foregroundStyle(.secondary)
        } else if action.didNotCompile {
            Label("didn't compile", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
        } else if let problem = action.problem {
            Text(problem).font(.caption).foregroundStyle(.red).lineLimit(1)
        } else {
            Text(action.chord?.symbols ?? "").font(.caption).foregroundStyle(.secondary)
            Text(action.on ? "on" : "off").font(.caption).foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
    }
}

private struct Heading: View {
    let title: String
    var note: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.headline)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }
}

struct ActionSettingsView: View {
    @Bindable var model: AppModel
    let id: String
    let dictation: Bool

    private var action: ActionInfo? { model.action(id, dictation: dictation) }
    private var specs: [SettingSpec] { action?.manifest?.settings ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(action?.name ?? id).font(.headline)
                Text((action?.origin == .bundled ? "Bundled" : "Yours") + " · " + id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            if specs.isEmpty {
                Spacer()
                Text("\(action?.name ?? id) has no settings.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            VStack(spacing: 2) {
                ForEach(Array(specs.enumerated()), id: \.element.key) { index, spec in
                    let selected = index == model.settingSelection
                    HStack(spacing: 10) {
                        Text(spec.label)
                        Spacer()
                        value(spec, editing: selected && model.isEditingSetting)
                    }
                    .padding(8)
                    .background(
                        selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            Spacer(minLength: 0)
            Footer(footer)
        }
        .padding(16)
    }

    private var footer: [String] {
        if model.isEditingSetting { return ["type", "↩ save", "esc cancel"] }
        guard specs.indices.contains(model.settingSelection) else { return ["esc back to actions"] }
        let enter =
            switch specs[model.settingSelection].kind {
            case .text, .folder: "↩ edit"
            case .toggle: "↩ switch"
            case .choice: "↩ next value"
            }
        return ["j/k move", enter, "esc back to actions"]
    }

    @ViewBuilder
    private func value(_ spec: SettingSpec, editing: Bool) -> some View {
        let stored = action?.settings[spec.key]
        switch spec.kind {
        case .toggle:
            Text((stored ?? spec.defaultValue) == "true" ? "on" : "off").foregroundStyle(.secondary)
        case .choice:
            HStack(spacing: 4) {
                Text((stored ?? spec.defaultValue).flatMap { $0.isEmpty ? nil : $0 } ?? "default")
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .foregroundStyle(.secondary)
        case .text, .folder:
            let shown = stored ?? spec.placeholder ?? spec.defaultValue ?? ""
            EditedInPlace(
                Text(shown.isEmpty ? " " : shown).foregroundStyle(.secondary),
                draft: editing ? $model.settingDraft : nil, prompt: spec.placeholder ?? "", identifier: "setting"
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(width: 220, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(editing ? Color.accentColor : Color.secondary.opacity(0.3)))
        }
    }
}

struct ActionProblemView: View {
    var model: AppModel
    let id: String
    let dictation: Bool

    var body: some View {
        let action = model.action(id, dictation: dictation)
        VStack(alignment: .leading, spacing: 8) {
            Text(action?.name ?? id).font(.headline).padding(.horizontal, 8)
            ScrollView {
                Text(action?.problem ?? "")
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            Footer(["o open folder", "esc back to actions"])
        }
        .padding(16)
    }
}

struct UpdateView: View {
    var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let update = model.update {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fragments \(update.version)").font(.headline)
                        Text("You have \(update.current)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(update.releases, id: \.version) { release in
                            Text(release.version).font(.caption).foregroundStyle(.secondary).padding(.top, 6)
                            ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").foregroundStyle(.secondary)
                                    Text(note)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                }
            }
            Footer(footer)
        }
        .padding(16)
    }

    private var footer: [String] {
        if model.isInstalling, let update = model.update { return ["installing \(update.version)…"] }
        if let problem = model.updateProblem { return [problem] }
        return ["↩ install and relaunch", "esc close"]
    }
}

private struct LineRow<Trailing: View>: View {
    let name: String
    let icon: String
    var on = true
    var subtitle: String? = nil
    var match = ""
    let selected: Bool
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: rowIconWidth)
            Text(nameWithMatchInBold).foregroundStyle(on ? .primary : .secondary)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            trailing
        }
        .padding(8)
        .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private var nameWithMatchInBold: AttributedString {
        var text = AttributedString(name)
        if !match.isEmpty, let range = text.range(of: match, options: .caseInsensitive) {
            text[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}
