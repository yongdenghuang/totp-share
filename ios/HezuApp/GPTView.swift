import SwiftUI

/// GPT 账号：数据来自用户自己的 sub2api（合租管理服务器转发，Key 不在手机上）。
/// 显示每个账号的智商状态（最近一次糖果题）、5 小时 / 7 天额度；可以授权登录新账号、立即测试、定期测试。
@MainActor
final class GPTStore: ObservableObject {
    var api: API!
    @Published var accounts: [JSON] = []
    @Published var configured: Bool?
    @Published var url = ""
    @Published var plan: JSON = [:]
    @Published var error: String?
    @Published var loaded = false
    @Published var runID: Int?
    @Published var run: JSON = [:]
    /// 账号 id → 登录设备概况 {n, odd, usual} 或 {error}（服务器缓存 10 分钟）
    @Published var devices: [String: JSON] = [:]

    @Published var refreshing = false
    var lastLoad = Date.distantPast

    /// fresh=false：用服务器 15 秒内的缓存（刚打开页面时），其余时候都拿最新的。
    /// 登录设备数默认用服务器的缓存（后台守护每 5 分钟会更新它）；devicesFresh=true 才重新去 ChatGPT 查。
    func load(fresh: Bool = true, devicesFresh: Bool = false) async {
        let q = fresh ? "?fresh=1" : ""
        let dq = devicesFresh ? "?fresh=1" : ""
        refreshing = true
        defer { refreshing = false; lastLoad = Date() }
        do {
            let c = try await api.get("/api/app/gpt/config")
            url = c.str("url")
            configured = !url.isEmpty && c.bool("hasKey")
            guard configured == true else { loaded = true; return }
            async let a = api.get("/api/app/gpt/accounts" + q)
            async let p = api.get("/api/app/gpt/plan" + q)
            accounts = try await a.list("accounts")
            plan = (try? await p.dict("plan")) ?? [:]
            error = nil
            Task { if let d = try? await api.get("/api/app/gpt/sessions/summary" + dq) { devices = d.dict("counts").compactMapValues { $0 as? JSON } } }
        } catch { self.error = error.localizedDescription }
        loaded = true
    }

    func testAll(_ ids: [Int] = []) async throws {
        let d = try await api.post("/api/app/gpt/test", ["account_ids": ids])
        runID = d.int("runId"); run = ["status": "running"]
        Task { await pollRun() }
    }

    private func pollRun() async {
        while let id = runID {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let d = try? await api.get("/api/app/gpt/runs/\(id)") else { continue }
            run = d.dict("run")
            if run.str("status") != "running" { runID = nil; await load() }
        }
    }

    func counts(_ list: [JSON]) -> (ok: Int, bad: Int, unknown: Int) {
        var o = 0, b = 0, u = 0
        for a in list { switch a.dict("iq").str("label") { case "正常": o += 1; case "降智": b += 1; default: u += 1 } }
        return (o, b, u)
    }
}

func iqColor(_ label: String) -> Color { label == "正常" ? .good : label == "降智" ? .bad : .gray }

/// 「降智 ×12」
func iqText(_ iq: JSON) -> String {
    iq.str("label") + (iq.str("label") == "降智" && iq.int("consecutiveFails") > 1 ? " ×\(iq.int("consecutiveFails"))" : "")
}

/// 调度状态：出错 / 已暂停调度 / 限流中 / 正常调度
func schedState(_ a: JSON) -> (String, Color) {
    if a.str("status") == "error" { return ("出错", .bad) }
    if !a.bool("schedulable") { return ("已暂停调度", .warn) }
    if !a.str("rateLimitResetAt").isEmpty, untilText(a.str("rateLimitResetAt")) != "已重置" { return ("限流中", .warn) }
    return ("正常调度", .good)
}

/// 测试失败原因的中文说法（其他的原样显示）
private let gptReasons = ["quota_exhausted": "额度用完", "answer_mismatch": "答案不对", "unknown_error": "出错", "rate_limited": "限流", "timeout": "超时"]

/// ISO 时间 → 「3 小时 12 分后」
func untilText(_ iso: String) -> String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let f2 = ISO8601DateFormatter()
    guard let d = f.date(from: iso) ?? f2.date(from: iso) else { return "" }
    let s = Int(d.timeIntervalSinceNow)
    if s <= 0 { return "已重置" }
    let h = s / 3600, m = (s % 3600) / 60
    return h >= 24 ? "\(h / 24) 天 \(h % 24) 小时后重置" : h > 0 ? "\(h) 小时 \(m) 分后重置" : "\(max(1, m)) 分钟后重置"
}

func shortTime(_ iso: String) -> String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return iso }
    let o = DateFormatter(); o.dateFormat = "MM-dd HH:mm"; o.timeZone = TimeZone(identifier: "Asia/Shanghai")
    return o.string(from: d)
}

// MARK: - 外观（和网页同一套）

/// GPT 页的一行：白底小卡片、细边框，左边一条状态色条；tint 给一点点底色（降智的号）
private struct GPTCard: ViewModifier {
    let color: Color
    var bar = true
    var tint: Double = 0
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content.listRowBackground(
            shape.fill(Color(.secondarySystemGroupedBackground))
                .overlay(shape.fill(color.opacity(scheme == .dark ? tint * 1.8 : tint)))
                .overlay(shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.07), lineWidth: 0.8))
                .overlay(alignment: .leading) {
                    if bar { Capsule().fill(color).frame(width: 3.5).padding(.vertical, 14).padding(.leading, 5) }
                }
                .padding(.vertical, 4)
        )
        .listRowSeparator(.hidden)
    }
}

extension View {
    /// GPT 页的一行卡片：左边状态色条，tint 是底色深浅（0 = 不上色）
    func gptCard(_ color: Color, bar: Bool = true, tint: Double = 0) -> some View { modifier(GPTCard(color: color, bar: bar, tint: tint)) }
}

