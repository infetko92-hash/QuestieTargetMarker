--[[
    Questie Target Marker — локализация интерфейса
    Автовыбор языка по GetLocale() клиента
    Fallback: английский (enUS)
]]

local LOCALE = GetLocale()

local L = {}

-- ==============================
-- АНГЛИЙСКИЙ (enUS) — базовый
-- ==============================
L["enUS"] = {
    -- Заголовок панели
    TITLE           = "QTM",
    TITLE_FULL      = "Questie Target Marker",

    -- Панель управления (замок)
    LOCK_TOOLTIP    = "Lock panel",
    UNLOCK_TOOLTIP  = "Unlock panel",

    -- Кнопки панели
    CLOSE_TOOLTIP   = "Close panel",
    MINIMIZE_TOOLTIP = "Minimize to mini-panel",
    MINI_TOOLTIP    = "Expand QTM panel",
    LIST_TOGGLE_TOOLTIP = "Show finished (turn-in) targets",
    DEBUG_TOOLTIP   = "Debug log",

    -- Статусные сообщения (чат)
    CHAT_LOADED     = "QTM loaded (v%s) — LMB: next target + mark, RMB: previous target",
    CHAT_MIGRATION  = "v2: removed %d old QTM macros — saved macros are no longer needed",
    CHAT_DROPS_ON   = "Extended droppers (DropDB): ON — rebuilding panel",
    CHAT_DROPS_OFF  = "Extended droppers (DropDB): OFF (Sources only) — rebuilding panel",
    CHAT_NO_MACROS  = "Macro book not accessible",
    CHAT_PANEL_SHOWN   = "QTM panel shown",
    CHAT_PANEL_HIDDEN  = "QTM panel hidden",
    CHAT_PANEL_RESTORED = "QTM panel restored from mini-panel",

    -- Debug-панель
    DEBUG_TITLE     = "QTM Debug Log",
    DEBUG_COPY      = "Copy All",
    DEBUG_CLEAR     = "Clear",
    DEBUG_COPIED    = "Text selected — press Ctrl+C to copy",

    -- Помощь по командам
    HELP_TITLE      = "QTM %s — commands:",
    HELP_TOGGLE     = "/qtm — show/hide panel",
    HELP_DUMP       = "/qtmdump — debug info",
    HELP_DROPS      = "/qtm drops — toggle extra mob search for item objectives",

    -- Ошибки (в бою)
    ERR_LOCK_IN_COMBAT     = "Lock: cannot toggle in combat",
    ERR_CLOSE_IN_COMBAT   = "Close: cannot toggle in combat",
    ERR_MINIMIZE_IN_COMBAT = "Minimize: cannot toggle in combat",
    ERR_RESTORE_IN_COMBAT  = "Restore: cannot toggle in combat",

    -- Tooltip строки (при наведении на строку цели — необязательно)
    ROW_LMB         = "Left click: %s (%d/%d) — next target",
    ROW_RMB         = "Right click: previous target",
    -- Status / UI labels
    STATUS_NO_TARGETS = "No available targets",
    STATUS_NO_TURNIN  = "No quests ready to hand in",
    ZONE_OTHER        = "Other",
    TARGET_OF_QUEST   = "TARGET OF QUEST",
    TARGET_LABEL      = "Target",

    ROW_MORE        = " and %d more",
    DUMP_HINT       = " (LMB - next target, RMB - previous target)",

    -- Settings menu
    SETTINGS_TOOLTIP     = "QTM settings",
    SETTINGS_TITLE       = "QTM Settings",
    SETTINGS_OPACITY     = "Window opacity",
    SETTINGS_DEBUG       = "Debug",
    SETTINGS_DEBUG_OPEN  = "Open debug log",
    SETTINGS_TEXT_SCALE  = "Text scale",
    SETTINGS_WINDOW_SCALE = "Window scale",
    SETTINGS_TURNIN      = "Turn-in targets",
    SETTINGS_ZONEGROUP    = "Group by zone",
    SETTINGS_COMBATHIDE   = "Auto-hide in combat",
    SETTINGS_ZONETEXT     = "Zone text scale",
    SETTINGS_COMBAT      = "Not available in combat",
    SETTINGS_CLOSE       = "Close settings",

    -- DumpTargets debug output
    DUMP_RAW_LINES  = "--- raw tracker lines --- version ",
    DUMP_UNAVAILABLE = "TrackerLinePool unavailable",
    DUMP_VISIBLE     = "visible lines: ",
    DUMP_TARGETS     = "--- resolved targets:  ---",

}

