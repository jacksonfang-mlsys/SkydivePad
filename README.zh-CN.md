<p align="center">
  <img src="docs/banner.png" width="100%" alt="SkydivePad：你说，iPad 来做">
</p>
<p align="center">
  <b>用语音操作 iPad。</b>说出你想做的事，SkydivePad 替你点击、输入、滚动、切换 app。
</p>
<p align="center">
  <img alt="平台" src="https://img.shields.io/badge/platform-iPadOS-000000?logo=apple">
  <img alt="语音" src="https://img.shields.io/badge/语音识别-本机-2ea44f">
  <img alt="许可" src="https://img.shields.io/badge/license-Apache--2.0-blue">
  <img alt="欢迎 PR" src="https://img.shields.io/badge/PRs-welcome-8a63d2">
  <a href="README.md"><img alt="English" src="https://img.shields.io/badge/docs-English-blue"></a>
</p>
<p align="center">
  <a href="#演示">🎬 演示</a> ·
  <a href="#能做什么">✨ 功能</a> ·
  <a href="#下载与安装">🚀 安装</a> ·
  <a href="#架构">🧠 架构</a> ·
  <a href="#社区">🤝 社区</a>
</p>

## 演示

<div align="center">
<table><tr><td width="360">

https://github.com/user-attachments/assets/e6d368a4-0b2d-4969-87e6-4ff7271ec2bd

</td></tr></table>
</div>

> 🗣️ *"Open YouTube and search Michael Jackson and play the first video."*<br>
> 🗣️ *"Stop the video and start a 5 second timer."*

## 为什么用 SkydivePad

| 🎙️ 开口就行 | 📱 跨 app 使用 | 🔒 语音本机识别 | 🔌 模型自己选 |
|:---:|:---:|:---:|:---:|
| 一句话说多个步骤 | 悬浮条一直跟着你 | 由 SenseVoice 完成 | 任意 OpenAI 兼容视觉接口 |