/// 头像：账号名的第一个字母，颜色跟着智商状态
struct GPTAvatar: View {
    let name: String
    var color: Color
    var size: CGFloat = 38
    var body: some View {
        let ch = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        Text(ch)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: shape)
            .overlay(shape.strokeBorder(color.opacity(0.25), lineWidth: 0.8))
            .accessibilityHidden(true)
    }
}

/// 套餐小标签：PRO / PLUS
struct PlanTag: View {
    let plan: String
    var body: some View {
        Text(plan.uppercased()).font(.system(size: 10, weight: .bold)).tracking(0.4)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(Color.brand)
            .background(Color.brand.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// 一个小圆点 + 文字（调度状态）
struct StatusDot: View {
    let state: (String, Color)
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(state.1).frame(width: 6, height: 6)
            Text(state.0).foregroundStyle(state.1 == .good ? Color.secondary : state.1)
        }
        .font(.caption.weight(state.1 == .bad ? .semibold : .regular))
    }
}

/// 圆角方块里的图标（设备、守护状态）
struct IconBadge: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 列表上的登录设备标签：守护中绿色、有没授权的红色、还没授权设备橙色虚线
struct DeviceChip: View {
    let d: JSON
    var body: some View {
        let s = look
        Label { Text(s.text) } icon: { Image(systemName: s.icon).imageScale(.small) }
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .foregroundStyle(s.color)
            .padding(.horizontal, 8).padding(.vertical, 2.5)
            .background(s.color.opacity(s.color == .secondary ? 0 : 0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(s.color.opacity(0.4), style: StrokeStyle(lineWidth: 0.8, dash: s.dashed ? [3, 2] : [])))
    }

    private var look: (icon: String, text: String, color: Color, dashed: Bool) {
        if !d.str("error").isEmpty { return ("laptopcomputer", "设备 ?", .secondary, false) }
        let n = d.int("n"), odd = d.int("odd"), where_ = odd > 0 ? " · \(odd) 个异地" : ""
        switch d.str("guard") {
        case "on", "settle":
            let u = d.int("unauth")
            return ("checkmark.shield", "\(n) 台设备" + (u > 0 ? " · \(u) 个未授权" : ""), u > 0 ? .bad : .good, false)
        case "free": return ("shield.slash", "\(n) 台设备\(where_) · 不限制", odd > 0 ? .bad : .secondary, false)
        case "watch": return ("laptopcomputer", "\(n) 台设备\(where_)", odd > 0 ? .bad : .secondary, false)
        case "off": return ("shield.slash", "\(n) 台设备\(where_) · 守护已关", odd > 0 ? .bad : .secondary, false)
        default: return ("shield", "\(n) 台设备\(where_) · 未设授权", odd > 0 ? .bad : .warn, true)
        }
    }
}

/// 一行放不下就换到下一行的排版（放小标签用）
struct Flow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { y += lineH + lineSpacing; x = 0; lineH = 0 }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += lineH + lineSpacing; x = bounds.minX; lineH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

// MARK: - 列表页

struct GPTView: View {
    @EnvironmentObject var api: API
    @EnvironmentObject var store: GPTStore
    @EnvironmentObject var toast: Toast
    @State private var adding = false
    @State private var showConfig = false
    @State private var filter = ""
    @AppStorage("gpt.showPlus") private var showPlus = false   // 主要看 Pro 账号，Plus 默认收起来
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var minutesText = ""
    @FocusState private var minutesFocused: Bool

    var body: some View {
        Group {
            if store.configured == false { GPTSetupView(done: { Task { await store.load() } }) }
            else { list }
        }
        .navigationTitle("GPT 账号")
        .task {
            // 打开这一页就拿最新的；停在这一页时每分钟自动刷新一次（离开这一页就停）
            store.api = api
            if !store.loaded { await store.load(fresh: false) }
            else if Date().timeIntervalSince(store.lastLoad) > 5 { await store.load() }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                if phase == .active { await store.load() }
            }
        }
        .onChange(of: phase) { p in
            // 切回 App 时，超过 30 秒没刷新就刷新一次
            if p == .active, store.loaded, Date().timeIntervalSince(store.lastLoad) > 30 { Task { await store.load() } }
        }
        .sheet(isPresented: $adding, onDismiss: { Task { await store.load() } }) { GPTAuthSheet() }
        .sheet(isPresented: $showConfig, onDismiss: { Task { await store.load() } }) { NavigationStack { GPTSetupView(done: { showConfig = false }) } }
    }

