# 🎯 Questie Target Marker (QTM)

> Простой помощник для аддона [Questie](https://github.com/Questie/Questie) — один клик по цели в панели, и монстр помечен меткой прямо в игре.

<table>
  <tr>
    <td><img src="docs/main-window.png" alt="Основное окно QTM" width="357"></td>
    <td><img src="docs/settings-window.png" alt="Настройки QTM" width="371"></td>
  </tr>
</table>

---

## ✨ Что умеет

- 📋 Показывает список заданий и их целей из трекера Questie
- 🖱 **Левый клик** по строке — выбирает следующую цель и ставит метку
- 🔙 **Правый клик** — возвращает к предыдущей цели
- ✅ Выполненные задания и цели исчезают из панели автоматически

---

## 📥 Установка

[![Последний релиз](https://img.shields.io/github/v/release/infetko92-hash/QuestieTargetMarker?color=orange&label=%D0%A1%D0%BA%D0%B0%D1%87%D0%B0%D1%82%D1%8C&style=flat-square)](https://github.com/infetko92-hash/QuestieTargetMarker/releases/latest)

```bash
# 1. Скачайте архив со страницы Releases
# 2. Распакуйте папку QuestieTargetMarker в:
#    Interface\AddOns  (рядом с папкой Questie)
# 3. Перезайдите в игру или напишите /reload
```

<details>
<summary>🐛 Проблемы при установке?</summary>

Убедитесь, что путь выглядит так:
```
WoW_/_forever_/Interface/AddOns/QuestieTargetMarker/QuestieTargetMarker.lua
WoW_/_forever_/Interface/AddOns/QuestieTargetMarker/QuestieTargetMarker.toc
```
Папка `QuestieTargetMarker` должна лежать **непосредственно** в `AddOns`, а не вложенной внутрь другой папки.
</details>

---

## 🎮 Управление

| Действие | Что происходит |
|---|---|
| **Левый клик** по строке | Следующая цель выбрана и помечена |
| **Правый клик** по строке | Возврат к предыдущей цели |

### Команды

| Команда | Описание |
|---|---|
| `/qtm` | Показать / скрыть панель |
| `/qtmdump` | Отладочная информация |
| `/qtm drops` | Поиск мобов для целей-предметов |

---

## 📌 Требования

- 🔵 Клиент World of Warcraft Forever (русский язык интерфейса)
- 🔵 Установленный аддон [Questie](https://github.com/Questie/Questie)

---

## 🛠 Технические детали

- **Язык:** Lua
- **Версия QTM:** 1.1.0
- **Совместимость:** World of Warcraft Forever, русский клиент

---

## 📄 Лицензия

MIT — свободное использование и доработка.
