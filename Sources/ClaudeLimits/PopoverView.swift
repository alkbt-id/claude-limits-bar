import SwiftUI
import AppKit

struct PopoverView: View {
    @ObservedObject var agents: AgentsModel
    nonisolated static let width: CGFloat = 540
    nonisolated static let height: CGFloat = 760

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Агент")
                AgentSwitch(selected: $agents.selected)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            AgentPage().environmentObject(agents.current).environmentObject(agents).id(agents.selected)
        }
    }
}

/// Claude | Codex, each with its icon. A SwiftUI segmented Picker shows a segment's text or its image, never both.
private struct AgentSwitch: NSViewRepresentable {
    @Binding var selected: AgentKind

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: AgentKind.allCases.map(\.title), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed))
        for (i, agent) in AgentKind.allCases.enumerated() { control.setImage(AgentIcons.image(for: agent), forSegment: i) }
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setAccessibilityLabel("Агент")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selected = $selected
        control.selectedSegment = AgentKind.allCases.firstIndex(of: selected) ?? 0
    }

    func makeCoordinator() -> Coordinator { Coordinator(selected: $selected) }

    @MainActor
    final class Coordinator: NSObject {
        var selected: Binding<AgentKind>
        init(selected: Binding<AgentKind>) { self.selected = selected }

        @objc func changed(_ control: NSSegmentedControl) {
            selected.wrappedValue = AgentKind.allCases[control.selectedSegment]
        }
    }
}

private struct AgentPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var agents: AgentsModel
    @StateObject private var scroller = ScrollerInset()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let err = model.error {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    PanelPart(kind: .limits)
                    Divider()
                    PanelPart(kind: .sessions)
                    Divider()
                    PanelPart(kind: .usage)
                    PanelPart(kind: .plan)
                    Divider()
                    PanelPart(kind: .top)
                }
                .padding(16)
            }
            Divider()
            footer.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .frame(width: PopoverView.width + scroller.width, height: model.panelHeight - 40)
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            scroller.width = ScrollerInset.current()
        }
    }

    private var footer: some View {
        HStack {
            Toggle("Запускать при входе", isOn: $agents.launchAtLogin)
                .toggleStyle(.checkbox)
                .fixedSize()
            Picker(selection: $agents.sleepAfterMinutes) {
                ForEach(Set(AgentsModel.sleepAfterChoices + [agents.sleepAfterMinutes]).sorted(), id: \.self) { m in
                    Text(m < 60 || m % 60 != 0 ? "\(m) мин" : "\(m / 60) ч").tag(m)
                }
            } label: {
                Image(systemName: "zzz")
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help("Агент без работы и без ваших ответов засыпает через это время после последнего действия: в строке меню остаётся только его значок")
            Spacer()
            if model.diagnosticsCopied {
                Text("отчёт скопирован").font(.caption).foregroundStyle(.green)
            } else if let t = model.snapshot?.fetchedAt {
                Text("обновлено \(Fmt.time.string(from: t))").font(.caption).foregroundStyle(.secondary)
            }
            Button {
                Task { await model.refresh(force: true) }
                model.rescanLogs()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(model.loading)
            .help("Обновить сейчас")
            Button {
                Task { await model.runDiagnostics() }
            } label: {
                Image(systemName: "stethoscope")
            }
            .disabled(model.diagnosing)
            .help(model.agent == .claude
                  ? "Диагностика: проверить логины и прокси, скопировать отчёт без токенов"
                  : "Диагностика Codex: проверить CLI, процессы и чтение лимитов; отчёт без токенов")
            Button("Выход") { NSApp.terminate(nil) }
        }
    }
}

/// Always-visible scroll bars (a mouse is connected, or the system setting says so) take their width
/// from the content; the panel grows by it so the blocks keep their layout. Overlay scroll bars take none.
final class ScrollerInset: ObservableObject {
    @Published var width = ScrollerInset.current()

    static func current() -> CGFloat {
        let style = NSScroller.preferredScrollerStyle
        return style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: style) : 0
    }
}

/// One block of the panel; `--snapshot` also renders each on its own for the README.
struct PanelPart: View {
    enum Kind: String, CaseIterable { case limits, sessions, usage, top, plan }
    @EnvironmentObject var model: AppModel
    let kind: Kind

