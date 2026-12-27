# Mainline Linux 7.4 + BusyBox для Samsung Galaxy A12 (SM-A127F / a12s, Exynos 850)

**Экспериментальная сборка. На реальном SM-A127F ещё не проверялась.**
Это не старый хак `console-v3` на Samsung 4.19 и не UEFI: здесь собирается
основное (mainline) ядро Linux 7.4 из `samsungexynos850/linux`
(коммит `cad9d83aeb26da2df00b435f6c11b6e113dd4345`) с новым DTS для A127F.
Прошивка только на свой риск; перед прошивкой сделайте бэкап в OrangeFox.

## Что внутри
- **Ядро:** Linux 7.4 (`7.4.0-a127f`), ARM64, Exynos 850, скомпилировано
  Clang/LLD (`LLVM=1`), `CC_OPTIMIZE_FOR_SIZE`, без отладочной информации.
- **Дисплей:** `simple-framebuffer` на буфере, который загрузчик уже вывел на
  экран (`0xfa000000`, 720x1600, stride 2880, `a8r8g8b8`) + DRM `simpledrm`
  + fbdev + fbcon. То есть консоль ядра рисуется через mainline DRM, а не
  через старый самсунговский decon/DPU-хак.
- **DTS:** `exynos850-a127f.dts` — адаптация проверенного mainline-порта
  Galaxy A21s (SM-A217F) с исправленным `reserved-memory`:
  `dss-header@f0000000` (no-map), `ramoops@f0010000` (pstore/console/pmsg),
  `cont_splash_mem@fa000000` (no-map). Память пока описана 3-ГБ набором
  банков A217F (на 4-ГБ A127F это безопасное подмножество; остаток 1 ГБ
  можно добавить позже).
- **Initramfs:** статический BusyBox 1.36.1 (aarch64), 2.2 МБ.
  PID 1 монтирует proc/sys/devtmpfs/devpts/tmpfs/configfs/debugfs, поднимает
  USB CDC-ACM gadget (`/dev/ttyGS0`, на ПК это `/dev/ttyACM0` или COM-порт)
  и запускает возрождающиеся shell-ы:
  - на экране — `/dev/tty1` (fbcon);
  - по USB — `/dev/ttyGS0` (основной способ управлять телефоном с ПК).
  PID 1 никогда не завершается.
- **Boot-образ:** пересобран из стокового `boot.img` (донор из релиза `S`)
  через Magisk v29.0 `magiskboot`, ядро/ramdisk/dtb заменены, cmdline:
  `androidboot.hardware=exynos850 androidboot.selinux=permissive loop.max_part=7 console=tty0 fbcon=map:0 loglevel=8 ignore_loglevel panic=0 clk_ignore_unused pd_ignore_unused regulator_ignore_unused`.
  Подписан AVB: `SHA256_RSA4096`, AOSP testkey, `flags 3`, размер ровно
  46 137 344 Б (как раздел `boot`).
- **DTB в boot.img:** mainline `exynos850-a127f.dtb` упакован в такой же
  одно-записный DTBO-контейнер (`custom0=0`, `custom1=0xff`), который
  загрузчик Samsung ожидает увидеть в слоте `dtb` boot-образа (так же
  делает postmarketOS для A21s).
- **Пустой DTBO:** для mainline стоковый `dtbo` **не подходит** (его
  оверлеи рассчитаны на стоковое 4.19 DTB), а нулевой/битый `dtbo` ломает
  загрузчик (`DT Load Fail`). Поэтому в комплекте валидный пустой
  `dtbo-empty.img` (две пустые записи с теми же диапазонами ревизий, что у
  стокового A127F: `0..0` и `1..0x20`, размер 8 МиБ).** Его нужно прошить
  вместе с boot — это делает `flash-mainline-a127f.zip`.**

## Файлы релиза
- `flash-mainline-a127f.zip` — **основной вариант**: OrangeFox-архив,
  пишет `boot-mainline-a127f.img` в `boot` и `dtbo-empty.img` в `dtbo`.
  Подходит для Install из OrangeFox и для `adb sideload`.
- `mainline-a127f-odin.tar` — то же самое для Odin: AP-архив с `boot.img`
  и `dtbo.img`. Класть в слот **AP** (остальные слоты не трогать).
- `boot-mainline-a127f.img` — подписанный boot-образ (44 МиБ).
- `boot-mainline-a127f.tar` — Odin AP tar только с boot.
- `dtbo-empty.tar`, `dtbo-empty.img` — только пустой DTBO (если boot уже
  прошит отдельно).
- `restore-stock.zip` — OrangeFox-архив: возвращает **стоковый boot и
  стоковый dtbo** (для возврата в Android/другую прошивку).
- `restore-stock-odin.tar` — то же для Odin (AP: стоковые boot + dtbo).
- `vbmeta_disabled.tar` — Odin AP tar: отключение проверки vbmeta
  (`flags 3`) — если ещё не прошито (у вас уже должно быть прошито с
  прошлых попыток).
- `dtbo-stock.img`, `exynos850-a127f.dtb`, `boot-dtb-a127f.dtbo`, `Image` —
  для отладки/ручной сборки.
- `SHA256SUMS.txt` — контрольные суммы.

