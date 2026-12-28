# Участие в разработке Суфлёра

[English](CONTRIBUTING.md) · **Русский** · [Главная](README.ru.md)

## С чего начать

Для Mac с Apple Silicon следуйте [инструкции по сборке](README.ru.md#сборка-из-кода). Для Windows есть [карта компонентов](Docs/porting.ru.md).

В сообщении об ошибке укажите версии приложения и macOS, важные настройки, простой пример, ожидаемое и фактическое поведение. Используйте вымышленные диалоги и документы. Удалите из журналов и снимков имена, ссылки на звонки, данные аккаунта и токены.

В описании изменений расскажите, что исправили, как проверили и какие тесты не удалось выполнить. Обновляйте английскую и русскую документацию вместе. Интерфейс, примеры речи и языковые тесты остаются на русском.

## Проверка изменений

После `./script/prepare.sh` выполните `swift test`. Для проверки команд и пауз используйте `swift test --filter 'ReadingCueTests|PauseTests|ScreenLogicTests'`. [Сравнение поиска по вики](README.ru.md#проверка-вики-и-сравнение-скорости) запускается отдельно. Первый шаг использует квоту, второй работает локально.

Обычный набор тестов не отправляет запросов. Для проверки ограничений дочернего процесса на временных файлах задайте `SUFLER_SANDBOX_TEST=1`. Проверки через Codex используют квоту ChatGPT. Для включения установите `SUFLER_LIVE_TEST=1`. Для теста двух каналов задайте `SUFLER_SAMPLE_DIR` с файлами user.aiff и sample.aiff. Для проверки эха и одновременной речи задайте `SUFLER_ECHO_DIR` с файлами remote.aiff и local.aiff. Следующие команды готовят записи для всех сценариев на macOS с русским голосом Milena. Запускайте команды из корня проекта после подготовки зависимостей.

```bash
mkdir -p .build/voices
say -v Milena -o .build/voices/user.aiff 'Я уже отправил коллегам план обучения. Мы можем начать в понедельник.'
say -v Milena -o .build/voices/sample.aiff 'Подскажите, сколько времени занимает внедрение системы и что входит в стоимость?'
say -v Milena -o .build/voices/remote.aiff 'Тест звука. Сколько времени займёт подключение команды?'
say -v Milena -r 195 -o .build/voices/local.aiff 'Я отправил договор в пятницу.'
say -v Milena -o .build/voices/request.aiff 'Прям по порядку назовите.'
say -v Milena -o .build/voices/correction.aiff 'А по порядку, и вы пропустили какую-то.'
say -v Milena -r 165 -o .build/voices/read.aiff 'Так, вопрос. В чём заключается категорический императив Канта?'
say -v Milena -r 175 -o .build/voices/recover.aiff 'Сколько дней займёт внедрение нашей системы?'
say -v Milena -r 170 -o .build/voices/paused.aiff 'Кто сегодня хочет выпить кофе?'
say -v Milena -r 165 -o .build/voices/ending.aiff 'Как называется столица Италии?'
say -v Milena -o .build/voices/intro.aiff 'Так, я зачитываю вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/preface.aiff 'Что ж, зачитываю вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/insert.aiff 'Зачитываю наш вопрос. Как называется столица Италии?'
say -v Milena -o .build/voices/custom.aiff 'Ну, я читаю наше задание. Как называется столица Италии?'
say -v Milena -o .build/voices/negative.aiff 'Я не зачитываю вопрос, я только его обсуждаю.'
SUFLER_TRIGGER_DIR="$PWD/.build/voices" SUFLER_SPEECH_FIXTURE="$PWD/.build/voices/ending.aiff" SUFLER_CUE_DIR="$PWD/.build/voices" SUFLER_SAMPLE_DIR="$PWD/.build/voices" SUFLER_ECHO_DIR="$PWD/.build/voices" SUFLER_FOLLOWUP_AUDIO="$PWD/.build/voices" swift test
```

### Проверка сервисов ИИ

`swift test --filter PlanTests` запускает временные клиенты на тестовых данных. Проверяются протокол Copilot, два варианта потокового JSON, три канала запросов, авторизация, отмена, квоты и сохранение профилей. Для имитации используется `/usr/bin/python3` из инструментов Xcode. Реальные учётные данные не нужны.

Для дополнительного теста подготовьте отдельную папку вне «Документов», рабочего стола и «Загрузок» с официальными файлами `agy`, `copilot`, `claude` и пустой подпапкой `home/`. Укажите путь в `SUFLER_UNSIGNED_CLI_DIR`. Этот тест проверяет отказ при отсутствии входа. Проверки с настоящими подписками учитывайте отдельно. Не добавляйте в Git журналы, токены и данные клиентов.

Тесты `BrowserLoginTests` имитируют ответы клиентов, проверяют отмену и сохранение выбранного сервиса. Для проверки реальной загрузки всех пяти подписанных пакетов во временную папку запустите `SUFLER_FETCH_TEST=1 swift test --filter BrowserLoginTests.testPinnedDownloads` (около 770 МБ). Для отдельной проверки подписей и запуска укажите в `SUFLER_INSTALL_FIXTURES` папку с архивами `codex.tar.gz`, `agy.tar.gz`, `copilot-cli.tar.gz`, `claude.tar.gz` и `ollama.tar.gz` из `SubscriptionClient.release`. Этот тест останавливается до открытия браузера. Для `SUFLER_LIVE_SWITCH=1` нужен действующий вход через ChatGPT. Будет отправлен один тестовый вопрос.

`swift test --filter ProviderTests` проверяет форматы запросов и ответов без сети. Для настоящего ответа запустите на Mac модель с поддержкой русского языка и укажите её точное имя из списка сервера. Эти проверки принимают только адреса на 127.0.0.1 без ключа.

```bash
SUFLER_LOCAL_API=http://127.0.0.1:11434/v1 SUFLER_LOCAL_MODEL=qwen3:4b-instruct swift test --filter ProviderLiveTests.testLocal
```

С теми же двумя переменными добавьте `SUFLER_STREAM_TEST=1` и `SUFLER_SAMPLE_DIR="$PWD/.build/voices"` для проверки `swift test --filter 'SoundTests.testSimulatedCall|ScreenStreamTests.testNativeStream'` на записях выше. Флаг `SUFLER_LLAMA_FORMATS=1` включает проверку запросов Chat Completions и Messages с помощью llama.cpp. Запросы уходят только на локальный сервер. Для проверки создания, обновления и удаления временного тестового ключа выполните `SUFLER_KEYCHAIN_TEST=1 swift test --filter ProviderLiveTests.testKeychainLifecycle`.

В `ProviderLiveTests` флаг `SUFLER_REDIRECT_TEST=1` проверяет блокировку перенаправлений на временном локальном сервере с вымышленным ключом. Флаг `SUFLER_CATALOG_TEST=1` загружает открытый каталог OpenRouter без ключа.

### Проверка подписки

`SUFLER_LIVE_SWITCH=1 swift test --filter ProviderLiveTests.testSwitchBackToSubscription` запрашивает один ответ после возврата к ChatGPT.

После `./script/prepare.sh` можно запустить `./script/benchmark-voice.sh` на свободном Mac. Тест использует голос Milena и квоту ChatGPT в режиме Fast. Во временном сеансе он воспроизводит девять синтетических вопросов в реальном времени и проверяет каждый ответ. Время считается от последнего отсчёта с амплитудой выше 0,01 до первого текста модели. Предпросмотр цитаты и отрисовка текста в окне не учитываются.

Команда `SUFLER_LIVE_FOLLOWUP=1 swift test --filter FollowUpTests.testLiveFollowUp` запускает отдельную проверку с моделью на учебном диалоге. Она проверяет два уточнения, пропуск нейтрального сообщения и смену темы. Использует квоту подписки, до четырёх запросов. Модель можно выбрать через `SUFLER_TEST_MODEL`.

Переменная `SUFLER_REALTIME=1` включает подачу тестовых записей в темпе беседы и проверку определения вопроса до конца потока. `SUFLER_SNAPSHOTS=1` добавляет проверку в графической сессии macOS. На короткое время откроется тестовая панель, снимки только тестовых окон будут в `.build/`.

Для проверки видеопотока запустите `SUFLER_STREAM_TEST=1 swift test --filter 'ScreenStreamTests|LiveBoardTests'` в графическом сеансе. Тесты работают только со специально созданными окнами текущего процесса. Проверяются пустой кадр, набор текста, движение видеоплитки, список, исчезновение и возврат заданий, замена одной цифры и пауза. Для проверки с моделью можно добавить `SUFLER_LIVE_STREAM=1`. При этом отправляются искусственные задания и используется квота. Проверка `LiveBoardTests` сопоставляет отдельные ответы по слайду, материалам и речи. С `SUFLER_SPEECH_FIXTURE` голосовое событие берётся из тестовой записи. Переменные `SUFLER_LIVE_CHART=1` и `SUFLER_LIVE_CUES=1` включают отдельные платные по квоте тесты GuidanceTests с искусственной диаграммой и учебным диалогом. В проверку `SUFLER_LIVE_CUES=1` также входят смена темы и короткое уточнение после возврата звука.


Для проверки только новых триггеров по подготовленным записям выполните `SUFLER_TRIGGER_DIR="$PWD/.build/voices" swift test --filter ReadingCueTests.testSpokenCues`. Флаг `SUFLER_LIVE_CUES=1` дополнительно проверяет настоящий ответ модели после вашей фразы и расходует квоту ChatGPT.

## Публикация стабильной версии

Увеличьте версию и номер сборки в `Resources/Info.plist` и обновите резервное значение в `Types.swift`. Номер сборки должен строго возрастать. После тестов и сборки поместите проверенный `Sufler-X.Y.Z.dmg` и файл контрольной суммы в отдельную папку. Скачайте [инструменты Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz). Перед распаковкой сверьте SHA-256 архива с `d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98`.

```bash
export SPARKLE_TOOLS="/absolute/path/to/Sparkle-2.11.1/bin"
./script/sign-update.sh /absolute/path/to/release-directory
```

Скрипт монтирует DMG только для чтения, сверяет подпись приложения и данные сборки, затем подписывает образ и ленту ключом Суфлёра из Связки ключей на Mac. Храните защищённую резервную копию этого ключа вне репозитория. Сохраните исходный ключ для будущих версий. Для своего форка используйте отдельный ключ, идентификатор приложения и адреса релизов.

Выложите `appcast.xml`, исходный DMG и файл SHA-256 **вместе** в последнем стабильном релизе GitHub. Сверьте файл по адресу `https://github.com/vvvivaldy/sufler-macos/releases/latest/download/appcast.xml` с подписанным файлом побайтно. Проверьте кнопкой обновления, что последняя версия определяется правильно. После подписания файлы менять нельзя.
