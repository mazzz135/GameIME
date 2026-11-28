# GameIME

> 通用游戏输入法自动切换 —— 进游戏自动切英文，切出来自动回中文。
> A tiny Windows tray tool that switches your IME automatically when you enter or leave a game.
>
> 📖 图文说明与常见问题整理：[游戏输入法自动切换工具 GameIME](https://mazzz.cc/archives/39/)

![设置窗口](docs/screenshot.png)

## 解决的问题

玩游戏时最烦的两件事：**WASD 被中文输入法吞掉**，以及**切出来聊天发现还在英文状态**。

GameIME 常驻托盘，监听前台窗口变化：

- 前台进程命中你的游戏列表 → 给窗口发 `WM_INPUTLANGCHANGEREQUEST`，切英文
- 离开游戏 → 切回中文

没有注入、没有驱动、不碰游戏进程内存，反作弊不会找你麻烦（拆解见 [安全性](#安全性会不会被反作弊封号)）。

## 安全性：会不会被反作弊封号

这是拿到这个工具时最该问的问题，直接摊开说。

### 它只做三件事

| # | 动作 | 实现 |
|---|---|---|
| 1 | 监听前台窗口切换 | `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)`，系统主动推事件，不轮询、不 hook API |
| 2 | 读窗口对应的 exe 名 | Windows 公开接口，只拿文件名，不碰进程内存 |
| 3 | 发一条输入法切换消息 | `PostMessage(WM_INPUTLANGCHANGEREQUEST)`，等同于你按 `Win+空格` |

### 它不做什么

| 常见外挂 / 作弊手段 | GameIME |
|---|---|
| 注入 DLL、创建远程线程 | 不做 |
| 读写游戏内存、扫描特征码 | 不做 |
| API hook、内核驱动 | 不做 |
| 修改游戏文件、存档 | 不做 |
| 向游戏模拟按键（SendInput） | 不做 |
| 截屏、读剪贴板、联网上传 | 不做 |

### 反作弊到底在检测什么

BattlEye、EAC、Vanguard、ACE 这类，主要看四件事：

1. 有没有代码注入进游戏进程
2. 有没有读写游戏内存
3. 有没有调试器附加
4. 有没有可疑驱动 / 异常线程

GameIME 全程待在游戏进程之外。它和游戏窗口唯一的交互，是一条输入法切换消息 ——
微软自己的 IME 和所有输入法都在用这条消息，和玩家手动切换没有区别。
不改变游戏状态，不提供任何游戏内优势，因此不在反作弊的检测面上。

### 你可以自己验证

- 源码是纯 AutoHotkey v2（`GameIME.ahk`），没有二进制载荷
- 用 `tools\AutoHotkey64.exe GameIME.ahk` 直接跑源码，行为与 exe 一致
- 用 Process Explorer / API Monitor 观察：只有窗口事件监听、进程名查询、窗口消息发送
- 程序内 托盘 →「原理与安全说明」是同一份文字

### 保守建议

账号价值高、或所在服务器反作弊特别激进时，先在小号或单机模式观察一段时间，确认行为符合预期再上正式号。

## 特性

| | |
|---|---|
| **事件驱动** | `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)`，切窗口瞬间响应，不轮询、几乎不吃 CPU |
| **自动兜底** | 2500ms 轻量检查兜住个别不发前台事件的独占全屏游戏 |
| **不写死游戏** | 进程名列表，支持 `*` `?` 通配，配置 / 托盘 / 设置窗口三处都能改 |
| **输入法靠系统探测** | 读本机已装布局，显示中文名，不用手填 HKL 十六进制 |
| **一键补英文键盘** | 机器上没有英文布局时，点一下给当前用户装上，不需要管理员 |
| **单文件** | 一个 exe，不装运行库、不写系统目录，删掉即卸载 |

## 快速开始

1. 从 [Releases](../../releases) 下载 `GameIME.exe`
2. 双击运行，第一次会弹设置窗口
3. 在「游戏进程名」里填你的游戏（或点「从进程列表选择...」），点「保存并应用」
4. 之后它常驻托盘，进游戏自动切英文，切出来自动回中文

不确定进程名？切到游戏窗口，按 `Ctrl+Alt+A`，当前前台进程名会直接加进列表。

> 首次生成的 `GameIME.ini` 和程序放在同一目录。想换位置，把 exe 和 ini 一起搬走即可。

## 使用

### 托盘菜单

| 菜单项 | 作用 |
|---|---|
| 状态: 游戏中 -> 英文 / 普通 -> 中文 | 实时状态，不可点 |
| 暂停 / 恢复 | 临时关掉自动切换 |
| 设置... | 打开设置窗口（双击托盘图标同样是这个） |
| 把当前程序加入游戏列表 | 取当前前台进程名，确认后直接加 |
| 移除游戏 | 子菜单里点哪个删哪个 |
| 手动切英文 / 切中文 | 只对当前前台窗口发一次 |
| 打开配置文件 / 打开日志 | 记事本打开 |
| 重新加载配置 | 手改 ini 后不用重启 |

### 热键

| 热键 | 作用 |
|---|---|
| `Ctrl+Alt+E` | 手动切英文 |
| `Ctrl+Alt+S` | 手动切中文 |
| `Ctrl+Alt+P` | 暂停 / 恢复 |
| `Ctrl+Alt+A` | 把当前前台程序加入游戏列表 |

### 添加游戏

四种方式，任选：

1. **从进程列表选**：设置 →「从进程列表选择...」
2. **手输进程名**：设置窗口顶部输入 → 添加 → 保存并应用
3. **托盘快捷**：切到游戏窗口，`Ctrl+Alt+A`
4. **改 ini**：编辑 `Targets` 后托盘「重新加载配置」

进程名就是任务管理器里的 exe 名：

```ini
Targets=dayz_x64.exe,dayz.exe,cs2.exe,escapefromtarkov.exe,*game*.exe
```

进程选择器默认只列**有可见窗口**的进程（这些才切得过去），可勾选显示后台进程；支持按进程名 / 窗口标题搜索，打开时自动定位当前前台进程。

## 配置（GameIME.ini）

```ini
[General]
Targets=dayz_x64.exe,dayz.exe     ; 游戏进程名，逗号分隔，支持 * ?
DetectMode=event                  ; 固定 event（系统事件），无需修改
PollMs=200                        ; 仅钩子安装失败时回退用
FallbackMs=2500                   ; 兜底轮询间隔，0 也会被纠正成 2500
HklEN=0x04090409                  ; 英文布局
HklCN=0x08040804                  ; 中文布局；auto=自动探测
LogEnabled=1                      ; 写日志
ShowTrayTip=1                     ; 启动时托盘气泡
RestoreOnExit=1                   ; 退出时把当前窗口还原成中文
LogFile=game_ime.log              ; 日志文件名或绝对路径
```

设置窗口里改更省事，ini 是给批量部署 / 手改用的。

### 输入法不用手填 HKL

「英文 HKL」「中文 HKL」两个下拉框直接读本机已安装的布局，显示的是名字：

```
英文 HKL  [美式键盘 (英语(美国)) ▾]         [已安装]
中文 HKL  [中文(简体) - 美式键盘 · 搜狗拼音输入法 ▾]
          布局内输入法: 搜狗拼音输入法、微软拼音、微软五笔
          系统默认: 搜狗拼音输入法（切到该布局时生效）
```

名称来源：`Layout Display Name` → `Layout Text` → 语言名兜底。只有 ini 里还存 `0x...`，界面上看不到。

**机器上没有英文键盘**：切到游戏时发出去的 HKL 会空转。点「英文 HKL」右边的 **安装英文**，程序会通过
`input.dll\InstallLayoutOrTip("0409:00000409")` 给当前用户装上 `英文(美国)`，写进用户语言配置、重启后仍在，
全程不需要管理员。已经有英文布局的机器上，这个按钮显示为灰色的「已安装」。

### 检测方式

固定 `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)`，没有选项，也不需要配置。

- 事件驱动：切窗口时立刻回调
- 内置兜底：每 2500ms 一次轻量检查，兜住不发前台事件的独占全屏游戏
- 钩子自愈：钩子丢了（切会话、外壳重启）下次检查自动重装
- 提权窗口读不到进程名时沿用上次判定，不会在游戏里误切回中文
- 游戏窗口刚创建时输入法上下文可能没就绪，切进游戏会在 400ms / 1200ms 各补发一次

老配置里的 `DetectMode=poll` 会被自动纠正成事件模式。

## 工作原理

### 切换方式

给目标窗口 `PostMessage(WM_INPUTLANGCHANGEREQUEST, 0, hkl)`，另外对窗口的焦点子窗口再发一次
（部分游戏只认子窗口的输入法上下文）。

不注入、不 `AttachThreadInput`、不调用他人的 TSF profile —— 直接激活别的进程的输入法需要注入，
游戏反作弊会直接抬走。

### 为什么输入法名字挂在布局后面

Windows 有两代输入法框架：

| 类型 | 注册位置 | 有独立 HKL | 常见例子 |
|---|---|---|---|
| 传统 IME | `Keyboard Layouts\E0xxxxxx` | 有 | 老版搜狗、极点五笔 |
| TSF 文本服务 | `SOFTWARE\Microsoft\CTF\TIP\{CLSID}` | **没有**，挂在语言布局下 | 新版搜狗、微软拼音、QQ 拼音、百度输入法 |

`GetKeyboardLayoutList` 只能看到 HKL，所以 TSF 类输入法不会作为独立选项出现 —— 它们都属于「中文(简体)」。
程序额外扫 `CTF\TIP` 注册表，把该布局下的 TSF 名字读出来显示在下拉项后面。

实际切换发的仍是布局 HKL（如 `0x08040804`），系统自动用该语言下上次选中的输入法，也就是你平时打字的那个。

`HklCN=auto` 的探测顺序：已加载布局里的中文(简体) → 注册表里任意 0804 布局 → 兜底 `0x08040804`。
全程按语言 ID 判断，不认输入法品牌。

## 常见问题

**进游戏没切英文**
- 日志里有没有 `焦点: ... -> game`？没有说明进程名没匹配上，核对 `Targets`
- 有 `-> game` 但输入法没变：个别游戏不处理 `WM_INPUTLANGCHANGEREQUEST`，换一个英文布局试试，或在游戏里手动切一次中英
- 日志里 `hkl=0` 说明 HKL 配置写错了

**切回来不是想要的输入法**
- 「中文 HKL」下拉选一个保存即可，下拉项后面标了该布局下可用的输入法
- 想改默认：Windows 设置 → 时间和语言 → 语言和区域 → 中文(简体) → 键盘，把它调到最上面

**切换有延迟**
- 事件驱动没有延迟；独占全屏游戏最多晚 2.5 秒（兜底轮询）
- 日志里应能看到 `检测方式: 系统事件 ...` 和 `兜底轮询: 2500ms`

**杀软报毒**
AHK 编译的 exe 被误报很常见，加白名单即可；也可以直接用 `tools\AutoHotkey64.exe GameIME.ahk` 跑源码版。

**开机自启**
设置窗口勾「开机自动启动」，写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`，不需要管理员。

## 从源码构建

需要 Windows + [AutoHotkey v2](https://www.autohotkey.com/)（仓库 `tools/` 里已带官方二进制）。

```bat
build.bat
```

会调用 `tools/Ahk2Exe.exe` 把 `GameIME.ahk` 编译成 `GameIME.exe`。

不想编译，直接跑源码：

```bat
tools\AutoHotkey64.exe GameIME.ahk
```

## 兼容性

- Windows 10 / Windows 11（64 位）
- Windows 8 以上可用「一键安装英文键盘」；更老的系统会退回写 `HKCU\Keyboard Layout\Preload`
- 不依赖 .NET、VC 运行库

## 同类项目

这块需求不大，但做过的人不少。按定位列几个，方便对比选型：

| 项目 | 技术栈 | 监听方式 | 说明 |
|---|---|---|---|
| [flyinclouds/KBLAutoSwitch](https://github.com/flyinclouds/KBLAutoSwitch) | AutoHotkey v1 | 轮询 | 用户量最大的老牌中文工具，按窗口切布局 + 托盘 / 鼠标指针提示。2022 年后停更，仓库没有 LICENSE |
| [kyuuseiryuu/AutoIME](https://github.com/kyuuseiryuu/AutoIME) | AutoHotkey v2 | `SetWinEventHook` | 功能和 GameIME 最接近：按进程配规则、窗口捕获取进程名、中英日界面、规则冲突迁移 |
| [mangokingTW/ImeModePersistence](https://github.com/mangokingTW/ImeModePersistence) | C++ | 事件 | 能处理**读不到 exe 名**的反作弊全屏游戏，跨窗口保持中/英；机制是保"转换模式"而非切布局 |
| [Lv-Tree/GameAlwaysEnglish](https://github.com/Lv-Tree/GameAlwaysEnglish) | Python | 轮询 | 纯游戏向，配置简单，但需要装 Python |
| [JackyWongX/InputMethodSwitcher](https://github.com/JackyWongX/InputMethodSwitcher) | Python | 轮询 | 偏写代码场景，支持"打 `//` 自动切中文"这类按键序列规则 |

怎么选：

- 只要**进游戏切英文、切出来回中文**，不想折腾 → GameIME（单文件，双击即用）
- 想**统一管所有软件的输入法**，需要窗口捕获、冲突处理、多语言 → AutoIME
- 游戏有**反作弊、拿不到进程名** → ImeModePersistence
- macOS 上想要个纯粹的切换命令 → [im-select](https://github.com/daipeihust/im-select)

GameIME 自己比较特别的两点：**一键安装英文键盘**（`input.dll\InstallLayoutOrTip`）和**把 TSF 输入法名字挂到语言布局后面显示**，目前没在同类工具里见到。

## 目录结构

```
GameIME/
├─ GameIME.ahk     源码（AutoHotkey v2）
├─ build.bat       一键编译
├─ docs/           文档配图
├─ tools/          AutoHotkey v2 官方二进制（GPLv2）
│  ├─ AutoHotkey64.exe
│  └─ Ahk2Exe.exe
├─ GameIME.exe     构建产物（不提交，见 Releases）
├─ GameIME.ini     配置（首次运行生成）
└─ game_ime.log    日志
```

## 版本历史

**v0.1** — 首个公开版本
- 事件驱动的前台监听（`SetWinEventHook`），2500ms 兜底
- 多游戏目标管理，支持 `*` `?` 通配，托盘 / 设置窗口 / ini 三处可改
- 输入法按本机布局自动探测并显示中文名，支持 TSF 输入法展示
- 一键安装英文键盘（`InstallLayoutOrTip`，无需管理员）
- 可选开机自启、退出还原中文、日志

## 许可证

代码以 [MIT](LICENSE) 发布。
`tools/` 下的 AutoHotkey v2 二进制由 AutoHotkey 官方提供，遵循 GPLv2，版权归其作者所有。

## 反馈

遇到问题请带上 `game_ime.log`（设置里可一键打开）提 issue，日志里能看到进程名匹配、检测方式和每次切换的 HKL。

## 关于这个项目

GameIME 是作者早先那个只给 DayZ 用的 `DayZ输入法切换_正式版` 泛化出来的公开版本：
把写死的 `dayz_x64.exe / dayz.exe` 换成可配置的进程名列表，加了托盘、设置窗口和输入法自动探测，
检测方式也从 200ms 轮询换成了系统事件。旧版本一直没有公开，这里是它的延续。

## 相关链接

- **图文使用说明 / 常见问题整理**：[游戏输入法自动切换工具 GameIME](https://mazzz.cc/archives/39/)
  —— 为什么国外游戏特别容易踩输入法的坑、11 条高频问题、配置细节
- **同作者其他工具**：[游戏库 GameLib](https://github.com/mazzz135/GameLib) —— 本地单机游戏库管理器