    var body: some View {
        switch kind {
        case .limits:
            LimitRows()
        case .sessions:
            Section("Сессии \(model.agent.sessionTitle)") { LiveSessionsView() } trailing: {
                if !model.visibleSessions.isEmpty {
                    Text("работают \(model.workingCount) · ждут вас \(model.attentionCount)")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        case .usage:
            HeatmapView()
        case .top:
            Section("Топ сессий") { TopSessionsView() }
        case .plan:
            if model.agent == .claude {
                Section("Какой тариф нужен") { PlanFitView() } trailing: { PlanPicker() }
            } else {
                CodexPlanView()
            }
        }
    }
}

/// Titled block; `trailing` sits on the title line (a picker) to save a row.
private struct Section<Content: View, Trailing: View>: View {
    let title: String
    let content: Content
    let trailing: Trailing
    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.content = content()
        self.trailing = trailing()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                trailing
            }
            content
        }
    }
}

extension Section where Trailing == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content, trailing: { EmptyView() })
    }
}

// MARK: - Limits: one row per window

private struct LimitRows: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if !model.noFiveHourLimit {
                    row("Сессия · 5 часов", model.snapshot?.fiveHour, length: LimitWindow.fiveHourLength, skipWeekends: false)
                }
                row("Неделя", model.snapshot?.sevenDay, length: LimitWindow.sevenDayLength, skipWeekends: model.skipWeekends)
                if let fable = model.snapshot?.fable {
                    row("Fable · неделя", fable, length: LimitWindow.sevenDayLength, skipWeekends: model.skipWeekends)
                }
            }
            Toggle("Недельный темп без выходных", isOn: $model.skipWeekends)
                .toggleStyle(.checkbox).font(.callout).foregroundStyle(.secondary)
                .help("Цвет недельного лимита считается так, будто тратить его можно только в будни")
            if model.agent == .codex, model.snapshot?.ordinaryUsageAllowed == false {
                Text("Включённое использование сейчас недоступно по данным Codex.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if model.agent == .codex, model.snapshot != nil,
               model.snapshot?.fiveHour == nil, model.snapshot?.sevenDay == nil {
                Text("Codex не сообщает 5-часовое или недельное окно для этого аккаунта.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ title: String, _ window: LimitWindow?, length: TimeInterval, skipWeekends: Bool) -> some View {
        let shown = window?.current(at: model.now)
        let frac = (shown?.utilization ?? 0) / 100
        // Colored by pace: how much is left for the time left, not by the share spent.
        let strain = shown?.strain(at: model.now, length: length, skipWeekends: skipWeekends) ?? 0
        let allowance = shown?.allowance(at: model.now, length: length, skipWeekends: skipWeekends)
        return GridRow(alignment: .center) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(Fmt.percent(shown?.utilization))
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(window == nil ? Color.secondary : Palette.color(strain))
                .gridColumnAlignment(.trailing)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule().fill(Palette.color(strain)).frame(width: max(6, g.size.width * min(frac, 1)))
                    // What the even pace allows through the end of the current hour or day.
                    if let even = allowance?.share {
                        Capsule().fill(Color.primary.opacity(0.7))
                            .frame(width: 2, height: 12)
                            .offset(x: min(max(g.size.width * even - 1, 0), g.size.width - 2))
                    }
                }
            }
            .frame(width: 130, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(resetText(window)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if let allowance {
                    allowanceText(allowance).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .help("Ровный темп по целым часам (5-часовое окно) или дням (неделя): до какого процента цвет зелёный и сколько можно потратить до конца текущего часа или дня (засечка на полосе), дальше — красный")
                }
            }
        }
    }

    /// "до 21% · лимит 29% до Чт 21:00", the first part in green, the limit in red.
    private func allowanceText(_ a: (green: Double, share: Double, until: Date)) -> Text {
        Text("до \(Fmt.percent(a.green * 100))").foregroundColor(Palette.color(0))
            + Text(" · ")
            + Text("лимит \(Fmt.percent(a.share * 100))").foregroundColor(Palette.color(1))
            + Text(" до \(Fmt.resetClock(a.until, now: model.now))")
    }

    private func resetText(_ w: LimitWindow?) -> String {
        guard let r = w?.resetsAt else { return "" }
        if r <= model.now { return "сброшен \(Fmt.resetClock(r, now: model.now))" }
        return "сброс через \(Fmt.duration(to: r, now: model.now)), \(Fmt.resetClock(r, now: model.now))"
    }
}

