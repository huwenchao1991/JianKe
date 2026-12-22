import SwiftUI

func openNotificationSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
        NSWorkspace.shared.open(url)
    }
}

struct PreferencesView: View {
    @ObservedObject var model: Journal
    @LocalState var values: Preferences
    func setting(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, _ options: [Int])
        -> some View
    {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(label).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(value.wrappedValue) 分钟").font(.system(size: 16, weight: .medium)).monospacedDigit()
                Stepper(label, value: value, in: range).labelsHidden()
            }
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { n in
                    let chosen = value.wrappedValue == n
                    Button {
                        value.wrappedValue = n
                    } label: {
                        Text("\(n)").font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(chosen ? Ink.brand : Ink.light, in: Capsule())
                            .foregroundStyle(chosen ? Ink.paper : Ink.brand)
                    }
                }
            }
        }.padding(15).background(Ink.field, in: RoundedRectangle(cornerRadius: 13))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            setting("专注时长", $values.focus, 1...120, [15, 25, 45, 60])
            setting("休息时长", $values.rest, 1...60, [1, 5, 10, 15])
            Text("时长从下一段计时起生效。收起面板后继续计时，电脑睡眠时自动暂停。")
                .font(.system(size: 12)).foregroundStyle(Ink.muted).lineSpacing(4)
            Button {
                model.savePrefs(values)
            } label: {
                Text("保存设置").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Ink.paper).frame(maxWidth: .infinity, minHeight: 38)
                    .background(Ink.brand, in: RoundedRectangle(cornerRadius: 11))
            }
            Spacer(minLength: 0)
            HStack {
                Button("系统通知设置 ↗") { openNotificationSettings() }.foregroundStyle(Ink.brand)
                Spacer()
                Button("退出简刻") { model.onQuit?() }.foregroundStyle(Ink.muted)
            }.font(.system(size: 13))
        }.padding(.top, 8)
    }
}
