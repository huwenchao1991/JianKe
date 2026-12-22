# 简刻 · JianKe

**[↓ 下载简刻 1.5.0（DMG）](https://github.com/huwenchao1991/JianKe/releases/download/v1.5.0/JianKe-1.5.0-arm64.dmg)**　·　[版本说明与文件校验](https://github.com/huwenchao1991/JianKe/releases/tag/v1.5.0)　·　[全部版本](https://github.com/huwenchao1991/JianKe/releases)

适用于 Apple 芯片的 Mac，需 macOS 14 或更高版本。打开 DMG，将“简刻”拖入“应用程序”文件夹。此版本使用本机临时签名，未经 Apple 公证。

简刻是一款原生 macOS 菜单栏应用，把待办、专注计时和用时统计放在一起。所有记录保存在本机，无需账号，应用运行时无需联网。

<p>
  <img src="ai_report/img/tasks.png" width="380" alt="待办、子任务进度与专注倒计时">
  <img src="ai_report/img/week.png" width="380" alt="每周专注分布与各任务的本期、累计时长">
</p>

## 使用

- 在菜单栏点圆形勾号打开清单。输入任务后按回车保存。拖到另一行中央可建立子任务，拖到行的上缘或下缘可排序。
- 点待办旁的 ▶ 开始专注。中途改选任务会保留倒计时，并把每段时间分别记给当时选中的任务。父子任务各自累计。
- 专注到点后自动开始休息。悬浮窗可拖动，点 × 收起后菜单栏继续倒计时。休息结束会自动收窗，下一轮手动开始。
- 在日、周、月统计里查看完成量、专注时间和完整轮数。跨日用时按当地日期分摊，完整轮数记给结束时的任务。暂停和休息时间不计入专注。

<img src="ai_report/img/rest.png" width="264" alt="带有暂停和结束按钮的休息倒计时悬浮窗">

以上截图均由测试数据生成。

## 构建与运行

目标平台为 Apple 芯片的 Mac，系统要求 macOS 14 或更高版本。使用 Xcode 或 Command Line Tools 提供的 Swift 编译器和 macOS SDK，已用 Swift 6.4 验证。构建应用本身只使用系统框架和 SQLite。

在仓库根目录执行以下命令。

```bash
./ai_analyze/ai_build_jianke.sh
open "ai_analyze/output/简刻.app"
```

在应用程序目录外打开时，简刻会提示复制到“应用程序”。已有相同或更高版本时，安装程序会打开已安装的版本。调试本地改动可使用下方的独立测试应用。

## 测试

在已登录 macOS 图形桌面的环境中运行。测试使用临时数据库或内存数据库，不读取个人待办。

| 命令 | 作用 |
| --- | --- |
| `./ai_analyze/ai_build_jianke.sh test` | 构建并检查任务层级、计时、统计、安装及原生界面渲染 |
| `./ai_analyze/ai_build_jianke.sh verify-rest` | 用真实定时器完成约 64 秒的后台休息测试，检查弹窗、菜单栏读数和自动收窗 |
| `./ai_analyze/ai_build_jianke.sh fixture` | 构建独立的示例应用，使用内存数据，可与正式应用并存 |
| `open ai_analyze/output/JianKeBuild/JianKeFixture.app` | 打开已构建的示例应用 |

测试结果在 `ai_analyze/output/jianke_test_results.txt`，界面截图和后台测试日志在 `ai_analyze/output/JianKeBuild/`。

## 打包

```bash
python3 ai_analyze/ai_package_jianke.py
```

此命令重新构建并运行测试，生成带 Applications 快捷方式的 DMG 和源码 ZIP，输出至 `ai_analyze/output/`。首次打包使用 Python 3 和 pip 将指定版本的 dmgbuild 等工具安装到构建缓存。脚本会挂载镜像，校验应用签名和安装布局，然后卸载镜像。

当前构建使用本机临时签名，未做 Developer ID 签名或公证。版本号和构建号在 [Resources/Info.plist](Resources/Info.plist) 中维护。安装器按构建号判断是否更新。

## 代码结构

| 路径 | 内容 |
| --- | --- |
| [Sources/JianKe/App](Sources/JianKe/App) | AppKit 生命周期、菜单栏、通知和安装流程 |
| [Sources/JianKe/Model](Sources/JianKe/Model) | 任务树、计时状态、分段记录、统计周期和 SQLite 读写 |
| [Sources/JianKe/UI](Sources/JianKe/UI) | SwiftUI 清单、拖动交互、休息悬浮窗、设置和图表 |
| [Tests](Tests) | 模拟时钟、数据迁移、安装与界面测试 |
| [ai_analyze](ai_analyze) | 构建、图标生成、打包和本机部署工具 |

## 本地数据

正式应用将 SQLite 数据保存在 `~/Library/Application Support/JianKe/jianke.sqlite3`。任务使用稳定 ID 关联历史记录。切换、暂停或结束时保存有效时段，屏幕按秒刷新时无需写库。备份前应先正常退出简刻，再复制整个数据目录。数据库、签名材料、安装包与本地构建缓存已在 [.gitignore](.gitignore) 中排除。