// MARK: - Live sessions

private struct LiveSessionsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let list = model.liveSorted
        let attention = list.filter(model.needsAttention)
        let working = list.filter { !model.needsAttention($0) && $0.isWorking }
        let rest = list.filter { !model.needsAttention($0) && !$0.isWorking }
        if list.isEmpty {
            Text("Сейчас нет запущенных сессий.").font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                group("Ждут вас", attention) {
                    Button("Всё прочитано") { model.markAllRead() }
                        .buttonStyle(.link).font(.caption)
                        .focusEffectDisabled()
                        .help("Снять отметку «ждут вас» со всех сессий")
                }
                group("Работают", working) { EmptyView() }
                group("Остальные", rest) { EmptyView() }
                if !model.axTrusted, model.store.isPersistent, list.contains(where: { if case .vscode = $0.host { true } else { false } }) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Чтобы сессия в открытом перед вами окне VS Code не отмечалась, разрешите доступ в «Универсальном доступе».")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Разрешить") { FocusProbe.requestAccess() }
                            .buttonStyle(.link).focusEffectDisabled()
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func group<T: View>(_ title: String, _ items: [LiveSession], @ViewBuilder trailing: () -> T) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    trailing()
                }
                ForEach(items) { s in
                    HStack(spacing: 6) {
                        Button { model.openSession(s) } label: { row(s) }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("Перейти к сессии — \(Self.hostName(s))")
                            .contextMenu {
                                if s.state == .idle || s.state == .stopped {
                                    Button("Скрыть до нового сообщения") { model.hideSession(s) }
                                }
                            }
                        if s.state == .idle || s.state == .stopped {
                            Button { model.hideSession(s) } label: {
                                Image(systemName: "eye.slash")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("Скрыть чат до нового сообщения")
                            .accessibilityLabel("Скрыть чат «\(s.title)» до нового сообщения")
                        }
                    }
                    nested(s)
                }
            }
        }
    }

    private func row(_ s: LiveSession) -> some View {
        let attention = model.needsAttention(s)
        let (icon, color) = Self.icon(s.state, attention: attention)
        return HStack(spacing: 8) {
            Image(systemName: icon).font(.title3).foregroundStyle(color).frame(width: 22)
            Text(s.title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.tail)
                .layoutPriority(1)
            // The project gets its full width first; a long title is cut instead.
            Text(s.project).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                .layoutPriority(2)
            Spacer(minLength: 8)
            Text(Self.stateText(s, attention: attention)).font(.callout).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Text(Fmt.ago(s.since, now: model.now)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// Subagents and background commands of a session, indented under its row.
    @ViewBuilder
    private func nested(_ s: LiveSession) -> some View {
        if s.agents + s.commands > 0 {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(s.agentNames.enumerated()), id: \.offset) { _, name in
                    nestedRow("person.crop.circle.badge.clock", name, font: .caption)
                }
                ForEach(Array(s.commandLines.enumerated()), id: \.offset) { _, line in
                    nestedRow("terminal", line, font: .system(.caption, design: .monospaced))
                }
            }
            .padding(.leading, 30).padding(.bottom, 4)
        }
    }

    private func nestedRow(_ icon: String, _ text: String, font: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).font(.caption2).frame(width: 14)
            Text(text).font(font).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(.secondary)
        .help(text)
    }

    /// Orange while the session waits for you and hasn't been looked at; gray once read.
    private static func icon(_ state: LiveSession.State, attention: Bool) -> (String, Color) {
        switch state {
        case .working, .background: return ("play.circle.fill", .green)
        case .permission: return ("hand.raised.circle.fill", .orange)
        case .question(let plan): return (plan ? "list.bullet.circle.fill" : "questionmark.circle.fill", .orange)
        case .idle: return attention ? ("bell.circle.fill", .orange) : ("checkmark.circle", .secondary)
        case .stopped: return ("stop.circle", .secondary)
        }
    }

    static func stateText(_ s: LiveSession, attention: Bool) -> String {
        switch s.state {
        case .working(let tool):
            var text = tool.map { "работает: \($0)" } ?? "работает"
            if s.agents > 0 { text += " · агентов \(s.agents)" }
            return text
        case .background: return "в фоне: \(s.agents + s.commands)"
        case .permission(let detail, let sure):
            guard sure else { return "ждёт разрешения?" }
            switch detail {
            case "input needed": return "ждёт данных"
            case "sandbox request": return "просит доступ"
            case "worker request": return "разрешение для агента"
            case "goal proposal": return "предлагает цель"
            default: return "ждёт ответа в диалоге"
            }
        case .question(let plan): return plan ? "план на одобрение" : "задал вопрос"
        case .idle: return attention ? "новый ответ" : "ход завершён"
        case .stopped: return "остановлена"
        }
    }

    static func hostName(_ s: LiveSession) -> String {
        if let pid = s.hostPID, let name = NSRunningApplication(processIdentifier: pid)?.localizedName {
            return name == "Code" ? "VS Code" : name
        }
        switch s.host {
        case .vscode: return "VS Code"
        case .terminal: return "терминал"
        case .desktop: return "Claude Desktop"
        case .other: return s.entrypoint ?? "?"
        }
    }
}