## Подготовка
1. Нужен разблокированный загрузчик и установленный OrangeFox (у вас уже есть).
2. Должен быть прошит `vbmeta_disabled.tar` (как для `console-v3` / pmOS).
3. Заряд > 50%. Не отключайте телефон во время прошивки.
4. Сделайте бэкап boot/dtbo (или всего) в OrangeFox, если ещё не сделали.
   Стоковые boot и dtbo также лежат в `restore-stock.zip` / `restore-stock-odin.tar`.

## Прошивка (OrangeFox, рекомендуется)
1. Загрузитесь в OrangeFox.
2. Install → выберите `flash-mainline-a127f.zip` → Swipe to confirm.
   (Альтернатива: `adb sideload flash-mainline-a127f.zip` в OrangeFox →
   ADB Sideload.)
3. Скрипт запишет boot и валидный пустой dtbo, покажет первые байты
   заголовка dtbo (`d7 b7 ab 1e`) и напишет `Done!`.
4. Reboot → System. **Не делайте Format Data** — этот архив не трогает
   userdata и не предназначен для стирания данных.

### Прошивка через Odin
1. Download mode (Vol Down + Power, затем Vol Up).
2. Odin: слот **AP** = `mainline-a127f-odin.tar` → Start.
   Если уже прошит только boot и нужно добавить dtbo — AP = `dtbo-empty.tar`.
3. Не трогайте BL, CP, CSC, recovery; не выбирайте «Nand Erase».

## Что должно появиться
- На экране: сообщения ядра, затем баннер
  `Mainline Linux booted on SM-A127F!`, строки про `Kernel:`, `Model:`,
  `DRM:`, `FB:` и приглашение shell на tty1.
- По USB (телефон подключён к ПК кабелем с передачей данных):
  появляется CDC-ACM устройство `/dev/ttyACM0` (Linux) или COM-порт (Windows).
  Откройте его терминалом, например:
  `screen /dev/ttyACM0 115200` или `picocom -b 115200 /dev/ttyACM0`.
  Скорость для CDC-ACM не важна. Внутри — shell, куда можно вводить команды
  с клавиатуры ПК. Экранной клавиатуры в этой сборке нет; ввод — через USB
  serial (или USB-клавиатуру, если позже включить host-режим).
- Полезные команды в shell:
  - `uname -a`, `cat /proc/cmdline`, `cat /proc/device-tree/model`
  - `dmesg | tail -n 120`
  - `ls /sys/class/drm /sys/class/graphics /sys/class/backlight`
  - `ls /sys/fs/pstore` (логи прошлой загрузки/паники через ramoops)
  - `poweroff -f` или `reboot -f` (или удерживайте Power ~10 с).

## Если не загрузилось / чёрный экран
1. Подождите 20–30 с — инициализация eMMC/часов/дисплея может быть небыстрой.
2. Если экран остаётся чёрным, подключите телефон к ПК и проверьте, появился
   ли `/dev/ttyACM0` (или COM-порт). Если появился — зайдите в shell и
   пришлите `dmesg | tail -n 120` (или `cat /sys/fs/pstore/console-ramoops-0`
   после перезагрузки). Это самый информативный лог.
3. Если есть текст на экране (паника/ошибки) — сфотографируйте экран.
4. Если ничего нет и USB-консоль не появилась: удерживайте Power ~10 с,
   зайдите в OrangeFox и прошейте `restore-stock.zip` (вернёт стоковые boot
   и dtbo). Android должен загрузиться как раньше; данные userdata не
   затрагиваются (если вы их не форматировали).
5. Если OrangeFox пишет ошибку про dtbo/DT Load Fail — значит dtbo пустой
   или повреждён; прошейте `restore-stock.zip` или `dtbo-stock.img`, затем
   повторите прошивку mainline-архива.

## Ограничения текущей сборки
- На реальном A127F не проверялась; возможны паника/зависание на раннем
  этапе из-за отличий платы A12 от A21s.
- Нет rootfs, GUI, Wi-Fi, модема, звука, камеры, датчиков. Это консоль
  Bring-up сборка: экран + USB-последовательный порт + shell.
- Драйвер тачскрина TD4150 в ядре включён, но прошивка тача в initramfs не
  добавлена — тачскрин в этой сборке не заработает; ввод через USB serial.
- ACPM/PMIC/регуляторы/RTC включены в ядро, но ACPM-прошивка/поведение на
  A127F не проверялись. Загрузка рассчитана на то, что загрузчик уже
  настроил питание/клоки; в cmdline добавлены `clk_ignore_unused`,
  `pd_ignore_unused`, `regulator_ignore_unused`.
- Память: используется 3-ГБ карта A217F; на 4-ГБ A127F доступно ~3 ГБ,
  остальное можно добавить после подтверждения загрузки.

## Что прислать после теста
- Фото экрана (что видно) и/или вывод `dmesg` из shell (USB ACM или tty1).
- Если shell доступен: `uname -a`, `cat /proc/cmdline`,
  `ls /sys/class/drm`, `ls /sys/class/graphics`, `cat /sys/fs/pstore/*`.
- Если не грузится: что именно на экране/в OrangeFox, и что показывает
  `restore-stock.zip` (вернулся ли Android).
