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

struct GPTView: View {
    @EnvironmentObject var api: API
    @EnvironmentObject var store: GPTStore
    @EnvironmentObject var toast: Toast
    @State private var adding = false
    @State private var showConfig = false
    @State private var filter = ""
    @AppStorage("gpt.showPlus") private var showPlus = false
    @Environment(\.scenePhase) private var phase   // 主要看 Pro 账号，Plus 默认收起来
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
            Section { header }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section { planRow.tintedRow(Theme.gpt, bar: false) }
            Section {
                ForEach(shown, id: \.idKey) { a in
                    NavigationLink { GPTDetail(id: a.int("id")) } label: { GPTRow(a: a) }
                        .tintedRow(iqColor(a.dict("iq").str("label")))
                }
                if store.loaded && store.accounts.isEmpty { Text("sub2api 里还没有 GPT 账号，点右上角 ＋ 授权登录。").foregroundStyle(.secondary) }
                if plusCount > 0 {
                    Button(showPlus ? "隐藏 Plus 账号" : "显示 Plus 账号（\(plusCount)）") { withAnimation { showPlus.toggle() } }
                        .font(.subheadline)
                }
            } header: { Text(showPlus ? "账号" : "Pro 账号") } footer: { Text("智商状态看最近一次糖果题：答对是「正常」，答错是「降智」，请求失败或还没测是「待确认」。连续答错 3 次会被标记。") }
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
            ToolbarItem(placement: .navigationBarLeading) { NavigationLink { GPTGuardView() } label: { Image(systemName: "shield.lefthalf.filled") } }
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

    private var header: some View {
        let c = store.counts(visible)
        return HStack(spacing: 10) {
            countBox("正常", c.ok, .good)
            countBox("降智", c.bad, .bad)
            countBox("待确认", c.unknown, .gray)
        }.padding(.horizontal, 16).padding(.top, 4)
    }

