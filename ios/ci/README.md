# Підписаний IPA для iPhone

Workflow **iOS signed IPA** запускається вручну з `main`. Він збирає Release для iPhoneOS, перевіряє підпис і пакує `Kadr.ipa` для iPhone з iOS 26 або новішою, зареєстрованих у профілі Ad Hoc.

Workflow **iOS device build** автоматично збирає `Kadr-unsigned.ipa` для iPhoneOS після пушу в `main`. Артефакт **Kadr-iOS-Unsigned** можна використати для окремого підпису перед встановленням.

## Налаштування GitHub

У репозиторії Kadr середовище `ios-signing` вже обмежене гілкою `main`. У **Settings → Environments → ios-signing** додай такі secrets.

| GitHub Secret | Значення |
| --- | --- |
| `IOS_DISTRIBUTION_P12_BASE64` | Експортований сертифікат **Apple Distribution** разом із приватним ключем у форматі `.p12`, закодований у Base64. |
| `IOS_DISTRIBUTION_P12_PASSWORD` | Пароль експортованого `.p12`. |
| `IOS_AD_HOC_PROFILE_BASE64` | iOS Ad Hoc `.mobileprovision` у Base64. Профіль має містити відповідний сертифікат, явний App ID і зареєстровані iPhone. Bundle ID береться з профілю. |
| `IOS_IPA_PASSPHRASE` | Випадкова однорядкова парольна фраза завдовжки від 24 символів для шифрування артефакту. |

Конфігурація Apple описана в [інструкції з Ad Hoc підпису](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/). Оскільки профіль містить ідентифікатори пристроїв, GitHub отримує лише зашифрований артефакт.

## Збірка й завантаження

1. На вкладці **Actions** вибери **iOS signed IPA → Run workflow** на гілці `main`.
2. Завантаж артефакт **Kadr-iOS-Ad-Hoc** і витягни з його ZIP файл `Kadr.ipa.gpg`.
3. Розшифруй через GnuPG, ввівши парольну фразу під час запиту.

   ```bash
   gpg --output Kadr.ipa --decrypt Kadr.ipa.gpg
   ```

4. Встанови `Kadr.ipa` на зареєстрований iPhone через Xcode або Apple Configurator. За потреби ввімкни Developer Mode. [Інструкція Apple](https://developer.apple.com/documentation/xcode/distributing-your-app-to-registered-devices/)


## Стабільні версії та зберігання IPA

[Releases](https://github.com/Arsen456-sudo/Kadr/releases) призначені для версій, які перевірені на iPhone. Успішна компіляція сама по собі не означає стабільність. Журнал Actions залишається для діагностики; тестові артефакти живуть 7 днів і автоматично не стають релізами.

Після перевірки конкретної збірки запусти **Publish stable iOS release** із її `run_id` та підтвердженням перевірки на iPhone. Workflow використовує вже зібраний артефакт, перевіряє iPhoneOS, arm64, версію та нотатки з вихідного коміту, створює чернетку з IPA й SHA-256 та публікує її лише після завантаження файлів. Наявні стабільні релізи не перезаписуються. IPA залишається без підпису.

Після завантаження ZIP артефакту замінюй локальний IPA через скрипт (Python 3.11+):

```powershell
python ios/ci/manage_ipa.py install --artifact C:/Kadr/ios/build/ipa/Kadr-iOS-0.7.4.zip --commit COMMIT_SHA --sha256 ARTIFACT_SHA256
```

Скрипт перевіряє SHA-256 ZIP, цілісність IPA, bundle ID, версію й arm64. Лише після перевірки він атомарно оновлює `C:/Kadr/ios/build/ipa/Kadr-unsigned.ipa` і очищає старі копії. Залишаються найперша збірка та три найновіші різні версії; для кожної нової версії зберігається її найновіша збірка. `Kadr-unsigned.ipa` — копія найновішої для встановлення. Сторонні файли не видаляються.

Перегляд плану очищення без змін та явне застосування:

```powershell
python ios/ci/manage_ipa.py prune --directory C:/Kadr/ios/build/ipa --clean-downloads
python ios/ci/manage_ipa.py prune --directory C:/Kadr/ios/build/ipa --clean-downloads --apply
```

Перевірки зберігання: `python -m unittest discover -s ios/ci -p test_manage_ipa.py`.


## Локалізація iOS

Англійська — базова мова. `Bundle` вибирає мову за системними налаштуваннями iPhone; пункт **Мова застосунку** відкриває системні налаштування. Каталоги `ios/Sources/Localizable.xcstrings` та `InfoPlist.xcstrings` входять у застосунок і працюють офлайн. Ключі з українськими словами є стабільними ідентифікаторами, а не базовою мовою: англійські значення задані явно. Користувацькі тексти й збережені ідентифікатори інтересів не перекладаються.

Список мов і регіональних варіантів зберігається в `ios/Localization/languages.json`, контексти рядків — у `inventory.json`, узгоджені терміни — у `glossary.json`. `coverage.json` фіксує покриття та стан мовної вичитки. Переклади інших мов містять машинні чернетки з узгодженими основними термінами; повна вичитка носіями мов ще потрібна. Наявність рядка в каталозі не означає, що він пройшов таку вичитку.

Перед комітом виконай `python ios/ci/check_localization.py`: перевіряються повнота всіх мов, ключі в коді й журналі оновлень, вставлені значення, кодування та дозволи. CI додатково перевіряє пошук перекладів через Foundation і наявність скомпільованих мовних ресурсів у застосунку. Український переклад, який збігається з ключем, має залишатися українським. Для числових підстановок використовуй позиційні `%1$@`, `%2$@`; кількість позначай підписом і числом, щоб не прив'язувати текст до одного відмінка множини.

`localize_sources.py` — допоміжний AST-інструмент початкової міграції, потребує `tree-sitter` і `tree-sitter-swift`. Не запускай `apply` для звичайного редагування каталогу. `draft_localizations.py` та `build_localizations.py` використовують окремий локальний кеш моделі MADLAD-400 (Apache-2.0), CTranslate2, SentencePiece та OpenCC. Модель і бібліотеки перекладу не входять у репозиторій чи IPA. Генерація створює чернетки, які потрібно перевіряти; звичайна збірка нічого не перекладає та не завантажує модель.
