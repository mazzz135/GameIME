; ============================================================================
;  GameIME v1.0  -  通用游戏输入法自动切换
;  ---------------------------------------------------------------------------
;  由 "DayZ输入法切换_正式版" 泛化而来：
;    * 目标游戏不再写死，走配置文件 / 托盘菜单 / 设置窗口，支持 * ? 通配
;    * 中文布局 HKL 自动探测（已加载布局 -> 注册表 -> 兜底），亦可手动指定
;    * 保留原有核心行为：轮询前台进程，切进切出时 PostMessage(0x50)
;    * 日志格式与原版一致，便于对照
;  依赖: AutoHotkey v2.0
; ============================================================================
#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent
SetWorkingDir(A_ScriptDir)
CoordMode("ToolTip", "Screen")

global APP_NAME    := "GameIME"
global APP_VER     := "0.1"
global INI_FILE    := A_ScriptDir . "\GameIME.ini"
global DEFAULT_LOG := "game_ime.log"

; ---- 运行配置 ----
global Targets     := []
global Matchers    := []
global PollMs      := 200
global DetectMode  := "event"      ; 固定系统事件驱动；poll 仅作钩子安装失败时的兜底
global FallbackMs  := 2500         ; 兜底轮询间隔，事件漏报/独占全屏时保底
global HklEN       := 0x04090409
global HklCN       := 0
global CnSpec      := "auto"
global LogEnabled  := 1
global ShowTrayTip := 1
global RestoreExit := 1
global LogFile     := A_ScriptDir . "\" . DEFAULT_LOG

; ---- 运行状态 ----
global Paused         := false
global lastState      := ""
global lastHwnd       := 0
global trayStatusText := ""
global SettingsGui    := ""
global SettingsLb     := ""

; ---- WinEvent 钩子 ----
global gHook   := 0
global gHookCb := 0
global gInCheck := false           ; CheckFocus 重入保护

; ---- 布局名称缓存 ----
global LayoutNameCache := Map()

; TSF 输入法英文名 -> 中文名
global TsfNameMap := Map(
    "Microsoft Pinyin", "微软拼音",
    "Microsoft Wubi", "微软五笔",
    "Microsoft Changjie", "微软仓颉",
    "Microsoft Quick", "微软速成",
    "Microsoft Bopomofo", "微软注音",
    "Microsoft Old Hangul IME", "微软旧韩文输入法"
)

global MENU_SETTINGS := "设置..."

; ---------------------------------------------------------------------------
;  启动
; ---------------------------------------------------------------------------
firstRun := !FileExist(INI_FILE)

LoadConfig()
WriteLog("=== 启动, " . APP_NAME . " v" . APP_VER . ", AHK " . A_AhkVersion . " ===")
WriteLog("目标=" . TargetsText())
WriteLog("HklCN=" . HklToHex(HklCN) . " (" . LayoutNameFromHkl(HklCN) . ")  HklEN=" . HklToHex(HklEN) . " (" . LayoutNameFromHkl(HklEN) . ")")

SetupTray()

if ShowTrayTip
    TrayTip("已启用`n目标: " . TargetsText() . "`n切英文 " . LayoutNameFromHkl(HklEN) . " / 切中文 " . LayoutNameFromHkl(HklCN), APP_NAME, 1)

Hotkey("^!e", (*) => ManualSwitch(true))
Hotkey("^!s", (*) => ManualSwitch(false))
Hotkey("^!p", (*) => TogglePause())
Hotkey("^!a", (*) => AddForeground())

OnExit(OnAppExit)
SetupWatcher()
CheckFocus()

if firstRun
    ShowSettings()

return

; ---------------------------------------------------------------------------
;  配置
; ---------------------------------------------------------------------------
LoadConfig() {
    global Targets, PollMs, HklEN, CnSpec, LogEnabled, ShowTrayTip, RestoreExit
    global LogFile, INI_FILE, DEFAULT_LOG, DetectMode, FallbackMs

    if !FileExist(INI_FILE)
        WriteDefaultIni()
    else
        FixIniEncoding()

    Targets := []
    raw := IniRead(INI_FILE, "General", "Targets", "dayz_x64.exe,dayz.exe")
    for line in StrSplit(raw, "`n", "`r") {
        for item in StrSplit(line, ",") {
            t := Trim(item)
            if (t != "" && !HasTarget(Targets, StrLower(t)))
                Targets.Push(StrLower(t))
        }
    }

    PollMs      := Max(50, SafeInt(IniRead(INI_FILE, "General", "PollMs", "200"), 200))
    ; 检测方式固定走系统事件，不再让用户选；老配置里的 poll 也一并纠正
    DetectMode  := "event"
    LegacyMode  := StrLower(Trim(IniRead(INI_FILE, "General", "DetectMode", "event")))
    if (LegacyMode = "poll")
        WriteLog("检测方式已统一为系统事件（忽略旧配置 poll）")
    ; 兜底轮询始终开着：个别独占全屏游戏不发前台事件，靠它保底
    FallbackMs  := SafeInt(IniRead(INI_FILE, "General", "FallbackMs", "2500"), 2500)
    if (FallbackMs <= 0)
        FallbackMs := 2500
    HklEN       := HklFromString(IniRead(INI_FILE, "General", "HklEN", "0x04090409"))
    if !HklEN
        HklEN := 0x04090409
    CnSpec      := Trim(IniRead(INI_FILE, "General", "HklCN", "auto"))
    LogEnabled  := SafeInt(IniRead(INI_FILE, "General", "LogEnabled", "1"), 1)
    ShowTrayTip := SafeInt(IniRead(INI_FILE, "General", "ShowTrayTip", "1"), 1)
    RestoreExit := SafeInt(IniRead(INI_FILE, "General", "RestoreOnExit", "1"), 1)

    lf := Trim(IniRead(INI_FILE, "General", "LogFile", DEFAULT_LOG))
    if (lf = "")
        lf := DEFAULT_LOG
    if !RegExMatch(lf, "^([A-Za-z]:\\|\\\\)")
        lf := A_ScriptDir . "\" . lf
    LogFile := lf

    ResolveCnHkl()
    BuildMatchers()
}