    private func countBox(_ k: String, _ n: Int, _ color: Color) -> some View {
        Button { filter = filter == k ? "" : k } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(k).font(.caption).foregroundStyle(color)
                Text("\(n)").font(.system(.title2, design: .rounded).weight(.bold)).foregroundStyle(color)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(color.opacity(filter == k ? 0.22 : 0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(filter == k ? color : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain)
    }

    private var planRow: some View {
        Group {
            Toggle(isOn: Binding(get: { store.plan.bool("enabled") }, set: { on in savePlan(on, store.plan.int("intervalMinutes")) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("定期智商测试")
                    if store.plan.bool("enabled"), !store.plan.str("nextRunAt").isEmpty {
                        Text("下次 \(shortTime(store.plan.str("nextRunAt")))").font(.caption).foregroundStyle(.secondary)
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
                    Label("立即测试全部账号", systemImage: "play.circle")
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

/// 列表里的一个账号
struct GPTRow: View {
    let a: JSON
    @EnvironmentObject var store: GPTStore
    var body: some View {
        let iq = a.dict("iq")
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(a.str("name").isEmpty ? a.str("email") : a.str("name")).font(.body.weight(.semibold)).lineLimit(1)
                if !a.str("plan").isEmpty { Tag(text: a.str("plan"), color: .brand) }
                Spacer()
                Tag(text: iq.str("label") + (iq.int("consecutiveFails") > 1 && iq.str("label") == "降智" ? " ×\(iq.int("consecutiveFails"))" : ""), color: iqColor(iq.str("label")))
            }
            if a.str("email") != a.str("name") && !a.str("email").isEmpty { Text(a.str("email")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            HStack(spacing: 10) {
                QuotaBar(label: "5h", w: a.dict("fiveHour"), color: .brand)
                QuotaBar(label: "7d", w: a.dict("sevenDay"), color: .good)
            }
            HStack(spacing: 6) {
                RecentDots(recent: iq["recent"] as? [Bool] ?? [])
                if let d = store.devices[String(a.int("id"))] {
                    if !d.str("error").isEmpty { Tag(text: "设备 ?", color: .gray) }
                    else if ["on", "settle"].contains(d.str("guard")) { Tag(text: "🛡 \(d.int("n")) 台设备" + (d.int("unauth") > 0 ? " · \(d.int("unauth")) 个未授权" : ""), color: d.int("unauth") > 0 ? .bad : .good) }
                    else { Tag(text: "\(d.int("n")) 台设备" + (d.int("odd") > 0 ? " · \(d.int("odd")) 个异地" : "") + (d.str("guard") == "watch" ? "" : d.str("guard") == "free" ? " · 不限制" : d.str("guard") == "off" ? " · 守护已关" : " · 未设授权"), color: d.int("odd") > 0 ? .bad : .gray) }
                }
                ResetTag(r: a.dict("resets"))
                Spacer()
                if a.str("status") == "error" { Text("出错").font(.caption.weight(.semibold)).foregroundStyle(Color.bad) }
                else if !a.bool("schedulable") { Text("已暂停调度").font(.caption).foregroundStyle(Color.warn) }
                else if !a.str("rateLimitResetAt").isEmpty, untilText(a.str("rateLimitResetAt")) != "已重置" { Text("限流中").font(.caption).foregroundStyle(Color.warn) }
            }
        }.padding(.vertical, 3)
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

struct QuotaBar: View {
    let label: String
    let w: JSON
    let color: Color
    var body: some View {
        let used = w["used"] as? Double ?? (w["used"] as? NSNumber)?.doubleValue
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(used.map { "\(Int($0.rounded()))%" } ?? "—").font(.caption2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle((used ?? 0) >= 90 ? Color.bad : .primary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule().fill((used ?? 0) >= 90 ? Color.bad : color).frame(width: g.size.width * CGFloat(min(100, max(0, used ?? 0)) / 100))
                }
            }.frame(height: 5)
            Text(w.str("resetAt").isEmpty ? " " : untilText(w.str("resetAt"))).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
        }.frame(maxWidth: .infinity)
    }
}

struct RecentDots: View {
    let recent: [Bool]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(recent.suffix(8).enumerated()), id: \.offset) { _, ok in
                RoundedRectangle(cornerRadius: 2).fill(ok ? Color.good : Color.bad).frame(width: 9, height: 9)
            }
            if recent.isEmpty { Text("还没测过").font(.caption2).foregroundStyle(.tertiary) }
        }
    }
}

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

    var body: some View {
        List {
            Section {
                row("账号", a.str("email"))
                row("名称", a.str("name"))
                row("套餐", a.str("plan"))
                if !a.str("subscriptionExpiresAt").isEmpty { row("订阅到期", shortTime(a.str("subscriptionExpiresAt"))) }
                row("状态", a.str("status") == "error" ? "出错：\(a.str("error"))" : a.bool("schedulable") ? "正常调度" : "已暂停调度")
                if !a.str("lastUsedAt").isEmpty { row("最近使用", shortTime(a.str("lastUsedAt"))) }
                if !a.str("privacy").isEmpty { row("训练数据", a.str("privacy") == "training_off" ? "已关闭" : a.str("privacy")) }
            }
            Section {
                HStack(spacing: 12) {
                    QuotaBar(label: "5 小时", w: a.dict("fiveHour"), color: .brand)
                    QuotaBar(label: "7 天", w: a.dict("sevenDay"), color: .good)
                }.padding(.vertical, 4)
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
                Toggle("参与调度", isOn: Binding(get: { a.bool("schedulable") }, set: { on in act("sched") { _ = try await api.post("/api/app/gpt/accounts/\(id)/schedulable", ["schedulable": on]); await store.load() } }))
                Button("删除这个账号", role: .destructive) { confirmDelete = true }
            }
            Section {
                if let list = devices {
                    let place = { (d: JSON) in [d.str("city"), d.str("region"), d.str("country")].filter { !$0.isEmpty }.joined(separator: ", ") }
                    let marks = guardInfo.dict("devices")
                    let state = guardInfo.str("state")
                    let guarding = state == "on" || state == "settle"
                    let openLeft = max(0, (guardInfo.int("openUntil") - Int(Date().timeIntervalSince1970) + 59) / 60)
                    let free = state == "free"
                    let watch = state == "watch" || free
                    if free {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("不限制：这个 Pro 号不限制登录设备，只看数量，不会自动踢", systemImage: "eye").font(.caption).foregroundStyle(.secondary)
                            Button("恢复限制") {
                                act("limit") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/limit", ["limit": true])); toast.show("已恢复限制，3 分钟后开始守护") }
                            }.buttonStyle(.bordered).controlSize(.small)
                        }
                    } else if watch {
                        Label("只监测：Plus 账号只看登录设备数量，不用授权，也不会自动踢", systemImage: "eye").font(.caption).foregroundStyle(.secondary)
                    } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(state == "on" ? "守护中：没授权的设备每 5 分钟检查一次，自动踢掉" :
                              state == "settle" ? "刚改过授权，3 分钟后开始踢没授权的设备" :
                              state == "off" ? "登录守护已关闭（右上角盾牌里打开）" :
                              "还没授权设备：把你自己的设备点「授权」，其他的会被自动踢掉",
                              systemImage: guarding ? "shield.lefthalf.filled" : "shield")
                            .font(.caption).foregroundStyle(state == "on" ? Color.good : .secondary)
                        Button(openLeft > 0 ? "结束放行（还剩 \(openLeft) 分钟）" : "允许新设备登录 10 分钟") {
                            act("open") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/open", ["minutes": openLeft > 0 ? 0 : 10])); if openLeft == 0 { toast.show("10 分钟内新登录的设备会自动授权") } }
                        }.buttonStyle(.bordered).controlSize(.small)
                        Button("不限制这个号") {
                            act("limit") { apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/limit", ["limit": false])); toast.show("这个号不再限制登录设备") }
                        }.buttonStyle(.bordered).controlSize(.small)
                    }
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { _, d in
                        let mark = (marks[d.str("session_id")] as? String) ?? "no"
                        let bad = guarding ? (mark == "no" && !d.bool("is_current_device")) : false
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(d.str("display_name").isEmpty ? "未知设备" : d.str("display_name")).fontWeight(.semibold)
                                ForEach((d["clients"] as? [String]) ?? [], id: \.self) { c in Tag(text: c, color: c.lowercased().contains("codex") ? .gray : .good) }
                                Spacer()
                                Text(signedAgo(d.int("last_signed_in_at"))).font(.caption).foregroundStyle(.secondary)
                            }
                            Text([d.str("description"), place(d)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(bad ? Color.bad : .secondary)
                            if d.bool("is_current_device") {
                                Text("sub2api 在用：这是 sub2api 调用这个账号的登录，永远放行，不能退出").font(.caption2).foregroundStyle(.tertiary)
                            } else if !watch {
                                HStack {
                                    if bad { Text("未授权 · 会被踢").font(.caption2.weight(.semibold)).foregroundStyle(Color.bad) }
                                    else if mark == "open" { Text("放行中").font(.caption2).foregroundStyle(.secondary) }
                                    Spacer()
                                    Button(mark == "allow" ? "✓ 已授权" : "授权") {
                                        act("allow") {
                                            apply(try await api.post("/api/app/gpt/accounts/\(id)/guard/allow", ["session_id": d.str("session_id"), "allow": mark != "allow"]))
                                            toast.show(mark == "allow" ? "已取消授权" : "已授权这台设备")
                                        }
                                    }.buttonStyle(.bordered).controlSize(.small).tint(mark == "allow" ? Color.good : nil)
                                }
                            } else if mark == "allow" {
                                Text("已授权 · 恢复限制后继续放行").font(.caption2.weight(.semibold)).foregroundStyle(Color.good)
                            }
                        }
                        .listRowBackground(bad ? Color.bad.opacity(0.08) : mark == "allow" ? Color.good.opacity(0.07) : nil)
                        .swipeActions {
                            if !d.bool("is_current_device") { Button("退出", role: .destructive) { revoking = d } }
                        }
                        .contextMenu {
                            if !d.bool("is_current_device") { Button(role: .destructive) { revoking = d } label: { Label("退出这台设备", systemImage: "rectangle.portrait.and.arrow.right") } }
                        }
                    }
                    if list.isEmpty { Text("没有登录着的设备").foregroundStyle(.secondary) }
                    let rec = guardInfo.list("recent")
                    if !rec.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("这个号最近的守护记录").font(.caption).foregroundStyle(.secondary)
                            ForEach(Array(rec.enumerated()), id: \.offset) { _, e in
                                HStack(spacing: 6) {
                                    GuardActTag(act: e.str("act"))
                                    Text(e.str("who")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Text(signedAgo(e.int("t"))).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else if let e = devError {
                    Text(e).font(.caption).foregroundStyle(Color.bad)
                } else {
                    HStack { ProgressView(); Text("正在查…").foregroundStyle(.secondary) }
                }
                Button { act("devices") { try await loadDevices(fresh: true) } } label: {
                    HStack { Label("重新查询", systemImage: "arrow.clockwise"); Spacer(); if busy == "devices" { ProgressView() } }
                }
            } header: { Text("登录设备") } footer: { Text("左滑（Mac 上右键）可以退出某台设备。授权认的是这一次登录：设备退出后再登录会变成新的一条，先点「允许新设备登录 10 分钟」再登录就行。") }
            Section {
                ForEach(results, id: \.idKey) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            let o = r.str("outcome")
                            Tag(text: o == "pass" ? "答对" : o == "quality_fail" ? "答错" : o == "skipped" ? "跳过" : "请求失败", color: o == "pass" ? .good : o == "quality_fail" ? .bad : .gray)
                            Text(r.str("model")).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Spacer()
                            Text(shortTime(r.str("created_at"))).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            if !r.str("reason").isEmpty { Text(r.str("reason")).font(.caption2).foregroundStyle(.secondary) }
                            Spacer()
                            if r.int("duration_ms") > 0 { Text(String(format: "%.1f 秒", Double(r.int("duration_ms")) / 1000)).font(.caption2).foregroundStyle(.tertiary) }
                        }
                        if !r.str("detail").isEmpty { Text(r.str("detail")).font(.caption2).foregroundStyle(.tertiary).lineLimit(2) }
                    }
                }
                if results.isEmpty { Text("还没有测试记录").foregroundStyle(.secondary) }
            } header: { Text("智商测试记录（糖果题，正确答案 21）") }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(a.str("name").isEmpty ? "GPT 账号" : a.str("name"))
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


/// 登录守护：总开关、立即检查、踢设备的记录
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
                Toggle("打开登录守护（Pro 账号）", isOn: Binding(get: { g.bool("enabled") }, set: { on in
                    Task { do { g = try await api.post("/api/app/gpt/guard", ["enabled": on]).dict("guard"); toast.show(on ? "登录守护已打开" : "登录守护已关闭"); await store.load() } catch { toast.show(error.localizedDescription) } }
                }))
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
                } label: { HStack { Label("立即检查一次", systemImage: "checkmark.shield"); Spacer(); if busy { ProgressView() } } }.disabled(busy)
                if g.int("last") > 0 { LabeledContent("上次检查", value: signedAgo(g.int("last"))) }
                if !g.str("error").isEmpty { Text(g.str("error")).font(.caption).foregroundStyle(Color.bad) }
            } footer: { Text("每 5 分钟检查一次 Pro 账号的登录设备，没授权的自动退出；不想限制的 Pro 号可以在下面点「不限制」。Plus 账号只监测设备数量。账号还没授权任何设备时不会踢；sub2api 自己的登录永远放行。") }
            let accts = g.list("accounts")
            if !accts.isEmpty {
                Section {
                    ForEach(Array(accts.enumerated()), id: \.offset) { _, r in
                        let st = stateTag(r.str("state"))
                        HStack {
                            NavigationLink { GPTDetail(id: r.int("id")) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) { Tag(text: st.0, color: st.1); Text(r.str("name")).fontWeight(.semibold).lineLimit(1) }
                                    let line = summary(r)
                                    if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            Button(r.str("state") == "free" ? "恢复限制" : "不限制") { limit(r) }
                                .buttonStyle(.bordered).controlSize(.small).disabled(limiting == r.int("id"))
                        }
                    }
                } header: { Text("Pro 账号") } footer: { Text("点账号进去授权设备。「不限制」的号只看设备数量、不踢，已授权的设备会留着，恢复限制后继续放行。") }
            }
            Section("记录") {
                let log = g.list("log")
                ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                    let act = e.str("act")
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            GuardActTag(act: act)
                            Text(e.str("name")).fontWeight(.semibold)
                            Spacer()
                            Text(signedAgo(e.int("t"))).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(e.str("who") + (e.str("error").isEmpty ? "" : " · " + e.str("error"))).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if log.isEmpty { Text("还没有踢过设备").foregroundStyle(.secondary) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("登录守护")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        do { g = try await api.get("/api/app/gpt/guard").dict("guard") } catch { toast.show(error.localizedDescription) }
    }

    private func stateTag(_ s: String) -> (String, Color) {
        switch s {
        case "on": return ("🛡 守护中", .good)
        case "settle": return ("🛡 马上开始", .good)
        case "free": return ("不限制", .gray)
        case "off": return ("已关闭", .gray)
        default: return ("未授权设备", .gray)
        }
    }

    private func summary(_ r: JSON) -> String {
        var p: [String] = []
        if let n = r["n"] as? Int { p.append("\(n) 台设备") }
        if r.int("allowed") > 0 { p.append("\(r.int("allowed")) 台已授权") }
        if r.int("unauth") > 0 { p.append("\(r.int("unauth")) 个未授权") }
        if r.int("kicks") > 0 { p.append("踢过 \(r.int("kicks")) 次（最近 \(signedAgo(r.int("lastKick")))）") }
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
