import Charts
import SwiftUI

struct LiveStats: View {
    @ObservedObject var model: Journal
    @ObservedObject var display: CountdownDisplay
    let compact: Bool
    var body: some View {
        if let report = model.detail {
            StatsView(model: model, report: report, compact: compact)
        }
    }
}

struct StatsView: View {
    @ObservedObject var model: Journal
    let report: Report
    let compact: Bool
    var p: Period { report.period }
    func metric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 6) {
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).lineLimit(1)
                .minimumScaleFactor(0.62)
            Text(label).font(.system(size: 11)).foregroundStyle(Ink.muted)
        }.frame(maxWidth: .infinity)
    }
    var ticks: [Int] {
        switch p.unit {
        case .day: return [0, 4, 8, 12, 16, 20]
        case .week: return Array(0...6)
        case .month: return [0, 4, 9, 14, 19, 24, report.bins.count - 1]
        }
    }
    func label(_ i: Int) -> String {
        switch p.unit {
        case .week: return ["一", "二", "三", "四", "五", "六", "日"][i % 7]
        case .day: return String(p.calendar.component(.hour, from: p.edges[i])) + "时"
        case .month: return String(i + 1)
        }
    }
    var graph: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("专注分布").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("单位 · 分钟").font(.system(size: 11)).foregroundStyle(Ink.muted)
            }
            Chart(report.bins.indices, id: \.self) { i in
                BarMark(
                    x: .value("时间", Double(i)), y: .value("分钟", report.bins[i] / 60),
                    width: .fixed(p.unit == .week ? 22 : 7)
                )
                .cornerRadius(3).foregroundStyle(Ink.brand)
                .accessibilityLabel(label(i)).accessibilityValue(durationLabel(report.bins[i]))
            }
            .chartXScale(
                domain: (-0.6)...(Double(report.bins.count) - 0.4),
                range: .plotDimension(startPadding: 6, endPadding: 6)
            )
            .chartYScale(domain: 0...max(1, ((report.bins.max() ?? 0) / 60).rounded(.up)))
            .chartXAxis {
                AxisMarks(values: ticks.map(Double.init)) { v in
                    if let d = v.as(Double.self) {
                        AxisValueLabel(centered: false, anchor: .top) {
                            Text(label(Int(d))).font(.system(size: 10))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: compact ? 72 : 99)
            .overlay {
                if report.seconds == 0 { Text("暂无专注记录").font(.system(size: 12)).foregroundStyle(Ink.muted) }
            }
        }.padding(.horizontal, 12).padding(.vertical, 10).background(
            Ink.field, in: RoundedRectangle(cornerRadius: 12))
    }
    var body: some View {
        let now = model.time().wall
        VStack(spacing: 10) {
            Picker(
                "统计周期",
                selection: Binding(
                    get: { p.unit },
                    set: { unit in
                        model.showStats(Period(unit, at: p.contains(now) ? now : p.first))
                    })
            ) {
                ForEach(Period.Unit.allCases) { unit in Text(unit.title).tag(unit) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Glyph("chevron.left", "上一周期") { model.showStats(p.shifted(-1)) }
                Spacer()
                Text(p.title).font(.system(size: 14, weight: .medium))
                if !p.contains(now) {
                    Button(p.unit == .day ? "回到今天" : "回到本" + p.unit.title) {
                        model.showStats(Period(p.unit, at: now))
                    }
                    .font(.system(size: 11)).foregroundStyle(Ink.brand)
                }
                Spacer()
                Glyph("chevron.right", "下一周期") { model.showStats(p.shifted(1)) }
                    .disabled(p.contains(now)).opacity(p.contains(now) ? 0.28 : 1)
            }
            HStack(spacing: 0) {
                metric("完成待办", "\(report.completed) 项")
                metric("专注时长", focusClock(report.seconds))
                metric("完整专注", "\(report.rounds) 轮")
            }.padding(.vertical, 12).background(Ink.light, in: RoundedRectangle(cornerRadius: 13))
            graph
            HStack(spacing: 8) {
                Text("任务明细").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("本期专注").frame(width: 68, alignment: .trailing).help("按所选周期内的专注时间降序排列")
                Text("累计专注").frame(width: 68, alignment: .trailing).help("截至现在的全部专注时间，父子任务单独计时")
            }.font(.system(size: 11)).foregroundStyle(Ink.muted).padding(.top, 3)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if report.tasks.isEmpty {
                        Text("本期还没有完成或专注的任务").foregroundStyle(Ink.muted).font(.system(size: 13)).padding(
                            .top, 23)
                    }
                    ForEach(report.ranked) { t in
                        HStack(spacing: 8) {
                            Image(systemName: t.completed ? "checkmark.circle.fill" : "timer").foregroundStyle(
                                Ink.brand)
                            Text(t.title).lineLimit(1).help(t.title)
                            Spacer(minLength: 0)
                            if t.rounds > 0 {
                                Text("\(t.rounds) 轮").font(.system(size: 11)).foregroundStyle(Ink.muted)
                                    .fixedSize()
                                    .help("每轮只计一次，归到倒计时结束时的任务")
                            }
                            Text(focusClock(t.seconds)).fontWeight(.semibold).foregroundStyle(Ink.brand)
                                .frame(width: 68, alignment: .trailing)
                            Text(focusClock(model.focusTotal(t.id))).foregroundStyle(Ink.muted)
                                .frame(width: 68, alignment: .trailing)
                        }.lineLimit(1).minimumScaleFactor(0.8).monospacedDigit()
                            .font(.system(size: 13)).frame(height: 35)
                        Divider()
                    }
                }
            }.frame(maxHeight: .infinity)
        }
    }
}
