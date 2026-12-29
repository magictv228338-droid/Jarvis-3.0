# Сборка Jarvis 4.0
На Mac с Xcode 26+ запустите `bash Scripts/mac-ci.sh` из корня проекта. На Windows перейдите в каталог с IPA, выполните `Get-FileHash -Algorithm SHA256 .\Jarvis4-unsigned.ipa` и сверьте хеш до переподписи. Инструкция в INSTALL_WINDOWS_IPHONE.md.

## Проверенная упаковка 4.0.0 (2)

[Запуск 52453434715](https://github.com/magictv228338-droid/Jarvis-3.0/actions/runs/52453434715) на стандартном macos-26-intel. Исходники приложения f4b3521, коммит инструкции сборки f4b3521b73aa2f3985c73203127d099730e613aa. Проверки ядра и подготовка Release для iPhone успешно завершены. На момент сохранения этап XCUITest на симуляторе iPhone 16 ещё не завершён. Ожидается 5 обязательных сценариев без пропусков. На физическом iPhone запуск не проверялся.

- Путь в ZIP — Builds/f4b3521/Jarvis4-unsigned.ipa, размер 1,356,327 байт.
- SHA-256 IPA — `954f1c2acdd7fa5e2f7edba3341de767565a6957c0066186542d95e6202fdec9`.
- Внешний артефакт 18117440266, контрольная сумма совпала с API GitHub — `sha256:e987d9887c0e2fb8852eaf6f1a9f02a6b2209ad8ee989eb0c0720c30408fe459`.
- Mach-O arm64, app.personal.jarvis3.voice, минимум iOS 26.0. Поля Info.plist DTXcode 2660, DTXcodeBuild 17F113, DTSDKName iphoneos26.5. Проверены CRC, отсутствие подписи и встроенного профиля, права на запуск и структура пакета.
- В метаданных остались AskJarvisInPlace, ListenJarvis и StartJarvis. Исполняемый файл отличается от IPA 1982e61. Пакеты имеют одинаковую версию, различайте их по SHA-256.