// MARK: - Plan fit: recorded windows replayed on Pro / Max / Ultra, or on the Team seats

private struct CodexPlanView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let raw = model.snapshot?.codexPlan
        let current = CodexPro(plan: raw)
        Section("Тариф Codex") {
            if let current {
                let report = CodexProReport(samples: model.store.samples, now: model.now)
                VStack(alignment: .leading, spacing: 4) {
                    if let best = report.cheapest {
                        Text("По оценке за 28 дней хватило бы \(best.title)")
                            .font(.callout.bold())
                    } else if report.capped {
                        Text("За 28 дней лимит исчерпан хотя бы раз. Показана нижняя граница расхода.")
                    } else {
                        Text("За последние 28 дней расход на Pro пока не зафиксирован.")
                    }
                    PlanTrack(items: CodexPro.allCases.map {
                        .init(label: $0.title, current: $0 == current)
                    }, position: report.position, hint: "Точка показывает пиковый расход на самом дешёвом подходящем тарифе Pro за 28 дней.")
                    HStack(spacing: 3) {
                        ForEach(CodexPro.allCases) { plan in
                            if let peak = report.peak(on: plan) {
                                let prefix = report.capped ? "≥ " : report.peakSource == plan ? "" : "≈ "
                                Text("Пик за неделю \(prefix)\(Fmt.percent(peak))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Palette.color(peak / 100))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .help("Знак ≈ отмечает оценку по общему недельному лимиту ChatGPT и Codex. Для Pro 100, 200 и 500 использовано соотношение 1 ∶ 2 ∶ 5.")
                }
            } else {
                let recent = model.store.since(model.now.addingTimeInterval(-28 * 86400))
                VStack(alignment: .leading, spacing: 4) {
                    Text(raw.map { "Текущий тариф — \($0)" } ?? "Тариф пока не определён")
                        .font(.callout.bold())
                    if let peak = recent.compactMap(\.five).max() {
                        Text("Пик за 5 часов — \(Fmt.percent(peak))")
                    }
                    if let peak = recent.compactMap(\.week).max() {
                        Text("Пик за неделю — \(Fmt.percent(peak))")
                    }
                    Text("История за 28 дней. Сравнение доступно для тарифов Pro.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        } trailing: {
            if let current {
                Text("\(current.title) · $\(current.price) в месяц")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanPicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Picker("", selection: $model.planChoice) {
            Text("Авто" + (model.detectedPlan.map { " (\($0.title))" } ?? "")).tag(Plan?.none)
            ForEach(Plan.allCases.filter { !$0.isTeam }) { Text($0.title).tag(Plan?.some($0)) }
            Divider()
            ForEach(Plan.allCases.filter(\.isTeam)) { Text($0.title).tag(Plan?.some($0)) }
        }
        .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
        .help("Ваш тариф")
    }
}

private struct PlanFitView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.plan == nil {
                Text("Тариф не определился по токену Claude Code — выберите его, чтобы сравнить.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let r = model.planReport {
                HStack {
                    Text(verdict(r)).font(.callout.bold()).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text("Период: \(Fmt.day.string(from: r.from)) – \(Fmt.day.string(from: model.now))")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize()
                }
                track(r)
                HStack(spacing: 3) {
                    ForEach(r.fits) { column($0, r) }
                }
                let warnings = warningsText(r)
                if !warnings.isEmpty {
                    Text(warnings).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Статистика копится: нужен хотя бы один замер с расходом лимита.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Marker position 0...1: segment of the cheapest plan that fits, offset by how full it would be.
    private func position(_ r: PlanReport) -> Double {
        let n = Double(r.fits.count)
        for (i, f) in r.fits.enumerated() where f.fits { return (Double(i) + f.worst / 100) / n }
        return 1
    }

    private func track(_ r: PlanReport) -> some View {
        PlanTrack(items: r.current.lineup.map {
            .init(label: "\($0.title) · $\($0.price)", current: $0 == r.current)
        }, position: position(r), hint: "Точка показывает пиковый расход на самом дешёвом подходящем тарифе за 28 дней. Если ни один тариф не подходит, точка стоит справа.")
    }

    private func column(_ f: PlanReport.Fit, _ r: PlanReport) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: f.fits ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(f.fits ? Palette.color(0) : Palette.color(1))
                Text("Неделя \(pct(f.week))").foregroundStyle(Palette.color(f.week / 100))
                    .help(r.current.isTeam
                          ? "Недельные лимиты мест Team не публикуются: взято то же соотношение, что для 5 часов, Premium = 5× Standard"
                          : "")
            }
            if !f.plan.hasSessionLimit {
                Text("5 ч · нет лимита").foregroundStyle(Palette.color(0))
            } else if r.fiveWindows == 0 {
                Text("5 ч · нет данных").foregroundStyle(.secondary)
            } else if f.fiveOver > 0 {
                Text("5 ч · лимит \(f.fiveOver) из \(r.fiveWindows)").foregroundStyle(Palette.color(1))
            } else {
                Text("5 ч · пик \(pct(f.fiveWorst))").foregroundStyle(Palette.color(f.fiveWorst / 100))
            }
        }
        .font(.caption.monospacedDigit())
        .frame(maxWidth: .infinity)
    }

    private func verdict(_ r: PlanReport) -> String {
        guard let best = r.cheapest else { return "Не хватает даже \(r.fits.last!.plan.title)" }
        if best.price < r.current.price {
            let scope = r.fiveWindows == 0 && best.hasSessionLimit ? " по неделе" : ""
            return "Хватило бы \(best.title)\(scope) — экономия $\(r.current.price - best.price) в месяц"
        }
        return best == r.current ? "Текущий тариф — самый дешёвый из подходящих" : "По замерам нужен \(best.title)"
    }

    private func warningsText(_ r: PlanReport) -> String {
        var warnings: [String] = []
        if r.capped { warnings.append("Лимит доходил до 100% — реальная потребность выше") }
        if model.noFiveHourLimit {
            warnings.append("Без 5-часового лимита окна не замеряются: сравнение \(r.fiveWindows > 0 ? "по старым замерам" : "только по неделе")")
        }
        return warnings.joined(separator: " · ")
    }

    private func pct(_ v: Double) -> String { v >= 10 ? "\(Int(v.rounded()))%" : String(format: "%.1f%%", v) }
}


// MARK: - Heatmap 7 days × 24 hours of Claude Code spend, in weekly-limit percent

private struct HeatmapView: View {
    @EnvironmentObject var model: AppModel

    private let cell: CGFloat = 14
    private let gap: CGFloat = 3
    private let dayWidth: CGFloat = 60

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: model.now)
        let days = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        let rate = model.percentPerDollar
        // Without a weekly reading the scale falls back to dollars.
        let values = model.logHourly(since: days.first!).mapValues { $0 * (rate ?? 1) }
        let maxV = values.values.max() ?? 0
        let unit: (Double) -> String = { rate != nil ? Fmt.share($0) : model.usageText($0) }
        let rows = days.map { day -> (Date, Double) in
            let h0 = Int(day.timeIntervalSince1970 / 3600)
            return (day, (h0..<h0 + 24).reduce(0) { $0 + (values[$1] ?? 0) })
        }

        Section(rate != nil ? "Расход недельного лимита за 7 дней" : "Расход \(model.agent.sessionTitle) за 7 дней") {
            VStack(alignment: .leading, spacing: gap) {
                HStack(spacing: gap) {
                    Spacer().frame(width: dayWidth)
                    ForEach(0..<24, id: \.self) { h in
                        Text(h % 3 == 0 ? String(format: "%02d", h) : "")
                            .font(.system(size: 9)).foregroundStyle(.secondary).fixedSize()
                            .frame(width: cell, alignment: .leading)
                    }
                }
                ForEach(rows, id: \.0) { day, total in
                    HStack(spacing: gap) {
                        Text(cal.isDate(day, inSameDayAs: today) ? "сегодня" : Fmt.weekday.string(from: day))
                            .font(.system(size: 11, weight: cal.isDate(day, inSameDayAs: today) ? .semibold : .regular))
                            .foregroundStyle(.secondary)
                            .frame(width: dayWidth, alignment: .leading)
                        ForEach(0..<24, id: \.self) { h in
                            let date = cal.date(byAdding: .hour, value: h, to: day)!
                            let v = values[Int(date.timeIntervalSince1970 / 3600)] ?? 0
                            RoundedRectangle(cornerRadius: 3)
                                .fill(fill(v, max: maxV, future: date > model.now))
                                .frame(width: cell, height: cell)
                                .help("\(Fmt.dayTime.string(from: date)) — \(v > 0 ? unit(v) : "нет расхода")")
                        }
                        Text(total > 0 ? unit(total) : "—")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                HStack(spacing: 6) {
                    Spacer().frame(width: dayWidth)
                    Text("мало").font(.caption2).foregroundStyle(.secondary)
                    LinearGradient(colors: [0, 0.5, 1].map { Palette.color($0) }, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 70, height: 6).clipShape(Capsule())
                    Text("много" + (maxV > 0 ? " — до \(unit(maxV)) за час" : "")).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
        } trailing: {
            let total = rows.reduce(0) { $0 + $1.1 }
            if total > 0 { Text("всего \(unit(total))").font(.callout).foregroundStyle(.secondary) }
        }
        .help(model.agent == .codex
              ? "Доля лимита — приблизительное распределение по токенам локальных сессий. Модели, кэш и другие устройства могут менять реальную долю. Без недельного лимита показаны миллионы токенов."
              : "Доля недельного лимита — оценка по логам Claude Code: расход в $ по ценам API пересчитан по текущему недельному проценту")
    }

    private func fill(_ v: Double, max m: Double, future: Bool) -> Color {
        if future { return Color.secondary.opacity(0.06) }
        guard v > 0, m > 0 else { return Color.secondary.opacity(0.18) }
        // sqrt keeps small hours visible next to one huge hour.
        return Palette.color((v / m).squareRoot())
    }
}

// MARK: - Top sessions

private struct TopSessionsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let top = model.topSessions()
        let maxCost = top.first?.cost ?? 1
        if top.isEmpty {
            Text("Нет сессий \(model.agent.sessionTitle) в текущем недельном окне.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(spacing: 6) {
                ForEach(top) { t in
                    Button { copyResume(t.session) } label: { row(t, frac: t.cost / maxCost) }
                        .buttonStyle(.plain)
                        .help("Нажмите, чтобы скопировать команду продолжения сессии")
                }
                Text("% — оценка доли недельного лимита по локальным логам \(model.agent.sessionTitle). Клик копирует команду `\(model.agent.resumeCommand)`.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ t: AppModel.TopSession, frac: Double) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t.session.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                Text(subtitle(t)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(Palette.color(frac)).frame(width: max(6, 120 * frac))
            }
            .frame(width: 120, height: 6)
            Text(t.weeklyPercent.map(Fmt.share) ?? model.usageText(t.cost))
                .font(.callout.monospacedDigit().bold())
                .frame(width: 52, alignment: .trailing)
                .help(model.agent == .claude ? String(format: "$%.2f по ценам API", t.cost)
                      : "\(Int(t.cost)) токенов; доля лимита — оценка")
        }
        .contentShape(Rectangle())
        .overlay(alignment: .topTrailing) {
            if model.copiedSession == t.id {
                Text("скопировано").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(.green.opacity(0.85))).foregroundStyle(.white)
                    .offset(y: -8)
            }
        }
    }

    private func subtitle(_ t: AppModel.TopSession) -> String {
        let project = t.session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "—"
        return "\(project) · \(Fmt.dayTime.string(from: t.session.lastActive))"
    }

    private func copyResume(_ s: SessionUsage) {
        var cmd = "\(model.agent.resumeCommand) \(shellQuote(s.id))"
        if let cwd = s.cwd { cmd = "cd \(shellQuote(cwd)) && " + cmd }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        model.copiedSession = s.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [model] in
            if model.copiedSession == s.id { model.copiedSession = nil }
        }
    }

    private func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