WriteDefaultIni() {
    global INI_FILE, DEFAULT_LOG
    txt := "; GameIME 配置`r`n"
        . "; Targets     逗号分隔的进程名，支持 * ? 通配，例: dayz_x64.exe,*game*.exe`r`n"
        . "; HklCN       auto = 自动探测中文输入法，也可写死，例: 0x08040804`r`n"
        . "; HklEN       英文(美国) = 0x04090409`r`n"
        . "; DetectMode  固定 event（系统事件 SetWinEventHook），无需修改`r`n"
        . "; FallbackMs  兜底轮询间隔毫秒，默认 2500，仅事件漏报时触发`r`n"
        . "[General]`r`n"
    FileAppend(txt, INI_FILE, "UTF-8-RAW")
    IniWrite("dayz_x64.exe,dayz.exe", INI_FILE, "General", "Targets")
    IniWrite("event",                  INI_FILE, "General", "DetectMode")
    IniWrite("200",                    INI_FILE, "General", "PollMs")
    IniWrite("2500",                   INI_FILE, "General", "FallbackMs")
    IniWrite("0x04090409",             INI_FILE, "General", "HklEN")
    IniWrite("auto",                   INI_FILE, "General", "HklCN")
    IniWrite("1",                      INI_FILE, "General", "LogEnabled")
    IniWrite("1",                      INI_FILE, "General", "ShowTrayTip")
    IniWrite("1",                      INI_FILE, "General", "RestoreOnExit")
    IniWrite(DEFAULT_LOG,              INI_FILE, "General", "LogFile")
}

; Win32 Profile API 读不了带 UTF-8 BOM 的 ini：检测到 BOM 就转成无 BOM 版本
FixIniEncoding() {
    global INI_FILE
    try {
        f := FileOpen(INI_FILE, "r", "UTF-8-RAW")
        head := f.Read(3)
        f.Close()
        if (head = Chr(0xEF) . Chr(0xBB) . Chr(0xBF)) {
            content := FileRead(INI_FILE, "UTF-8")
            FileDelete(INI_FILE)
            FileAppend(content, INI_FILE, "UTF-8-RAW")
        }
    } catch {
    }
}

SaveTargets() {
    global Targets, INI_FILE
    s := ""
    for i, t in Targets
        s .= (i > 1 ? "," : "") . t
    IniWrite(s, INI_FILE, "General", "Targets")
    BuildMatchers()
}

SaveSetting(key, value) {
    global INI_FILE
    IniWrite(value, INI_FILE, "General", key)
}

TargetsText() {
    global Targets
    if (Targets.Length = 0)
        return "(空)"
    s := ""
    for i, t in Targets
        s .= (i > 1 ? ", " : "") . t
    return s
}

HasTarget(arr, name) {
    for t in arr
        if (t = name)
            return true
    return false
}

SafeInt(s, dflt) {
    try
        return Integer(s)
    catch
        return dflt
}

; ---------------------------------------------------------------------------
;  匹配（支持 * 与 ? 通配）
; ---------------------------------------------------------------------------
BuildMatchers() {
    global Targets, Matchers
    Matchers := []
    for t in Targets
        Matchers.Push(TargetToRegex(t))
}

TargetToRegex(t) {
    e := EscRe(StrLower(t))
    e := StrReplace(e, "\*", ".*")
    e := StrReplace(e, "\?", ".")
    return "^" . e . "$"
}

EscRe(s) {
    out := ""
    for ch in StrSplit(s, "")
        out .= (InStr("\.*?+()[]{}^$|", ch) ? "\" : "") . ch
    return out
}

IsGameExe(exe) {
    global Matchers
    for re in Matchers
        if RegExMatch(exe, re)
            return true
    return false
}

; ---------------------------------------------------------------------------
;  HKL 探测
; ---------------------------------------------------------------------------
HklFromString(s) {
    s := Trim(s)
    if (s = "" || StrLower(s) = "auto")
        return 0
    try {
        if (SubStr(s, 1, 2) = "0x" || SubStr(s, 1, 2) = "0X")
            return Integer("0x" . SubStr(s, 3))
        return Integer(s)
    } catch
        return 0
}

HklToHex(hkl) {
    return hkl ? Format("0x{:08X}", hkl) : "0"
}

; HKL -> 注册表 KLID 键名
HklToKlid(hkl) {
    if !hkl
        return ""
    ; IME 的 HKL 形如 0xE0200804，注册表键名就是它本身
    if ((hkl >> 24) = 0xE0)
        return Format("{:08X}", hkl)
    ; 普通布局：KLID = 0000 + 低 16 位
    return Format("0000{:04X}", hkl & 0xFFFF)
}

; 解析 "@%SystemRoot%\system32\input.dll,-5072" 这类间接字符串
ResolveIndirectString(s) {
    if (SubStr(s, 1, 1) != "@")
        return s
    buf := Buffer(2048, 0)
    if (DllCall("shlwapi\SHLoadIndirectString", "WStr", s, "Ptr", buf.Ptr, "UInt", 1024, "Ptr", 0, "Int") = 0)
        return StrGet(buf)
    return ""
}

; 语言 ID -> 本地化显示名，如 0x0409 -> 英语(美国)
LocaleDisplayName(langid) {
    buf := Buffer(512, 0)
    if DllCall("GetLocaleInfoW", "UInt", langid, "UInt", 0x00000002, "Ptr", buf.Ptr, "Int", 256)
        return StrGet(buf)
    return ""
}

; HKL -> 人类可读名称（注册表本地化名称优先）
LayoutNameFromHkl(hkl) {
    global LayoutNameCache
    if !hkl
        return "(未设置)"
    if LayoutNameCache.Has(hkl)
        return LayoutNameCache[hkl]

    text := ""
    klid := HklToKlid(hkl)
    if (klid != "") {
        base := "HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\" . klid
        ; 1) 本地化显示名（间接字符串）
        dn := ""
        try dn := RegRead(base, "Layout Display Name")
        if (dn != "")
            text := ResolveIndirectString(dn)
        ; 2) 布局文本名
        if (text = "") {
            try text := RegRead(base, "Layout Text")
        }
    }
    ; 3) 本地化语言名兜底
    if (text = "")
        text := LocaleDisplayName(hkl & 0xFFFF)
    if (text = "")
        text := "未知布局"

    ; 名称里没有语言信息时补上，避免"美式键盘"这种看不出语种的
    if (!InStr(text, "(") && !InStr(text, "-")) {
        lang := LocaleDisplayName(hkl & 0xFFFF)
        if (lang != "" && lang != text)
            text .= " (" . lang . ")"
    }

    LayoutNameCache[hkl] := text
    return text
}

; 枚举本机已加载的键盘布局（当前输入法列表）
EnumKeyboardLayouts() {
    out := []
    n := DllCall("GetKeyboardLayoutList", "UInt", 0, "Ptr", 0, "Int")
    if (n <= 0)
        return out

    buf := Buffer(8 * n, 0)
    DllCall("GetKeyboardLayoutList", "UInt", n, "Ptr", buf, "Int")

    seen := Map()
    loop n {
        hkl := NumGet(buf, (A_Index - 1) * 8, "UInt")
        if (hkl = 0 || seen.Has(hkl))
            continue
        seen[hkl] := true
        out.Push({ hkl: hkl, name: LayoutNameFromHkl(hkl) })
    }

    ; 同名布局加序号区分
    counts := Map()
    for it in out {
        b := it.name
        if counts.Has(b) {
            counts[b] += 1
            it.name := b . " (" . counts[b] . ")"
        } else {
            counts[b] := 1
        }
    }
    return out
}

