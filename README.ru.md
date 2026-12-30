# DisplayLink на SteamOS (самовосстанавливающаяся настройка evdi)

Форк [BellaNissl/displaylink-steamos](https://github.com/BellaNissl/displaylink-steamos) (MIT),
адаптирован и проверен с док-станцией **ThinkPad Hybrid USB-C Dock DUD9011** и **тремя мониторами
1080p** через DisplayLink на Steam Deck (SteamOS 3).

Только режим рабочего стола — DisplayLink (виртуальные дисплеи evdi) не поддерживается в игровом
режиме/gamescope.

Переживает любое обновление SteamOS автоматически: драйвер пересобирается сам при первой загрузке
после того, как обновление сменит ядро.

## Как это работает

- `displaylink-repair.service` (oneshot, при загрузке):
  - если в хранилище артефактов уже есть `evdi.ko` для текущего ядра — загружает его (`depmod` +
    `modprobe`), готово за миллисекунды, без сети и без записи;
  - если нет (сразу после обновления ОС, сменившего ядро) — собирает его в одноразовом
    podman-контейнере, кеширует и загружает.
- `displaylink.service` запускает `DisplayLinkManager` из хранилища, с `libevdi`/`libusb` из
  хранилища в `LD_LIBRARY_PATH`.
- Хранилище живёт в `/home` — раздел, который обновления SteamOS не трогают. Артефакты старых ядер
  не удаляются, поэтому при A/B-откате тоже останется рабочий модуль.
- Сборка никогда не трогает состояние пакетов хоста, `/usr` и steamos-readonly.

## Состав репозитория

    Containerfile   образ песочницы для сборки: база Arch, заголовки ядра SteamOS (linux-neptune-72)
                    скачиваются напрямую с зеркала пакетов Valve и вшиваются в образ
    build.sh        запускается ВНУТРИ контейнера: собирает evdi.ko + libevdi из вендорских исходников,
                    раскладывает файлы DisplayLink
    repair.sh       запускается как root на ХОСТЕ через repair.service: загрузить-или-собрать; на хост
                    ничего не устанавливает
    bootstrap.sh    однократная настройка от root: создаёт хранилище артефактов, ставит юниты и
                    правило sudoers, включает и запускает оба сервиса
    staging/        systemd-юниты и фрагмент sudoers, которые устанавливает bootstrap.sh
    src/VERSIONS    происхождение вендорских файлов (источник, версия, sha256)

`vendor/` (в gitignore, проприетарное) — то, что читает `build.sh`, плоская структура:

    evdi.tar.gz           исходники модуля и библиотеки evdi из состава пакета драйвера DisplayLink
    DisplayLinkManager    закрытый демон пользовательского пространства
    libusb-1.0.so.0.6.0   сборка libusb, которую подгружает Manager (симлинк на libusb-1.0.so.0)
    *.spkg                пакеты прошивок доков и мониторов

Рабочие расположения на хосте (вне репозитория):

- `/home/.displaylink/store/` — хранилище артефактов (evdi.ko на каждое ядро, libevdi, DisplayLinkManager + прошивки)
- `/home/.displaylink/containers-storage/` — хранилище podman (перенаправлено с `/var`, см. грабли)
- `/etc/systemd/system/{displaylink-repair,displaylink}.service`
- `/etc/sudoers.d/zzz-displaylink-repair` — узко ограниченное правило, почему — см. комментарий в файле

## Предполагается пользователь deck

Репозиторий живёт в `/home/deck/displaylink-build` и в нескольких местах жёстко прописывает это имя
и путь — переносимость на другое имя аккаунта не предусмотрена:

- `staging/sudoers.d/zzz-displaylink-repair` — строка `deck ALL=(root) NOPASSWD: ...` явно называет `deck`
- `staging/etc/systemd/system/displaylink-repair.service` — `ExecStart` указывает на
  `/home/deck/displaylink-build/repair.sh`
- `bootstrap.sh` и `repair.sh` — в обоих задано `BUILD=/home/deck/displaylink-build`

Переименование аккаунта молча сломает путь восстановления. SteamOS к тому же не рассчитан на
переименование стандартного аккаунта `deck` (автологин игрового режима нацелен на него по имени).
Если всё же переименуете — поправьте три файла выше и перезапустите `bootstrap.sh`.

## Как получить этот репозиторий

Клонируйте его **точно** по прописанному пути:

    git clone https://github.com/jobmailgem-a11y/steamos-displaylink-dud9011.git /home/deck/displaylink-build

## Как подготовить vendor-файлы

В репозиторий не коммитятся (проприетарные бинарники, в gitignore). Версия драйвера в этом
форке: **DisplayLink 6.4.0-22**.

1. Скачайте Ubuntu-пакет драйвера с сайта Synaptics (с принятием EULA):
   https://www.synaptics.com/products/displaylink-graphics/downloads/ubuntu
   Сохраните `DisplayLink USB Graphics Software for Ubuntu 6.4-EXE.zip` в `src/` и запишите
   его sha256 в `src/VERSIONS`.

2. Распакуйте содержимое, не запуская установочный скрипт:

       unzip -o 'DisplayLink USB Graphics Software for Ubuntu6.4-EXE.zip' -d /tmp/dl-zip
       chmod +x /tmp/dl-zip/run/displaylink-driver-6.4.0-22.run
       /tmp/dl-zip/run/displaylink-driver-6.4.0-22.run --noexec --keep --target /tmp/dl-extract

3. Скопируйте то, что нужно `build.sh`, в плоский каталог `vendor/`:

       mkdir -p vendor
       cp /tmp/dl-extract/x64-ubuntu-*/DisplayLinkManager   vendor/
       cp /tmp/dl-extract/x64-ubuntu-*/libusb-1.0.so.0.6.0  vendor/
       cp /tmp/dl-extract/*.spkg                            vendor/
       cp /tmp/dl-extract/evdi.tar.gz                       vendor/

   Реальные внутренние пути проверьте через `ls -R /tmp/dl-extract` — Synaptics меняет
   раскладку каталогов между выпусками драйвера.

## Установка / переустановка

    sudo /home/deck/displaylink-build/bootstrap.sh

Идемпотентно — безопасно запускать повторно.

## Известные грабли (прочитайте, прежде чем снова их «чинить»)

- `/var` на Steam Deck — маленький отдельный раздел, для хранилища контейнеров podman его не хватит.
  И graphroot podman (`/etc/containers/storage.conf`), и хранилище артефактов живут в `/home`.
- Драйвер хранилища podman — `vfs`, а не overlay: в ext4 раздела `/home` включён casefold, а
  overlayfs отказывается использовать такие каталоги как слои (`overlay: case-insensitive capable
  filesystem ... not supported` в dmesg). Через опции монтирования не лечится; vfs эта
  возможность не нужна.
- Сборка evdi падает с `cannot load plugin ./scripts/gcc-plugins/structleak_plugin.so`: ядро SteamOS
  включает GCC-плагины, которые тулчейн контейнера обеспечить не может. Чинится сборкой с
  `CONFIG_GCC_PLUGINS=` (см. `build.sh`).
- Заголовки ядра SteamOS отсутствуют в репозиториях Arch под именем, которое ожидает pacman.
  Containerfile скачивает `linux-neptune-72-headers` (версия закреплена) напрямую с
  `steamdeck-packages.steamos.cloud` обычным `curl` — bootstrap подписей pacman не нужен, а
  результат сборки проверяется независимо (vermagic против текущего ядра). После обновления
  SteamOS, меняющего линейку ядра, поднимите закреплённую версию в Containerfile.
- `KVER` берётся из `uname -r` внутри контейнера — контейнер делит ядро с хостом, так что версия
  совпадает с текущей автоматически. `build.sh` перепривязывает вшитые заголовки к этому KVER и
  переписывает `UTS_RELEASE`.
- `pacman -Syu --overwrite '*'` — у закреплённого снапшота Valve другие разрезы пакетов, чем у
  базового образа `archlinux:latest` (вылезло как конфликт gcc-libs/libubsan). Безопасно, поскольку
  каждая сборка стартует из чистого образа.
- Правило sudoers называется `zzz-displaylink-repair`, а не `displaylink-repair` — sudoers работает
  по принципу «побеждает последнее совпадение» по порядку имён файлов в `/etc/sudoers.d/*`, и
  стандартный для SteamOS `/etc/sudoers.d/wheel` ((ALL) ALL) иначе молча затенил бы более узкое
  правило NOPASSWD. Правило разрешает только start/stop/status этих двух юнитов, `daemon-reload` и
  их журнал — не общий root-доступ.
- Зеркала pacman в Containerfile — российские (yandex, truenetwork, repository.su). Если вы не в
  России, замените на ближайшие к вам.

## Проверка

    systemctl status displaylink-repair.service displaylink.service
    journalctl -u displaylink-repair.service -u displaylink.service
    systemd-analyze blame | grep displaylink   # единицы миллисекунд в обычном (без пересборки) случае
    sudo steamos-readonly status               # должно всегда показывать "enabled" — не трогается

Чтобы проверить путь пересборки, не дожидаясь реального обновления SteamOS: уберите каталог
текущего ядра из `/home/.displaylink/store/lib/modules/` и перезагрузитесь.

## Удаление

    sudo systemctl disable --now displaylink.service displaylink-repair.service
    sudo rm /etc/systemd/system/displaylink.service /etc/systemd/system/displaylink-repair.service
    sudo rm /etc/sudoers.d/zzz-displaylink-repair
    sudo rm -rf /home/.displaylink

## Благодарности

Адаптировано из [BellaNissl/displaylink-steamos](https://github.com/BellaNissl/displaylink-steamos)
(MIT). Отличия этого форка: проверен на ThinkPad DUD9011 с тремя мониторами, заголовки ядра
скачиваются напрямую с зеркала Valve вместо bootstrap доверия репозиториев
