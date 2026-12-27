# Карта проекта для переноса на Windows

Текущая сборка использует macOS. При переносе можно сохранить поведение и форматы данных, заменив системные компоненты. В репозитории нет готовой сборки для Windows.

## Что переиспользовать

- В [Types.swift](../Sources/Sufler/Models/Types.swift) описаны настройки, подборки и история. Идентификаторы объектов — UUID. Swift JSONEncoder по умолчанию хранит Date как секунды с 1 января 2001 года UTC. Поле origin у подсказки появилось в 2.0, у старых записей оно отсутствует.
- [Conversation](../Sources/Sufler/Services/Conversation.swift), [ReplyContext](../Sources/Sufler/Services/ReplyContext.swift) и [MaterialIndex](../Sources/Sufler/Services/MaterialIndex.swift) отвечают за отбор реплик, локальный поиск и формат ответа. Маркер [skip] пропускает реплику. Для обычного ответа используется один запрос с данными беседы.
- [CallInput](../Sources/Sufler/Models/CallInput.swift) и [ScreenMemory](../Sources/Sufler/Services/ScreenMemory.swift) отделяют вопрос с экрана от речи. Передавайте в этот слой распознанные строки с сохранённой нумерацией. Изображения не входят в Meeting.
- [SessionStore](../Sources/Sufler/Stores/SessionStore.swift) связывает источники реплик и управляет паузой, очередью, историей и лентой. [ReadingFeed](../Sources/Sufler/Models/ReadingFeed.swift) отделяет скорость чтения от скорости генерации.

## Что зависит от платформы

| Подсистема | Точка входа на Mac | Что требуется от реализации |
|---|---|---|
| Аудио | AudioInput, SpeechEngine, EchoCanceller | Раздельный захват вывода и микрофона, временные отметки, моно 16 кГц, эхоподавление перед TinyASR |
| Пауза | PlaybackMemory, SpeechEngine | Остановить распознавание обоих каналов. До 128 000 последних отсчётов вывода в памяти. Восстановление только по явной команде. Сбрасывать хвосты декодеров |
| Изображение | ScreenInput, SlideReader | Явный выбор одного окна, обрезка до OCR и кодирования, хранение только актуального кадра в очереди. При потере окна отключить источник |
| Подписка | CodexClient | Запуск локального Codex app-server через stdio. Проверка типа входа, временная рабочая папка, ограничение доступа дочернего процесса к файлам. sandbox-exec доступен только на macOS |
| Панель | Overlay | Плавающее окно без смены фокуса. Клики, ручная прокрутка, перетаскивание и пауза должны работать поверх звонка |

Начните с тестов [ScreenLogicTests](../Tests/SuflerTests/ScreenLogicTests.swift), [PauseTests](../Tests/SuflerTests/PauseTests.swift) и [FollowUpTests](../Tests/SuflerTests/FollowUpTests.swift). Синтетические данные для звуковых сценариев описаны в [README](../README.md#сборка-из-кода). Не кладите в форк реальные разговоры, снимки экрана, ключи и данные входа.