; 保证当前配置的 HKL 一定能在下拉列表里选到
EnsureHklInList(list, hkl) {
    if !hkl
        return list
    for it in list {
        if (it.hkl = hkl)
            return list
    }
    list.Push({ hkl: hkl, name: LayoutNameFromHkl(hkl) . " (未安装)" })
    return list
}

; TSF 注册表里的 Description 有些是英文，转成中文名
TsfFriendlyName(s) {
    global TsfNameMap
    return TsfNameMap.Has(s) ? TsfNameMap[s] : s
}

; 枚举 TSF 输入法（现代搜狗/微软拼音走这一层，没有独立 HKL）
; 返回 Map(langid -> [名称, ...])
EnumTsfInputMethods() {
    result := Map()
    base := "HKLM\SOFTWARE\Microsoft\CTF\TIP"

    clsids := []
    try {
        loop Reg, base, "K"
            clsids.Push(A_LoopRegName)
    } catch
        return result

    for clsid in clsids {
        lpBase := base . "\" . clsid . "\LanguageProfile"

        langs := []
        try {
            loop Reg, lpBase, "K"
                langs.Push(A_LoopRegName)
        } catch
            continue

        for lang in langs {
            if (SubStr(lang, 1, 2) != "0x")
                continue
            langid := 0
            try
                langid := Integer(lang)
            catch
                continue
            if !langid
                continue

            profBase := lpBase . "\" . lang
            guids := []
            try {
                loop Reg, profBase, "K"
                    guids.Push(A_LoopRegName)
            } catch
                continue

            for guid in guids {
                desc := ""
                try desc := RegRead(profBase . "\" . guid, "Description")
                if (desc = "")
                    continue
                desc := TsfFriendlyName(desc)
                if !result.Has(langid)
                    result[langid] := []
                names := result[langid]
                dup := false
                for n in names {
                    if (n = desc)
                        dup := true
                }
                if !dup
                    names.Push(desc)
            }
        }
    }
    return result
}

; 在布局名后面挂上该语言下实际可用的 TSF 输入法
DecorateLayoutNames(list, tsfMap) {
    for it in list {
        langid := it.hkl & 0xFFFF
        if (tsfMap.Has(langid) && tsfMap[langid].Length > 0) {
            if !InStr(it.name, " · ")
                it.name := it.name . " · " . tsfMap[langid][1]
        }
    }
}

; 查某个 CLSID 的 TSF 输入法名
TsfNameByClsid(clsid) {
    base := "HKLM\SOFTWARE\Microsoft\CTF\TIP\" . clsid . "\LanguageProfile"
    langs := []
    try {
        loop Reg, base, "K"
            langs.Push(A_LoopRegName)
    } catch
        return ""
    for lang in langs {
        profBase := base . "\" . lang
        guids := []
        try {
            loop Reg, profBase, "K"
                guids.Push(A_LoopRegName)
        } catch
            continue
        for guid in guids {
            desc := ""
            try desc := RegRead(profBase . "\" . guid, "Description")
            if (desc != "")
                return TsfFriendlyName(desc)
        }
    }
    return ""
}

; 该语言布局下系统默认激活的输入法（切到该 HKL 后实际生效的那个）
GetDefaultTsfName(langid) {
    asmBase := Format("HKCU\Software\Microsoft\CTF\Assemblies\0x{:08X}", langid)
    keys := []
    try {
        loop Reg, asmBase, "K"
            keys.Push(A_LoopRegName)
    } catch
        return ""
    for k in keys {
        clsid := ""
        try clsid := RegRead(asmBase . "\" . k, "Default")
        if (clsid = "")
            continue
        name := TsfNameByClsid(clsid)
        if (name != "")
            return name
    }
    return ""
}

TsfNamesText(tsfMap, langid) {
    if !tsfMap.Has(langid)
        return ""
    names := tsfMap[langid]
    if (names.Length = 0)
        return ""
    s := ""
    for i, n in names
        s .= (i > 1 ? "、" : "") . n
    return s
}

CopyLayoutList(src) {
    out := []
    for it in src
        out.Push({ hkl: it.hkl, name: it.name })
    return out
}

LayoutNames(list) {
    names := []
    for it in list
        names.Push(it.name)
    if (names.Length = 0)
        names.Push("(未检测到键盘布局)")
    return names
}

FindHklIndex(list, hkl) {
    for i, it in list {
        if (it.hkl = hkl)
            return i
    }
    return 1
}

ResolveCnHkl() {
    global CnSpec, HklCN
    if (StrLower(CnSpec) != "auto") {
        HklCN := HklFromString(CnSpec)
        if HklCN {
            WriteLog("HklCN 使用配置值 " . HklToHex(HklCN) . " (" . LayoutNameFromHkl(HklCN) . ")")
            return
        }
        WriteLog("!! HklCN 配置值无效: " . CnSpec . "，转为自动探测")
    }

    ; 1) 当前已加载的布局里找中文(简体)
    HklCN := FindLoadedChineseHkl()
    if HklCN {
        WriteLog("HklCN 自动探测: 已加载布局 " . HklToHex(HklCN) . " (" . LayoutNameFromHkl(HklCN) . ")")
        return
    }

    ; 2) 注册表里找任意中文(简体)布局
    HklCN := FindChineseLayoutInRegistry()
    if HklCN {
        WriteLog("HklCN 自动探测: 注册表布局 " . HklToHex(HklCN) . " (" . LayoutNameFromHkl(HklCN) . ")")
        return
    }

    ; 3) 兜底
    HklCN := 0x08040804
    WriteLog("!! 未探测到中文布局, 兜底 " . HklToHex(HklCN))
}

; 注册表里任意中文(简体)布局，按语言 ID 0x0804 判断，不绑定具体输入法
FindChineseLayoutInRegistry() {
    base := "HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts"
    klids := []
    try {
        loop Reg, base, "K"
            klids.Push(A_LoopRegName)
    } catch
        return 0

    fallback := 0
    for klid in klids {
        ; KLID 末四位是语言 ID，0804 = 中文(简体)
        if (StrLen(klid) < 4 || SubStr(klid, -4) != "0804")
            continue
        hkl := KlidToHkl(klid)
        if !hkl
            continue
        ; 优先普通布局（非 IME），IME 作为备选
        if ((hkl >> 24) != 0xE0)
            return hkl
        if !fallback
            fallback := hkl
    }
    return fallback
}


