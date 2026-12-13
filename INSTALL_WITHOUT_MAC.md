# Як встановити на iPhone без Mac

Mac замінює безкоштовний хмарний комп'ютер GitHub: він збирає застосунок, а ви встановлюєте готовий файл із Windows.

Потрібні: iPhone з iOS 17 або новішою, кабель USB, обліковий запис GitHub і Apple ID.

## Крок 1. Викласти проєкт на GitHub

1. Створіть обліковий запис на [github.com](https://github.com).
2. Встановіть [GitHub Desktop](https://desktop.github.com) і увійдіть.
3. **File → Add local repository** → виберіть папку проєкту → погодьтеся на **create a repository** → **Create repository**.
4. Натисніть **Publish repository**.
   - *Public*: збірка на стандартних раннерах безкоштовна, але код бачать усі. Ключів і паролів у коді немає.
   - *Private* (галочка **Keep this code private**): хвилини macOS швидко витрачають безкоштовну квоту.

Щоб ваша пошта не потрапила в історію комітів, у налаштуваннях GitHub увімкніть *Keep my email addresses private*.

## Крок 2. Дочекатися збірки

1. На сторінці репозиторію відкрийте вкладку **Actions** → **iOS build**. Збірка стартує сама.
2. **Перша спроба може завершитися червоним хрестиком**, бо код ще не компілювали.
   Відкрийте крок із помилкою, скопіюйте рядки зі словом `error:` і надішліть їх Claude.
   Після виправлення в GitHub Desktop натисніть **Commit to main** → **Push origin**.
3. Коли збірка пройде, внизу сторінки запуску в розділі **Artifacts** завантажте `LiveDolmetscherUA-ipa`
   і розпакуйте ZIP. Усередині буде `LiveDolmetscherUA-unsigned.ipa`.

Якщо червоним став лише крок *Unit tests*, IPA все одно вже готовий.

## Крок 3А. Безкоштовне встановлення (Sideloadly)

1. Встановіть iTunes та iCloud **із сайту Apple**, не з Microsoft Store (версії з Store видаліть).
2. Завантажте Sideloadly **тільки** з [sideloadly.io](https://sideloadly.io).
3. Під'єднайте iPhone кабелем і натисніть на ньому «Довіряти».
4. Перетягніть `.ipa` у Sideloadly, введіть свій Apple ID і натисніть **Start**.
   Це сторонній інструмент, якому ви передаєте дані входу. Надійніше завести окремий Apple ID.
5. На iPhone:
   - *Параметри → Приватність і безпека → Режим розробника* → увімкніть і перезавантажте телефон.
   - *Параметри → Загальні → VPN і керування пристроєм* → довірте своєму Apple ID.

Обмеження безкоштовного Apple ID:
- підпис діє **7 днів**, потім застосунок треба встановити знову (або ввімкнути автооновлення в Sideloadly);
- одночасно не більше 3 таких застосунків.

Роботу Sideloadly з iOS 27 я не перевіряв.

## Крок 3Б. TestFlight (платно, близько 99 USD на рік)

Без перевстановлення щотижня: збірка діє 90 днів і встановлюється через застосунок TestFlight.

1. Оформіть участь в [Apple Developer Program](https://developer.apple.com/programs/).
2. На [developer.apple.com](https://developer.apple.com/account) запишіть **Team ID** і в *Identifiers*
   зареєструйте унікальний Bundle ID, наприклад `ua.вашеім'я.dolmetscher` (латиницею).
3. В [App Store Connect](https://appstoreconnect.apple.com): **Apps → +** → створіть застосунок із цим Bundle ID.
4. Там же: **Users and Access → Integrations → App Store Connect API** → створіть ключ із роллю **Admin**.
   Завантажте файл `.p8` (це можна зробити лише один раз).
5. У репозиторії GitHub: **Settings → Secrets and variables → Actions → New repository secret**, чотири секрети:

   | Назва | Значення |
   |---|---|
   | `ASC_KEY_ID` | Key ID ключа |
   | `ASC_ISSUER_ID` | Issuer ID над списком ключів |
   | `ASC_KEY_P8` | весь текст файлу `.p8` |
   | `APPLE_TEAM_ID` | Team ID |

   Вводьте їх лише на GitHub. Не надсилайте нікому, зокрема в чат.
6. **Actions → TestFlight → Run workflow** → вкажіть свій Bundle ID.
7. В App Store Connect на вкладці **TestFlight** додайте себе внутрішнім тестувальником
   і встановіть на iPhone застосунок TestFlight.

Якщо Apple повідомить про ліміт сертифікатів, видаліть старі сертифікати *Created via API* на developer.apple.com.
