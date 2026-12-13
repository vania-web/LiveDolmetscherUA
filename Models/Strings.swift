import Foundation

/// All user-visible text of the app, in Ukrainian.
enum Strings {
    // MARK: Tabs
    static let tabTranslate = "Переклад"
    static let tabHistory = "Історія"
    static let tabSettings = "Налаштування"

    // MARK: Typed reply and big text
    static let typedTitle = "Відповідь текстом"
    static let typedPlaceholder = "Напишіть українською"
    static let translateAction = "Перекласти"
    static let speakAloud = "Озвучити"
    static let showBig = "Показати великим"

    // MARK: Letters
    static let tabLetter = "Лист"
    static let letterLanguage = "Мова листа"
    static let scanLetter = "Сфотографувати лист"
    static let choosePhoto = "Вибрати з Фото"
    static let letterFooter = "Лист читається й перекладається на iPhone, знімки не зберігаються. Потрібні мовні пакети з «Налаштувань». Дати, суми й терміни звіряйте з оригіналом."
    static let letterWorking = "Читаю й перекладаю…"
    static let letterNoText = "Не вдалося прочитати текст. Сфотографуйте ближче, рівно й при доброму світлі."
    static let clearLetter = "Очистити"

    // MARK: AirPods status
    static let airPodsConnected = "AirPods підключено"
    static let headphonesConnected = "Навушники підключено"
    static let connectAirPods = "Підключіть AirPods до iPhone"
    static let routePhoneMic = "Мікрофон: iPhone"
    static let routeHeadsetMic = "Мікрофон: AirPods"
    static let phoneSpeaker = "Динамік iPhone"

    // MARK: Main screen
    static let listen = "Слухати / Перекладати"
    static let stop = "Зупинити"
    static let resume = "Продовжити"
    static let languageSection = "Мова співрозмовника"
    static func languageName(_ language: SourceLanguage) -> String {
        language == .german ? "Німецька" : "Англійська"
    }
    static func replyHold(_ language: SourceLanguage) -> String {
        language == .german ? "Відповісти німецькою" : "Відповісти англійською"
    }
    static let replyHint = "Утримуйте й говоріть українською"
    static let replyRecording = "Говоріть… відпустіть, щоб перекласти"
    static func replyProcessing(_ language: SourceLanguage) -> String {
        language == .german ? "Перекладаю німецькою…" : "Перекладаю англійською…"
    }
    static let replyNeedsSession = "Спершу натисніть «Слухати»"
    static let emptyTranscript = "Покладіть iPhone ближче до співрозмовника, вдягніть AirPods і натисніть кнопку нижче."
    static let statusIdle = "Готово"
    static let statusConnecting = "З'єднання…"
    static func statusListening(_ language: SourceLanguage) -> String {
        language == .german ? "Слухаю німецьку" : "Слухаю англійську"
    }
    static let statusPaused = "Пауза. Натисніть на ніжку AirPods, щоб продовжити"
    static let statusReconnecting = "Відновлюю зв'язок…"
    static let statusInterrupted = "Пауза: аудіо зайняте іншим застосунком"
    static let stemTip = "Натискання на ніжку AirPods ставить переклад на паузу"
    static let speakerWarning = "Навушники не підключені. Щоб уникнути відлуння, мікрофон вимикається, поки звучить переклад."
    static let switchedToOffline = "Немає зв'язку з сервером. Перемкнуто на офлайн-переклад."

    // MARK: Lock screen
    static let nowPlayingListening = "Перекладаю розмову"
    static let nowPlayingPaused = "Переклад на паузі"

    // MARK: Common
    static let done = "Готово"
    static let cancel = "Скасувати"
    static let ok = "Гаразд"
    static let copy = "Копіювати"
    static let share = "Поділитися"
    static let delete = "Видалити"
    static let openSettings = "Відкрити Налаштування"