FindLoadedChineseHkl() {
    n := DllCall("GetKeyboardLayoutList", "UInt", 0, "Ptr", 0, "Int")
    if (n <= 0)
        return 0
    buf := Buffer(8 * n, 0)
    DllCall("GetKeyboardLayoutList", "UInt", n, "Ptr", buf, "Int")
    loop n {
        hkl := NumGet(buf, (A_Index - 1) * 8, "UInt")
        if ((hkl & 0xFFFF) = 0x0804)
            return hkl
    }
    return 0
}

; ---------------------------------------------------------------------------
;  英文布局：检测 / 一键安装
; ---------------------------------------------------------------------------
HasEnglishLayout() {
    n := DllCall("GetKeyboardLayoutList", "UInt", 0, "Ptr", 0, "Int")
    if (n > 0) {
        buf := Buffer(8 * n, 0)
        DllCall("GetKeyboardLayoutList", "UInt", n, "Ptr", buf, "Int")
        loop n {
            if ((NumGet(buf, (A_Index - 1) * 8, "UInt") & 0xFFFF) = 0x0409)
                return true
        }
    }
    ; 装了但当前会话没加载的情况
    try {
        loop 32 {
            v := RegRead("HKCU\Keyboard Layout\Preload", String(A_Index), "")
            if (v = "")
                break
            if (SubStr(v, -4) = "0409")
                return true
        }
    }
    return false
}

; 返回: exists（本来就有）/ ok（现在可用）/ pending（已写入，需重登）/ fail
InstallEnglishLayout() {
    if HasEnglishLayout() {
        try DllCall("LoadKeyboardLayout", "Str", "00000409", "UInt", 0, "Ptr")
        return "exists"
    }

    hr := ""
    try
        hr := DllCall("input.dll\InstallLayoutOrTip", "Str", "0409:00000409", "UInt", 0, "Int")

    ; 不激活，只加载进当前会话
    try DllCall("LoadKeyboardLayout", "Str", "00000409", "UInt", 0, "Ptr")

    if (hr != "" && hr >= 0)   ; 0 = 新装, 1(S_FALSE) = 本来就有
        return HasEnglishLayout() ? "ok" : "pending"

    ; 老系统兜底：写 HKCU Preload，重登后生效
    try {
        idx := 0
        loop 32 {
            if (RegRead("HKCU\Keyboard Layout\Preload", String(A_Index), "") = "") {
                idx := A_Index
                break
            }
        }
        if (idx > 0) {
            RegWrite("00000409", "REG_SZ", "HKCU\Keyboard Layout\Preload", String(idx))
            return HasEnglishLayout() ? "ok" : "pending"
        }
    }
    return "fail"
}

KlidToHkl(klid) {
    v := Integer("0x" . klid)
    if ((v >> 24) = 0xE0)
        return v
    lo := v & 0xFFFF
    return (lo << 16) | lo
}

; ---------------------------------------------------------------------------
;  前台窗口监听：系统事件(SetWinEventHook) 或 定时轮询
; ---------------------------------------------------------------------------
SetupWatcher() {
    global DetectMode, PollMs, FallbackMs

    UninstallHook()
    SetTimer(CheckFocus, 0)

    if (DetectMode = "poll") {
        SetTimer(CheckFocus, PollMs)
        WriteLog("检测方式: 定时轮询 " . PollMs . "ms")
        return
    }

    if !InstallHook() {
        SetTimer(CheckFocus, PollMs)
        WriteLog("!! SetWinEventHook 安装失败, 回退定时轮询 " . PollMs . "ms")
        return
    }

    WriteLog("检测方式: 系统事件 SetWinEventHook(EVENT_SYSTEM_FOREGROUND)")
    if (FallbackMs > 0) {
        SetTimer(CheckFocus, FallbackMs)
        WriteLog("兜底轮询: " . FallbackMs . "ms（仅事件漏报时触发）")
    }
}

InstallHook() {
    global gHook, gHookCb
    if gHook
        return true

    gHookCb := CallbackCreate(WinEventProc, "Fast", 7)
    ; EVENT_SYSTEM_FOREGROUND = 0x0003, WINEVENT_OUTOFCONTEXT = 0
    gHook := DllCall("SetWinEventHook"
        , "UInt", 0x0003
        , "UInt", 0x0003
        , "Ptr",  0
        , "Ptr",  gHookCb
        , "UInt", 0
        , "UInt", 0
        , "UInt", 0
        , "Ptr")

    if !gHook {
        try CallbackFree(gHookCb)
        gHookCb := 0
        return false
    }
    return true
}

UninstallHook() {
    global gHook, gHookCb
    if gHook {
        try DllCall("UnhookWinEvent", "Ptr", gHook)
        gHook := 0
    }
    if gHookCb {
        try CallbackFree(gHookCb)
        gHookCb := 0
    }
}

; 由系统在窗口事件发生时回调（不是轮询）
WinEventProc(hHook, event, hwnd, idObject, idChild, dwThread, dwTime) {
    if (idObject != 0)
        return
    if !hwnd
        return
    CheckFocus()
}

; ---------------------------------------------------------------------------
;  核心：前台窗口判定
; ---------------------------------------------------------------------------
CheckFocus() {
    global Paused, lastState, lastHwnd, HklEN, HklCN
    global gInCheck, DetectMode, gHook

    ; 事件回调里再发消息可能触发嵌套回调，加个重入保护
    if gInCheck
        return
    gInCheck := true
    try {
        if Paused
            return

        ; 钩子意外丢失时自动补装（切会话 / 资源管理器重启等极端情况）
        if (DetectMode = "event" && !gHook) {
            if InstallHook()
                WriteLog("钩子已重新安装")
            else
                WriteLog("!! 钩子重装失败")
        }

        hwnd := WinExist("A")
        if !hwnd
            return

        exe := GetForegroundExe()
        inGame := IsGameExe(exe)
        state := inGame ? "game" : "other"

        ; 提权窗口可能读不到进程名。同一窗口读不到时沿用上次判定，
        ; 避免在游戏里误切回中文
        if (exe = "" && hwnd = lastHwnd && lastState != "")
            return

        if (state = lastState && hwnd = lastHwnd)
            return

        prev := lastState
        lastState := state
        lastHwnd := hwnd

        WriteLog("焦点: " . (prev = "" ? "(初始)" : prev) . " -> " . state . ", exe='" . exe . "'")

        hkl := inGame ? HklEN : HklCN
        if hkl {
            ApplyHkl(hwnd, hkl)
            ; 部分游戏窗口刚创建时输入法上下文还没就绪，第一次 PostMessage 会丢。
            ; 切进游戏时补两次延时重发（状态变了就自动作废）
            if inGame {
                SetTimer(ReapplyHkl.Bind(hwnd, hkl), -400)
                SetTimer(ReapplyHkl.Bind(hwnd, hkl), -1200)
            }
        } else {
            WriteLog("!! hkl=0, 未发送")
        }

        UpdateTrayStatus()
    } catch as e {
        WriteLog("!! CheckFocus 异常: " . e.Message . " (Line " . e.Line . ")")
    } finally {
        gInCheck := false
    }
}