SkydivePad 是 [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 思路在 iPadOS 上的实现：一个小型智能体，
看屏幕、问视觉模型下一步做什么、然后自己完成触控。你说，它做。一条小悬浮条始终浮在当前 app 上方，
显示它听到了什么、正在做什么。

## 能做什么

| 你说 | 它做 |
|---|---|
| "打开时钟" / "Open Clock" | 直接启动 app |
| "开一个 10 秒倒计时" | 把滚轮转到对应数值，按开始 |
| 在计算器里说 "3.5 加 2.25 等于多少" | 按键并读出结果 |
| "把 Dark roast 关掉"、"音量调到 70" | 拨开关或拖滑块，然后回读确认 |
| "往下滑"、"点第 35 行" | 滚动，或者一直滚到目标出现 |
| "暂停" / "继续播放" | 暂停或恢复正在播放的视频 |
| "下一个""上一个""全屏""跳过广告" | 按播放器自己的按钮 |
| "回到主屏幕" / "退出 YouTube" | 按 Home |
| "大点声""小声一点""静音""声音开到最大" | 调系统音量，任何 app 里都行 |
| "打开 YouTube，搜索……，播放第四个视频" | 按步骤逐个完成 |
| "停" / "stop" | 取消正在执行的任务 |

中英文指令都可以。它只听指令并执行，不会语音回复。

## 架构

语音在 iPad 本机识别；理解意思和看图做决定交给云端模型；所有触控都由 iPad 上的代码执行并核对。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/arch-zh-dark.svg">
    <img src="docs/arch-zh.svg" width="800" alt="SkydivePad 架构：听、分类、看、决定、执行">
  </picture>
</p>

### 三个模型角色

| 角色 | OpenAI 接口上的默认值 | 看到什么 | 做什么 |
|---|---|---|---|
| 分类 | `gpt-4o-mini` | 只有文字 | 判断是哪类请求。简单的直接执行，不再调用模型 |
| 决策 | 你配置的模型（`gpt-6.1-sol`） | 截图、屏幕文字、控件列表、计划、历史 | 用一行动作语法给出下一步 |
| 规划 | `gpt-6.1-sol`，低推理强度 | 同上，外加这次为什么问它 | 列步骤、核对"做完了"、卡住时重新规划。思路来自 [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 的"先做、后反思" |

使用其他 OpenAI 兼容接口时，三个角色都用你配置的模型。

### 1. 听
语音在 iPad 本机识别：SenseVoice-Small 通过 [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 运行，
Silero VAD 断句，开启回声消除。中间短停顿的几段会拼成一句。明确的停止词（"停"、"stop"）不经过模型，立即生效。
任务执行中说的新指令会排队，最多三条。

### 2. 分类
分类模型回答一行：播放器指令、音量指令、`home`、`open APP`、`screen`、`task` 或 `ignore`。
一句话里有两件及以上的事，一律按 `task` 处理。

### 3. 看
iPadOS 不允许普通 app 查看或操作其他 app。SkydivePad 走的是 Xcode 界面测试的同一条通道：从开发者磁盘映像
加载 Apple 的 XCTest 自动化框架，在 app 内部建立自动化会话。每一步读取屏幕截图、图上的文字（本机 OCR）和
前台 app 的**控件列表**（每个控件的名称、取值和位置）。交给模型之前：

- 去掉系统状态栏的控件，以及横向滚出屏幕外的控件。
- 没有可用名称的图标，在截图上画编号。
- 视频是否全屏、是否在播广告，由程序实测后告诉模型。
- 识别出助手自己的悬浮条；它挡住要用的地方时自动拖开，它上面的文字不交给模型。

### 4. 决定
决策模型用一行动作语法回答，例如 `click_el 14 Start`、`set_el 3 10`、`type hello`、`scroll_to Row 35`、
`open_app Clock`、`media pause`、`done`。多步任务里，规划模型和头几步同时进行，计划随后带给后面的每一步。

### 5. 做并核对
- 控件同时用**编号和名称**指定，两者不一致时以名称为准。
- 点击后等画面稳定，再看下一步。
- 滚轮、开关、滑块回读取值，不对就修正。
- 点了没变化，换到控件两端重试。
- 同一个目标滚到两端都没找到，不再滚第二次。
- 播放器按钮由 app 自己按，因为它们几秒后就消失，等不到模型看完截图。
- 音量直接通过系统音量滑块设置。
- 反复做却没有进展视为卡住：先问规划模型，再决定是否放弃。每个任务最多问三次。

### 悬浮条
做成状态条样子的画中画窗口，显示实时字幕和每一步，并让 app 在其他 app 之上保持运行和收音。

### 代码分布

| 文件 | 职责 |
|---|---|
| `app/Sources/Voice.swift` | 麦克风、VAD、本机和云端语音识别、停止词 |
| `app/Sources/Router.swift` | 请求分类 |
| `app/Sources/Brain.swift` | 决策模型、动作语法、无模型时的内置规则 |
| `app/Sources/Planner.swift` | 规划与核对 |
| `app/Sources/Agent.swift` | 智能体循环、核对、护栏、播放器和音量指令 |
| `app/Sources/Device.swift` | 截图、OCR、控件列表、触控、避开悬浮条 |
| `app/Sources/Overlay.swift` | 画中画悬浮条 |
| `app/Sources/UI.swift`、`App.swift` | 界面和任务队列 |
| `app/Sources/SDEngine.m`、`SDSpeech.m` | 对接 XCTest 自动化和 sherpa-onnx |

## 需要什么

- 能运行 iPadOS 18 或更高版本、已开启开发者模式的 iPad（开发设备：iPad Air 13 英寸 M3，iPadOS 27.2）
- 一台装有 Xcode 的 Mac：首次配置要用，iPad 每次重启后也要用一次
- 用于签名的 Apple 账户（免费账户可以，签出的 app 7 天后过期）
- 一个兼容 OpenAI 接口的视觉模型的 API Key（如 `gpt-6.1-sol`）

## 下载与安装

```sh
git clone https://github.com/jacksonfang-mlsys/SkydivePad.git
cd SkydivePad/app
brew install xcodegen
./fetch_deps.sh                                   # 语音模型和库，约 290 MB
echo 'DEVELOPMENT_TEAM = <你的 team id>' > Local.xcconfig
xcrun devicectl list devices                      # 查看 iPad 的设备标识
UDID=<你的 iPad 标识> ./build.sh                  # 构建并安装
```

## 首次启动

1. **信任电脑。** iPad 连接 Mac，点**信任**。
2. **打开开发者模式。** 设置 > 隐私与安全性 > 开发者模式，重启并确认。如果没有这个开关，
   连着 iPad 打开 Xcode 的 *Devices and Simulators* 窗口，它就会出现。
3. **信任你的开发者描述文件。** 设置 > 通用 > VPN 与设备管理。
4. **打开 SkydivePad**，展开**系统权限**。允许麦克风；系统询问 **Enable UI Automation** 时
   用指纹或密码批准。
5. 系统权限一栏显示**已就绪**，说明自动化服务可用。

iPad 重启后，把它连到 Mac 一次（打开 Xcode 的 Devices 窗口即可），再重新打开 SkydivePad。

## 配置模型

在 app 里展开**模型**，填写：

| 项目 | 示例 |
|---|---|
| Base URL | `https://api.openai.com/v1` |
| 模型名称 | `gpt-6.1-sol` |
| API Key | 你的 Key（保存在 iPad 的钥匙串里） |

任何接受图片的 OpenAI 兼容接口都可以。设置随填随存。
不配置模型时，内置规则仍能处理"打开某 app""回到主屏幕""点击某文字"和"上下滑动"。

**语音**默认本机识别，无需配置；也可以改用云端转写接口（ASR URL / ASR Model / ASR Key）。

**外观**默认跟随系统，也可以固定为白天或夜间。界面语言在右上角切换。

## 使用

1. 点**启动**。悬浮条出现，开始聆听。
2. 切到任意 app，说话。
3. 悬浮条先显示实时字幕，然后显示正在执行的每一步。
4. 说**停**（或 stop）取消。调音量、暂停等指令说法相同。
5. 回到 SkydivePad 点**停止**，关闭聆听。

建议：一句话可以包含多个步骤，中间别停太久；按屏幕上显示的名字称呼目标。任务执行中说的新指令会排队（最多三条）。

## 隐私

- 语音识别默认在 iPad 本机完成。
- 识别出的文字会发送到你配置的接口，包括最后被判断为不是指令的话。可以打开唤醒词，只处理以它开头的话。
- 每一步模型调用都会把**屏幕截图和屏幕上控件的名称**发送到你配置的接口。
  数据发到哪里由你决定。
- API Key 存在钥匙串里。本地运行记录（指令和动作，不含截图）保存在 app 的 Documents 目录。

## 开发与测试

- `host/gallery_test.py`：针对 Gallery 测试 app 的 22 个确定性用例，不调用模型、不花钱。
  先运行 `app/build_gallery.sh`。
- `host/route_cases.tsv`：检查请求分类的留出测试语句。
- `host/regress.py [gallery|apps|all]`：用真实模型跑同类用例，**会消耗 API 额度**。
- `app/run_script.sh "<指令>" <秒数>`：用脚本驱动 app 并取回日志。
- `app/package_ipa.sh`：构建未签名的 IPA。

把 iPad 的设备标识写入 `app/.udid`（已被 git 忽略），或在运行脚本时传 `UDID=...`。

## 社区

SkydivePad 公开开发，每一台 iPad、每一个 app 都能让它学到新东西。

- 💡 **提想法**，或者你希望它听懂的指令：[提交 issue](https://github.com/jacksonfang-mlsys/SkydivePad/issues/new/choose)
- 🐛 **反馈它"迷路"的时刻**：你说了什么、在哪个 app、运行记录
- 🔧 **提交 PR**：先看 [CONTRIBUTING.md](CONTRIBUTING.md)
- ⭐ 如果对着 iPad 说话让你会心一笑，**点个 Star**

## 致谢

- [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive)（Apache-2.0）：整体思路、app 内的模型配置方式
  和单行动作语法都参考了它的设计。
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)（Apache-2.0）、SenseVoice-Small、Silero VAD：本机语音识别。
- [WebDriverAgent](https://github.com/appium/WebDriverAgent)（BSD-3-Clause）：它公开的 Apple XCTest
  自动化类头文件，是 `app/Sources/SDEngine.m` 中调用的参考。

## 许可

[Apache-2.0](LICENSE)。第三方组件沿用各自的许可，见 [NOTICE](NOTICE)。