    // MARK: Settings
    static let engineSection = "Двигун перекладу"
    static let engineRealtime = "AI Realtime (OpenAI)"
    static let engineOffline = "Офлайн (на пристрої)"
    static let engineFooter = "У режимі AI Realtime звук надсилається на сервери OpenAI. Офлайн-переклад потребує iOS 18 та завантажених мовних пакетів. Вашу українську відповідь iPhone може розпізнавати на серверах Apple."
    static let packagesSection = "Мовні пакети"
    static let packagesFooter = "Переклад виконується на iPhone, для цього один раз завантажте мовні пакети (окремо для кожної мови співрозмовника). Якщо потрібно, iPhone розпізнає мовлення, зокрема вашу українську відповідь, на серверах Apple."
    static let autoFallback = "Переходити в офлайн без зв'язку"
    static let prepareOffline = "Завантажити мовні пакети"
    static let preparingOffline = "Завантаження пакетів…"
    static let offlineReady = "Мовні пакети готові"
    static let apiKeySection = "Ключ OpenAI API"
    static let apiKeyPlaceholder = "Вставте ключ (sk-…)"
    static let apiKeySaved = "Ключ збережено у Keychain"
    static let saveKey = "Зберегти ключ"
    static let removeKey = "Видалити ключ"
    static let testConnection = "Перевірити з'єднання"
    static let testOK = "З'єднання працює"
    static let modelName = "Модель"
    static let autoStartSection = "AirPods"
    static let autoStart = "Автостарт при підключенні AirPods"
    static let autoStartFooter = """
    Працює, поки застосунок відкритий. Щоб відкривати його автоматично: застосунок «Команди» → Автоматизація → \
    Bluetooth → ваші AirPods → дія «Почати синхронний переклад».
    """
    static let micSection = "Мікрофон"
    static let micTable = "Мікрофон iPhone + звук у AirPods"
    static let micPocket = "Мікрофон і звук через AirPods"
    static let micFooter = "Мікрофон iPhone дає найкращу якість: спрямуйте телефон на співрозмовника. Мікрофон AirPods зручний, коли телефон глибоко в кишені."
    static let speed = "Швидкість українського голосу"
    static let contextSection = "Тема розмови"
    static let restartNote = "Зміни застосуються після перезапуску перекладу."

    // MARK: History
    static let search = "Пошук"
    static let noHistory = "Тут з'являться збережені розмови"
    static let deleteAll = "Видалити все"

    // MARK: Onboarding
    static let onboardingTitle = "Синхронний переклад у вухо"
    static let tips: [(icon: String, title: String, text: String)] = [
        ("airpodspro", "Вдягніть AirPods", "Переклад звучить лише у ваших навушниках."),
        ("iphone.radiowaves.left.and.right", "Спрямуйте iPhone", "Покладіть телефон на стіл ближче до співрозмовника."),
        ("mic.badge.plus", "Відповідайте голосом", "Утримуйте кнопку відповіді, і iPhone вимовить переклад уголос."),
        ("lock.shield", "Поважайте приватність",
         "Попередьте співрозмовника, що розмову перекладає застосунок."
            + (AppFeatures.cloudTranslation ? " В онлайн-режимі звук обробляє OpenAI." : ""))
    ]
    static let start = "Почати"

    // MARK: Errors
    static let errorTitle = "Щось пішло не так"
    static let micDeniedTitle = "Немає доступу до мікрофона"
    static let micDeniedText = "Увімкніть «Мікрофон» для застосунку в Налаштуваннях iPhone."
    static let speechDeniedTitle = "Немає доступу до розпізнавання мовлення"
    static let speechDeniedText = "Для офлайн-режиму увімкніть «Розпізнавання мовлення» в Налаштуваннях."
    static let errorAudio = "Не вдалося запустити аудіо"

    static func contextName(_ hint: ContextHint) -> String {
        switch hint {
        case .general: return "Побут"
        case .medical: return "Лікар / Лікарня"
        case .official: return "Jobcenter / Документи"
        }
    }

    static func message(for error: InterpreterError) -> String {
        switch error {
        case .missingAPIKey: return "Додайте ключ OpenAI API в Налаштуваннях."
        case .invalidAPIKey: return "OpenAI відхилив ключ API. Перевірте його в Налаштуваннях."
        case .modelUnavailable: return "Модель недоступна для вашого ключа. Змініть назву моделі в Налаштуваннях."
        case .quotaExceeded: return "Вичерпано ліміт або кошти на рахунку OpenAI."
        case .network: return "Немає зв'язку з сервером."
        case .server(let detail): return "Помилка сервера перекладу: \(detail)"
        case .recognizerUnavailable: return "Розпізнавання мовлення зараз недоступне."
        case .translationUnavailableOnThisOS:
            return "Офлайн-переклад потребує iOS 18. Зараз показується лише німецький текст."
        case .translationFailed:
            return "Не вдалося перекласти. Завантажте мовні пакети в Налаштуваннях (потрібен інтернет один раз)."
        case .missingVoice:
            return "Голос не знайдено. Додайте його: Параметри → Доступність → Читання й озвучення → Голоси."
        case .emptyReply: return "Не почув відповіді. Утримуйте кнопку, поки говорите."
        case .replyTooShort: return "Запис надто короткий. Утримуйте кнопку, поки говорите."
        case .replySilent: return "Мікрофон не почув голосу. Говоріть голосніше й ближче до мікрофона."
        case .replyNotRecognized(let detail):
            return """
            Не вдалося розпізнати українську (\(detail)). Перевірте інтернет і ввімкніть: \
            Параметри → Загальні → Клавіатура → Диктування.
            """
        }
    }
}