; 延时补发：只在"还是同一个游戏窗口"时重发一次
ReapplyHkl(hwnd, hkl) {
    global lastState, lastHwnd
    if (lastState != "game" || lastHwnd != hwnd)
        return
    ApplyHkl(hwnd, hkl)
}

GetForegroundExe() {
    try
        return StrLower(WinGetProcessName("A"))
    try
        return StrLower(ProcessGetName(WinGetPID("A")))
    return ""
}

; 取目标窗口所在线程的焦点子窗口（部分游戏只认子窗口的输入法上下文）
GetFocusHwnd(hwnd) {
    tid := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "Ptr", 0, "UInt")
    if !tid
        return 0
    gti := Buffer(72, 0)
    NumPut("UInt", 72, gti, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", tid, "Ptr", gti)
        return 0
    return NumGet(gti, 16, "Ptr")
}

PostHkl(hwnd, hkl) {
    ; WM_INPUTLANGCHANGEREQUEST = 0x0050
    try {
        DllCall("PostMessageW", "Ptr", hwnd, "UInt", 0x50, "Ptr", 0, "Ptr", hkl)
        return true
    } catch {
        return false
    }
}

ApplyHkl(hwnd, hkl) {
    if (!hwnd || !hkl)
        return false
    ok := PostHkl(hwnd, hkl)
    focus := GetFocusHwnd(hwnd)
    if (focus && focus != hwnd)
        ok := PostHkl(focus, hkl) || ok
    return ok
}

ManualSwitch(toEN) {
    global HklEN, HklCN
    hkl := toEN ? HklEN : HklCN
    hwnd := WinExist("A")
    WriteLog("手动: 切" . (toEN ? "英文" : "中文") . " " . HklToHex(hkl) . " -> hwnd=" . hwnd)
    if (hwnd && hkl)
        ApplyHkl(hwnd, hkl)
}

TogglePause() {
    global Paused, lastState
    Paused := !Paused
    if Paused
        WriteLog("== 已暂停 ==")
    else {
        lastState := ""
        WriteLog("== 已恢复 ==")
    }
    UpdateTrayStatus()
    BuildTrayMenu()
    if !Paused
        CheckFocus()
}

; ---------------------------------------------------------------------------
;  托盘
; ---------------------------------------------------------------------------
SetupTray() {
    A_IconTip := APP_NAME
    BuildTrayMenu()
    try A_TrayMenu.Default := MENU_SETTINGS
}

StatusText() {
    global Paused, lastState
    if Paused
        return "已暂停"
    if (lastState = "game")
        return "游戏中 -> 英文"
    if (lastState = "other")
        return "普通 -> 中文"
    return "待机"
}

TrayStatusLine() {
    return "状态: " . StatusText()
}

BuildTrayMenu() {
    global Targets, MENU_SETTINGS, trayStatusText

    m := A_TrayMenu
    m.Delete()

    trayStatusText := TrayStatusLine()
    m.Add(trayStatusText, (*) => 0)
    m.Disable(trayStatusText)

    m.Add()
    m.Add("暂停 / 恢复 (&P)", (*) => TogglePause())
    m.Add(MENU_SETTINGS, (*) => ShowSettings())
    m.Add("把当前程序加入游戏列表 (&A)", (*) => AddForeground())

    sub := Menu()
    if (Targets.Length = 0) {
        sub.Add("(空)", (*) => 0)
        sub.Disable("(空)")
    } else {
        for i, t in Targets
            sub.Add(t, RemoveTargetAt.Bind(i))
    }
    m.Add("移除游戏", sub)

    m.Add()
    m.Add("手动切英文 (^!E)", (*) => ManualSwitch(true))
    m.Add("手动切中文 (^!S)", (*) => ManualSwitch(false))
    m.Add()
    m.Add("打开配置文件", (*) => OpenPath(INI_FILE))
    m.Add("打开日志", (*) => OpenPath(LogFile))
    m.Add("重新加载配置", (*) => ReloadAll())
    m.Add()
    m.Add("原理与安全说明", (*) => ShowAbout())
    m.Add("退出", (*) => ExitApp())

    UpdateTrayStatus()
}

UpdateTrayStatus() {
    global APP_NAME, trayStatusText
    A_IconTip := APP_NAME . " - " . StatusText()
    newText := TrayStatusLine()
    if (trayStatusText != "" && trayStatusText != newText) {
        try {
            A_TrayMenu.Rename(trayStatusText, newText)
            trayStatusText := newText
        }
    }
}

AddForeground() {
    global APP_NAME, Targets, lastState

    exe := ""
    if WinExist("A")
        exe := GetForegroundExe()

    ib := InputBox("要加入游戏列表的进程名（支持 * 通配，例如 *game*）：", APP_NAME . " - 添加游戏", "w440 h150", exe)
    if (ib.Result != "OK")
        return

    t := StrLower(Trim(ib.Value))
    if (t = "")
        return

    if HasTarget(Targets, t) {
        TrayTip("已存在: " . t, APP_NAME)
        return
    }

    Targets.Push(t)
    SaveTargets()
    WriteLog("添加目标: " . t)
    BuildTrayMenu()
    RefreshSettingsList()
    TrayTip("已添加: " . t, APP_NAME)

    lastState := ""
    CheckFocus()
}

RemoveTargetAt(i) {
    global Targets, lastState, APP_NAME
    if (i < 1 || i > Targets.Length)
        return
    t := Targets[i]
    Targets.RemoveAt(i)
    SaveTargets()
    WriteLog("移除目标: " . t)
    BuildTrayMenu()
    RefreshSettingsList()
    TrayTip("已移除: " . t, APP_NAME)
    lastState := ""
    CheckFocus()
}

OpenPath(p) {
    try Run(p)
    catch
        MsgBox("打不开: " . p, APP_NAME, "Icon!")
}

ReloadAll() {
    global PollMs, lastState, APP_NAME, DetectMode
    LoadConfig()
    SetupWatcher()
    lastState := ""
    BuildTrayMenu()
    RefreshSettingsList()
    WriteLog("== 配置已重载: 目标=" . TargetsText() . ", 模式=" . DetectMode . " ==")
    TrayTip("配置已重载", APP_NAME)
    CheckFocus()
}

