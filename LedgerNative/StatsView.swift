import SwiftUI
import Charts

/// 统计页：三端口径统一（iPhone / iPad / 安卓 / PWA 完全一致）
/// · 按天：所选那一天 → 汇总只算这一天；趋势图＝含所选日在内最近 7 天
/// · 按月：所选那个月 → 汇总只算这个月；趋势图＝含所选月在内最近 6 个月
/// · 按年：所选那一年 → 汇总只算这一年；趋势图＝含所选年在内最近 5 年
/// · 全部：当前账本全部记录 → 累计收入/支出/净额与含预记结余，不画趋势
/// 趋势图固定展示、不跟手滑动；翻页只用左右箭头，按天一次走一天。不在本期时双击日期即可回到今天。
struct StatsView: View {
    @EnvironmentObject private var store: LedgerStore
    @AppStorage("stats_range") private var storedRange: String = "day"
    @AppStorage("stats_anchor") private var storedAnchor: String = ""

    private enum StatsRange: String, CaseIterable, Identifiable {
        case day = "按天"
        case month = "按月"
        case year = "按年"
        case all = "全部"
        var id: String { rawValue }

        var key: String {
            switch self {
            case .day: return "day"
            case .month: return "month"
            case .year: return "year"
            case .all: return "all"
            }
        }

        /// 趋势图每一格代表的时间粒度。
        var precision: String {
            switch self {
            case .day: return "每天一格"
            case .month: return "每月一格"
            case .year: return "每年一格"
            case .all: return "全部记录"
            }
        }
    }

    @State private var range: StatsRange = .day
    @State private var anchor: Date = Calendar.current.startOfDay(for: Date())
    @State private var hasLoaded = false

    private struct Bucket: Identifiable {
        let id: Int
        let index: Double
        let label: String
        let date: Date
        let expense: Int
        let income: Int
    }

    private struct CategoryPoint: Identifiable {
        var id: String { name }
        let name: String
        let cents: Int
        let ratio: Double
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    rangePicker
                    periodHeader
                    VStack(spacing: 6) {
                        summaryBlock
                        if range == .all {
                            Text(allMetaText)
                                .font(.system(size: 10))
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    factsCard
                    if range != .all {
                        trendCard
                    }
                    categoryCard
                    memberCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .background(AppTheme.grouped.ignoresSafeArea())
            .scrollIndicators(.hidden)
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                guard !hasLoaded else { return }
                range = StatsRange.allCases.first { $0.key == storedRange } ?? .day
                anchor = storedAnchorDate
                hasLoaded = true
            }
        }
    }

    /* ---------------- 顶部 ---------------- */

    private var rangePicker: some View {
        Picker("统计范围", selection: $range) {
            ForEach(StatsRange.allCases) { item in
                Text(item.rawValue).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: range) { _, newValue in
            // onAppear 恢复上次粒度时也会触发 onChange；那一轮 storedRange 已经
            // 等于新值，不能拿它当作用户切换，否则会把恢复出来的锚点冲成今天。
            guard newValue.key != storedRange else { return }
            storedRange = newValue.key
            anchor = today
            storedAnchor = dateString(today)
        }
    }

    @ViewBuilder
    private var periodHeader: some View {
        if range == .all {
            VStack(spacing: 3) {
                Text("全部记录")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Text(allRangeNote)
                    .font(.system(size: 10))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
        } else {
            HStack(spacing: 10) {
                arrowButton(system: "chevron.left", enabled: true) { shift(-1) }

                VStack(spacing: 3) {
                    Text(periodTitle)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(atLatest ? windowNote : "双击日期回到今天")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { backToToday() }

                arrowButton(system: "chevron.right", enabled: !atLatest) {
                    if !atLatest { shift(1) }
                }
                .opacity(atLatest ? 0.35 : 1)
            }
        }
    }

    private func arrowButton(system: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 36, height: 36)
                .background(AppTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 0.5)
                )
        }
        .buttonStyle(PressableButtonStyle())
        .allowsHitTesting(enabled)
    }

    /* ---------------- 卡片 ---------------- */

