# Выпуск Noct

## Локальная сборка

В корне репозитория подготовьте Flutter 3.50.4, Python 3, Go 1.27, protoc, C/C++ toolchain
и инструменты Flutter для своей ОС. Windows требует Visual Studio с Desktop development with C++, C++ CMake tools for Windows и MinGW-w64 в PATH.
Для macOS нужны Xcode и CMake. Для Android нужны JDK 17, SDK и NDK 28.2.13676358. Укажите ANDROID_HOME или ANDROID_NDK_HOME.

```sh
go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.10
dart pub global activate protoc_plugin 25.1.0
bash scripts/build_local.sh
```

В Windows вместо последней строки выполните `./scripts/build_local.ps1`.
Обе команды генерируют protobuf и собирают uTLS, приложение для текущей ОС, APK и AAB.
Для одной платформы выполните `python scripts/build_client.py prepare`, затем
`python scripts/build_client.py web`, заменив web на android, linux, windows, macos или ios.
Артефакты лежат в client/build. Для macOS параметр
`defaults write org.noct.noct CalculatorIcon -bool true` меняет иконку Dock после перезапуска.

## GitHub Actions

В Settings → Secrets and variables → Actions добавьте нужные секреты.
Бинарные файлы кодируйте в base64 без переносов строк. Ограничьте создание тегов v* доверенными участниками.

| Цель | Repository secrets |
| --- | --- |
| Android | ANDROID_KEYSTORE_B64, ANDROID_STORE_PASS, ANDROID_ALIAS, ANDROID_KEY_PASS |
| iOS | IOS_P12_B64, IOS_P12_PASS, IOS_PROFILE_B64 для точного App ID org.noct.noct |
| macOS | MACOS_P12_B64, MACOS_P12_PASS для Developer ID Application |
| Контрольные суммы | GPG_PRIVATE_KEY в ASCII armor, GPG_PASSPHRASE |

Без ключей Android и IPA требуют последующей подписи для установки. Для iOS всегда есть unsigned IPA.
macOS использует локальную ad hoc подпись при отсутствии Developer ID. Нотаризация не выполняется.
Ошибочная подпись останавливает выпуск. Для расшифровки стеков сохраните android-symbols из Actions.

## Публикация

Дождитесь зелёного CI для main. Убедитесь, что тег свободен, затем выполните

```sh
git switch main
git pull --ff-only origin main
git tag -a v1.1.0 -m "Noct 1.1.0"
git push origin v1.1.0
```

Release загружает пакеты после успешной сборки всей матрицы. При локальной подписи Android
он создаёт черновик без APK и AAB. Подпишите оба APK и AAB из артефакта Android на доверенной машине
или соберите их локально из того же тега. Проверьте APK через `apksigner verify`, а AAB через
`jarsigner -verify`. Загрузите подписанные файлы, сформируйте и проверьте `SHA256SUMS.txt`
по всем вложениям, затем опубликуйте релиз. Не добавляйте ключ или пароль в репозиторий.

Скачайте вложения вместе,
проверьте `gpg --verify SHA256SUMS.txt.asc SHA256SUMS.txt` при наличии доверенного ключа
и `sha256sum -c SHA256SUMS.txt`. Web распакуйте на отдельном HTTPS-источнике с MIME application/wasm,
заголовком CSP frame-ancestors 'none' и повторной проверкой кэша для index.html и sw.js.
В браузере работает ограниченная модель защиты без нативного uTLS.