; ---------------------------------------------------------------------------
;  设置窗口
; ---------------------------------------------------------------------------
ShowSettings() {
    global SettingsGui, SettingsLb, APP_NAME
    global Targets, PollMs, HklEN, CnSpec
    global LogEnabled, ShowTrayTip, RestoreExit, DetectMode

    if IsObject(SettingsGui) {
        try {
            SettingsGui.Show()
            RefreshSettingsList()
            return
        } catch {
            SettingsGui := ""
        }
    }

    ; ---- 内部函数（先定义，后绑定） ----
    SyncTargetsToList() {
        global SettingsLb, Targets
        SettingsLb.Delete()
        if (Targets.Length)
            SettingsLb.Add(Targets)
    }

    DoAdd(*) {
        global Targets, APP_NAME
        t := StrLower(Trim(edNew.Value))
        if (t = "")
            return
        if HasTarget(Targets, t) {
            MsgBox("已存在: " . t, APP_NAME, "Icon!")
            return
        }
        Targets.Push(t)
        SettingsLb.Add([t])
        edNew.Value := ""
        SettingsLb.Choose(Targets.Length)
    }

    DoRemoveSelected(*) {
        global Targets, SettingsLb, APP_NAME
        idx := SettingsLb.Value
        if (idx < 1) {
            MsgBox("先在列表中选中一项。", APP_NAME, "Icon!")
            return
        }
        SettingsLb.Delete(idx)
        if (idx <= Targets.Length)
            Targets.RemoveAt(idx)
    }

    DoClear(*) {
        global Targets, SettingsLb, APP_NAME
        if (MsgBox("清空所有游戏目标？", APP_NAME, "YesNo Icon?") = "Yes") {
            SettingsLb.Delete()
            Targets := []
        }
    }

    DoPickProcess(*) {
        ShowProcessPicker()
    }

    DoInstallEn(*) {
        global APP_NAME, HklEN

        r := InstallEnglishLayout()   ; exists / ok / pending / fail
        if (r = "fail") {
            WriteLog("!! 英文键盘安装失败")
            if (MsgBox("自动添加失败，可能被系统策略限制。`n`n要打开 系统设置 → 时间和语言 → 语言和区域 手动添加吗？", APP_NAME, "YesNo Icon!") = "Yes")
                Run("ms-settings:regionlanguage")
            return
        }

        btnEnInstall.Text := "已安装"
        btnEnInstall.Enabled := false

        ; 刷新英文下拉，并同步替换 enList（保存时 DoSave 用它取 hkl）
        try {
            enList := EnsureHklInList(CopyLayoutList(EnumKeyboardLayouts()), 0x04090409)
            DecorateLayoutNames(enList, EnumTsfInputMethods())
            ddlEn.Delete()
            ddlEn.Add(LayoutNames(enList))
            HklEN := 0x04090409
            ddlEn.Value := FindHklIndex(enList, HklEN)
            SaveSetting("HklEN", Format("0x{:08X}", HklEN))
        }

        WriteLog("英文键盘可用: 0x04090409 (" . r . ")")
        if (r = "pending")
            MsgBox("已写入「英文(美国)键盘」，重新登录后生效。", APP_NAME, "Icon!")
        else
            TrayTip("已添加 英文(美国) 键盘，切英文现在能生效了", APP_NAME)
    }

    DoSave(*) {
        global Targets, PollMs, HklEN, CnSpec, LogEnabled, ShowTrayTip, RestoreExit
        global lastState, APP_NAME, HklCN, SettingsLb, DetectMode, FallbackMs

        newT := []
        for t in Targets {
            t := StrLower(Trim(t))
            if (t != "" && !HasTarget(newT, t))
                newT.Push(t)
        }
        Targets := newT
        SaveTargets()

        ; 检测方式固定为系统事件，不再提供选择
        DetectMode := "event"
        SaveSetting("DetectMode", DetectMode)
        PollMs := 200
        SaveSetting("PollMs", "200")
        SaveSetting("FallbackMs", String(FallbackMs))

        ; 从下拉框取实际 HKL
        if (enList.Length > 0 && ddlEn.Value >= 1 && ddlEn.Value <= enList.Length)
            HklEN := enList[ddlEn.Value].hkl
        if !HklEN
            HklEN := 0x04090409
        SaveSetting("HklEN", Format("0x{:08X}", HklEN))

        if (cnList.Length > 0 && ddlCn.Value >= 1 && ddlCn.Value <= cnList.Length)
            HklCN := cnList[ddlCn.Value].hkl
        if !HklCN
            HklCN := 0x08040804
        CnSpec := Format("0x{:08X}", HklCN)
        SaveSetting("HklCN", CnSpec)

        LogEnabled  := cbLog.Value ? 1 : 0
        ShowTrayTip := cbTip.Value ? 1 : 0
        RestoreExit := cbRst.Value ? 1 : 0
        SaveSetting("LogEnabled", String(LogEnabled))
        SaveSetting("ShowTrayTip", String(ShowTrayTip))
        SaveSetting("RestoreOnExit", String(RestoreExit))

        SetAutoStart(cbAuto.Value)

        SetupWatcher()
        lastState := ""
        BuildTrayMenu()
        WriteLog("== 设置已保存: 目标=" . TargetsText() . ", 模式=" . DetectMode . ", HklEN=" . LayoutNameFromHkl(HklEN) . ", HklCN=" . LayoutNameFromHkl(HklCN) . " ==")
        TrayTip("设置已保存并应用", APP_NAME)
        CheckFocus()
    }

    ; ---- 控件 ----
    g := Gui("+Resize +MinSize520x600", APP_NAME . " 设置")
    g.SetFont("s10", "Microsoft YaHei UI")
    g.MarginX := 14, g.MarginY := 12

    g.Add("Text", "x14 y12 w460", "游戏进程名（每行一个，支持 * ? 通配）")

    edNew  := g.Add("Edit", "x14 y34 w320 h26")
    btnAdd := g.Add("Button", "x342 y33 w132 h28", "添加")

    lb := g.Add("ListBox", "x14 y70 w460 h170")

    btnDel := g.Add("Button", "x14 y250 w110 h28", "删除选中")
    btnClr := g.Add("Button", "x130 y250 w90 h28", "清空")
    btnFg  := g.Add("Button", "x226 y250 w248 h28", "从进程列表选择...")

    ; 检测方式（固定系统事件，不提供选择）
    g.Add("Text", "x14 y294 w90", "检测方式")
    g.Add("Text", "x110 y294 w364 cGray", "系统事件（SetWinEventHook，事件驱动，自动兜底）")

    ; 键盘布局下拉（读本机实际安装的输入法）
    layouts := EnumKeyboardLayouts()
    tsfMap := EnumTsfInputMethods()

    g.Add("Text", "x14 y326 w90", "英文 HKL")
    enList := EnsureHklInList(CopyLayoutList(layouts), HklEN)
    DecorateLayoutNames(enList, tsfMap)
    ddlEn := g.Add("DropDownList", "x110 y322 w270", LayoutNames(enList))
    ddlEn.Value := FindHklIndex(enList, HklEN)
    ; 没有英文键盘时，点一下就能给当前用户装一个（不需要管理员）
    btnEnInstall := g.Add("Button", "x386 y321 w88 h26", "安装英文")
    btnEnInstall.ToolTip := "系统里没有英文键盘时点这里添加 英文(美国)"
    if HasEnglishLayout() {
        btnEnInstall.Text := "已安装"
        btnEnInstall.Enabled := false
    }

    g.Add("Text", "x14 y358 w90", "中文 HKL")
    cnList := EnsureHklInList(CopyLayoutList(layouts), HklCN)
    DecorateLayoutNames(cnList, tsfMap)
    ddlCn := g.Add("DropDownList", "x110 y354 w364", LayoutNames(cnList))
    ddlCn.Value := FindHklIndex(cnList, HklCN)

    cnTip := g.Add("Text", "x110 y382 w364 h40 cGray", "")

    UpdateCnTip() {
        idx := ddlCn.Value
        if (idx < 1 || idx > cnList.Length) {
            cnTip.Value := ""
            return
        }
        langid := cnList[idx].hkl & 0xFFFF
        s := TsfNamesText(tsfMap, langid)
        def := GetDefaultTsfName(langid)
        if (s = "") {
            cnTip.Value := "该布局下没有注册输入法"
            return
        }
        txt := "布局内输入法: " . s
        if (def != "")
            txt .= "`n系统默认: " . def . "（切到该布局时生效）"
        cnTip.Value := txt
    }
    UpdateCnTip()

    cbLog  := g.Add("CheckBox", "x14 y430 w120", "写日志")
    cbTip  := g.Add("CheckBox", "x150 y430 w130", "启动托盘提示")
    cbRst  := g.Add("CheckBox", "x14 y458 w220", "退出时还原中文输入法")
    cbAuto := g.Add("CheckBox", "x14 y486 w180", "开机自动启动")
    cbLog.Value  := LogEnabled
    cbTip.Value  := ShowTrayTip
    cbRst.Value  := RestoreExit
    cbAuto.Value := IsAutoStart()

    btnSave  := g.Add("Button", "x14 y524 w130 h32 Default", "保存并应用")
    btnClose := g.Add("Button", "x156 y524 w100 h32", "关闭")
    btnAbout := g.Add("Button", "x270 y524 w130 h32", "原理与安全")

    SettingsGui := g
    SettingsLb  := lb
    SyncTargetsToList()

    ; ---- 事件绑定 ----
    btnAdd.OnEvent("Click", DoAdd)
    btnEnInstall.OnEvent("Click", DoInstallEn)
    ddlCn.OnEvent("Change", (*) => UpdateCnTip())
    btnDel.OnEvent("Click", DoRemoveSelected)
    btnClr.OnEvent("Click", DoClear)
    btnFg.OnEvent("Click", DoPickProcess)
    btnSave.OnEvent("Click", DoSave)
    btnClose.OnEvent("Click", (*) => SettingsGui.Hide())
    btnAbout.OnEvent("Click", (*) => ShowAbout())
    g.OnEvent("Close", (*) => SettingsGui.Hide())

    g.Show()
}