    @ViewBuilder
    private var summaryBlock: some View {
        if range == .all {
            allSummaryCard
        } else {
            summaryCard
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 0) {
            summaryMetric(title: "收入", cents: incomeCents, color: AppTheme.income)
            Divider().frame(height: 42)
            summaryMetric(title: "支出", cents: expenseCents, color: AppTheme.expense)
            Divider().frame(height: 42)
            summaryMetric(title: "收支净额", cents: incomeCents - expenseCents, color: AppTheme.accent)
        }
        .cardStyle(padding: 18)
    }

    /// 全部档：四项 2×2，避免「累计净额」和「含预记结余」被挤成一行看不清。
    private var allSummaryCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                summaryMetric(title: "累计收入", cents: incomeCents, color: AppTheme.income)
                Divider().frame(height: 42)
                summaryMetric(title: "累计支出", cents: expenseCents, color: AppTheme.expense)
            }
            Divider().padding(.vertical, 12)
            HStack(spacing: 0) {
                summaryMetric(title: "累计净额", cents: incomeCents - expenseCents, color: AppTheme.accent)
                Divider().frame(height: 42)
                summaryMetric(title: "含预记结余", cents: currentBalanceCents, color: AppTheme.accent)
            }
        }
        .cardStyle(padding: 18)
    }

    private func summaryMetric(title: String, cents: Int, color: Color) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(AppTheme.textSecondary)
            Text(money(cents))
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var factsCard: some View {
        let facts: [(String, String, String)] = range == .all ? [
            ("记账笔数", "\(periodRecords.count) 笔", "含拆分后的明细"),
            ("记账天数", "\(activeDayCount) 天", "跨度 \(periodDays) 天"),
            ("最大单笔", money(maxSingleExpenseCents), maxSingleExpenseCategory),
            ("最常记", topMemberName, topMemberDetail)
        ] : [
            ("记账笔数", "\(periodRecords.count) 笔", "含拆分后的明细"),
            (range == .day ? "当日支出" : "日均支出", money(dailyExpenseCents),
             range == .day ? periodTitle : "按 \(periodDays) 天计"),
            ("最大单笔", money(maxSingleExpenseCents), maxSingleExpenseCategory),
            ("最常记", topMemberName, topMemberDetail)
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                         spacing: 12) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.0)
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(item.1)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(item.2)
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(AppTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(AppTheme.hairline, lineWidth: 0.5)
                )
            }
        }
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("收支趋势")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text("\(windowNote) · \(range.precision)")
                        .font(.system(size: 10))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    legend(color: AppTheme.expense, text: "支出")
                    legend(color: AppTheme.income, text: "收入")
                }
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let points = buckets
                ZStack {
                    if points.allSatisfy({ $0.expense == 0 && $0.income == 0 }) {
                        Text("这个区间还没有记录")
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        chart(points: points, width: width)
                    }
                }
                .frame(width: width, height: 190)
            }
            .frame(height: 190)
        }
        .cardStyle(padding: 16)
    }

    /// 固定展示、不可滑动的趋势图。X 轴用序号定位，标签按格子数量自适应抽稀。
    private func chart(points: [Bucket], width: CGFloat) -> some View {
        let labels = labelIndexes(count: points.count)
        return Chart(points) { point in
            LineMark(
                x: .value("格", point.index),
                y: .value("支出", Double(point.expense) / 100.0)
            )
            .foregroundStyle(AppTheme.expense)
            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .interpolationMethod(points.count > 2 ? .catmullRom : .linear)
            .symbol(.circle)
            .symbolSize(points.count > 24 ? 6 : 10)

            LineMark(
                x: .value("格", point.index),
                y: .value("收入", Double(point.income) / 100.0)
            )
            .foregroundStyle(AppTheme.income)
            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .interpolationMethod(points.count > 2 ? .catmullRom : .linear)
            .symbol(.circle)
            .symbolSize(points.count > 24 ? 6 : 10)
        }
        .chartXScale(domain: -0.5...(Double(max(1, points.count)) - 0.5))
        .chartXAxis {
            AxisMarks(values: labels.map { Double($0) }) { value in
                AxisGridLine().foregroundStyle(AppTheme.hairline)
                if let raw = value.as(Double.self) {
                    let idx = Int(raw.rounded())
                    if idx >= 0 && idx < points.count {
                        AxisValueLabel {
                            Text(points[idx].label)
                                .font(.system(size: 9, weight: .medium, design: .rounded))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(AppTheme.hairline)
                AxisValueLabel()
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(.system(size: 9))
            }
        }
        .frame(width: width, height: 190)
    }

    /// 标签抽稀：≤8 格全显示，更多时按等间隔挑选，首尾必显示。
    private func labelIndexes(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 8 { return Array(0..<count) }
        let step = Int(ceil(Double(count) / 7.0))
        var result: [Int] = []
        var i = 0
        while i < count {
            result.append(i)
            i += step
        }
        if result.last != count - 1 { result.append(count - 1) }
        if result.count > 2 {
            let snapshot = result
            result.removeAll { idx in
                idx != 0 && idx != count - 1 && snapshot.contains(idx - 1) && snapshot.contains(idx + 1)
            }
        }
        return result
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(AppTheme.textSecondary)
        }
    }

    private var categoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("支出分类")
                .font(.system(size: 16, weight: .bold, design: .rounded))

            if categoryPoints.isEmpty {
                Text(range == .all ? "还没有支出" : "这个区间还没有支出")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                VStack(spacing: 12) {
                    ForEach(categoryPoints) { point in
                        HStack(spacing: 10) {
                            Text(point.name)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 64, alignment: .leading)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(AppTheme.hairline)
                                    Capsule()
                                        .fill(AppTheme.accent)
                                        .frame(width: max(6, proxy.size.width * point.ratio))
                                }
                            }
                            .frame(height: 7)
                            Text(money(point.cents))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(AppTheme.textSecondary)
                                .monospacedDigit()
                                .frame(width: 78, alignment: .trailing)
                            Text("\(Int((point.ratio * 100).rounded()))%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(AppTheme.textSecondary)
                                .monospacedDigit()
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
                .animation(.easeOut(duration: 0.25), value: periodTitle)
            }
        }
        .cardStyle(padding: 16)
    }

    /// 成员支出：与安卓/PWA 同口径，只算本期支出，按金额排序。
    private var memberCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("成员支出")
                .font(.system(size: 16, weight: .bold, design: .rounded))
            if memberPoints.isEmpty {
                Text(range == .all ? "还没有成员支出" : "这个区间还没有成员支出")
                    .font(.system(size: 12))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else {
                VStack(spacing: 12) {
                    ForEach(memberPoints) { point in
                        HStack(spacing: 10) {
                            Text(point.name)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 64, alignment: .leading)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(AppTheme.hairline)
                                    Capsule()
                                        .fill(AppTheme.expense)
                                        .frame(width: max(6, proxy.size.width * point.ratio))
                                }
                            }
                            .frame(height: 7)
                            Text(money(point.cents))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(AppTheme.textSecondary)
                                .monospacedDigit()
                                .frame(width: 78, alignment: .trailing)
                            Text("\(Int((point.ratio * 100).rounded()))%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(AppTheme.textSecondary)
                                .monospacedDigit()
                                .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .cardStyle(padding: 16)
    }

    /* ---------------- 区间与数据 ---------------- */

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }

    /// 上次停留的日期。安卓/PWA 都会保留锚点，iOS 不能每次进统计页都被重置到今天。
    private var storedAnchorDate: Date {
        let raw = storedAnchor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return today }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = cal
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: raw) else { return today }
        return min(cal.startOfDay(for: date), today)
    }
    private var clampedAnchor: Date { min(anchor, today) }

    private var atLatest: Bool {
        let a = clampedAnchor
        switch range {
        case .day:
            return cal.isDate(a, inSameDayAs: today)
        case .month:
            return cal.component(.year, from: a) == cal.component(.year, from: today)
                && cal.component(.month, from: a) == cal.component(.month, from: today)
        case .year:
            return cal.component(.year, from: a) >= cal.component(.year, from: today)
        case .all:
            return true
        }
    }

    private var startOfMonth: (Date) -> Date {
        { date in cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date }
    }

    private var startOfYear: (Date) -> Date {
        { date in cal.date(from: cal.dateComponents([.year], from: date)) ?? date }
    }

    private func endOfMonth(_ date: Date) -> Date {
        cal.date(byAdding: DateComponents(month: 1, day: -1), to: startOfMonth(date)) ?? date
    }

    private func endOfYear(_ date: Date) -> Date {
        cal.date(byAdding: DateComponents(year: 1, day: -1), to: startOfYear(date)) ?? date
    }

    private func periodStart(_ a: Date) -> Date {
        switch range {
        case .day: return cal.startOfDay(for: a)
        case .month: return startOfMonth(a)
        case .year: return startOfYear(a)
        case .all: return allStartDate
        }
    }

    private func periodEndDate(_ a: Date) -> Date {
        switch range {
        case .day:
            return cal.startOfDay(for: a)
        case .month:
            return min(endOfMonth(a), today)
        case .year:
            return min(endOfYear(a), today)
        case .all:
            return today
        }
    }

    private var periodStartDate: Date { periodStart(clampedAnchor) }
    private var periodEnd: Date { max(periodStartDate, periodEndDate(clampedAnchor)) }
    private var periodDays: Int { max(1, (cal.dateComponents([.day], from: periodStartDate, to: periodEnd).day ?? 0) + 1) }
    /// 按天翻页一次只走一天，和日期标题保持一致；回到今天走双击日期。
    private var dayStep: Int { 1 }

    /// 趋势窗口与安卓/PWA 完全同口径：7 天 / 6 个月 / 5 年。
    /// 锚点还在「含今天的那段窗口」里时，窗口右端钉在今天，翻页只换汇总日；
    /// 只有锚点翻出窗口后才整排跟着挪，避免每点一下箭头整张图都平移。
    private var trendWindow: (start: Date, end: Date) {
        let a = clampedAnchor
        switch range {
        case .day:
            let recentStart = cal.date(byAdding: .day, value: -6, to: today) ?? today
            let end = a < recentStart ? a : today
            let start = cal.date(byAdding: .day, value: -6, to: end) ?? end
            return (start, end)
        case .month:
            let recentStart = startOfMonth(cal.date(byAdding: .month, value: -5, to: today) ?? today)
            let endMonth = a < recentStart ? startOfMonth(a) : startOfMonth(today)
            let start = cal.date(byAdding: .month, value: -5, to: endMonth) ?? endMonth
            return (start, min(endOfMonth(endMonth), today))
        case .year:
            let recentStart = startOfYear(cal.date(byAdding: .year, value: -4, to: today) ?? today)
            let endYear = a < recentStart ? startOfYear(a) : startOfYear(today)
            let start = cal.date(byAdding: .year, value: -4, to: endYear) ?? endYear
            return (start, min(endOfYear(endYear), today))
        case .all:
            return (allStartDate, today)
        }
    }

    private var windowStart: Date { trendWindow.start }
    private var windowEnd: Date { trendWindow.end }

    private var windowNote: String {
        switch range {
        case .day: return "近 7 天"
        case .month: return "近 6 个月"
        case .year: return "近 5 年"
        case .all: return "全部记录"
        }
    }

    private var periodTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        switch range {
        case .day:
            f.dateFormat = "yyyy年M月d日"
            return f.string(from: periodStartDate)
        case .month:
            f.dateFormat = "yyyy年M月"
            return f.string(from: periodStartDate)
        case .year:
            return "\(cal.component(.year, from: periodStartDate))年"
        case .all:
            return "全部记录"
        }
    }

    private func shift(_ step: Int) {
        if range == .all { return }
        var next = clampedAnchor
        let magnitude = range == .day ? dayStep : 1
        switch range {
        case .day: next = cal.date(byAdding: .day, value: step * magnitude, to: next) ?? next
        case .month: next = cal.date(byAdding: .month, value: step * magnitude, to: next) ?? next
        case .year: next = cal.date(byAdding: .year, value: step * magnitude, to: next) ?? next
        case .all: return
        }
        if step > 0 && next > today { next = today }
        withAnimation(.easeOut(duration: 0.18)) {
            anchor = next
        }
        storedAnchor = dateString(next)
    }

    private func backToToday() {
        guard !atLatest else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            anchor = today
        }
        storedAnchor = dateString(today)
    }

    private var periodRecords: [LedgerRecord] {
        if range == .all {
            return store.records.filter { $0.bookUid == store.writeBookID && !$0.excludeTotal }
        }
        let startKey = dateString(periodStartDate)
        let endKey = dateString(periodEnd)
        return store.records.filter {
            $0.bookUid == store.writeBookID && !$0.excludeTotal && $0.date >= startKey && $0.date <= endKey
        }
    }

    /// 全部档的最早可计入日期；没有记录时就停在今天。
    private var allStartDate: Date {
        let keys = store.records
            .filter { $0.bookUid == store.writeBookID && !$0.excludeTotal && !$0.date.isEmpty }
            .map(\.date)
        guard let first = keys.min() else { return today }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = cal
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: first) ?? today
    }

    private var allRangeNote: String {
        let hasRows = store.records.contains { $0.bookUid == store.writeBookID && !$0.excludeTotal }
        guard hasRows else { return "全部记录 · 暂无账目" }
        return "自 \(dateString(allStartDate)) 起 · 全部记录"
    }

    private var activeDayCount: Int {
        Set(periodRecords.map(\.date)).count
    }

    private var currentBalanceCents: Int {
        (store.selectedBook?.openingCents ?? 0) + incomeCents - expenseCents
    }

    private var allMetaText: String {
        let opening = store.selectedBook?.openingCents ?? 0
        let avg = expenseCents / max(1, activeDayCount)
        return "期初 \(money(opening)) · 1 本账本 · \(periodRecords.count) 笔 · \(activeDayCount) 天有记账 · 记账日均 \(money(avg))"
    }

    private var incomeCents: Int {
        periodRecords.filter { $0.direction == .income }.reduce(0) { $0 + $1.amountCents }
    }

    private var expenseCents: Int {
        periodRecords.filter { $0.direction == .expense }.reduce(0) { $0 + $1.amountCents }
    }

    private var dailyExpenseCents: Int { expenseCents / max(1, periodDays) }

    private var maxSingleExpense: LedgerRecord? {
        periodRecords.filter { $0.direction == .expense }.max { $0.amountCents < $1.amountCents }
    }

    private var maxSingleExpenseCents: Int { maxSingleExpense?.amountCents ?? 0 }

    private var maxSingleExpenseCategory: String {
        guard let record = maxSingleExpense else { return "这个区间还没有支出" }
        let category = record.category.isEmpty ? "未分类" : record.category
        return "\(category) · \(shortDate(record.date))"
    }

    /// 最常记的成员：先比笔数，再比金额。名称和明细共用同一次选择，
    /// 不能像旧代码那样一个按金额破平、一个只按笔数破平，否则同笔数时
    /// 卡片会出现「张三」配「李四 3 笔」的自相矛盾。
    private var topMemberStat: (name: String, count: Int, cents: Int)? {
        let grouped = Dictionary(grouping: periodRecords.filter { !$0.member.isEmpty }, by: \.member)
        guard let top = grouped.max(by: { lhs, rhs in
            if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
            return lhs.value.reduce(0) { $0 + $1.amountCents } < rhs.value.reduce(0) { $0 + $1.amountCents }
        }) else { return nil }
        return (top.key, top.value.count, top.value.reduce(0) { $0 + $1.amountCents })
    }

    private var topMemberName: String {
        topMemberStat?.name ?? "—"
    }

    private var topMemberDetail: String {
        guard let top = topMemberStat else { return "还没有成员记录" }
        return "\(top.count) 笔 · \(money(top.cents))"
    }

    /// 趋势分桶：按天逐日、按月逐月（跨年补年份）、按年逐年，都按窗口首尾对齐。
    private var buckets: [Bucket] {
        let all = store.records.filter { $0.bookUid == store.writeBookID && !$0.excludeTotal }
        var result: [Bucket] = []
        switch range {
        case .day:
            var day = cal.startOfDay(for: windowStart)
            var index = 0
            while day <= windowEnd {
                let key = dateString(day)
                let rows = all.filter { $0.date == key }
                result.append(Bucket(
                    id: index,
                    index: Double(index),
                    label: monthDayLabel(day),
                    date: day,
                    expense: rows.filter { $0.direction == .expense }.reduce(0) { $0 + $1.amountCents },
                    income: rows.filter { $0.direction == .income }.reduce(0) { $0 + $1.amountCents }
                ))
                index += 1
                day = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
            }
        case .month:
            var month = startOfMonth(windowStart)
            let last = startOfMonth(windowEnd)
            var index = 0
            let sameYear = cal.component(.year, from: windowStart) == cal.component(.year, from: windowEnd)
            while month <= last {
                let key = String(format: "%04d-%02d", cal.component(.year, from: month), cal.component(.month, from: month))
                let rows = all.filter { $0.date.hasPrefix(key) }
                result.append(Bucket(
                    id: index,
                    index: Double(index),
                    label: sameYear
                        ? "\(cal.component(.month, from: month))月"
                        : String(format: "%02d/%d", cal.component(.year, from: month) % 100, cal.component(.month, from: month)),
                    date: month,
                    expense: rows.filter { $0.direction == .expense }.reduce(0) { $0 + $1.amountCents },
                    income: rows.filter { $0.direction == .income }.reduce(0) { $0 + $1.amountCents }
                ))
                index += 1
                month = cal.date(byAdding: .month, value: 1, to: month) ?? month
            }
        case .year:
            let firstYear = cal.component(.year, from: windowStart)
            let lastYear = max(firstYear, cal.component(.year, from: windowEnd))
            var index = 0
            for year in firstYear...lastYear {
                let key = String(format: "%04d-", year)
                let rows = all.filter { $0.date.hasPrefix(key) }
                let date = cal.date(from: DateComponents(year: year, month: 1, day: 1)) ?? windowStart
                result.append(Bucket(
                    id: index,
                    index: Double(index),
                    label: String(format: "%02d年", year % 100),
                    date: date,
                    expense: rows.filter { $0.direction == .expense }.reduce(0) { $0 + $1.amountCents },
                    income: rows.filter { $0.direction == .income }.reduce(0) { $0 + $1.amountCents }
                ))
                index += 1
            }
        case .all:
            break
        }
        return result
    }

    private func monthDayLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M/d"
        return f.string(from: date)
    }

    /// 支出分类：只算本期支出，按金额排序，最多 8 类；超出部分合并为「其他 N 类」。
    private var categoryPoints: [CategoryPoint] {
        let expenses = periodRecords.filter { $0.direction == .expense }
        let grouped = Dictionary(grouping: expenses, by: { $0.category.isEmpty ? "未分类" : $0.category })
            .mapValues { $0.reduce(0) { $0 + $1.amountCents } }
        let total = max(1, grouped.values.reduce(0, +))
        return aggregatePoints(grouped, total: total, unit: "类")
    }

    private var memberPoints: [CategoryPoint] {
        let expenses = periodRecords.filter { $0.direction == .expense }
        let grouped = Dictionary(grouping: expenses, by: { $0.member.isEmpty ? "未指定成员" : $0.member })
            .mapValues { $0.reduce(0) { $0 + $1.amountCents } }
        let total = max(1, grouped.values.reduce(0, +))
        return aggregatePoints(grouped, total: total, unit: "人")
    }

    /// 前 8 项单独展示，剩余项合并；百分比分母始终是全部支出，
    /// 这样条形与百分比加起来才是 100%，不会因为截断而失真。
    private func aggregatePoints(_ grouped: [String: Int], total: Int, unit: String) -> [CategoryPoint] {
        let sorted = grouped.sorted { $0.value > $1.value }
        var points = Array(sorted.prefix(8)).map {
            CategoryPoint(name: $0.key, cents: $0.value, ratio: Double($0.value) / Double(total))
        }
        if sorted.count > 8 {
            let rest = sorted.dropFirst(8).reduce(0) { $0 + $1.value }
            points.append(CategoryPoint(
                name: "其他\(sorted.count - 8)\(unit)",
                cents: rest,
                ratio: Double(rest) / Double(total)))
        }
        return points
    }
}