    private var list: some View {
        List {
            Section { top }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section { planRow }
            Section {
                ForEach(shown, id: \.idKey) { a in
                    let label = a.dict("iq").str("label")
                    NavigationLink { GPTDetail(id: a.int("id")) } label: { GPTRow(a: a) }
                        .gptCard(iqColor(label), tint: label == "降智" ? 0.035 : 0)
                }
                if store.loaded && store.accounts.isEmpty { Text("sub2api 里还没有 GPT 账号，点右上角 ＋ 授权登录。").foregroundStyle(.secondary) }
                else if store.loaded && shown.isEmpty { Text("没有这一类的账号。").foregroundStyle(.secondary) }
            } header: { Text(showPlus ? "全部账号" : "Pro 账号") } footer: {
                Text("智商看最近一次糖果题（正确答案 21）：答对是「正常」，答错是「降智」，请求失败或还没测是「待确认」。")
            }
            if let e = store.error { ErrorBanner(message: e) { Task { await store.load() } } }
        }
        .listStyle(.insetGrouped)
        .moduleBackground(Theme.gpt)
        .refreshable { await store.load(devicesFresh: true) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button { adding = true } label: { Image(systemName: "plus") } }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await store.load(devicesFresh: true) } } label: {
                    if store.refreshing { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }.disabled(store.refreshing).help("刷新（连登录设备一起重新查）")
            }
            ToolbarItem(placement: .navigationBarLeading) { Button { showConfig = true } label: { Image(systemName: "gearshape") } }
        }
    }

    private func isPlus(_ a: JSON) -> Bool { a.str("plan").lowercased().hasPrefix("plus") }
    private var plusCount: Int { store.accounts.filter(isPlus).count }
    private var visible: [JSON] { store.accounts.filter { showPlus || !isPlus($0) } }

    private var shown: [JSON] {
        let order = ["降智": 0, "待确认": 1, "正常": 2]
        return visible.filter { filter.isEmpty || $0.dict("iq").str("label") == filter }
            .sorted { (order[$0.dict("iq").str("label")] ?? 3, $0.str("name")) < (order[$1.dict("iq").str("label")] ?? 3, $1.str("name")) }
    }

    // MARK: 顶部：四格统计 + Pro / 全部
    private var top: some View {
        VStack(spacing: 12) {
            tiles
            if plusCount > 0 || !filter.isEmpty {
                HStack(spacing: 10) {
                    if plusCount > 0 {
                        Picker("显示哪些账号", selection: $showPlus) {
                            Text("Pro \(store.accounts.count - plusCount)").tag(false)
                            Text("全部 \(store.accounts.count)").tag(true)
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 240)
                    }
                    Spacer(minLength: 0)
                    if !filter.isEmpty {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { filter = "" } } label: {
                            Label("只看「\(filter)」", systemImage: "xmark.circle.fill").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered).controlSize(.small).tint(iqColor(filter))
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 2)
    }

    private var tiles: some View {
        let c = store.counts(visible)
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: hSize == .regular ? 4 : 2)
        return LazyVGrid(columns: cols, spacing: 10) {
            countTile("正常", c.ok, .good, "最近一次答对")
            countTile("降智", c.bad, .bad, "最近一次答错")
            countTile("待确认", c.unknown, .gray, "请求失败或还没测")
            guardTile
        }
    }

    private func tileBackground(_ color: Color, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return shape.fill(Color(.secondarySystemGroupedBackground))
            .overlay(shape.fill(color.opacity(on ? 0.08 : 0)))
            .overlay(shape.strokeBorder(on ? color : Color.primary.opacity(0.07), lineWidth: on ? 1.5 : 0.8))
    }

    private func countTile(_ k: String, _ n: Int, _ color: Color, _ sub: String) -> some View {
        let on = filter == k
        let numberColor: Color = n == 0 ? Color.secondary.opacity(0.6) : color == .gray ? .primary : color
        return Button { withAnimation(.easeInOut(duration: 0.2)) { filter = on ? "" : k } } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(k).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text("\(n)").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(numberColor)
                Text(on ? "正在筛选，再点显示全部" : sub).font(.caption2).foregroundStyle(on ? color : .secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(tileBackground(color, on: on))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(k) \(n) 个")
    }

    /// 登录守护这一格：几个号在守护，有没有要处理的；点开就是登录守护页
    private var guardTile: some View {
        let s = guardSummary
        let accent: Color = s.alert ? .bad : .brand
        return NavigationLink { GPTGuardView() } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield").font(.caption.weight(.semibold)).foregroundStyle(accent)
                    Text("登录守护").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(s.off ? "已关闭" : "\(s.on)").font(.system(s.off ? .title3 : .title, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(s.off || s.on == 0 ? Color.secondary : .primary)
                    if !s.off { Text("个号守护中").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                }
                Text(s.sub).font(.caption2.weight(s.alert ? .semibold : .regular)).foregroundStyle(s.alert ? Color.bad : .secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(tileBackground(accent, on: false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var guardSummary: (on: Int, off: Bool, alert: Bool, sub: String) {
        if store.devices.isEmpty { return (0, false, false, "查询中…") }
        let pro = visible.filter { !isPlus($0) }.compactMap { store.devices[String($0.int("id"))] }
        let guarded = pro.filter { ["on", "settle"].contains($0.str("guard")) }
        if pro.contains(where: { $0.str("guard") == "off" }) { return (0, true, false, "点开可以打开") }
        let unauth = guarded.reduce(0) { $0 + $1.int("unauth") }
        let idle = pro.filter { $0.str("guard") == "idle" }.count, free = pro.filter { $0.str("guard") == "free" }.count
        // 最要紧的放前面：有没授权的登录 > 还没授权设备的号 > 不限制的号
        let parts = [unauth > 0 ? "\(unauth) 个未授权登录" : "", idle > 0 ? "\(idle) 个号还没授权设备" : "", free > 0 ? "\(free) 个不限制" : ""].filter { !$0.isEmpty }
        let sub = parts.prefix(2).joined(separator: " · ")
        return (guarded.count, false, unauth > 0, sub.isEmpty ? "只有授权的设备登录着" : sub)
    }

    // MARK: 定期测试
    private var planRow: some View {
        Group {
            Toggle(isOn: Binding(get: { store.plan.bool("enabled") }, set: { on in savePlan(on, store.plan.int("intervalMinutes")) })) {
                HStack(spacing: 11) {
                    IconBadge(systemName: "brain.head.profile", color: store.plan.bool("enabled") ? .brand : .secondary, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("定期智商测试").font(.body.weight(.medium))
                        Text(store.plan.bool("enabled") && !store.plan.str("nextRunAt").isEmpty ? "下次 \(shortTime(store.plan.str("nextRunAt")))" : "在 sub2api 里定时测糖果题")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if store.plan.bool("enabled") {
                // 间隔自己填多少分钟，填完点键盘上的完成或「保存」
                HStack {
                    Text("每")
                    TextField("分钟", text: $minutesText)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
                        .frame(maxWidth: 90).textFieldStyle(.roundedBorder)
                        .focused($minutesFocused)
                        .onSubmit(saveMinutes)
                    Text("分钟")
                    Spacer()
                    if minutesText != String(currentMinutes) {
                        Button("保存", action: saveMinutes).buttonStyle(.borderless)
                    }
                }
                .onAppear { minutesText = String(currentMinutes) }
                .onChange(of: store.plan.int("intervalMinutes")) { _ in if !minutesFocused { minutesText = String(currentMinutes) } }
            }
            Button {
                Task { do { try await store.testAll(); toast.show("已开始测试全部账号") } catch { toast.show(error.localizedDescription) } }
            } label: {
                HStack {
                    Label("立即测试全部账号", systemImage: "play.circle.fill")
                    Spacer()
                    if store.runID != nil {
                        ProgressView()
                        Text("\(store.run.int("pass") + store.run.int("quality_fail") + store.run.int("infra_error") + store.run.int("skipped"))/\(store.run.int("accounts"))").font(.caption).monospacedDigit()
                    }
                }
            }.disabled(store.runID != nil)
        }
    }

    private var currentMinutes: Int { store.plan.int("intervalMinutes") == 0 ? 360 : store.plan.int("intervalMinutes") }
    private func saveMinutes() {
        minutesFocused = false
        guard let m = Int(minutesText.trimmingCharacters(in: .whitespaces)), m >= 1 else {
            minutesText = String(currentMinutes); toast.show("间隔至少 1 分钟"); return
        }
        if m != currentMinutes { savePlan(true, m) }
    }

    private func savePlan(_ on: Bool, _ minutes: Int) {
        Task {
            do { store.plan = try await api.post("/api/app/gpt/plan", ["enabled": on, "intervalMinutes": minutes == 0 ? 360 : minutes]).dict("plan"); toast.show(on ? "已开启定期测试" : "已关闭定期测试") }
            catch { toast.show(error.localizedDescription) }
        }
    }
}

/// 列表里的一个账号：头像、名字、状态标签，下面最近几次测试和两条额度
struct GPTRow: View {
    let a: JSON
    @EnvironmentObject var store: GPTStore
    var body: some View {
        let iq = a.dict("iq")
        let color = iqColor(iq.str("label"))
        let name = a.str("name").isEmpty ? a.str("email") : a.str("name")
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                GPTAvatar(name: name, color: color)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(name).font(.body.weight(.semibold)).lineLimit(1)
                        if !a.str("plan").isEmpty { PlanTag(plan: a.str("plan")) }
                        Spacer(minLength: 4)
                        Tag(text: iqText(iq), color: color)
                    }
                    if a.str("email") != a.str("name") && !a.str("email").isEmpty {
                        Text(a.str("email")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Flow(spacing: 6, lineSpacing: 5) {
                        StatusDot(state: schedState(a))
                        if let d = store.devices[String(a.int("id"))] { DeviceChip(d: d) }
                        ResetTag(r: a.dict("resets"))
                    }
                }
            }
            HStack(spacing: 8) {
                RecentDots(recent: iq["recent"] as? [Bool] ?? [])
                Spacer(minLength: 0)
                if !a.str("lastUsedAt").isEmpty {
                    Label(shortTime(a.str("lastUsedAt")), systemImage: "clock").labelStyle(.titleAndIcon)
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
            HStack(spacing: 16) {
                QuotaBar(label: "5 小时", w: a.dict("fiveHour"), color: .brand)
                QuotaBar(label: "7 天", w: a.dict("sevenDay"), color: .good)
            }
        }
        .padding(.vertical, 6).padding(.leading, 4)
    }
}

/// 重置次数（sub2api 刷新额度时记下来的）
struct ResetTag: View {
    let r: JSON
    var body: some View {
        if r.isEmpty { EmptyView() }
        else if !r.bool("known") { Text("重置 ?").font(.caption).foregroundStyle(.tertiary) }
        else if r.int("available") == 0 { Text("没有重置次数").font(.caption).foregroundStyle(.secondary) }
        else {
            let first = (r["expiresAt"] as? [String])?.first.map { " · " + monthDay($0) + " 到期" } ?? ""
            Tag(text: "重置 \(r.int("available")) 次" + first + (r.bool("auto") ? " · 自动" : ""), color: .brand)
        }
    }
}

func monthDay(_ iso: String) -> String {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    guard let d else { return "" }
    let c = Calendar.current.dateComponents([.month, .day], from: d)
    return "\(c.month ?? 0)-\(c.day ?? 0)"
}

func resetDetail(_ r: JSON) -> String {
    guard r.bool("known") else { return "还没刷新过，点下面的「刷新额度」" }
    let exp = (r["expiresAt"] as? [String] ?? []).map { monthDay($0) + " 到期" }
    return "\(r.int("available")) 次" + (exp.isEmpty ? "" : "（" + exp.joined(separator: "、") + "）") + (r.bool("auto") ? " · 自动重置" : "")
}

/// 额度条：百分比加粗，70% 以上变橙、90% 以上变红，下面是多久后重置
struct QuotaBar: View {
    let label: String
    let w: JSON
    let color: Color
    var body: some View {
        let used = w["used"] as? Double ?? (w["used"] as? NSNumber)?.doubleValue
        let u = used ?? 0
        let tone: Color = u >= 90 ? .bad : u >= 70 ? .warn : color
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(used.map { "\(Int($0.rounded()))%" } ?? "—").font(.subheadline.weight(.bold)).monospacedDigit()
                    .foregroundStyle(u >= 70 ? tone : Color.primary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.16))
                    Capsule().fill(tone).frame(width: g.size.width * CGFloat(min(100, max(0, u)) / 100))
                }
            }
            .frame(height: 6)
            Text(w.str("resetAt").isEmpty ? " " : untilText(w.str("resetAt"))).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 最近 8 次糖果题：绿的答对，红的答错
struct RecentDots: View {
    let recent: [Bool]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(recent.suffix(8).enumerated()), id: \.offset) { _, ok in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(ok ? Color.good : Color.bad.opacity(0.85)).frame(width: 8, height: 8)
            }
            if recent.isEmpty { Text("还没测过").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}

/// 登录设备上面那块说明：圆角图标、标题、一句话，下面是按钮
struct GuardCallout<Buttons: View>: View {
    let icon: String
    let color: Color
    let title: String
    let text: String
    @ViewBuilder var buttons: Buttons
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                IconBadge(systemName: icon, color: color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) { buttons }.buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 详情

/// 一个账号的详情：额度、测试记录、操作
struct GPTDetail: View {
    let id: Int
    @EnvironmentObject var api: API
    @EnvironmentObject var store: GPTStore
    @EnvironmentObject var toast: Toast
    @Environment(\.dismiss) private var dismiss
    @State private var results: [JSON] = []
    @State private var quota: JSON?
    @State private var devices: [JSON]?
    @State private var devError: String?
    @State private var guardInfo: JSON = [:]
    @State private var revoking: JSON?
    @State private var busy = ""
    @State private var confirmDelete = false

    private var a: JSON { store.accounts.first { $0.int("id") == id } ?? [:] }
    private var gState: String { guardInfo.str("state") }
    private var guarding: Bool { gState == "on" || gState == "settle" }
    private var watchOnly: Bool { gState == "watch" || gState == "free" }

    var body: some View {
        List {
            Section { hero }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            Section {
                row("账号", a.str("email"))
                if !a.str("name").isEmpty && a.str("name") != a.str("email") { row("名称", a.str("name")) }
                if !a.str("subscriptionExpiresAt").isEmpty { row("订阅到期", shortTime(a.str("subscriptionExpiresAt"))) }
                row("状态", a.str("status") == "error" ? "出错：\(a.str("error"))" : a.bool("schedulable") ? "正常调度" : "已暂停调度")
                if !a.str("lastUsedAt").isEmpty { row("最近使用", shortTime(a.str("lastUsedAt"))) }
                if !a.str("privacy").isEmpty { row("训练数据", a.str("privacy") == "training_off" ? "已关闭" : a.str("privacy")) }
            }
            Section {
                HStack(spacing: 16) {
                    QuotaBar(label: "5 小时", w: a.dict("fiveHour"), color: .brand)
                    QuotaBar(label: "7 天", w: a.dict("sevenDay"), color: .good)
                }.padding(.vertical, 6)
                row("重置次数", resetDetail(a.dict("resets")))
                if let q = quota {
                    let cr = q.dict("credits")
                    row("点数余额", cr.bool("unlimited") ? "无限" : cr.str("balance").isEmpty ? "—" : cr.str("balance"))
                    row("当前可用", q.dict("rate_limit").bool("limit_reached") ? "已到上限" : "可以使用")
                }
                Button { act("quota") { quota = try await api.get("/api/app/gpt/accounts/\(id)/quota").dict("quota"); await store.load() } } label: {
                    HStack { Label("刷新额度", systemImage: "arrow.clockwise"); Spacer(); if busy == "quota" { ProgressView() } }
                }
            } header: { Text("额度") } footer: { Text(a.str("usageUpdatedAt").isEmpty ? "" : "额度观测于 \(shortTime(a.str("usageUpdatedAt")))") }
            Section {
                Button { act("test") { try await store.testAll([id]); toast.show("已开始测试，稍后刷新查看") } } label: {
                    HStack { Label("测一次智商", systemImage: "brain.head.profile"); Spacer(); if busy == "test" { ProgressView() } }
                }
                Toggle(isOn: Binding(get: { a.bool("schedulable") }, set: { on in act("sched") { _ = try await api.post("/api/app/gpt/accounts/\(id)/schedulable", ["schedulable": on]); await store.load() } })) {
                    Label("参与调度", systemImage: "arrow.triangle.branch")
                }
                Button(role: .destructive) { confirmDelete = true } label: { Label("删除这个账号", systemImage: "trash") }
            } header: { Text("操作") }
            Section { deviceSection } header: { Text("登录设备") } footer: {
                Text("左滑（Mac 上右键）可以退出某台设备。授权认的是这一次登录：设备退出后再登录会变成新的一条，先点「允许新设备登录 10 分钟」再登录就行。")
            }
            Section {
                ForEach(results, id: \.idKey) { r in resultRow(r) }
                if results.isEmpty { Text("还没有测试记录").foregroundStyle(.secondary) }
            } header: { Text("智商测试记录（糖果题，正确答案 21）") }
        }
        .listStyle(.insetGrouped)
        .moduleBackground(Theme.gpt)
        .navigationTitle("账号详情")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadResults(); await store.load() }
        .task { await loadResults() }
        .task { try? await loadDevices(fresh: false) }
        .alert("退出这台设备？", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } })) {
            Button("取消", role: .cancel) {}
            Button("退出", role: .destructive) {
                guard let d = revoking else { return }
                act("devices") {
                    apply(try await api.post("/api/app/gpt/accounts/\(id)/sessions/revoke", ["session_id": d.str("session_id")]))
                    toast.show("已退出这台设备"); await store.load()
                }
            }
        } message: {
            let d = revoking ?? [:]
            Text([d.str("display_name"), ((d["clients"] as? [String]) ?? []).joined(separator: "、"), [d.str("city"), d.str("country")].filter { !$0.isEmpty }.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: " · ") + "\n对方要重新输入密码和验证码才能再登录。")
        }
        .alert("删除这个 GPT 账号？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { act("del") { _ = try await api.delete("/api/app/gpt/accounts/\(id)"); await store.load(); dismiss() } }
        } message: { Text("会从 sub2api 里删除这个账号，不能恢复。") }
    }

    /// 顶上：大头像、名字、套餐 / 智商 / 调度状态
    private var hero: some View {
        let iq = a.dict("iq")
        let color = iqColor(iq.str("label"))
        let name = a.str("name").isEmpty ? a.str("email") : a.str("name")
        return HStack(spacing: 14) {
            GPTAvatar(name: name, color: color, size: 54)
            VStack(alignment: .leading, spacing: 7) {
                Text(name.isEmpty ? "GPT 账号" : name).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                Flow(spacing: 6, lineSpacing: 5) {
                    if !a.str("plan").isEmpty { PlanTag(plan: a.str("plan")) }
                    if !iq.str("label").isEmpty { Tag(text: iqText(iq), color: color) }
                    StatusDot(state: schedState(a))
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: 登录设备
    @ViewBuilder private var deviceSection: some View {
        if let list = devices {
            guardHead
            ForEach(Array(list.enumerated()), id: \.offset) { _, d in deviceRow(d) }
            if list.isEmpty { Text("没有登录着的设备").foregroundStyle(.secondary) }
            recentRows
        } else if let e = devError {
            Text(e).font(.caption).foregroundStyle(Color.bad)
        } else {
            HStack { ProgressView(); Text("正在查…").foregroundStyle(.secondary) }
        }
        Button { act("devices") { try await loadDevices(fresh: true) } } label: {
            HStack { Label("重新查询", systemImage: "arrow.clockwise"); Spacer(); if busy == "devices" { ProgressView() } }
        }
    }

    /// 守护状态：图标、颜色、标题、说明
    private var guardLook: (icon: String, color: Color, title: String, text: String) {
        switch gState {
        case "free": return ("shield.slash", .secondary, "不限制", "这个 Pro 号不限制登录设备，只看数量，不会自动踢。标着「已授权」的设备恢复限制后继续放行。")
        case "watch": return ("eye", .secondary, "只监测", "Plus 账号只看登录设备数量，不用授权，也不会自动踢；需要的话可以手动退出某台设备。")
        case "on": return ("checkmark.shield", .good, "守护中", "没授权的设备每 5 分钟检查一次，自动踢掉。")
        case "settle": return ("checkmark.shield", .good, "马上开始守护", "刚改过授权，3 分钟后开始踢没授权的设备，趁现在把要留的都授权好。")
        case "off": return ("shield.slash", .secondary, "登录守护已关闭", "在 GPT 页顶上的「登录守护」里打开。")
        default: return ("shield", .warn, "还没授权设备", "把你自己的设备点「授权」，其他没授权的会被自动踢掉（每 5 分钟检查一次）。")
        }
    }

    private var guardHead: some View {
        let look = guardLook
        let openLeft = max(0, (guardInfo.int("openUntil") - Int(Date().timeIntervalSince1970) + 59) / 60)
        return GuardCallout(icon: look.icon, color: look.color, title: look.title, text: look.text) {
            if gState == "free" {
                Button("恢复限制") {
                    act("limit") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/limit", ["limit": true])); toast.show("已恢复限制，3 分钟后开始守护") }
                }
            } else if gState != "watch" {
                Button(openLeft > 0 ? "结束放行（\(openLeft) 分钟）" : "允许新设备登录 10 分钟") {
                    act("open") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/open", ["minutes": openLeft > 0 ? 0 : 10])); if openLeft == 0 { toast.show("10 分钟内新登录的设备会自动授权") } }
                }
                Button("不限制这个号") {
                    act("limit") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/limit", ["limit": false])); toast.show("这个号不再限制登录设备") }
                }
            }
        }
        .listRowBackground(Color(.secondarySystemGroupedBackground).overlay(look.color.opacity(look.color == .secondary ? 0.04 : 0.08)))
    }

    private func place(_ d: JSON) -> String { [d.str("city"), d.str("region"), d.str("country")].filter { !$0.isEmpty }.joined(separator: ", ") }

    private func deviceRow(_ d: JSON) -> some View {
        let mark = (guardInfo.dict("devices")[d.str("session_id")] as? String) ?? "no"
        let current = d.bool("is_current_device")
        let bad = guarding && mark == "no" && !current
        let iconColor: Color = current ? .brand : bad ? .bad : mark == "allow" ? .good : .secondary
        return HStack(alignment: .top, spacing: 11) {
            IconBadge(systemName: "laptopcomputer", color: iconColor)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(d.str("display_name").isEmpty ? "未知设备" : d.str("display_name")).fontWeight(.semibold)
                    ForEach((d["clients"] as? [String]) ?? [], id: \.self) { c in Tag(text: c, color: c.lowercased().contains("codex") ? .gray : .good) }
                    Spacer(minLength: 4)
                    Text(signedAgo(d.int("last_signed_in_at"))).font(.caption).foregroundStyle(.secondary)
                }
                Text([d.str("description"), place(d)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(bad ? Color.bad : .secondary)
                deviceControls(d, mark: mark, bad: bad)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(bad ? Color.bad.opacity(0.08) : mark == "allow" ? Color.good.opacity(0.07) : nil)
        .swipeActions {
            if !current { Button("退出", role: .destructive) { revoking = d } }
        }
        .contextMenu {
            if !current { Button(role: .destructive) { revoking = d } label: { Label("退出这台设备", systemImage: "rectangle.portrait.and.arrow.right") } }
        }
    }

    @ViewBuilder private func deviceControls(_ d: JSON, mark: String, bad: Bool) -> some View {
        if d.bool("is_current_device") {
            Text("sub2api 在用：这是 sub2api 调用这个账号的登录，永远放行，不能退出").font(.caption2).foregroundStyle(.tertiary)
        } else if !watchOnly {
            HStack {
                if bad { Text("未授权 · 会被踢").font(.caption2.weight(.semibold)).foregroundStyle(Color.bad) }
                else if mark == "open" { Text("放行中").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                Button {
                    act("allow") {
                        apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/allow", ["session_id": d.str("session_id"), "allow": mark != "allow"]))
                        toast.show(mark == "allow" ? "已取消授权" : "已授权这台设备")
                    }
                } label: {
                    if mark == "allow" { Label("已授权", systemImage: "checkmark") } else { Text("授权") }
                }
                .buttonStyle(.bordered).controlSize(.small).tint(mark == "allow" ? Color.good : nil)
            }
        } else if mark == "allow" {
            Text("已授权 · 恢复限制后继续放行").font(.caption2.weight(.semibold)).foregroundStyle(Color.good)
        }
    }

    @ViewBuilder private var recentRows: some View {
        let rec = guardInfo.list("recent")
        if !rec.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("这个号最近的守护记录").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(rec.enumerated()), id: \.offset) { _, e in
                    HStack(spacing: 6) {
                        GuardActTag(act: e.str("act"))
                        Text(e.str("who")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(signedAgo(e.int("t"))).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: 测试记录
    private func resultRow(_ r: JSON) -> some View {
        let o = r.str("outcome")
        let why = gptReasons[r.str("reason")] ?? r.str("reason")
        let secs = r.int("duration_ms") > 0 ? String(format: "%.1f 秒 · ", Double(r.int("duration_ms")) / 1000) : ""
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Tag(text: o == "pass" ? "答对" : o == "quality_fail" ? "答错" : o == "skipped" ? "跳过" : "请求失败",
                    color: o == "pass" ? .good : o == "quality_fail" ? .bad : .gray)
                Text(r.str("model")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                if !why.isEmpty { Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 4)
                Text(secs + shortTime(r.str("created_at"))).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if !r.str("detail").isEmpty { Text(r.str("detail")).font(.caption2).foregroundStyle(.tertiary).lineLimit(1) }
        }
    }

    private func loadDevices(fresh: Bool) async throws {
        do {
            apply(try await api.get("/api/app/gpt/accounts/\(id)/guard" + (fresh ? "?fresh=1" : "")))
            devError = nil
        } catch { devError = error.localizedDescription; throw error }
    }

    private func apply(_ r: JSON) {
        devices = r.dict("sessions").list("devices")
        guardInfo = r.dict("guard")
        let g = guardInfo
        if var c = store.devices[String(id)] {    // 列表上的标签跟着变
            c["n"] = devices?.count ?? 0; c["guard"] = g.str("state"); c["unauth"] = g.int("unauth")
            store.devices[String(id)] = c
        }
    }

    private func loadResults() async { results = (try? await api.get("/api/app/gpt/accounts/\(id)/results").list("results")) ?? results }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v.isEmpty ? "—" : v).multilineTextAlignment(.trailing) }
            .contentShape(Rectangle())
            .onTapGesture { if !v.isEmpty { toast.copy(v, "已复制\(k)") } }
    }

    private func act(_ name: String, _ f: @escaping () async throws -> Void) {
        busy = name
        Task { do { try await f() } catch { toast.show(error.localizedDescription) }; busy = "" }
    }
}

/// 授权登录一个新的 GPT 账号（Codex OAuth，和 sub2api 后台的「添加账号」一样）
struct GPTAuthSheet: View {
    @EnvironmentObject var api: API
    @EnvironmentObject var toast: Toast
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var authURL = ""
    @State private var session = ""
    @State private var callback = ""
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        busy = true
                        Task {
                            do {
                                let d = try await api.post("/api/app/gpt/oauth/start")
                                authURL = d.str("authUrl"); session = d.str("sessionId")
                                if let u = URL(string: authURL) { openURL(u) }
                            } catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    } label: { Label(authURL.isEmpty ? "1. 打开授权页面" : "重新打开授权页面", systemImage: "safari") }
                    if !authURL.isEmpty { Button("复制授权链接") { toast.copy(authURL, "已复制授权链接") } }
                } footer: { Text("会在 Safari 里打开 OpenAI 的登录页，用要添加的 GPT 账号登录并同意授权。链接 30 分钟内有效。") }
                Section {
                    TextField("http://localhost:1455/auth/callback?code=…", text: $callback, axis: .vertical)
                        .font(.footnote.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().lineLimit(2...5)
                    Button("从剪贴板粘贴") { callback = UIPasteboard.general.string ?? callback }
                    TextField("名称（可不填，默认用邮箱）", text: $name)
                } header: { Text("2. 粘贴跳转后的地址") } footer: {
                    Text("登录完 Safari 会跳到一个 http://localhost 开头、打不开的页面，这是正常的：点地址栏，把整个地址复制过来粘贴到这里。")
                }
                if let error { Text(error).foregroundStyle(Color.bad) }
            }
            .navigationTitle("授权登录 GPT").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        busy = true; error = nil
                        Task {
                            do {
                                let d = try await api.post("/api/app/gpt/oauth/finish", ["sessionId": session, "callback": callback, "name": name])
                                toast.show("已添加 \(d.dict("account").str("email"))"); dismiss()
                            } catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }.disabled(busy || session.isEmpty || callback.isEmpty)
                }
            }
        }
    }
}

/// 第一次用：填 sub2api 的地址和管理员 API Key
struct GPTSetupView: View {
    var done: () -> Void
    @EnvironmentObject var api: API
    @EnvironmentObject var toast: Toast
    @State private var url = ""
    @State private var key = ""
    @State private var hasKey = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("sub2api 地址，如 https://api.example.com", text: $url).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField(hasKey ? "管理员 API Key（不改就留空）" : "管理员 API Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text("连接 sub2api") } footer: {
                Text("GPT 账号、额度和智商测试都在你自己的 sub2api 里，合租管理只是读取和操作。\n\nKey 在 sub2api 后台创建：系统设置 → 安全与认证 → 管理员访问密钥 → 创建管理密钥，并勾选「全权访问」（不勾选的话读不到智商测试，也不能授权登录）。Key 只显示一次。\n\nKey 加密保存在合租管理服务器上，不会存在手机里。")
            }
            if let error { Text(error).foregroundStyle(Color.bad) }
            Button {
                busy = true; error = nil
                Task {
                    do {
                        var b: JSON = ["url": url]; if !key.isEmpty { b["key"] = key }
                        _ = try await api.post("/api/app/gpt/config", b)
                        toast.show("已连接 sub2api"); key = ""; done()
                    } catch { self.error = error.localizedDescription }
                    busy = false
                }
            } label: { HStack { Text("保存并连接"); if busy { Spacer(); ProgressView() } } }
                .disabled(busy || url.isEmpty || (key.isEmpty && !hasKey))
        }
        .navigationTitle("连接 sub2api")
        .task { if let c = try? await api.get("/api/app/gpt/config") { url = c.str("url"); hasKey = c.bool("hasKey") } }
    }
}

func signedAgo(_ sec: Int) -> String {
    guard sec > 0 else { return "" }
    let d = max(0, Date().timeIntervalSince1970 - Double(sec))
    return d < 3600 ? "\(max(1, Int(d / 60))) 分钟前" : d < 86400 ? "\(Int(d / 3600)) 小时前" : "\(Int(d / 86400)) 天前"
}

// MARK: - 登录守护

/// 登录守护：总开关、立即检查、每个 Pro 号的情况、踢设备的记录
struct GPTGuardView: View {
    @EnvironmentObject var api: API
    @EnvironmentObject var store: GPTStore
    @EnvironmentObject var toast: Toast
    @State private var g: JSON = [:]
    @State private var busy = false
    @State private var limiting = 0

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    IconBadge(systemName: g.bool("enabled") ? "checkmark.shield.fill" : "shield.slash", color: g.bool("enabled") ? .brand : .secondary, size: 40)
                    Toggle(isOn: Binding(get: { g.bool("enabled") }, set: { on in
                        Task { do { g = try await api.post("/api/app/gpt/guard", ["enabled": on]).dict("guard"); toast.show(on ? "登录守护已打开" : "登录守护已关闭"); await store.load() } catch { toast.show(error.localizedDescription) } }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.bool("enabled") ? "登录守护已打开" : "登录守护已关闭").font(.body.weight(.semibold))
                            Text(g.int("last") > 0 ? "上次检查 \(signedAgo(g.int("last"))) · 每 5 分钟一次" : "还没检查过").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                Button {
                    busy = true
                    Task {
                        do {
                            let r = try await api.post("/api/app/gpt/guard/run", [:])
                            g = r.dict("guard"); toast.show(r.dict("result").bool("busy") ? "正在检查，稍等" : "检查完了，踢掉 \(r.dict("result").int("kicked")) 个")
                            await store.load()
                        } catch { toast.show(error.localizedDescription) }
                        busy = false
                    }
                } label: { HStack { Label("立即检查一次", systemImage: "arrow.clockwise"); Spacer(); if busy { ProgressView() } } }.disabled(busy)
                if !g.str("error").isEmpty { Text(g.str("error")).font(.caption).foregroundStyle(Color.bad) }
            } footer: { Text("没授权的登录会被自动退出。账号还没授权任何设备时不会踢；sub2api 自己的登录永远放行；Plus 账号只监测设备数量。") }
            let accts = g.list("accounts")
            if !accts.isEmpty {
                Section {
                    ForEach(Array(accts.enumerated()), id: \.offset) { _, r in accountRow(r) }
                } header: { Text("Pro 账号") } footer: { Text("点账号进去授权设备。「不限制」的号只看设备数量、不踢，已授权的设备会留着，恢复限制后继续放行。") }
            }
            Section("记录") {
                let log = g.list("log")
                ForEach(Array(log.enumerated()), id: \.offset) { _, e in logRow(e) }
                if log.isEmpty { Text("还没有踢过设备").foregroundStyle(.secondary) }
            }
        }
        .listStyle(.insetGrouped)
        .moduleBackground(Theme.gpt)
        .navigationTitle("登录守护")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func accountRow(_ r: JSON) -> some View {
        let st = stateTag(r.str("state"))
        let acc = store.accounts.first { $0.int("id") == r.int("id") } ?? [:]
        return HStack(spacing: 10) {
            NavigationLink { GPTDetail(id: r.int("id")) } label: {
                HStack(spacing: 11) {
                    GPTAvatar(name: r.str("name"), color: iqColor(acc.dict("iq").str("label")), size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(r.str("name")).fontWeight(.semibold).lineLimit(1)
                            Tag(text: st.0, color: st.1)
                        }
                        let line = summary(r)
                        if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }
            }
            Button(r.str("state") == "free" ? "恢复限制" : "不限制") { limit(r) }
                .buttonStyle(.bordered).controlSize(.small).disabled(limiting == r.int("id"))
        }
        .padding(.vertical, 2)
    }

    private func logRow(_ e: JSON) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                GuardActTag(act: e.str("act"))
                Text(e.str("name")).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(signedAgo(e.int("t"))).font(.caption).foregroundStyle(.secondary)
            }
            Text(e.str("who") + (e.str("error").isEmpty ? "" : " · " + e.str("error"))).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private func reload() async {
        do { g = try await api.get("/api/app/gpt/guard").dict("guard") } catch { toast.show(error.localizedDescription) }
    }

    private func stateTag(_ s: String) -> (String, Color) {
        switch s {
        case "on": return ("守护中", .good)
        case "settle": return ("马上开始", .good)
        case "free": return ("不限制", .gray)
        case "off": return ("已关闭", .gray)
        default: return ("还没授权设备", .warn)
        }
    }

    private func summary(_ r: JSON) -> String {
        var p: [String] = []
        if let n = r["n"] as? Int { p.append("\(n) 台设备") }
        if r.int("allowed") > 0 { p.append("\(r.int("allowed")) 台已授权") }
        if r.int("unauth") > 0 { p.append("\(r.int("unauth")) 个未授权") }
        p.append(r.int("kicks") > 0 ? "踢过 \(r.int("kicks")) 次 · 最近 \(signedAgo(r.int("lastKick")))" : "还没踢过")
        return p.joined(separator: " · ")
    }

    private func limit(_ r: JSON) {
        let on = r.str("state") == "free"
        limiting = r.int("id")
        Task {
            do {
                _ = try await api.post("/api/app/gpt/accounts/\(r.int("id"))/guard/limit", ["limit": on])
                toast.show(on ? "已恢复限制，3 分钟后开始守护" : "这个号不再限制登录设备")
                await reload(); await store.load()
            } catch { toast.show(error.localizedDescription) }
            limiting = 0
        }
    }
}

/// 登录守护记录的标签：已踢掉 / 自动授权 / 踢失败
struct GuardActTag: View {
    let act: String
    var body: some View {
        Tag(text: act == "kick" ? "已踢掉" : act == "allow" ? "自动授权" : "踢失败", color: act == "kick" ? .bad : act == "allow" ? .good : .gray)
    }
}