; ---------------------------------------------------------------------------
;  进程选择器
; ---------------------------------------------------------------------------
; 收集进程：有可见窗口的优先（带标题），再用 WMI 补全后台进程
CollectProcs() {
    items := []
    seen := Map()

    try {
        for hwnd in WinGetList() {
            try {
                if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int")
                    continue
                title := WinGetTitle("ahk_id " . hwnd)
                if (title = "")
                    continue
                pid := WinGetPID("ahk_id " . hwnd)
                name := StrLower(ProcessGetName(pid))
            } catch {
                continue
            }
            if (name = "" || seen.Has(name))
                continue
            seen[name] := true
            items.Push({ name: name, title: title, win: 1 })
        }
    }

    try {
        wmi := ComObjGet("winmgmts:\\.\root\cimv2")
        for p in wmi.ExecQuery("SELECT Name FROM Win32_Process") {
            n := StrLower(p.Name)
            if (n = "" || seen.Has(n))
                continue
            seen[n] := true
            items.Push({ name: n, title: "", win: 0 })
        }
    }

    if (items.Length > 1)
        QSortProcs(items, 1, items.Length)
    return items
}

; 有窗口的排前面，同类按名字
ProcLess(a, b) {
    if (a.win != b.win)
        return a.win > b.win
    return StrCompare(a.name, b.name) < 0
}

