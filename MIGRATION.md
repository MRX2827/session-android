# Перенос Xsession на другую систему

Рабочая ветка приложения — `codex/xsession-edits-ota`.
Последняя опубликованная сборка — `1.33.8-x7`, Android versionCode `4635`.
Снимок исходников этой сборки отмечен тегом `xsession-build-4635`.

- [Исходники Xsession](https://github.com/MRX2827/session-android/tree/codex/xsession-edits-ota)
- [APK и история релизов](https://github.com/MRX2827/session-android/releases)
- [Исходники X.cssn](https://github.com/MRX2827/x-cssn)
- [Сайт X.cssn](https://mrx2827.github.io/x-cssn/)

## Исходники и инструменты

Установи Git, Python 3, JDK 21 и Android SDK с платформой API 37.
Укажи JDK в `JAVA_HOME`, SDK в `ANDROID_HOME`. Путь к SDK также можно задать
через `sdk.dir` в локальном `local.properties`.

```sh
git clone --branch codex/xsession-edits-ota https://github.com/MRX2827/session-android.git
git clone https://github.com/MRX2827/x-cssn.git
```

Для восстановления из локальной копии истории используй лежащие в архиве
`session-android.bundle` и `x-cssn.bundle`.

```sh
git clone --branch codex/xsession-edits-ota session-android.bundle session-android
git -C session-android remote set-url origin https://github.com/MRX2827/session-android.git
git clone --branch main x-cssn.bundle x-cssn
git -C x-cssn remote set-url origin https://github.com/MRX2827/x-cssn.git
```

## Подпись и сборка

В локальном архиве переноса папка `signing/` содержит исходный ключ
`session-circles-release.jks` и `keystore.properties` с паролями.
Для продолжения OTA используй этот ключ. Его SHA-256 сертификата —
`2522df0dfad17a867b28645ed711e16a93b00a01bcc4f3241779057c614e490f`.

Храни папку `signing/` отдельно от публичных репозиториев. В архиве путь
`SESSION_STORE_FILE` относительный, ключ должен лежать рядом с properties-файлом.

Из папки приложения запусти

```sh
python3 scripts/build-xsession.py /path/to/signing/keystore.properties
```

В Windows можно использовать `py` и абсолютный Windows-путь.
Скрипт передаёт параметры подписи через окружение дочернего процесса.
APK появится в `app/build/outputs/apk/play/release/`.
Ключ `--optimized` включает R8. Опубликованные x2–x7 собирались с
`xsessionFastBuild=true`.

## Следующее OTA-обновление

1. Повышай `canonicalVersionCode` и `canonicalVersionName` для Xsession в
   `app/build.gradle.kts`. Следующая версия после x7 может быть x8,
   canonicalVersionCode 464, универсальный Android versionCode 4645.
2. Собери и подпиши APK исходным ключом.
3. Сохрани изменения и отправь рабочую ветку на GitHub.
4. Создай релиз `xsession-build-<Android versionCode>` с описанием изменений.
5. Прикрепи универсальный APK с именем `Xsession.apk` и файл `Xsession.apk.sha256`.
6. Обнови статическую ссылку и номер версии в `x-cssn/index.html`, отправь `main`.

Обновлятор читает список GitHub Releases, включая предрелизы, и выбирает
максимальный versionCode. Он сверяет SHA-256 из GitHub, Android package
`network.loki.messenger`, версию и сертификат. На установленной последней
версии баннер появляется после публикации следующей сборки.

## Где продолжать разработку

- `videocircle/CircleVideoRecorder.kt` и `CircleRecordingView.kt` —
  непрерывная запись и переключение камер с переворотом превью.
- `conversation/v2/EditMessageSheet.kt` — панель редактирования.
- `messaging/messages/control/MessageEdit.kt` и `messaging/sending_receiving/MessageParser.kt` —
  формат правок и распознавание входящих сообщений.
- `database/MessageEditDatabase.kt` — применение и упорядочивание правок.
- `updates/XsessionUpdates.kt` — GitHub, загрузка и проверка APK.
- `updates/XsessionUpdateAnnouncements.kt` и `XsessionUpdateBanner.kt` —
  автоматическая проверка и баннер.
- `updates/XsessionUpdateSheet.kt` и `XsessionUpdateViewModel.kt` —
  панель загрузки, прогресс и установка.

Пути выше находятся в `app/src/main/java/org/thoughtcrime/securesms/`.
Файлы `MessageEdit.kt` и `MessageParser.kt` находятся в
`app/src/main/java/org/session/libsession/`.

Правки поддерживаются в личных чатах, закрытых группах и заметках для себя.
Для обработки правок получателю нужна x5 или новее.
x6 добавила панель прогресса загрузки. x7 выпущена для проверки обновления с x6.
Переключение камер сохраняет один MP4 и запись звука. При смене камеры
возможна короткая задержка новых видеокадров.

Подтверждённые проверки — сборка APK и исправленное распознавание правок
производственным обработчиком. Поведение на физических устройствах проверял
пользователь. Сквозные сценарии загрузки OTA и записи с переключением камер
автоматически на телефонах не проверялись.

## Локальный архив

`source/` содержит исходники обоих проектов, `repositories/` — Git bundles
со всей локальной историей, `releases/` — APK, контрольные суммы и заметки,
`signing/` — ключ подписи, `diagnostics/` — журналы сборок и сохранённые
материалы диагностики. В архив также включены доступные mapping-файлы R8.
