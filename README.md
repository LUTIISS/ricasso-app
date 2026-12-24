# Ricasso

**A folding knife for your Mac.** Sleep, volume, microphone, clipboard, load, battery and removing apps: one panel under an icon in the menu bar. Free and open source.

**[Download for Mac](https://github.com/LUTIISS/ricasso-app/releases/latest/download/Ricasso.zip)**, 3 MB. macOS 26 or newer, Apple silicon.

[![CI](https://github.com/LUTIISS/ricasso-app/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/LUTIISS/ricasso-app/actions/workflows/ci.yml) [По-русски](#по-русски)

![The panel of Ricasso: sleep, volume of every app, load, the last copies](images/panel-en.webp)

## What it does

- **Stays awake.** One key, and the Mac does not sleep, even with the lid closed: for an hour, until the morning, or while an app is open.
- **A volume for every app.** Music down, the call at full voice, the chat silent.
- **Mutes the microphone everywhere.** <kbd>⌃⌘M</kbd> in any app. When you connect headphones, your main microphone stays the main one.
- **Keeps what you copy.** <kbd>⌃⌘V</kbd> opens the history: text, pictures, colors, files, objects from Figma. Passwords from password managers never get in.
- **Wakes frozen apps.** When memory runs out, macOS quietly stops apps. Ricasso notices and wakes them, and unsaved work is still there.
- **Removes apps with their leftovers.** Folders, caches and settings go to the Trash together with the app, and one button puts it all back.
- **Shows who ate it all.** Processor, graphics, memory, network and disk, and the apps behind the numbers.
- **Tells the truth about the battery.** Measured capacity, cycles and a diary of how it ages.

![The clipboard history](images/history-en.webp)

![Removing an app together with everything it has left](images/apps-en.webp)

## First start

Ricasso has no paid certificate from Apple, so macOS stops it. You go through this once:

1. Move Ricasso to Applications, open it and press Done.
2. Go to System Settings, Privacy & Security.
3. Press Open Anyway at the bottom.

## What it asks for

Every permission belongs to one feature. Without it the rest goes on working.

| Permission | What for |
| --- | --- |
| System audio recording | The volume of single apps: their sound passes through Ricasso and is not recorded. |
| Accessibility | Pasting from the history right where you work, and fixing the wrong keyboard layout. |
| Paste from other apps | The clipboard history. |
| Screen recording | Copying text from the screen. |
| Full disk access | Finding everything an app has left behind. |
| Administrator's password, once | Working with the lid closed. It adds one rule that lets Ricasso switch sleep off and on, and nothing else. You can remove it in Settings, Sleep. |

## Privacy

No account and no statistics. From version 0.3.0 on Ricasso asks GitHub once a day whether there is a new version. It never goes online for anything else, and you can switch this off in Settings. The clipboard history stays on your Mac, in a folder that is closed to its other users.

## How to remove it

If you have used it with the lid closed, first press Remove in Settings, Sleep. Then quit Ricasso and move it to the Trash. What it kept is in `~/Library/Application Support/Ricasso`.

## Build it yourself

You need Xcode 26 or newer.

```sh
git clone https://github.com/LUTIISS/ricasso-app.git
cd ricasso-app
swift test                        # everything, in a minute or two
./Packaging/make-certificate.sh   # once per Mac: macOS ties permissions to the signature
./Packaging/build.sh              # dist/Ricasso.app
```

A copy you have built yourself does not update itself: Ricasso accepts only archives that are signed like itself.

What is inside and why it is made this way: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md). Rules for changes: [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE): use it, change it, make your own out of it. If you publish your own version, please give it another name and identifier, so that the two do not argue over the same settings.

The typeface on the page is OpenGost Type B by Nikita Volchenkov, under the [SIL Open Font License](site/fonts/OFL.txt).

Something does not work? [Tell me](https://github.com/LUTIISS/ricasso-app/issues).

Made by [Sergey Sadovskiy](https://ssadovskiy.com/en/).

---

# По-русски

**Складной нож для Mac.** Сон, громкость, микрофон, буфер, нагрузка, батарея и удаление программ. Одна панель под значком в строке меню. Бесплатно и с открытым кодом.

**[Скачать для Mac](https://github.com/LUTIISS/ricasso-app/releases/latest/download/Ricasso.zip)**, 3 МБ. macOS 26 и новее, чипы Apple.

![Панель Ricasso: сон, громкость каждой программы, нагрузка, последние копии](images/panel-ru.webp)

## Что умеет

- **Не даёт уснуть.** Одна кнопка, и Mac не спит, даже с закрытой крышкой: час, до утра или пока открыта нужная программа.
- **Громкость каждой программы.** Музыка тише, созвон в полный голос, чат молчит.
- **Выключает микрофон везде.** <kbd>⌃⌘M</kbd> в любой программе. Подключились наушники, а основной микрофон остался основным.
- **Хранит скопированное.** <kbd>⌃⌘V</kbd> открывает историю: текст, картинки, цвета, файлы, объекты из Figma. Пароли из менеджеров паролей сюда не попадают.
- **Будит замёрзшие программы.** Когда кончается память, macOS молча останавливает программы. Ricasso заметит и разбудит, несохранённое останется на месте.
- **Удаляет программы вместе с хвостами.** Папки, кэш и настройки уходят в Корзину вместе с программой, вернуть всё можно одной кнопкой.
- **Показывает, кто всё съел.** Процессор, графика, память, сеть и диск, и программы за этими цифрами.
- **Говорит правду о батарее.** Измеренная ёмкость, циклы и дневник старения.

![История буфера](images/history-ru.webp)

![Удаление программы вместе со всем, что она оставила](images/apps-ru.webp)

## Первый запуск

У Ricasso нет платного сертификата Apple, поэтому macOS его остановит. Это нужно пройти один раз:

1. Перенеси Ricasso в «Программы», открой и нажми «Готово».
2. Зайди в Настройки, «Конфиденциальность и безопасность».
3. Внизу нажми «Все равно открыть».

## О чём попросит

Каждое разрешение нужно для чего-то одного. Без него остальное работает дальше.

| Разрешение | Зачем |
| --- | --- |
| Запись системного звука | Громкость отдельных программ: их звук идёт через Ricasso и не записывается. |
| Универсальный доступ | Вставка из истории туда, где ты работаешь, и исправление раскладки. |
| Вставка из других приложений | История буфера. |
| Запись экрана | Текст с экрана. |
| Полный доступ к диску | Найти всё, что программа оставила после себя. |
| Пароль администратора, один раз | Работа с закрытой крышкой. Добавляется одно правило: Ricasso может выключать и включать сон, и больше ничего. Убрать его можно в настройках, раздел «Сон». |

## Что с данными

Ни регистрации, ни статистики. Начиная с версии 0.3.0 Ricasso раз в день спрашивает у GitHub, нет ли новой версии. Больше ни за чем он в сеть не выходит, а это можно выключить в настройках. История буфера лежит только на твоём Mac, в папке, закрытой от других его пользователей.

## Как удалить

Если работа с закрытой крышкой была включена, сначала нажми «Убрать» в настройках, раздел «Сон». Потом выйди из Ricasso и перенеси его в Корзину. То, что он хранил, лежит в `~/Library/Application Support/Ricasso`.

## Собрать самому

Нужен Xcode 26 или новее.

```sh
git clone https://github.com/LUTIISS/ricasso-app.git
cd ricasso-app
swift test                        # все тесты, минута или две
./Packaging/make-certificate.sh   # один раз на Mac: macOS привязывает разрешения к подписи
./Packaging/build.sh              # dist/Ricasso.app
```

Копия, которую ты собрал сам, не обновляется: Ricasso принимает только архивы с такой же подписью, как у него.

Что внутри и почему сделано так: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md). Правила для изменений: [CONTRIBUTING.md](CONTRIBUTING.md). Оба на английском.

## Лицензия

[MIT](LICENSE): пользуйся, меняй, делай на его основе что-то другое. Если выпустишь свою версию, дай ей, пожалуйста, другое имя и идентификатор, чтобы программы не спорили за одни и те же настройки.

Шрифт на сайте: OpenGost Type B, автор Никита Волченков, лицензия [SIL Open Font License](site/fonts/OFL.txt).

Что-то не работает? [Напиши](https://github.com/LUTIISS/ricasso-app/issues).

Сделал [Сергей Садовский](https://ssadovskiy.com/ru/).