QSortProcs(arr, lo, hi) {
    if (lo >= hi)
        return
    i := lo
    j := hi
    pivot := arr[(lo + hi) // 2]
    while (i <= j) {
        while (ProcLess(arr[i], pivot))
            i++
        while (ProcLess(pivot, arr[j]))
            j--
        if (i <= j) {
            tmp := arr[i]
            arr[i] := arr[j]
            arr[j] := tmp
            i++
            j--
        }
    }
    if (lo < j)
        QSortProcs(arr, lo, j)
    if (i < hi)
        QSortProcs(arr, i, hi)
}

ShowProcessPicker() {
    static pg := ""

    global APP_NAME, Targets, SettingsLb

    if IsObject(pg) {
        try {
            pg.Show()
            WinActivate("ahk_id " . pg.Hwnd)
            return
        } catch {
            pg := ""
        }
    }

    state := { items: CollectProcs(), view: [], cur: GetForegroundExe() }

    p := Gui("+Resize +MinSize620x580", APP_NAME . " - 选择进程")
    p.SetFont("s10", "Microsoft YaHei UI")
    p.MarginX := 12
    p.MarginY := 10

    edQ := p.Add("Edit", "x12 y10 w320 h26")
    cbAll := p.Add("CheckBox", "x344 y14 w250", "显示无窗口的后台进程")
    lb := p.Add("ListBox", "x12 y44 w576 r18")

    btnRe  := p.Add("Button", "x12 y456 w90 h30", "刷新")
    p.Add("Text", "x120 y462 w260 cGray", "选中后点添加，双击直接加入")
    btnOK  := p.Add("Button", "x386 y456 w90 h30 Default", "添加")
    btnCan := p.Add("Button", "x484 y456 w104 h30", "取消")

    Fill() {
        lb.Delete()
        state.view := []
        q := StrLower(Trim(edQ.Value))
        all := cbAll.Value
        for it in state.items {
            if (!all && !it.win)
                continue
            if (q != "" && !InStr(StrLower(it.name), q) && !InStr(StrLower(it.title), q))
                continue
            line := it.name
            if (it.title != "")
                line .= "    " . SubStr(it.title, 1, 60)
            lb.Add([line])
            state.view.Push(it.name)
        }
        ; 默认定位到当前前台进程
        if (state.cur != "") {
            for i, n in state.view {
                if (n = state.cur) {
                    lb.Choose(i)
                    break
                }
            }
        }
    }

    DoRefresh(*) {
        state.items := CollectProcs()
        Fill()
    }

    Confirm(*) {
        global Targets, SettingsLb, APP_NAME
        idx := lb.Value
        if (idx < 1 || idx > state.view.Length) {
            MsgBox("先在列表里选中一个进程。", APP_NAME, "Icon!")
            return
        }
        n := state.view[idx]
        if HasTarget(Targets, n) {
            MsgBox("已在列表里: " . n, APP_NAME, "Icon!")
            return
        }
        Targets.Push(n)
        ; 同步设置窗口的列表
        if IsObject(SettingsLb) {
            SettingsLb.Delete()
            if (Targets.Length)
                SettingsLb.Add(Targets)
        }
        TrayTip("已添加: " . n, APP_NAME)
        p.Destroy()
    }

    edQ.OnEvent("Change", (*) => Fill())
    cbAll.OnEvent("Click", (*) => Fill())
    btnRe.OnEvent("Click", DoRefresh)
    btnOK.OnEvent("Click", Confirm)
    btnCan.OnEvent("Click", (*) => p.Destroy())
    lb.OnEvent("DoubleClick", (*) => Confirm())
    p.OnEvent("Close", (*) => p.Destroy())
    p.OnEvent("Escape", (*) => p.Destroy())

    Fill()
    p.Show()
    pg := p
}

; ---------------------------------------------------------------------------
;  原理与安全说明
; ---------------------------------------------------------------------------
AboutText() {
    return "GameIME 只做三件事：`n`n"
        . "1. 监听前台窗口切换`n"
        . "   用 SetWinEventHook(EVENT_SYSTEM_FOREGROUND) 接收系统的窗口切换通知。`n"
        . "   系统主动推事件，不是轮询，也没有 hook 任何系统 API。`n`n"
        . "2. 读前台窗口属于哪个 exe`n"
        . "   用 Windows 公开接口取窗口的进程名，和你设置里的游戏列表比对。`n"
        . "   只取进程文件名，不读进程内存，不碰游戏数据。`n`n"
        . "3. 命中时发一条输入法切换消息`n"
        . "   向该窗口 PostMessage(WM_INPUTLANGCHANGEREQUEST, HKL)，`n"
        . "   效果等同于你按 Win+空格 切换到英文输入法。`n`n`n"
        . "它不做什么：`n`n"
        . "  × 不注入 DLL、不创建远程线程、不加载模块到游戏`n"
        . "  × 不读写游戏内存，不扫描特征，不改血量 / 坐标 / 背包`n"
        . "  × 不安装驱动，不 hook API，不劫持系统调用`n"
        . "  × 不修改游戏文件、存档、配置`n"
        . "  × 不模拟按键，不向游戏 SendInput`n"
        . "  × 不截屏、不读剪贴板、不联网上传`n`n`n"
        . "为什么反作弊不会把它当成作弊：`n`n"
        . "反作弊主要盯「进入游戏进程内部」和「篡改游戏状态」——`n"
        . "注入、内存写入、调试器附加、驱动、异常线程。`n`n"
        . "GameIME 全程待在游戏进程之外，唯一与游戏窗口的交互是发一条`n"
        . "输入法切换消息。这是 Windows 输入法框架的标准消息，任何输入法、`n"
        . "任何程序都能发，和你手动切输入法没有区别。`n"
        . "它不改变游戏内存，不改变游戏逻辑，也不提供任何游戏内优势。`n`n`n"
        . "日志和配置里有什么：`n`n"
        . "  GameIME.ini    你的游戏列表、输入法选择、功能开关`n"
        . "  game_ime.log   窗口切换的时间和进程名`n`n"
        . "不记录按键、不记录画面、不上传任何数据。`n`n`n"
        . "源码可审计：`n`n"
        . "GameIME 是纯 AutoHotkey v2 脚本（GameIME.ahk），没有编译过的`n"
        . "二进制载荷。可以逐行读，也可以直接用 tools\AutoHotkey64.exe`n"
        . "运行 GameIME.ahk，行为和 exe 完全一致。`n`n"
        . "仍有顾虑的话，建议先在单机模式或小号上观察一段时间再用于正式账号。"
}

ShowAbout() {
    global APP_NAME
    static ag := ""

    if IsObject(ag) {
        try {
            ag.Show()
            return
        } catch {
            ag := ""
        }
    }

    g := Gui("+Resize +MinSize620x540", APP_NAME . " - 原理与安全说明")
    g.SetFont("s10", "Microsoft YaHei UI")
    g.MarginX := 12
    g.MarginY := 12

    ed := g.Add("Edit", "x12 y12 w640 h470 ReadOnly Multi VScroll", AboutText())
    btn := g.Add("Button", "x12 y494 w100 h30 Default", "关闭")
    btn.OnEvent("Click", (*) => g.Hide())
    g.OnEvent("Close", (*) => g.Hide())
    g.OnEvent("Escape", (*) => g.Hide())

    g.Show()
    ag := g
}

RefreshSettingsList() {
    global SettingsGui, SettingsLb, Targets
    if !IsObject(SettingsGui)
        return
    try {
        SettingsLb.Delete()
        if (Targets.Length)
            SettingsLb.Add(Targets)
    }
}

; ---------------------------------------------------------------------------
;  开机自启
; ---------------------------------------------------------------------------
SetAutoStart(enable) {
    global APP_NAME
    key := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
    if enable {
        cmd := (A_IsCompiled ? '"' . A_ScriptFullPath . '"' : '"' . A_AhkPath . '" "' . A_ScriptFullPath . '"')
        try RegWrite(cmd, "REG_SZ", key, APP_NAME)
    } else {
        try RegDelete(key, APP_NAME)
    }
}

IsAutoStart() {
    global APP_NAME
    try
        return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Run", APP_NAME) != ""
    catch
        return false
}

; ---------------------------------------------------------------------------
;  日志 / 退出
; ---------------------------------------------------------------------------
WriteLog(s) {
    global LogEnabled, LogFile
    if !LogEnabled
        return
    try FileAppend(A_Now . "  " . s . "`n", LogFile, "UTF-8-RAW")
}

OnAppExit(Reason, Code) {
    global RestoreExit, HklCN
    UninstallHook()
    if RestoreExit {
        hwnd := WinExist("A")
        if (hwnd && HklCN)
            ApplyHkl(hwnd, HklCN)
    }
    WriteLog("=== 退出 (" . Reason . ") ===")
    return 0
}