-- ==============================
-- РУССКИЙ (ruRU)
-- ==============================
L["ruRU"] = {
    -- Заголовок панели
    TITLE           = "QTM",
    TITLE_FULL      = "Questie Target Marker",

    -- Панель управления (замок)
    LOCK_TOOLTIP    = "Закрепить панель",
    UNLOCK_TOOLTIP  = "Разблокировать панель",

    -- Кнопки панели
    CLOSE_TOOLTIP   = "Закрыть панель",
    MINIMIZE_TOOLTIP = "Свернуть в мини-панель",
    MINI_TOOLTIP    = "Развернуть панель QTM",
    LIST_TOGGLE_TOOLTIP = "Показать задания для сдачи",
    DEBUG_TOOLTIP   = "Отладочный лог",

    -- Статусные сообщения (чат)
    CHAT_LOADED     = "QTM загружен (v%s) — ЛКМ: следующая цель + метка, ПКМ: предыдущая цель",
    CHAT_MIGRATION  = "v2: удалено %d старых QTM-макросов — сохранённые макросы больше не нужны",
    CHAT_DROPS_ON   = "Расширенные дропперы (DropDB): ВКЛ — пересобираю панель",
    CHAT_DROPS_OFF  = "Расширенные дропперы (DropDB): ВЫКЛ (только Sources) — пересобираю панель",
    CHAT_NO_MACROS  = "Книга макросов недоступна",
    CHAT_PANEL_SHOWN   = "Панель QTM показана",
    CHAT_PANEL_HIDDEN  = "Панель QTM скрыта",
    CHAT_PANEL_RESTORED = "Панель QTM развёрнута из мини-панели",

    -- Debug-панель
    DEBUG_TITLE     = "QTM Отладочный Лог",
    DEBUG_COPY      = "Копировать",
    DEBUG_CLEAR     = "Очистить",
    DEBUG_COPIED    = "Текст выделен — нажмите Ctrl+C для копирования",

    -- Помощь по командам
    HELP_TITLE      = "QTM %s — команды:",
    HELP_TOGGLE     = "/qtm — показать/скрыть панель",
    HELP_DUMP       = "/qtmdump — отладочная информация",
    HELP_DROPS      = "/qtm drops — вкл/выкл доп. поиск мобов для целей-предметов",

    -- Ошибки (в бою)
    ERR_LOCK_IN_COMBAT     = "Замок: в бою — кнопка неактивна",
    ERR_CLOSE_IN_COMBAT   = "Закрыть: в бою — кнопка неактивна",
    ERR_MINIMIZE_IN_COMBAT = "Свернуть: в бою — кнопка неактивна",
    ERR_RESTORE_IN_COMBAT  = "Развернуть: в бою — кнопка неактивна",

    -- Tooltip строки (при наведении на строку цели)
    ROW_LMB         = "Левый клик: %s (%d/%d) — следующая цель",
    ROW_RMB         = "Правый клик: предыдущая цель",
    -- Status / UI labels
    STATUS_NO_TARGETS = "Нет доступных целей",
    STATUS_NO_TURNIN  = "Нет заданий для сдачи",
    ZONE_OTHER        = "Другое",
    TARGET_OF_QUEST   = "ЦЕЛЬ ЗАДАНИЯ",
    TARGET_LABEL      = "Цель",

    ROW_MORE        = " и ещё %d",
    DUMP_HINT       = " (ЛКМ — следующая цель, ПКМ — предыдущая)",

    -- Меню настроек
    SETTINGS_TOOLTIP     = "Настройки QTM",
    SETTINGS_TITLE       = "Настройки QTM",
    SETTINGS_OPACITY     = "Прозрачность окна",
    SETTINGS_DEBUG       = "Отладка",
    SETTINGS_DEBUG_OPEN  = "Открыть отладочный лог",
    SETTINGS_TEXT_SCALE  = "Масштаб текста",
    SETTINGS_WINDOW_SCALE = "Масштаб окна",
    SETTINGS_TURNIN      = "Цели сдачи заданий",
    SETTINGS_ZONEGROUP    = "Группировать по зонам",
    SETTINGS_COMBATHIDE   = "Автоскрытие в бою",
    SETTINGS_ZONETEXT     = "Масштаб текста зон",
    SETTINGS_COMBAT      = "В бою недоступно",
    SETTINGS_CLOSE       = "Закрыть настройки",

    -- DumpTargets debug output
    DUMP_RAW_LINES  = "--- raw tracker lines --- версия ",
    DUMP_UNAVAILABLE = "TrackerLinePool недоступен",
    DUMP_VISIBLE     = "видимых строк: ",
    DUMP_TARGETS     = "--- итоговые цели:  ---",

}

-- ==============================
-- Fallback для любого другого языка
-- ==============================
L["deDE"]    = L["enUS"]  -- немецкий — пока английский
L["frFR"]    = L["enUS"]  -- французский — пока английский
L["esES"]    = L["enUS"]  -- испанский — пока английский
L["esMX"]    = L["enUS"]  -- мексиканский испанский — пока английский
L["itIT"]    = L["enUS"]  -- итальянский — пока английский
L["koKR"]    = L["enUS"]  -- корейский — пока английский
L["zhCN"]    = L["enUS"]  -- китайский упрощённый — пока английский
L["zhTW"]    = L["enUS"]  -- китайский традиционный — пока английский
L["ptBR"]    = L["enUS"]  -- бразильский португальский — пока английский

-- ==============================
-- Автовыбор по GetLocale()
-- ==============================
QuestieTargetMarkerLocale = L[LOCALE] or L["enUS"]

-- Для удобного доступа в коде
QTM_L = function(key) return QuestieTargetMarkerLocale[key] or L["enUS"][key] or key end

